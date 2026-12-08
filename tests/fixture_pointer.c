/* Emit input only on the explicit private socket passed by isolated_display.py. */
#include <linux/input-event-codes.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <wayland-client.h>
#include "virtual-pointer.h"

static struct zwlr_virtual_pointer_manager_v1 *manager;

static void global(void *data, struct wl_registry *registry, uint32_t id, const char *name, uint32_t version) {
    (void)data;
    (void)version;
    if (!strcmp(name, zwlr_virtual_pointer_manager_v1_interface.name))
        manager = wl_registry_bind(registry, id, &zwlr_virtual_pointer_manager_v1_interface, 1);
}

static void removed(void *data, struct wl_registry *registry, uint32_t id) {
    (void)data;
    (void)registry;
    (void)id;
}

int main(int argc, char **argv) {
    if (argc != 2 || argv[1][0] != '/')
        return 2;
    struct wl_display *display = wl_display_connect(argv[1]);
    if (!display)
        return 1;
    struct wl_registry *registry = wl_display_get_registry(display);
    const struct wl_registry_listener listener = {global, removed};
    wl_registry_add_listener(registry, &listener, NULL);
    if (wl_display_roundtrip(display) < 0 || !manager)
        return 1;
    struct zwlr_virtual_pointer_v1 *pointer = zwlr_virtual_pointer_manager_v1_create_virtual_pointer(manager, NULL);
    if (wl_display_roundtrip(display) < 0)
        return 1;
    puts("ready");
    fflush(stdout);
    char action[80];
    while (fgets(action, sizeof(action), stdin)) {
        struct timespec now;
        clock_gettime(CLOCK_MONOTONIC, &now);
        uint32_t ms = now.tv_sec * 1000 + now.tv_nsec / 1000000;
        unsigned x, y, width, height;
        if (sscanf(action, "move %u %u %u %u", &x, &y, &width, &height) == 4 && x < width && y < height) {
            zwlr_virtual_pointer_v1_motion_absolute(pointer, ms, x, y, width, height);
        } else if (!strcmp(action, "down\n")) {
            zwlr_virtual_pointer_v1_button(pointer, ms, BTN_LEFT, WL_POINTER_BUTTON_STATE_PRESSED);
        } else if (!strcmp(action, "up\n")) {
            zwlr_virtual_pointer_v1_button(pointer, ms, BTN_LEFT, WL_POINTER_BUTTON_STATE_RELEASED);
        } else if (!strcmp(action, "click\n")) {
            zwlr_virtual_pointer_v1_motion(pointer, ms, wl_fixed_from_int(1), 0);
            zwlr_virtual_pointer_v1_frame(pointer);
            zwlr_virtual_pointer_v1_button(pointer, ms, BTN_LEFT, WL_POINTER_BUTTON_STATE_PRESSED);
            zwlr_virtual_pointer_v1_frame(pointer);
            zwlr_virtual_pointer_v1_button(pointer, ms + 1, BTN_LEFT, WL_POINTER_BUTTON_STATE_RELEASED);
        } else if (!strcmp(action, "scroll\n")) {
            zwlr_virtual_pointer_v1_axis_source(pointer, WL_POINTER_AXIS_SOURCE_WHEEL);
            zwlr_virtual_pointer_v1_axis_discrete(pointer, ms, WL_POINTER_AXIS_VERTICAL_SCROLL, wl_fixed_from_int(10), 1);
        } else {
            return 2;
        }
        zwlr_virtual_pointer_v1_frame(pointer);
        if (wl_display_roundtrip(display) < 0)
            return 1;
        fputs(action, stdout);
        fflush(stdout);
    }
    wl_display_disconnect(display);
    return 0;
}
