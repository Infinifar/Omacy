#pragma once

#include <hyprland/src/render/pass/RectPassElement.hpp>
#include <hyprland/src/render/pass/SurfacePassElement.hpp>

namespace omacy {
enum class PrivacyEffect;
UP<IPassElement> frostedPass(Render::CRenderContext& ctx, const CRectPassElement::SRectData& matte, const CSurfacePassElement::SRenderData& source, PrivacyEffect effect, int strength);
void suspendFrostedCache(const PHLWINDOW& window);
void clearFrostedCache(const PHLWINDOW& window = {});
void releaseFrostedResources();
}
