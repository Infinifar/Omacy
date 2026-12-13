#include "frosted.hpp"
#include "control.hpp"

#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/protocols/core/Compositor.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/SurfaceBufferUse.hpp>

#include <algorithm>
#include <array>
#include <cmath>
#include <list>
#include <utility>

namespace omacy {
namespace {
constexpr auto vertex = R"glsl(#version 300 es
void main() {
    vec2 p = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);
    gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);
})glsl";

// Only this small grid can be composited. Large color areas survive, but
// individual texels never reach the target framebuffer.
constexpr auto fragment = R"glsl(#version 300 es
precision highp float;
precision highp int;
uniform highp sampler2D source;
uniform vec2 grid;
uniform vec4 sourceBox;
uniform vec2 footprint;
uniform bool windowBlur;
uniform bool opaqueSource;
out vec4 color;

void main() {
    const int samples = 24;
    vec2 center = gl_FragCoord.xy / grid;
    ivec2 first = ivec2(ceil(sourceBox.xy - 0.5));
    ivec2 last = ivec2(ceil(sourceBox.xy + sourceBox.zw - 0.5)) - 1;
    vec3 total = vec3(0.0);
    float totalWeight = 0.0;
    for (int y = 0; y < samples; ++y) {
        for (int x = 0; x < samples; ++x) {
            vec2 offset = (vec2(x, y) + 0.5) / float(samples) - 0.5;
            vec2 location = sourceBox.xy + (center + offset * footprint) * sourceBox.zw;
            vec4 pixel = texelFetch(source, clamp(ivec2(floor(location)), first, last), 0);
            float weight = windowBlur ? exp(-12.0 * dot(offset, offset)) : 1.0;
            total += (opaqueSource ? pixel.rgb : min(pixel.rgb, vec3(pixel.a))) * weight;
            totalWeight += weight;
        }
    }
    color = vec4(mix(total / totalWeight, vec3(0.78), windowBlur ? 0.03 : 0.18), 1.0);
})glsl";

constexpr std::array capabilities{GL_BLEND, GL_SCISSOR_TEST, GL_STENCIL_TEST, GL_DEPTH_TEST, GL_CULL_FACE, GL_RASTERIZER_DISCARD};

// Restore the actual GL state before returning to Hyprland, including its
// bindings cached by the native renderer. Our draw uses a separate FBO.
class DrawState {
  public:
    DrawState() {
        glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &framebuffer);
        glGetIntegerv(GL_VIEWPORT, viewport.data());
        glGetIntegerv(GL_CURRENT_PROGRAM, &program);
        glGetIntegerv(GL_VERTEX_ARRAY_BINDING, &vao);
        glGetIntegerv(GL_ACTIVE_TEXTURE, &activeTexture);
        glActiveTexture(GL_TEXTURE0);
        glGetIntegerv(GL_TEXTURE_BINDING_2D, &texture);
        glGetIntegerv(GL_SAMPLER_BINDING, &sampler);
        glGetBooleanv(GL_COLOR_WRITEMASK, channels.data());
        glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
        for (std::size_t i = 0; i < capabilities.size(); ++i) {
            enabled[i] = glIsEnabled(capabilities[i]);
            glDisable(capabilities[i]);
        }
    }

    ~DrawState() {
        for (std::size_t i = 0; i < capabilities.size(); ++i) {
            if (enabled[i])
                glEnable(capabilities[i]);
        }
        glColorMask(channels[0], channels[1], channels[2], channels[3]);
        glBindSampler(0, sampler);
        glBindTexture(GL_TEXTURE_2D, texture);
        glActiveTexture(activeTexture);
        glBindVertexArray(vao);
        glUseProgram(program);
        glViewport(viewport[0], viewport[1], viewport[2], viewport[3]);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffer);
    }

    DrawState(const DrawState&) = delete;
    DrawState& operator=(const DrawState&) = delete;

  private:
    GLint framebuffer = 0, program = 0, vao = 0, activeTexture = GL_TEXTURE0, texture = 0, sampler = 0;
    std::array<GLint, 4> viewport{};
    std::array<GLboolean, 4> channels{};
    std::array<GLboolean, capabilities.size()> enabled{};
};

