#include "control.hpp"

#include <array>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>
#include <wayland-server-core.h>

namespace {
std::vector<std::string> applied;
uint32_t tint;
bool appliedIme;
omacy::PrivacyEffect appliedEffect;
omacy::RenderOptions appliedOptions;
void apply(const std::vector<std::string>& classes, uint32_t color, const omacy::RenderOptions& options) {
    applied = classes;
    tint = color;
    appliedOptions = options;
    appliedIme = options.keepVisibleWhileTyping;
    appliedEffect = options.effect;
}
void check(bool condition, const char* label) {
    if (!condition)
        throw std::runtime_error(label);
}

struct Fixture {
    char directory[32] = "/tmp/omacy-control-XXXXXX";
    std::unique_ptr<wl_event_loop, decltype(&wl_event_loop_destroy)> loop{wl_event_loop_create(), wl_event_loop_destroy};
    std::filesystem::path path;
    std::unique_ptr<omacy::ControlServer> server;
    int client = -1;
    Fixture() {
        check(mkdtemp(directory) && loop, "create private test environment");
        path = std::filesystem::path(directory) / ".omacy.sock";
        server = std::make_unique<omacy::ControlServer>(loop.get(), path, apply);
        client = connectClient();
    }
    ~Fixture() {
        if (client >= 0)
            close(client);
        server.reset();
        rmdir(directory);
    }
    void dispatch() { check(wl_event_loop_dispatch(loop.get(), 0) >= 0, "dispatch control event"); }
    int connectClient() {
        const int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
        check(fd >= 0, "create client");
        sockaddr_un address{};
        address.sun_family = AF_UNIX;
        std::strcpy(address.sun_path, path.c_str());
        check(connect(fd, reinterpret_cast<sockaddr*>(&address), sizeof(address)) == 0, "connect client");
        timeval timeout{1, 0};
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
        dispatch();
        return fd;
    }
    void write(std::string_view data) {
        check(send(client, data.data(), data.size(), MSG_NOSIGNAL) == static_cast<ssize_t>(data.size()), "send request");
        dispatch();
    }
    std::string reply() {
        std::array<char, 512> buf{};
        auto length = recv(client, buf.data(), buf.size(), 0);
        check(length > 0, "receive acknowledgement");
        return {buf.data(), static_cast<size_t>(length)};
    }
};
}

