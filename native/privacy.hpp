#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace omacy {
struct RenderOptions;
void startRenderer();
void configureRenderer(const std::vector<std::string>& classes, std::uint32_t tintRgb, const RenderOptions& options);
void stopRenderer();
}
