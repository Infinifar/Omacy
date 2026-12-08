#include "privacy.hpp"
#include "control.hpp"
#include "frosted.hpp"

#include <hyprland/protocols/wlr-layer-shell-unstable-v1.hpp>
#include <hyprland/src/desktop/rule/Engine.hpp>
#include <hyprland/src/desktop/rule/windowRule/WindowRule.hpp>
#include <hyprland/src/desktop/state/FadingOutState.hpp>
#include <hyprland/src/desktop/state/FocusState.hpp>
#include <hyprland/src/desktop/state/PopupFadeout.hpp>
#include <hyprland/src/desktop/state/ViewState.hpp>
#include <hyprland/src/desktop/view/LayerSurface.hpp>
#include <hyprland/src/desktop/view/Popup.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/managers/SeatManager.hpp>
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/protocols/InputMethodV2.hpp>
#include <hyprland/src/protocols/TextInputV1.hpp>
#include <hyprland/src/protocols/TextInputV3.hpp>
#include <hyprland/src/protocols/core/Compositor.hpp>
#include <hyprland/src/protocols/core/DataDevice.hpp>
#include <hyprland/src/protocols/core/Subcompositor.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/pass/TransformedWindowPassElement.hpp>
#include <hyprland/src/state/MonitorState.hpp>

#include <algorithm>
#include <cmath>
#include <map>
#include <ranges>
#include <stdexcept>
#include <string_view>

namespace omacy {
namespace {
// 0.57.2 has no public iterators/accessors for these members. Keep the
// ABI-bound access together. Explicit instantiation permits naming private
// members ([temp.explicit]); the plugin checks the compositor ABI at load.
template <typename Tag, auto Pointer>
struct MemberAccess {
    friend auto member(Tag) { return Pointer; }
};
struct PassElements { friend auto member(PassElements); };
struct PopupOwner { friend auto member(PopupOwner); };
struct DragState { friend auto member(DragState); };
struct FocusProperty { friend auto member(FocusProperty); };
struct ExecRules { friend auto member(ExecRules); };
struct CursorHiddenConditions { friend auto member(CursorHiddenConditions); };
struct TextInputV3 { friend auto member(TextInputV3); };
struct TextInputV1 { friend auto member(TextInputV1); };
struct TextInputV1Events { friend auto member(TextInputV1Events); };
template struct MemberAccess<PassElements, &Render::CRenderPass::m_passElements>;
template struct MemberAccess<PopupOwner, &Desktop::CPopupFadeout::m_windowOwner>;
template struct MemberAccess<DragState, &CWLDataDeviceProtocol::m_dnd>;
template struct MemberAccess<FocusProperty, &Desktop::Rule::CWindowRuleApplicator::m_noFollowMouse>;
template struct MemberAccess<ExecRules, &Desktop::Rule::CWindowRuleApplicator::m_execRules>;
template struct MemberAccess<CursorHiddenConditions, &Render::IHyprRenderer::m_cursorHiddenConditions>;
template struct MemberAccess<TextInputV3, &CTextInput::m_v3Input>;
template struct MemberAccess<TextInputV1, &CTextInput::m_v1Input>;
template struct MemberAccess<TextInputV1Events, &CTextInputV1::m_events>;

struct Hit {
    CBox box; // global logical coordinates, back to front in each output's list
    PHLWINDOWREF window;
    double radius = 0;
    double power = 2;
    bool popup = false;
    bool retainHover = false;
    bool compositionPopup = false;

