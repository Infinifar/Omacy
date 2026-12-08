#include "control.hpp"

#include <algorithm>
#include <array>
#include <cerrno>
#include <charconv>
#include <cstring>
#include <format>
#include <memory>
#include <stdexcept>
#include <system_error>
#include <utility>

#include <json-c/json.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>
#include <wayland-server-core.h>

namespace omacy {
namespace {

constexpr std::size_t maxFrame = 64 * 1024;
constexpr uint32_t defaultTint = 0x465364;

struct Request {
    int seq = 0;
    bool enabled = false;
    RenderOptions options;
    uint32_t tint = defaultTint;
    std::vector<std::string> classes;
};

json_object* field(json_object* object, const char* key, json_type type) {
    json_object* value = nullptr;
    return json_object_object_get_ex(object, key, &value) && json_object_is_type(value, type) ? value : nullptr;
}

bool validClass(std::string_view id) {
    if (id.empty() || id.size() > 256 || id.contains("\xe2\x80\xa8") || id.contains("\xe2\x80\xa9"))
        return false;
    for (std::size_t i = 0; i < id.size(); ++i) {
        auto c = static_cast<unsigned char>(id[i]);
        if (c < 32 || c == 127)
            return false;
        if (c == 0xc2 && i + 1 < id.size() && static_cast<unsigned char>(id[i + 1]) <= 0x9f)
            return false; // U+0080..U+009F in validated UTF-8
    }
    return true;
}

bool readClasses(json_object* array, std::size_t limit, std::vector<std::string>& classes) {
    if (!json_object_is_type(array, json_type_array) || json_object_array_length(array) > limit)
        return false;
    for (std::size_t i = 0; i < json_object_array_length(array); ++i) {
        auto* entry = json_object_array_get_idx(array, i);
        if (!json_object_is_type(entry, json_type_string))
            return false;
        const std::string_view id(json_object_get_string(entry), json_object_get_string_len(entry));
        if (!validClass(id))
            return false;
        if (std::ranges::find(classes, id) == classes.end())
            classes.emplace_back(id);
    }
    return true;
}

bool parse(std::string_view line, Request& req) {
    std::unique_ptr<json_tokener, decltype(&json_tokener_free)> tok(json_tokener_new_ex(6), json_tokener_free);
    if (!tok)
        return false;
    json_tokener_set_flags(tok.get(), JSON_TOKENER_STRICT | JSON_TOKENER_VALIDATE_UTF8);
    std::unique_ptr<json_object, decltype(&json_object_put)> object(
        json_tokener_parse_ex(tok.get(), line.data(), static_cast<int>(line.size())), json_object_put);
    if (json_tokener_get_error(tok.get()) != json_tokener_success || !json_object_is_type(object.get(), json_type_object) ||
        json_tokener_get_parse_end(tok.get()) != line.size())
        return false;
    auto* seq = field(object.get(), "seq", json_type_int);
    if (!seq || json_object_get_int64(seq) < 1 || json_object_get_int64(seq) > INT32_MAX)
        return false;
    req.seq = json_object_get_int(seq);
    auto* version = field(object.get(), "v", json_type_int);
    auto* enabled = field(object.get(), "enabled", json_type_boolean);
    auto* classes = field(object.get(), "classes", json_type_array);
    if (!version || json_object_get_int64(version) != 1 || !enabled || !classes || json_object_array_length(classes) > 128)
        return false;
    req.enabled = json_object_get_boolean(enabled);
    json_object* ime = nullptr;
    if (json_object_object_get_ex(object.get(), "revealDuringIme", &ime)) {
        if (!json_object_is_type(ime, json_type_boolean))
            return false;
        req.options.keepVisibleWhileTyping = json_object_get_boolean(ime);
    }
    json_object* composition = nullptr;
    if (json_object_object_get_ex(object.get(), "revealDuringComposition", &composition)) {
        if (!json_object_is_type(composition, json_type_boolean))
            return false;
        req.options.revealDuringComposition = json_object_get_boolean(composition);
    }
    json_object* effect = nullptr;
    if (json_object_object_get_ex(object.get(), "privacyEffect", &effect)) {
        if (!json_object_is_type(effect, json_type_string))
            return false;
        const std::string_view name(json_object_get_string(effect), json_object_get_string_len(effect));
        if (name == "frosted")
            req.options.effect = PrivacyEffect::Frosted;
        else if (name == "window-blur")
            req.options.effect = PrivacyEffect::WindowBlur;
        else if (name != "theme")
            return false;
    }
    json_object* strength = nullptr;
    if (json_object_object_get_ex(object.get(), "blurStrength", &strength)) {
        if (!json_object_is_type(strength, json_type_int))
            return false;
        const auto value = json_object_get_int64(strength);
        if (value != 52 && value != 62 && value != 72 && value != 90 && value != 110)
            return false;
        req.options.blurStrength = static_cast<int>(std::min<std::int64_t>(72, value));
    }
    json_object* apps = nullptr;
    if (json_object_object_get_ex(object.get(), "ignoredApps", &apps)) {
        if (!readClasses(apps, 32, req.options.ignoredApps))
            return false;
        std::ranges::sort(req.options.ignoredApps);
    }
    json_object* layers = nullptr;
    if (json_object_object_get_ex(object.get(), "ignoredLayers", &layers)) {
        if (!json_object_is_type(layers, json_type_array) || json_object_array_length(layers) > 32)
            return false;
        for (std::size_t i = 0; i < json_object_array_length(layers); ++i) {
            auto* item = json_object_array_get_idx(layers, i);
            if (!json_object_is_type(item, json_type_string))
                return false;
            const std::string_view name(json_object_get_string(item), json_object_get_string_len(item));
            if (name.empty() || name.size() > 128 || name.find_first_not_of("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz._-") != name.npos)
                return false;
            req.options.ignoredLayers.emplace_back(name == "openlogi" ? "openlogi-action-ring" : name);
        }
        std::ranges::sort(req.options.ignoredLayers);
        const auto duplicates = std::ranges::unique(req.options.ignoredLayers);
        req.options.ignoredLayers.erase(duplicates.begin(), duplicates.end());
    }
    json_object* tint = nullptr;
    if (json_object_object_get_ex(object.get(), "tint", &tint)) {
        if (!json_object_is_type(tint, json_type_string) || json_object_get_string_len(tint) != 7)
            return false;
        const char* rgb = json_object_get_string(tint);
        auto result = std::from_chars(rgb + 1, rgb + 7, req.tint, 16);
        if (*rgb != '#' || result.ec != std::errc{} || result.ptr != rgb + 7)
            return false;
    }
    return readClasses(classes, 128, req.classes);
}

void checkSystem(int result, const char* operation) {
    if (result < 0)
        throw std::system_error(errno, std::generic_category(), operation);
}
}

ControlServer::ControlServer(wl_event_loop* loop, std::filesystem::path path, ApplyRules apply)
    : loop_(loop), path_(std::move(path)), apply_(apply) {
    sockaddr_un address{};
    address.sun_family = AF_UNIX;
    if (path_.native().size() >= sizeof(address.sun_path))
        throw std::runtime_error("Omacy control socket path is too long");
    std::memcpy(address.sun_path, path_.c_str(), path_.native().size() + 1);
    try {
        listener_ = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
        checkSystem(listener_, "Omacy socket");
        checkSystem(bind(listener_, reinterpret_cast<const sockaddr*>(&address), sizeof(address)), "Omacy bind");
        bound_ = true;
        checkSystem(chmod(path_.c_str(), S_IRUSR | S_IWUSR), "Omacy socket permissions");
        checkSystem(listen(listener_, 4), "Omacy listen");
        listenerSource_ = wl_event_loop_add_fd(loop_, listener_, WL_EVENT_READABLE, acceptClient, this);
        if (!listenerSource_)
            throw std::runtime_error("Omacy could not watch its listener");
    } catch (...) {
        closeListener();
        throw;
    }
}

ControlServer::~ControlServer() {
    disconnect();
    closeListener();
}

void ControlServer::closeListener() {
    if (listenerSource_)
        wl_event_source_remove(std::exchange(listenerSource_, nullptr));
    if (listener_ >= 0)
        close(std::exchange(listener_, -1));
    if (bound_) {
        unlink(path_.c_str());
        bound_ = false;
    }
}

int ControlServer::acceptClient(int fd, uint32_t, void* self) {
    auto& server = *static_cast<ControlServer*>(self);
    const int client = accept4(fd, nullptr, nullptr, SOCK_CLOEXEC | SOCK_NONBLOCK);
    if (client < 0)
        return 0;
    ucred peer{};
    socklen_t size = sizeof(peer);
    if (server.client_ >= 0 || getsockopt(client, SOL_SOCKET, SO_PEERCRED, &peer, &size) < 0 || peer.uid != getuid()) {
        close(client);
        return 0;
    }
    server.clientSource_ = wl_event_loop_add_fd(server.loop_, client, WL_EVENT_READABLE, clientEvent, &server);
    if (server.clientSource_)
        server.client_ = client;
    else
        close(client);
    return 0;
}

int ControlServer::clientEvent(int, uint32_t events, void* self) {
    auto& server = *static_cast<ControlServer*>(self);
    if (events & (WL_EVENT_HANGUP | WL_EVENT_ERROR)) {
        server.disconnect();
        return 0;
    }
    if (events & WL_EVENT_READABLE)
        server.receive();
    if (server.client_ >= 0 && !server.output_.empty())
        server.flush();
    return 0;
}

void ControlServer::receive() {
    std::array<char, 4096> chunk{};
    auto bytes = recv(client_, chunk.data(), chunk.size(), 0);
    if (bytes < 0 && (errno == EAGAIN || errno == EINTR))
        return;
    if (bytes <= 0) {
        disconnect();
        return;
    }
    input_.append(chunk.data(), static_cast<std::size_t>(bytes));
    std::size_t offset = 0;
    for (;;) {
        auto end = input_.find('\n', offset);
        if (end == std::string::npos)
            break;
        if (end - offset > maxFrame || output_.size() > maxFrame) {
            disconnect();
            return;
        }
        handleLine(std::string_view(input_).substr(offset, end - offset));
        offset = end + 1;
    }
    input_.erase(0, offset);
    if (input_.size() > maxFrame || output_.size() > maxFrame)
        disconnect();
}

void ControlServer::handleLine(std::string_view line) {
    Request req;
    bool ok = parse(line, req);
    if (ok) {
        if (!req.enabled) {
            req.classes.clear();
            req.options = {};
        }
        apply_(req.classes, req.tint, req.options);
        enabled_ = req.enabled;
        ruleCount_ = req.classes.size();
    }
    output_ += std::format("{{\"seq\":{},\"ok\":{},\"enabled\":{},\"count\":{},\"imeSupported\":true,"
                           "\"privacyEffectsSupported\":true,\"windowBlurSupported\":true,\"typingHoverSupported\":true,"
                           "\"overlayOptionsSupported\":true,\"compositionHoverSupported\":true,\"extendedOverlayOptionsSupported\":true}}\n",
                           req.seq, ok, enabled_, ruleCount_);
}

void ControlServer::flush() {
    auto bytes = send(client_, output_.data(), output_.size(), MSG_NOSIGNAL);
    if (bytes < 0 && errno != EAGAIN && errno != EINTR) {
        disconnect();
        return;
    }
    if (bytes > 0)
        output_.erase(0, static_cast<std::size_t>(bytes));
    wl_event_source_fd_update(clientSource_, WL_EVENT_READABLE | (output_.empty() ? 0u : uint32_t(WL_EVENT_WRITABLE)));
}

void ControlServer::disconnect() {
    if (clientSource_)
        wl_event_source_remove(std::exchange(clientSource_, nullptr));
    if (client_ >= 0)
        close(std::exchange(client_, -1));
    if (enabled_)
        apply_({}, defaultTint, {});
    enabled_ = false;
    ruleCount_ = 0;
    input_.clear();
    output_.clear();
}
}