GLuint compile(GLenum type, const char* source) {
    const GLuint shader = glCreateShader(type);
    if (!shader)
        return 0;
    glShaderSource(shader, 1, &source, nullptr);
    glCompileShader(shader);
    GLint compiled = GL_FALSE;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &compiled);
    if (compiled)
        return shader;
    glDeleteShader(shader);
    return 0;
}

struct FrostedResources {
    int columns, rows;
    GLuint program = 0, vao = 0, framebuffer = 0, sampler = 0;
    GLint sourceUniform = -1, gridUniform = -1, opaqueUniform = -1;
    GLint sourceBoxUniform = -1, footprintUniform = -1, windowBlurUniform = -1;
    bool attempted = false, ready = false;

    bool prepare() {
        if (attempted)
            return ready;
        attempted = true;
        const GLuint vert = compile(GL_VERTEX_SHADER, vertex);
        const GLuint frag = compile(GL_FRAGMENT_SHADER, fragment);
        GLint linked = GL_FALSE;
        if (vert && frag && (program = glCreateProgram())) {
            glAttachShader(program, vert);
            glAttachShader(program, frag);
            glLinkProgram(program);
            glGetProgramiv(program, GL_LINK_STATUS, &linked);
        }
        if (vert) glDeleteShader(vert);
        if (frag) glDeleteShader(frag);
        if (!linked)
            return false;

        sourceUniform = glGetUniformLocation(program, "source");
        gridUniform = glGetUniformLocation(program, "grid");
        sourceBoxUniform = glGetUniformLocation(program, "sourceBox");
        footprintUniform = glGetUniformLocation(program, "footprint");
        windowBlurUniform = glGetUniformLocation(program, "windowBlur");
        opaqueUniform = glGetUniformLocation(program, "opaqueSource");
        glGenFramebuffers(1, &framebuffer);
        glGenVertexArrays(1, &vao);
        glGenSamplers(1, &sampler);
        if (!framebuffer || !vao || !sampler)
            return false;
        // A fresh imported buffer may never have been drawn by Hyprland.
        // Use a complete non-mipmapped sampler without altering its texture state.
        glSamplerParameteri(sampler, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glSamplerParameteri(sampler, GL_TEXTURE_MAG_FILTER, GL_NEAREST);

        ready = true;
        return true;
    }

    bool bindOutput(SP<Render::ITexture>& output) const {
        if (!output) {
            auto target = g_pHyprRenderer->createTexture(true);
            if (!target)
                return false;
            target->allocate({columns, rows}, DRM_FORMAT_ARGB8888);
            if (!target->ok())
                return false;
            glBindTexture(GL_TEXTURE_2D, target->m_texID);
            glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, columns, rows);
            output = std::move(target);
        }
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, framebuffer);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, output->m_texID, 0);
        return glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
    }

    void release() {
        if (!attempted)
            return;
        if (const auto gl = g_pHyprRenderer->glBackend()) {
            gl->makeEGLCurrent();
            glDeleteFramebuffers(1, &framebuffer);
            glDeleteVertexArrays(1, &vao);
            glDeleteSamplers(1, &sampler);
            if (program)
                glDeleteProgram(program);
        }
        *this = FrostedResources{columns, rows};
    }
};

FrostedResources frosted{8, 6};
FrostedResources windowBlurred{24, 18};

// Only the downsampled result outlives a draw. A client may reuse the same
// texture and buffer for changed pixels, so texture identity alone is unsafe.
struct Grid {
    WP<CWLSurfaceResource> surface;
    PHLWINDOWREF window;
    PHLMONITORREF monitor;
    WP<Render::ITexture> source;
    SP<Render::ITexture> output;
    CBox crop;
    Vector2D logicalSize;
    bool windowBlur;
    int strength;
    bool valid = false;
    bool concealed = true;
    CHyprSignalListener commit;

