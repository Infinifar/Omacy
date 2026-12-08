/* A real wl_subsurface with two different immutable SHM buffers.
 * Loaded only by the synthetic GTK client in the isolated display test. */
#define _GNU_SOURCE
#include <gdk/wayland/gdkwayland.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>

static struct wl_compositor *compositor;
static struct wl_subcompositor *subcompositor;
static struct wl_shm *shm;
static struct wl_surface *child;
static struct wl_subsurface *role;
static struct wl_buffer *buffers[2];

static void global(void *data, struct wl_registry *registry, uint32_t id, const char *name, uint32_t version) {
    (void)data;
    (void)version;
    if (!strcmp(name, wl_compositor_interface.name))
        compositor = wl_registry_bind(registry, id, &wl_compositor_interface, 1);
    if (!strcmp(name, wl_subcompositor_interface.name))
        subcompositor = wl_registry_bind(registry, id, &wl_subcompositor_interface, 1);
    if (!strcmp(name, wl_shm_interface.name))
        shm = wl_registry_bind(registry, id, &wl_shm_interface, 1);
}

static void removed(void *data, struct wl_registry *registry, uint32_t id) {
    (void)data;
    (void)registry;
    (void)id;
}

static struct wl_buffer *make_buffer(unsigned pattern) {
    enum { width = 120, height = 64 };
    uint32_t pixels[width * height];
    for (unsigned y = 0; y < height; ++y) {
        for (unsigned x = 0; x < width; ++x) {
            const unsigned stripe = ((x / 12 + y / 8) % 2) ^ pattern;
            pixels[y * width + x] = stripe ? 0xffff00cc : 0xff00ffff;
        }
    }
    int fd = memfd_create("omacy-synthetic-child", MFD_CLOEXEC);
    if (fd < 0)
        return NULL;
    if (write(fd, pixels, sizeof(pixels)) != sizeof(pixels)) {
        close(fd);
        return NULL;
    }
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, sizeof(pixels));
    struct wl_buffer *buffer = wl_shm_pool_create_buffer(pool, 0, width, height, width * 4, WL_SHM_FORMAT_XRGB8888);
    wl_shm_pool_destroy(pool);
    close(fd);
    return buffer;
}

int fixture_subsurface(GdkSurface *surface, int pattern) {
    struct wl_display *display = gdk_wayland_display_get_wl_display(gdk_surface_get_display(surface));
    if (!child) {
        struct wl_registry *registry = wl_display_get_registry(display);
        static const struct wl_registry_listener listener = {global, removed};
        wl_registry_add_listener(registry, &listener, NULL);
        if (wl_display_roundtrip(display) < 0 || !shm || !subcompositor || !compositor)
            return 0;
        wl_registry_destroy(registry);
        buffers[0] = make_buffer(0);
        buffers[1] = make_buffer(1);
        if (!buffers[0] || !buffers[1])
            return 0;
        child = wl_compositor_create_surface(compositor);
        role = wl_subcompositor_get_subsurface(subcompositor, child, gdk_wayland_surface_get_wl_surface(surface));
        wl_subsurface_set_position(role, 352, 110);
        wl_subsurface_set_desync(role);
    }
    wl_surface_attach(child, pattern < 0 ? NULL : buffers[pattern], 0, 0);
    wl_surface_damage(child, 0, 0, 120, 64);
    wl_surface_commit(child);
    return wl_display_flush(display) >= 0;
}