int main() {
    try {
        Fixture f;
        struct stat st{};
        check(stat(f.path.c_str(), &st) == 0 && (st.st_mode & 0777) == 0600, "user-only socket");
        f.write(R"({"v":1,"seq":1,"enabled":true,)");
        check(applied.empty(), "a partial request has no effect");
        f.write("\"classes\":[\"org.omarchy.agent\",\"org.omarchy.agent\"],\"tint\":\"#abcDeF\"}\n");
        check(f.reply() == "{\"seq\":1,\"ok\":true,\"enabled\":true,\"count\":1,\"imeSupported\":true,"
                           "\"privacyEffectsSupported\":true,\"windowBlurSupported\":true,\"typingHoverSupported\":true,"
                           "\"overlayOptionsSupported\":true,\"compositionHoverSupported\":true,\"extendedOverlayOptionsSupported\":true}\n" &&
                  applied == std::vector<std::string>{"org.omarchy.agent"} && tint == 0xabcdef && !appliedIme &&
                  appliedEffect == omacy::PrivacyEffect::Theme,
              "apply exact classes and tint, defaulting to pointer-only reveal");

        const int second = f.connectClient();
        char unused;
        check(recv(second, &unused, 1, 0) == 0 && applied.size() == 1, "a second connection cannot take the lease");
        close(second);

        for (auto classes : {"null", "false", "[1]", "[\"bad\\u0000class\"]", "[\"\\u0085\"]", "[\"\\u2028\"]", "[\"\"]"}) {
            f.write(std::string("{\"v\":1,\"seq\":2,\"enabled\":true,\"classes\":") + classes + "}\n");
            check(f.reply().contains("\"ok\":false") && applied.size() == 1, "reject bad classes atomically");
        }
        f.write("{\"v\":1,\"seq\":2,\"enabled\":false,\"classes\":[]} trailing data\n");
        check(f.reply().contains("\"ok\":false") && applied.size() == 1, "reject a malformed frame without changing rules");
        f.write("{\"v\":1,\"seq\":2,\"enabled\":true,\"classes\":[\"agent\"],\"tint\":\"#fedc!2\"}\n");
        check(f.reply().contains("\"ok\":false") && tint == 0xabcdef, "reject an invalid tint");
        f.write("{\"v\":1,\"seq\":3,\"enabled\":false,\"classes\":[\"org.omarchy.agent\"]}\n");
        check(f.reply().contains("\"enabled\":false,\"count\":0") && applied.empty(), "disable clears all effects");
        f.write("{\"v\":1,\"seq\":4,\"enabled\":true,\"classes\":[]}\n");
        check(f.reply().contains("\"enabled\":true,\"count\":0") && applied.empty(), "a deliberately empty list is valid");
        f.write("{\"v\":1,\"seq\":5,\"enabled\":true,\"classes\":[\"agent\"]}\n");
        check(f.reply().contains("\"count\":1") && applied.size() == 1 && !appliedIme, "reenable");
        f.write("{\"v\":1,\"seq\":6,\"enabled\":true,\"classes\":[\"agent\"],\"revealDuringIme\":true}\n");
        check(f.reply().contains("\"ok\":true") && appliedIme, "opt in to keeping the hovered window visible while typing");
        f.write("{\"v\":1,\"seq\":7,\"enabled\":false,\"classes\":[],\"revealDuringIme\":1}\n");
        check(f.reply().contains("\"ok\":false") && appliedIme && applied.size() == 1,
              "reject a non-boolean preference without changing protection");
        f.write("{\"v\":1,\"seq\":8,\"enabled\":true,\"classes\":[\"agent\"],\"privacyEffect\":\"frosted\"}\n");
        check(f.reply().contains("\"ok\":true") && appliedEffect == omacy::PrivacyEffect::Frosted, "select frosted glass");
        f.write("{\"v\":1,\"seq\":9,\"enabled\":false,\"classes\":[],\"privacyEffect\":\"frosted\\u0000\"}\n");
        check(f.reply().contains("\"ok\":false") && appliedEffect == omacy::PrivacyEffect::Frosted && applied.size() == 1,
              "reject an unknown effect without changing protection");
        f.write("{\"v\":1,\"seq\":10,\"enabled\":true,\"classes\":[\"agent\"],\"privacyEffect\":\"window-blur\"}\n");
        check(f.reply().contains("\"ok\":true") && appliedEffect == omacy::PrivacyEffect::WindowBlur, "select window blur");
        f.write("{\"v\":1,\"seq\":11,\"enabled\":true,\"classes\":[\"agent\"],\"blurStrength\":72,\"ignoredLayers\":[\"openlogi\",\"openlogi-action-ring\",\"sample.layer\"]}\n");
        check(f.reply().contains("\"ok\":true") && appliedOptions.blurStrength == 72 &&
                  appliedOptions.ignoredLayers == std::vector<std::string>{"openlogi-action-ring", "sample.layer"}, "apply strength and configured layers");
        f.write("{\"v\":1,\"seq\":12,\"enabled\":false,\"classes\":[],\"blurStrength\":15}\n");
        check(f.reply().contains("\"ok\":false") && applied.size() == 1, "reject unsafe blur strength without changing protection");
        f.write("{\"v\":1,\"seq\":13,\"enabled\":true,\"classes\":[\"agent\"],\"revealDuringComposition\":true}\n");
        check(f.reply().contains("\"ok\":true") && appliedOptions.revealDuringComposition && !appliedIme,
              "composition and ordinary typing remain independently configurable");
        f.write("{\"v\":1,\"seq\":14,\"enabled\":true,\"classes\":[\"agent\"],\"blurStrength\":110,\"ignoredApps\":[\"overlay\"]}\n");
        check(f.reply().contains("\"ok\":true") && appliedOptions.blurStrength == 72 &&
                  appliedOptions.ignoredApps == std::vector<std::string>{"overlay"}, "clamp the legacy strength and accept app exceptions");
        close(f.client);
        f.client = -1;
        f.dispatch();
        check(applied.empty() && !appliedIme, "owner disconnect clears the renderer");
        f.client = f.connectClient();
        f.write("{\"v\":1,\"seq\":1,\"enabled\":true,\"classes\":[\"restored\"]}\n");
        check(f.reply().contains("\"ok\":true") && applied.size() == 1, "service can reconnect");
        f.write(std::string(65537, 'x'));
        for (int i = 0; i < 18; ++i)
            f.dispatch();
        check(recv(f.client, &unused, 1, 0) == 0 && applied.empty(), "oversized incomplete frame releases its connection");
        close(f.client);
        f.client = f.connectClient();
        f.write("{\"v\":1,\"seq\":1,\"enabled\":true,\"classes\":[\"restored\"]}\n");
        check(f.reply().contains("\"ok\":true"), "recover after oversized input");
        f.server.reset();
        check(applied.empty() && !std::filesystem::exists(f.path), "unloading releases the socket and renderer");
        return 0;
    } catch (const std::exception& ex) {
        std::cerr << ex.what() << '\n';
        return 1;
    }
}