    Grid(const CSurfacePassElement::SRenderData& data, CBox crop, Vector2D size, bool blur, int strength)
        : surface(data.surface), window(data.pWindow), monitor(data.pMonitor), crop(crop), logicalSize(size), windowBlur(blur), strength(strength) {
        commit = data.surface->m_events.commit.listen([this] {
            const auto owner = surface.lock();
            if (!owner || !valid)
                return;
            const auto& changed = owner->m_current.updated.bits;
            if (!(changed.buffer || changed.damage || changed.viewport || changed.scale || changed.transform))
                return;
            valid = false;
            if (!concealed)
                return;
            // Neighboring samples can change too. Include the full footprint
            // before Hyprland takes its damage history for each swapchain.
            if (const auto win = window.lock(); win && win->mapped())
                g_pHyprRenderer->damageWindow(win);
        });
    }

    Grid(const Grid&) = delete;
    Grid& operator=(const Grid&) = delete;
};

// Keep the cache bounded even with many workspaces. In-flight pass elements
// keep their own references, including when a grid is evicted before draw.
std::list<SP<Grid>> grids;

SP<Grid> gridFor(const CSurfacePassElement::SRenderData& data, const CBox& crop, const Vector2D& size, bool blur, int strength) {
    constexpr std::size_t maxGrids = 64;
    const auto found = std::ranges::find_if(grids, [&](const auto& g) {
        return g->surface == data.surface && g->window == data.pWindow && g->monitor == data.pMonitor &&
               g->windowBlur == blur && g->strength == strength;
    });
    if (found != grids.end()) {
        auto& grid = **found;
        grid.concealed = true;
        if (grid.crop != crop || grid.logicalSize != size) {
            grid.valid = false;
            grid.crop = crop;
            grid.logicalSize = size;
        }
        grids.splice(grids.begin(), grids, found);
    } else {
        std::erase_if(grids, [](const auto& g) { return g->surface.expired() || g->monitor.expired(); });
        if (grids.size() >= maxGrids)
            grids.pop_back();
        grids.push_front(makeShared<Grid>(data, crop, size, blur, strength));
    }
    return grids.front();
}

bool blurredColors(const Render::ITexture& source, Grid& grid) {
    const DrawState state;
    const auto& crop = grid.crop;
    const auto& logicalSize = grid.logicalSize;
    const bool windowBlur = grid.windowBlur;
    const int strength = grid.strength;
    auto& resources = windowBlur ? windowBlurred : frosted;
    if (!resources.prepare() || !resources.bindOutput(grid.output))
        return false;
    glViewport(0, 0, resources.columns, resources.rows);
    glBindVertexArray(resources.vao);
    glUseProgram(resources.program);
    glBindSampler(0, resources.sampler);
    glBindTexture(GL_TEXTURE_2D, source.m_texID);
    glUniform1i(resources.sourceUniform, 0);
    glUniform2f(resources.gridUniform, resources.columns, resources.rows);
    glUniform4f(resources.sourceBoxUniform, crop.x, crop.y, crop.w, crop.h);
    // Keep the saved Light preset value while shortening its sampling footprint.
    const double footprint = strength == 52 ? 34.0 : strength;
    const auto gridMinimum = 2.6 * footprint / 110.0;
    const auto width = windowBlur ? std::clamp(footprint / logicalSize.x, gridMinimum / resources.columns, 1.0) : 1.0 / resources.columns;
    const auto height = windowBlur ? std::clamp(footprint / logicalSize.y, gridMinimum / resources.rows, 1.0) : 1.0 / resources.rows;
    glUniform2f(resources.footprintUniform, width, height);
    glUniform1i(resources.windowBlurUniform, windowBlur);
    glUniform1i(resources.opaqueUniform, source.m_opaque || source.m_type == Render::TEXTURE_RGBX);
    constexpr std::array<GLfloat, 4> clear{};
    glClearBufferfv(GL_COLOR, 0, clear.data());
    glDrawArrays(GL_TRIANGLES, 0, 3);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, 0, 0);
    return glGetError() == GL_NO_ERROR;
}

