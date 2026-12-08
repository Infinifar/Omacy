#pragma once

#include <cstdint>
#include <filesystem>
#include <string>
#include <string_view>
#include <vector>

struct wl_event_loop;
struct wl_event_source;

namespace omacy {

enum class PrivacyEffect { Theme, Frosted, WindowBlur };
struct RenderOptions {
    bool keepVisibleWhileTyping = false;
    bool revealDuringComposition = false;
    PrivacyEffect effect = PrivacyEffect::Theme;
    int blurStrength = 72;
    std::vector<std::string> ignoredLayers;
    std::vector<std::string> ignoredApps;

    bool operator==(const RenderOptions&) const = default;
};

using ApplyRules = void (*)(const std::vector<std::string>& classes, uint32_t tintRgb, const RenderOptions& options);

// The single connected shell service owns the effects for this compositor instance.
class ControlServer {
  public:
    ControlServer(wl_event_loop* loop, std::filesystem::path path, ApplyRules apply);
    ~ControlServer();
    ControlServer(const ControlServer&) = delete;
    ControlServer& operator=(const ControlServer&) = delete;

  private:
    static int acceptClient(int fd, uint32_t events, void* self);
    static int clientEvent(int fd, uint32_t events, void* self);
    void receive();
    void handleLine(std::string_view line);
    void flush();
    void disconnect();
    void closeListener();

    wl_event_loop* loop_;
    std::filesystem::path path_;
    ApplyRules apply_;
    wl_event_source* listenerSource_ = nullptr;
    wl_event_source* clientSource_ = nullptr;
    int listener_ = -1;
    int client_ = -1;
    bool bound_ = false;
    bool enabled_ = false;
    std::size_t ruleCount_ = 0;
    std::string input_;
    std::string output_;
};

}
