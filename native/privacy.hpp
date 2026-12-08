#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace omacy {
void startRenderer();
void configureRenderer(const std::vector<std::string>& classes, std::uint32_t tintRgb);
void stopRenderer();
}