class FrostedPass : public CRectPassElement {
  public:
    FrostedPass(const SRectData& matte, const CSurfacePassElement::SRenderData& source, SP<Grid> grid)
        : CRectPassElement(matte), surface(source.surface), texture(source.texture), grid(std::move(grid)) {}

    ePassElementType type() override { return EK_CUSTOM; }
    const char* passName() override { return "OmacyFrostedPass"; }

    std::vector<UP<IPassElement>> draw(Render::CRenderContext& ctx) override {
        std::vector<UP<IPassElement>> result;
        result.emplace_back(makeUnique<CRectPassElement>(m_data));
        if (!grid->valid || grid->source != texture) {
            // Only resampling reads the client buffer. A cache hit composites
            // our small private texture over a freshly drawn theme backdrop.
            const auto& buffer = surface->m_current.buffer;
            if (buffer && !buffer->isSynchronous())
                Render::addSurfaceBufferUse(ctx.m_usedAsyncBuffers, surface, buffer);
            grid->valid = blurredColors(*texture, *grid);
            grid->source = texture;
            if (!grid->valid)
                grid->output.reset();
        }
        if (grid->valid) {
            CTexPassElement::SRenderData image;
            image.tex = grid->output;
            image.box = m_data.box;
            image.a = (grid->windowBlur ? 0.90F : 0.42F) * m_data.blurA;
            image.round = m_data.round;
            image.roundingPower = m_data.roundingPower;
            image.clipBox = m_data.clipBox;
            image.workspacePresentation = m_data.workspacePresentation;
            result.emplace_back(makeUnique<CTexPassElement>(std::move(image)));
        }
        return result;
    }

  private:
    SP<CWLSurfaceResource> surface;
    SP<Render::ITexture> texture;
    SP<Grid> grid;
};
}

UP<IPassElement> frostedPass(Render::CRenderContext& ctx, const CRectPassElement::SRectData& matte, const CSurfacePassElement::SRenderData& source, PrivacyEffect effect, int strength) {
    if (!source.mainSurface || source.popup || source.surfaceCounter != 0 || !source.surface || !source.texture || !source.texture->ok() ||
        (source.texture->m_type != Render::TEXTURE_RGBA && source.texture->m_type != Render::TEXTURE_RGBX) ||
        source.texture->m_transform != HYPRUTILS_TRANSFORM_NORMAL || source.surface->m_current.transform != WL_OUTPUT_TRANSFORM_NORMAL)
        return nullptr;

    const auto& state = source.surface->m_current;
    const auto buffer = CBox{{}, source.texture->m_size};
    auto crop = buffer;
    if (state.viewport.hasSource) {
        if (state.bufferSize != source.texture->m_size)
            return nullptr;
        // Wayland source rectangles use surface coordinates after buffer scale.
        crop = state.viewport.source.copy().scale(state.scale).intersection(buffer);
    }
    if (crop.w < frosted.columns || crop.h < frosted.rows)
        return nullptr;
    auto grid = gridFor(source, crop, matte.box.size() / source.pMonitor->m_scale, effect == PrivacyEffect::WindowBlur, strength);
    if (!grid->valid || grid->source != source.texture) {
        auto footprint = CRegion{matte.box};
        if (!matte.clipBox.empty())
            footprint.intersect(matte.clipBox);
        if (!ctx.m_data.damage.copy().intersect(footprint).empty()) {
            ctx.m_data.damage.add(footprint);
            ctx.m_data.finalDamage.add(footprint);
        }
    }
    return makeUnique<FrostedPass>(matte, source, std::move(grid));
}

void suspendFrostedCache(const PHLWINDOW& window) {
    // Keep the sampled colors across hover. A commit while revealed still
    // invalidates them, but that window now uses normal compositor damage.
    for (auto& grid : grids) {
        if (grid->window == window)
            grid->concealed = false;
    }
}

void clearFrostedCache(const PHLWINDOW& window) {
    if (!window)
        grids.clear();
    else
        std::erase_if(grids, [&](const auto& g) { return g->window == window; });
}

void releaseFrostedResources() {
    clearFrostedCache();
    frosted.release();
    windowBlurred.release();
}
}
