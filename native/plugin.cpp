#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>

#include "control.hpp"
#include "privacy.hpp"

#include <filesystem>
#include <memory>
#include <stdexcept>
#include <string_view>

namespace {
std::unique_ptr<omacy::ControlServer> server;
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE) {
    if (std::string_view(__hyprland_api_get_hash()) != __hyprland_api_get_client_hash())
        throw std::runtime_error("Omacy: rebuild against the running Hyprland ABI");
    omacy::startRenderer();
    try {
        server = std::make_unique<omacy::ControlServer>(g_pCompositor->m_wlEventLoop,
            std::filesystem::path(g_pCompositor->m_instancePath) / ".omacy.sock", omacy::configureRenderer);
    } catch (...) {
        omacy::stopRenderer();
        throw;
    }
    return {"Omacy", "Conceal selected windows when the pointer leaves", "Infinifar", OMACY_VERSION};
}

APICALL EXPORT void PLUGIN_EXIT() {
    server.reset();
    omacy::stopRenderer();
}
