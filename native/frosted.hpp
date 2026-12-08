#pragma once

#include <hyprland/src/render/pass/RectPassElement.hpp>
#include <hyprland/src/render/pass/SurfacePassElement.hpp>

namespace omacy {
enum class PrivacyEffect;
UP<IPassElement> frostedPass(const CRectPassElement::SRectData& matte, const CSurfacePassElement::SRenderData& source, PrivacyEffect effect, int strength);
void releaseFrostedResources();
}