    bool contains(const Vector2D& point) const {
        if (!box.containsPoint(point))
            return false;
        const auto r = std::min({radius, box.w / 2, box.h / 2});
        const auto dx = r - std::min(point.x - box.x, box.x + box.w - point.x);
        const auto dy = r - std::min(point.y - box.y, box.y + box.h - point.y);
        return dx <= 0 || dy <= 0 || std::pow(dx / r, power) + std::pow(dy / r, power) <= 1;
    }
};

struct Snapshot {
    WP<Render::IFramebuffer> framebuffer;
    std::string appID;
};

struct Fade {
    const Render::ITexture* texture;
    CBox box;
    bool skip;
};

struct DragImage {
    const Render::ITexture* texture;
    CBox box; // output-local pixels, as used by renderDND()
};

std::vector<std::string> classes;
SP<Desktop::Rule::CWindowRule> focusRule;
CHyprColor tint;
RenderOptions renderOptions;
PHLWINDOWREF revealed;
PHLWINDOWREF composingWindow;
const CTextInput* composingInput = nullptr;
CHyprSignalListener imeCommit, imeDestroy;
std::vector<CHyprSignalListener> compositionListeners;
std::map<MONITORID, std::vector<Hit>> scenes;
std::vector<Snapshot> snapshots;
std::map<PHLWINDOWREF, std::string> closingWindows;
std::vector<CHyprSignalListener> listeners;

bool matches(const std::string& id) {
    return std::ranges::binary_search(classes, id);
}

bool matches(const PHLWINDOW& window) {
    return window && matches(window->metadata().appID());
}

std::string classPattern() {
    // Hyprland applies RE2::FullMatch. Quote every metacharacter in the
    // literal IDs and start with '(' so an ID beginning "negative:" is safe.
    constexpr std::string_view metacharacters = R"(\.^$|()[]{}*+?)";
    std::string result = "(";
    for (const auto& id : classes) {
        if (result.size() > 1)
            result += '|';
        for (const char ch : id) {
            if (metacharacters.contains(ch))
                result += '\\';
            result += ch;
        }
    }
    return result + ')';
}

// Recalculate only no_follow_mouse at normal window-rule priority. The
// generic propertiesChanged(CLASS) also reapplies unrelated geometry/opacity
// rules and ignores hidden group members. Keep the engine's real rule order,
// including per-launch rules, and retain every higher-priority SET_PROP.
void refreshHoverFocus(const PHLWINDOW& window) {
    using namespace Desktop::Rule;
    auto& applicator = *window->m_ruleApplicator;
    auto& [value, mask] = applicator.*member(FocusProperty{});
    value.unset(Desktop::Types::PRIORITY_WINDOW_RULE);
    mask = RULE_PROP_NONE;
    const auto apply = [&](const SP<CWindowRule>& rule) {
        for (const auto& effect : rule->effects()) {
            if (effect.key == WINDOW_RULE_EFFECT_NO_FOLLOW_MOUSE) {
                value.set(std::get<bool>(effect.value), Desktop::Types::PRIORITY_WINDOW_RULE);
                mask |= rule->getPropertiesMask();
            }
        }
    };
    for (const auto& entry : ruleEngine()->rules()) {
        if (entry->type() != RULE_TYPE_WINDOW || entry->isExecRule())
            continue;
        const auto rule = reinterpretPointerCast<CWindowRule>(entry);
        if (rule->effectsSet().contains(WINDOW_RULE_EFFECT_NO_FOLLOW_MOUSE) && rule->matches(window))
            apply(rule);
    }
    for (const auto& rule : applicator.*member(ExecRules{}))
        apply(rule);
}

void updateFocusRule(const std::vector<std::string>& previous) {
    using namespace Desktop::Rule;
    const auto engine = ruleEngine();
    const SP<IRule> owned = focusRule;
    const bool installed = std::ranges::find(engine->rules(), owned) != engine->rules().end();
    if (classes.empty()) {
        if (installed)
            engine->unregisterRule(owned);
    } else {
        focusRule->registerMatch(RULE_PROP_CLASS, classPattern());
        if (!installed)
            engine->registerRule(SP<IRule>(owned));
    }
    for (const auto& window : Desktop::viewState()->windows()) {
        if (window->mapped() && (matches(window) || std::ranges::binary_search(previous, window->metadata().appID())))
            refreshHoverFocus(window);
    }
}

void wakeProtectedTearing(const PHLMONITOR& monitor) {
    // While actively tearing, the scheduler can discard a damaged frame
    // before preChecks unless a replacement was requested between flips.
    if (monitor && monitor->m_tearingState.activelyTearing && matches(monitor->m_solitaryClient.lock()))
        monitor->m_tearingState.frameScheduledWhileBusy = true;
}

void damageOutputs() {
    for (const auto& monitor : State::monitorState()->monitors()) {
        wakeProtectedTearing(monitor);
        g_pHyprRenderer->damageMonitor(monitor);
    }
}

SP<CWLSurfaceResource> rootSurface(SP<CWLSurfaceResource> resource) {
    while (resource && resource->m_role && resource->m_role->role() == SURFACE_ROLE_SUBSURFACE) {
        const auto sub = static_cast<CSubsurfaceRole*>(resource->m_role.get())->m_subsurface.lock();
        resource = sub ? sub->m_parent.lock() : nullptr;
    }
    return resource;
}

PHLWINDOW windowForSurface(const SP<CWLSurfaceResource>& resource) {
    const auto root = rootSurface(resource);
    const auto surface = root ? Desktop::View::CWLSurface::fromResource(root) : nullptr;
    const auto view = surface ? surface->view() : nullptr;
    if (const auto popup = Desktop::View::CPopup::fromView(view))
        return popup->windowOwner();
    return Desktop::View::CWindow::fromView(view);
}

void clearComposition() {
    const auto old = composingWindow.lock();
    composingWindow.reset();
    composingInput = nullptr;
    compositionListeners.clear();
    if (old && old->mapped())
        g_pHyprRenderer->damageWindow(old, true);
}

void updateComposition(const CInputMethodV2& ime) {
    if (!renderOptions.revealDuringComposition || classes.empty())
        return;

    const auto& preedit = ime.m_current.preeditString;
    if (!preedit.committed && !ime.m_current.committedString.committed)
        return;
    if (!preedit.committed || preedit.string.empty()) {
        clearComposition();
        return;
    }

    const auto input = g_pInputManager->m_relay.getFocusedTextInput();
    const auto surface = Desktop::focusState()->surface();
    const auto window = windowForSurface(surface);
    if (!input || !input->isEnabled() || input->focusedSurface() != surface || !matches(window) || !window->mapped()) {
        clearComposition();
        return;
    }
    if (input == composingInput && composingWindow.lock() == window)
        return;

    clearComposition();
    // A client can stop or reset text input without losing keyboard focus.
    // Watch the active resource and keep only the owning window, never the text.
    const auto watchInput = [](auto& events) {
        compositionListeners.emplace_back(events.disable.listen(clearComposition));
        compositionListeners.emplace_back(events.reset.listen(clearComposition));
        compositionListeners.emplace_back(events.destroy.listen(clearComposition));
    };
    if (const auto v3 = (input->*member(TextInputV3{})).lock())
        watchInput(v3->m_events);
    else if (const auto v1 = (input->*member(TextInputV1{})).lock())
        watchInput(v1.get()->*member(TextInputV1Events{}));
    else
        return;
    composingInput = input;
    composingWindow = window;
    g_pHyprRenderer->damageWindow(window, true);
}

void watchIme(const SP<CInputMethodV2>& ime) {
    // Hyprland declines competing IMEs. Only its accepted one can reveal a window.
    if (!ime || g_pInputManager->m_relay.m_inputMethod.lock() != ime)
        return;
    clearComposition();
    imeCommit = ime->m_events.onCommit.listen([weak = WP<CInputMethodV2>{ime}] {
        if (const auto current = weak.lock())
            updateComposition(*current);
    });
    imeDestroy = ime->m_events.destroy.listen(clearComposition);
}

bool ignoredApp(const PHLWINDOW& window) {
    return window && !matches(window) && std::ranges::binary_search(renderOptions.ignoredApps, window->metadata().appID());
}

bool ignoredLayer(std::string_view name) {
    const auto& layers = renderOptions.ignoredLayers;
    return std::ranges::binary_search(layers, name) ||
           (name == "openlogi-omarchy-actions-ring" && std::ranges::binary_search(layers, std::string_view("openlogi-action-ring")));
}

bool inputAgrees(const PHLWINDOW& window, const Hit& hit, const Vector2D& point, bool behindException) {
    using namespace Desktop::View;
    const auto tester = Desktop::viewState()->hitTest();
    constexpr auto extents = RESERVED_EXTENTS | INPUT_EXTENTS | ALLOW_FLOATING;
    const auto owner = tester.windowAt(point, extents);
    if (hit.popup) {
        // The popup is an actual visible surface, including outside its parent.
        // A foreign compositor-drawn title bar may sit above that surface.
        return !owner || owner == window || owner->geometricBox(IGeometric::GEOMETRIC_CURRENT).containsPoint(point);
    }
    if (owner != window && !(behindException && ignoredApp(owner)))
        return false;
    Vector2D local;
    return window->backend().isX11() || static_cast<bool>(tester.windowSurfaceAt(point, window, local));
}

bool updateHover() {
    const auto old = revealed.lock();
    PHLWINDOW next;
    // Omarchy hides the cursor while typing without changing its position.
    // The typing preference decides whether that last position still counts as hover.
    const bool allowHover = renderOptions.keepVisibleWhileTyping || !(g_pHyprRenderer.get()->*member(CursorHiddenConditions{})).hiddenOnKeyboard;
    const auto composition = composingWindow.lock();
    if (allowHover || composition) {
        const auto point = g_pInputManager->getMouseCoordsInternal();
        const auto monitor = State::monitorState()->query().vec(point).run();
        const auto scene = monitor ? scenes.find(monitor->m_id) : scenes.end();
        if (scene != scenes.end()) {
            bool behindException = false;
            bool behindCompositionPopup = false;
            for (const auto& hit : scene->second | std::views::reverse) {
                if (!hit.contains(point))
                    continue;
                if (hit.retainHover) {
                    behindException = true;
                    continue;
                }
                if (hit.compositionPopup) {
                    behindCompositionPopup = true;
                    continue;
                }
                auto window = hit.window.lock();
                if (((allowHover && !behindCompositionPopup) || window == composition) && (!behindException || window == old) && matches(window) && window->mapped() &&
                    inputAgrees(window, hit, point, behindException))
                    next = window;
                break;
            }
        }
    }
    if (old == next)
        return false;
    revealed = next;
    if (old && old->mapped())
        g_pHyprRenderer->damageWindow(old, true);
    if (next)
        g_pHyprRenderer->damageWindow(next, true);
    return true;
}

void recordClose(PHLWINDOW window) {
    if (window == composingWindow.lock())
        clearComposition();
    // Weak pointer identity is stable after destruction. This keeps ownership
    // known if a parent and its last popup disappear between consecutive frames.
    const auto& fades = Desktop::fadingOutState()->fadeouts();
    std::erase_if(closingWindows, [&](const auto& entry) {
        return entry.first.expired() && std::ranges::none_of(fades, [&](const auto& fade) {
            const auto* popup = dynamic_cast<const Desktop::CPopupFadeout*>(fade.get());
            return popup && popup->*member(PopupOwner{}) == entry.first;
        });
    });
    closingWindows[window] = window->metadata().appID();
}

// A popup generates an independent full-output snapshot on unmap, without
// emitting window render stages. Match its *framebuffer*, never its large
// texture rectangle, so the rest of the output keeps its normal composition.
std::vector<Fade> monitorFades(const PHLMONITOR& monitor) {
    std::vector<Fade> result;
    for (const auto& fade : Desktop::fadingOutState()->fadeouts()) {
        if (fade->monitor() != monitor || fade->alpha() <= 0.F)
            continue;
        const auto fb = fade->framebuffer();
        if (!fb || !fb->getTexture())
            continue;
        bool skip = false;
        if (fade->source().type == Desktop::eFadeoutSource::WINDOW) {
            if (const auto* popup = dynamic_cast<const Desktop::CPopupFadeout*>(fade.get())) {
                const auto& owner = popup->*member(PopupOwner{});
                if (const auto live = owner.lock())
                    skip = matches(live);
                else if (const auto it = closingWindows.find(owner); it != closingWindows.end())
                    skip = matches(it->second);
            } else {
                const auto it = std::ranges::find_if(snapshots, [&](const auto& s) { return s.framebuffer == fb; });
                skip = it != snapshots.end() && matches(it->appID);
            }
        }
        result.emplace_back(fb->getTexture().get(), fade->geometricBox(Desktop::View::IGeometric::GEOMETRIC_CURRENT), skip);
    }
    return result;
}

const Fade* fadeFor(const std::vector<Fade>& fades, const CTexPassElement& texture) {
    const auto it = std::ranges::find(fades, texture.m_data.tex.get(), &Fade::texture);
    return it == fades.end() ? nullptr : &*it;
}

void recordSurface(std::vector<Hit>& hits, CSurfacePassElement& surface, const PHLMONITOR& monitor) {
    const auto& data = surface.m_data;
    if (data.alpha <= 0.F || data.fadeAlpha <= 0.F)
        return;
    auto box = surface.getTexBox();
    const auto origin = box.pos() + monitor->m_position;
    const auto extent = box.size();
    if (!data.clipBox.empty())
        box = box.intersection(data.clipBox.copy().scale(1.0 / monitor->m_scale));
    if (box.empty())
        return;
    box.translate(monitor->m_position);
    // A candidate surface only lets hover reach the window being composed in.
    if (!composingWindow.expired() && !data.pWindow && !data.pLS && g_pInputManager->m_relay.popupFromSurface(rootSurface(data.surface))) {
        hits.emplace_back(box, nullptr, 0, 2, false, false, true);
        return;
    }
    const bool retainHover = data.pLS ? ignoredLayer(data.pLS->m_namespace) : ignoredApp(data.pWindow);

    // A shell panel may have a monitor-sized transparent input canvas. Its
    // opaque and backdrop-effect regions can also cover a point while letting
    // clicks pass through. All three regions are surface-local coordinates.
    if ((data.pLS || data.popup) && !data.surface->m_current.inputIsInfinite) {
        const auto& size = data.surface->m_current.size;
        if (size.x <= 0 || size.y <= 0)
            return;
        const auto wlSurface = Desktop::View::CWLSurface::fromResource(data.surface);
        if (wlSurface && (wlSurface->m_alphaModifier <= 0.F || wlSurface->m_overallOpacity <= 0.F))
            return;
        if (data.pLS && (data.texture->m_opaque || data.texture->m_type == Render::TEXTURE_RGBX)) {
            hits.emplace_back(box, nullptr, 0, 2, false, retainHover);
            return;
        }
        auto region = data.surface->m_current.input.copy();
        if (data.pLS) {
            region.add(data.surface->m_current.opaque);
            if (wlSurface && wlSurface->m_hasBackgroundEffect && data.blur)
                region.add(wlSurface->m_blurRegion);
            // Omarchy notifications/Service.qml keeps a transparent strip
            // mapped while idle. The deck and its input mask are both gated
            // by showingNotifications; only the live coverage can occlude.
            if (region.empty() && data.pLS->m_layer >= ZWLR_LAYER_SHELL_V1_LAYER_TOP &&
                data.pLS->m_namespace != "omarchy-notifications") {
                // An RGBA click-through OSD can paint without supplying any
                // coverage hints. Its mapped bounds are the safe limit.
                hits.emplace_back(box, nullptr, 0, 2, false, retainHover);
                return;
            }
        }
        region.scale(extent / size).translate(origin).intersect(box);
        region.forEachRect([&](const auto& rect) {
            hits.emplace_back(CBox(rect.x1, rect.y1, rect.x2 - rect.x1, rect.y2 - rect.y1), data.pWindow, 0, 2, data.popup, retainHover);
        });
        return;
    }
    const auto radius = data.dontRound ? 0.0 : std::max(0, data.rounding - 1) / monitor->m_scale;
    hits.emplace_back(box, data.pWindow, radius, data.roundingPower, data.popup, retainHover);
}

std::optional<DragImage> hiddenDrag(const PHLMONITOR& monitor, const PHLWINDOW& visible) {
    if (!PROTO::data || !PROTO::data->dndActive())
        return {};
    const auto& drag = *PROTO::data.*member(DragState{});
    const auto icon = drag.dndSurface.lock();
    const auto origin = drag.originSurface.lock();
    if (!icon || !icon->m_current.texture || !origin)
        return {};
    // wl_data_device.start_drag names a real origin wl_surface. Walk its
    // subsurface parents and XDG popup owner; different windows can share a PID.
    const auto owner = windowForSurface(origin);
    if (!matches(owner) || owner == visible)
        return {};
    const auto pos = drag.touchPos.value_or(g_pInputManager->getMouseCoordsInternal()) + icon->m_current.offset;
    return DragImage{icon->m_current.texture.get(), CBox(pos - monitor->m_position, icon->m_current.size).scale(monitor->m_scale).round()};
}

void readScene(Render::CRenderPass& pass, const PHLMONITOR& monitor, const std::vector<Fade>& fades, std::vector<Hit>& hits) {
    for (auto& entry : pass.*member(PassElements{})) {
        switch (entry.element->type()) {
            case EK_SURFACE:
                recordSurface(hits, static_cast<CSurfacePassElement&>(*entry.element), monitor);
                break;
            case EK_TRANSFORMED_WINDOW: {
                auto& effect = static_cast<CTransformedWindowPassElement&>(*entry.element).m_data;
                if (effect.currentBox == effect.transformedBox)
                    readScene(*effect.pass, monitor, fades, hits);
                else
                    hits.emplace_back(effect.transformedBox.copy().translate(monitor->m_position), nullptr);
                break;
            }
            case EK_TEXTURE: {
                const auto* fade = fadeFor(fades, static_cast<const CTexPassElement&>(*entry.element));
                if (fade && !fade->skip)
                    hits.emplace_back(fade->box, nullptr);
                break;
            }
            default: break;
        }
    }
}

void redact(Render::CRenderPass& pass, Render::CRenderContext& ctx, const PHLWINDOW& visible, const std::vector<Fade>& fades,
            const std::optional<DragImage>& drag = {}, bool allowFrost = false) {
    auto& entries = pass.*member(PassElements{});
    std::erase_if(entries, [&](auto& entry) {
        if (entry.element->type() == EK_TRANSFORMED_WINDOW) {
            auto& effect = static_cast<CTransformedWindowPassElement&>(*entry.element).m_data;
            redact(*effect.pass, ctx, visible, fades, drag);
        } else if (entry.element->type() == EK_TEXTURE) {
            const auto& texture = static_cast<const CTexPassElement&>(*entry.element);
            if (drag && texture.m_data.tex.get() == drag->texture && texture.m_data.box == drag->box)
                return true;
            const auto* fade = fadeFor(fades, texture);
            return fade && fade->skip;
        } else if (entry.element->type() == EK_SURFACE) {
            auto& surface = static_cast<CSurfacePassElement&>(*entry.element);
            const auto& data = surface.m_data;
            if (!data.pWindow || visible == data.pWindow || !matches(data.pWindow))
                return false;
            // getTexBox applies the compositor's own resize, subsurface, popup
            // and monitor geometry.
            CRectPassElement::SRectData matte;
            matte.box = surface.getTexBox().scale(data.pMonitor->m_scale).round();
            const auto fadeAlpha = std::clamp(data.fadeAlpha, 0.F, 1.F);
            // Only the backdrop behind this window enters the native blur. The
            // client texture and its alpha channel never enter the replacement.
            matte.blur = data.blur && (data.popup || data.surfaceCounter == 0);
            matte.blurA = fadeAlpha;
            matte.blurOwner = data.pWindow;
            matte.xray = matte.blur && !data.popup && g_pHyprRenderer->shouldUseNewBlurOptimizations(ctx, nullptr, data.pWindow);
            const auto tintAlpha = data.blur ? std::clamp(data.alpha, 0.35F, 0.82F) : 1.F;
            matte.color = tint.modifyA(tintAlpha * fadeAlpha);
            matte.round = data.dontRound ? 0 : std::max(0, data.rounding - 1);
            matte.roundingPower = data.roundingPower;
            matte.clipBox = data.clipBox;
            matte.workspacePresentation = data.workspacePresentation;
            // This acknowledges wl_surface frame callbacks and discards actual
            // presentation feedback for the replaced client buffer.
            surface.discard(ctx);
            if (matte.box.empty())
                return true;
            auto softened = allowFrost && renderOptions.effect != PrivacyEffect::Theme
                ? frostedPass(matte, data, renderOptions.effect, renderOptions.blurStrength) : nullptr;
            if (softened) {
                // A small change may affect neighboring color averages.
                auto footprint = CRegion{matte.box};
                if (!matte.clipBox.empty())
                    footprint.intersect(matte.clipBox);
                if (!ctx.m_data.damage.copy().intersect(footprint).empty()) {
                    ctx.m_data.damage.add(footprint);
                    ctx.m_data.finalDamage.add(footprint);
                }
                entry.element = std::move(softened);
            } else {
                entry.element = makeUnique<CRectPassElement>(matte);
            }
        }
        return false;
    });
}

void renderStage(const Event::SRenderStageEvent& event) {
    if (!event.context)
        return;
    auto& ctx = event.context->get();
    if (event.stage == RENDER_POST_WINDOW && ctx.m_renderingSnapshot) {
        const auto window = ctx.m_data.currentWindow.lock();
        if (window) {
            std::erase_if(snapshots, [](const auto& s) { return s.framebuffer.expired(); });
            // Keep the compositor's original snapshot. Its confirmed display
            // element can be removed while protected and restored on disable.
            snapshots.emplace_back(ctx.m_data.mainFB, window->metadata().appID());
        }
        return;
    }
    if (classes.empty())
        return;
    if (event.stage == RENDER_POST_WINDOW && ctx.m_renderingCapture) {
        if (matches(ctx.m_data.currentWindow.lock()))
            redact(Render::IHyprRenderer::currentPass(ctx), ctx, {}, {});
        return;
    }
    if (event.stage != RENDER_LAST_MOMENT || event.monitor->isMirror() || ctx.m_data.damage.empty())
        return;
    auto& pass = Render::IHyprRenderer::currentPass(ctx);
    const auto fades = monitorFades(event.monitor);
    auto& scene = scenes[event.monitor->m_id];
    scene.clear();
    readScene(pass, event.monitor, fades, scene);
    if (updateHover()) {
        // The damage ring for this frame has already been acquired. Repaint
        // this output *now*, including pixels outside a moving occluder.
        CBox output{{0, 0}, event.monitor->m_transformedSize};
        ctx.m_data.damage.add(output);
        ctx.m_data.finalDamage.add(output);
    }
    const auto visible = revealed.lock();
    redact(pass, ctx, visible, fades, hiddenDrag(event.monitor, visible), true);
}
} // namespace

void startRenderer() {
    focusRule = makeShared<Desktop::Rule::CWindowRule>("io.github.infinifar.omacy.hover");
    if (!focusRule->addEffect(Desktop::Rule::WINDOW_RULE_EFFECT_NO_FOLLOW_MOUSE, std::string("true")))
        throw std::runtime_error("Hyprland rejected Omacy's no_follow_mouse rule");
    auto& events = Event::bus()->m_events;
    listeners.emplace_back(events.config.reloaded.listen([] {
        if (!classes.empty())
            updateFocusRule({});
    }));
    listeners.emplace_back(events.render.stage.listen(renderStage));
    listeners.emplace_back(events.window.close.listen(recordClose));
    listeners.emplace_back(g_pSeatManager->m_events.keyboardFocusChange.listen(clearComposition));
    listeners.emplace_back(events.input.keyboard.focus.listen([](const SP<CWLSurfaceResource>&) { clearComposition(); }));
    listeners.emplace_back(PROTO::ime->m_events.newIME.listen(watchIme));
    watchIme(g_pInputManager->m_relay.m_inputMethod.lock());
    listeners.emplace_back(events.input.mouse.move.listen([] {
        if (!classes.empty())
            updateHover();
    }));
    // Hyprland's keyboard listener is registered during renderer startup.
    // Repaint a revealed window after it hides the cursor, even if the app is idle.
    listeners.emplace_back(events.input.keyboard.key.listen([] {
        if (!renderOptions.keepVisibleWhileTyping && !revealed.expired())
            updateHover();
    }));
    listeners.emplace_back(events.render.preChecks.listen([](PHLMONITOR monitor) {
        if (classes.empty())
            return;
        const auto solitary = monitor->m_solitaryClient.lock();
        if (!solitary)
            return;
        if (matches(solitary)) {
            // The scheduler repopulates this per-frame optimization. Removing
            // this candidate before the scanout check keeps protected outputs
            // composited even when the real KMS buffer otherwise qualifies.
            monitor->m_solitaryClient.reset();
        } else {
            scenes.erase(monitor->m_id);
            updateHover();
        }
    }));
    listeners.emplace_back(events.window.class_.listen([](PHLWINDOW window) {
        if (window == composingWindow.lock() && !matches(window))
            clearComposition();
        if (!classes.empty() && window->mapped()) {
            wakeProtectedTearing(window->m_monitor.lock());
            g_pHyprRenderer->damageWindow(window, true);
        }
    }));
    listeners.emplace_back(events.monitor.removed.listen([](PHLMONITOR monitor) { scenes.erase(monitor->m_id); }));
}

void configureRenderer(const std::vector<std::string>& next, std::uint32_t tintRgb, const RenderOptions& options) {
    if (next.empty() && classes.empty())
        return;
    auto previous = std::move(classes);
    classes = next;
    std::ranges::sort(classes);
    const bool optionsChanged = renderOptions != options;
    renderOptions = options;
    if (!renderOptions.revealDuringComposition || !matches(composingWindow.lock()))
        clearComposition();
    if (classes != previous)
        updateFocusRule(previous);
    else if (!optionsChanged && (tint.getAsHex() & 0xffffffU) == tintRgb)
        return;
    tint = CHyprColor(std::uint64_t(0xff000000U | tintRgb));
    if (!matches(revealed.lock()))
        revealed.reset();
    scenes.clear();
    damageOutputs();
}

void stopRenderer() {
    const bool wasActive = !classes.empty();
    listeners.clear();
    imeCommit.reset();
    imeDestroy.reset();
    clearComposition();
    renderOptions = {};
    releaseFrostedResources();
    auto previous = std::exchange(classes, {});
    if (wasActive)
        updateFocusRule(previous);
    focusRule.reset();
    scenes.clear();
    snapshots.clear();
    closingWindows.clear();
    revealed.reset();
    if (wasActive)
        damageOutputs();
}
} // namespace omacy
