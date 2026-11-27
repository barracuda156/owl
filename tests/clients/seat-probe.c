/* seat-probe: maps an xdg_toplevel and holds TWO wl_pointers and TWO
 * wl_keyboards on one connection, then checks the event streams:
 *   - enter/leave pairing (no leave without enter, no double enter)
 *   - motion/button/axis only between enter and leave
 *   - key events only while the keyboard has focus
 *   - both pointers (and both keyboards) see identical event counts
 * Prints one line per event ("ptr0 enter 12.0 30.0" ...) and a final
 * "RESULT ok|FAIL <reasons>" line; exit status 0 only on ok.
 *
 *   seat-probe [SECONDS] [WIDTH HEIGHT]
 */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/time.h>
#include <unistd.h>

#include <wayland-client.h>
#include "xdg-shell-client-protocol.h"

#define NPTR 2
#define NKBD 2

static struct wl_compositor *compositor;
static struct wl_shm *shm;
static struct xdg_wm_base *wm_base;
static struct wl_seat *seat;
static struct wl_surface *surface;
static struct xdg_surface *xdg_surface;
static struct xdg_toplevel *toplevel;
static int width = 320, height = 200;
static int configured, closed;
static char failures[2048];

struct ptr_state {
    struct wl_pointer *p;
    int inside, enters, leaves, motions, buttons, axes, frames;
};
struct kbd_state {
    struct wl_keyboard *k;
    int focused, enters, leaves, keys, mods, keymaps;
};
static struct ptr_state ptrs[NPTR];
static struct kbd_state kbds[NKBD];

static void fail(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
#include <stdarg.h>
static void fail(const char *fmt, ...) {
    char buf[256];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof buf, fmt, ap);
    va_end(ap);
    printf("VIOLATION %s\n", buf);
    if (strlen(failures) + strlen(buf) + 3 < sizeof failures) {
        if (failures[0]) strcat(failures, "; ");
        strcat(failures, buf);
    }
}

static int ptr_index(struct wl_pointer *p) {
    int i;
    for (i = 0; i < NPTR; i++) if (ptrs[i].p == p) return i;
    return -1;
}
static int kbd_index(struct wl_keyboard *k) {
    int i;
    for (i = 0; i < NKBD; i++) if (kbds[i].k == k) return i;
    return -1;
}

static void p_enter(void *d, struct wl_pointer *p, uint32_t serial,
                    struct wl_surface *s, wl_fixed_t x, wl_fixed_t y) {
    struct ptr_state *st = &ptrs[ptr_index(p)];
    printf("ptr%d enter %.1f %.1f\n", ptr_index(p), wl_fixed_to_double(x), wl_fixed_to_double(y));
    if (st->inside) fail("ptr%d enter while already inside", ptr_index(p));
    if (s != surface) fail("ptr%d enter on unknown surface", ptr_index(p));
    st->inside = 1; st->enters++;
}
static void p_leave(void *d, struct wl_pointer *p, uint32_t serial, struct wl_surface *s) {
    struct ptr_state *st = &ptrs[ptr_index(p)];
    printf("ptr%d leave\n", ptr_index(p));
    if (!st->inside) fail("ptr%d leave without enter", ptr_index(p));
    st->inside = 0; st->leaves++;
}
static void p_motion(void *d, struct wl_pointer *p, uint32_t t, wl_fixed_t x, wl_fixed_t y) {
    struct ptr_state *st = &ptrs[ptr_index(p)];
    if (!st->inside) fail("ptr%d motion outside enter/leave", ptr_index(p));
    st->motions++;
}
static void p_button(void *d, struct wl_pointer *p, uint32_t serial, uint32_t t,
                     uint32_t button, uint32_t state) {
    struct ptr_state *st = &ptrs[ptr_index(p)];
    printf("ptr%d button 0x%x %s\n", ptr_index(p), button, state ? "down" : "up");
    if (!st->inside) fail("ptr%d button outside enter/leave", ptr_index(p));
    st->buttons++;
}
static void p_axis(void *d, struct wl_pointer *p, uint32_t t, uint32_t axis, wl_fixed_t v) {
    struct ptr_state *st = &ptrs[ptr_index(p)];
    if (!st->inside) fail("ptr%d axis outside enter/leave", ptr_index(p));
    st->axes++;
}
static void p_frame(void *d, struct wl_pointer *p) { ptrs[ptr_index(p)].frames++; }
static void p_axis_source(void *d, struct wl_pointer *p, uint32_t s) {}
static void p_axis_stop(void *d, struct wl_pointer *p, uint32_t t, uint32_t a) {}
static void p_axis_discrete(void *d, struct wl_pointer *p, uint32_t a, int32_t v) {}

static const struct wl_pointer_listener pointer_listener = {
    p_enter, p_leave, p_motion, p_button, p_axis,
    p_frame, p_axis_source, p_axis_stop, p_axis_discrete,
};

static void k_keymap(void *d, struct wl_keyboard *k, uint32_t fmt, int32_t fd, uint32_t size) {
    kbds[kbd_index(k)].keymaps++;
    close(fd);
}
static void k_enter(void *d, struct wl_keyboard *k, uint32_t serial,
                    struct wl_surface *s, struct wl_array *keys) {
    struct kbd_state *st = &kbds[kbd_index(k)];
    printf("kbd%d enter\n", kbd_index(k));
    if (st->focused) fail("kbd%d enter while focused", kbd_index(k));
    st->focused = 1; st->enters++;
}
static void k_leave(void *d, struct wl_keyboard *k, uint32_t serial, struct wl_surface *s) {
    struct kbd_state *st = &kbds[kbd_index(k)];
    printf("kbd%d leave\n", kbd_index(k));
    if (!st->focused) fail("kbd%d leave without enter", kbd_index(k));
    st->focused = 0; st->leaves++;
}
static void k_key(void *d, struct wl_keyboard *k, uint32_t serial, uint32_t t,
                  uint32_t key, uint32_t state) {
    struct kbd_state *st = &kbds[kbd_index(k)];
    printf("kbd%d key %u %s\n", kbd_index(k), key, state ? "down" : "up");
    if (!st->focused) fail("kbd%d key without focus", kbd_index(k));
    st->keys++;
}
static void k_mods(void *d, struct wl_keyboard *k, uint32_t serial, uint32_t dep,
                   uint32_t lat, uint32_t lock, uint32_t group) {
    kbds[kbd_index(k)].mods++;
}
static void k_repeat(void *d, struct wl_keyboard *k, int32_t rate, int32_t delay) {}

static const struct wl_keyboard_listener keyboard_listener = {
    k_keymap, k_enter, k_leave, k_key, k_mods, k_repeat,
};

static void wm_ping(void *d, struct xdg_wm_base *b, uint32_t serial) {
    xdg_wm_base_pong(b, serial);
}
static const struct xdg_wm_base_listener wm_base_listener = { wm_ping };

static void registry_global(void *d, struct wl_registry *r, uint32_t name,
                            const char *iface, uint32_t version) {
    if (strcmp(iface, "wl_compositor") == 0)
        compositor = wl_registry_bind(r, name, &wl_compositor_interface, 4);
    else if (strcmp(iface, "wl_shm") == 0)
        shm = wl_registry_bind(r, name, &wl_shm_interface, 1);
    else if (strcmp(iface, "xdg_wm_base") == 0) {
        wm_base = wl_registry_bind(r, name, &xdg_wm_base_interface, 1);
        xdg_wm_base_add_listener(wm_base, &wm_base_listener, NULL);
    } else if (strcmp(iface, "wl_seat") == 0 && seat == NULL)
        seat = wl_registry_bind(r, name, &wl_seat_interface, version < 5 ? version : 5);
}
static void registry_remove(void *d, struct wl_registry *r, uint32_t name) {}
static const struct wl_registry_listener registry_listener = { registry_global, registry_remove };

static struct wl_buffer *make_buffer(int w, int h) {
    char path[] = "/tmp/seat-probe-XXXXXX";
    int fd = mkstemp(path), stride = w * 4, size = stride * h, i;
    if (fd < 0) { perror("mkstemp"); exit(2); }
    unlink(path);
    if (ftruncate(fd, size) != 0) { perror("ftruncate"); exit(2); }
    uint32_t *px = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (px == MAP_FAILED) { perror("mmap"); exit(2); }
    for (i = 0; i < w * h; i++) px[i] = 0xff3060a0;
    munmap(px, size);
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, size);
    struct wl_buffer *b = wl_shm_pool_create_buffer(pool, 0, w, h, stride, WL_SHM_FORMAT_XRGB8888);
    wl_shm_pool_destroy(pool);
    close(fd);
    return b;
}

static void xs_configure(void *d, struct xdg_surface *s, uint32_t serial) {
    xdg_surface_ack_configure(s, serial);
    if (!configured) {
        wl_surface_attach(surface, make_buffer(width, height), 0, 0);
        wl_surface_damage(surface, 0, 0, width, height);
    }
    wl_surface_commit(surface);
    configured = 1;
}
static const struct xdg_surface_listener xdg_surface_listener = { xs_configure };

static void tl_configure(void *d, struct xdg_toplevel *t, int32_t w, int32_t h, struct wl_array *st) {}
static void tl_close(void *d, struct xdg_toplevel *t) { closed = 1; }
static const struct xdg_toplevel_listener toplevel_listener = { tl_configure, tl_close };

int main(int argc, char **argv) {
    double seconds = argc > 1 ? atof(argv[1]) : 10.0;
    int i;
    if (argc > 3) { width = atoi(argv[2]); height = atoi(argv[3]); }
    setvbuf(stdout, NULL, _IOLBF, 0);

    struct wl_display *display = wl_display_connect(NULL);
    if (display == NULL) { fprintf(stderr, "cannot connect\n"); return 2; }
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &registry_listener, NULL);
    wl_display_roundtrip(display);
    if (!compositor || !shm || !wm_base || !seat) { fprintf(stderr, "missing globals\n"); return 2; }

    for (i = 0; i < NPTR; i++) {
        ptrs[i].p = wl_seat_get_pointer(seat);
        wl_pointer_add_listener(ptrs[i].p, &pointer_listener, NULL);
    }
    for (i = 0; i < NKBD; i++) {
        kbds[i].k = wl_seat_get_keyboard(seat);
        wl_keyboard_add_listener(kbds[i].k, &keyboard_listener, NULL);
    }

    surface = wl_compositor_create_surface(compositor);
    xdg_surface = xdg_wm_base_get_xdg_surface(wm_base, surface);
    xdg_surface_add_listener(xdg_surface, &xdg_surface_listener, NULL);
    toplevel = xdg_surface_get_toplevel(xdg_surface);
    xdg_toplevel_add_listener(toplevel, &toplevel_listener, NULL);
    xdg_toplevel_set_title(toplevel, "seat-probe");
    wl_surface_commit(surface);
    printf("READY\n");

    struct timeval t0, now;
    gettimeofday(&t0, NULL);
    while (!closed) {
        gettimeofday(&now, NULL);
        double el = (now.tv_sec - t0.tv_sec) + (now.tv_usec - t0.tv_usec) / 1e6;
        if (el >= seconds) break;
        while (wl_display_prepare_read(display) != 0) wl_display_dispatch_pending(display);
        if (wl_display_flush(display) < 0 && errno != EAGAIN) { wl_display_cancel_read(display); break; }
        struct pollfd pfd = { wl_display_get_fd(display), POLLIN, 0 };
        int r = poll(&pfd, 1, 100);
        if (r > 0) {
            if (wl_display_read_events(display) < 0) break;
        } else {
            wl_display_cancel_read(display);
        }
        if (wl_display_dispatch_pending(display) < 0) break;
    }
    int err = wl_display_get_error(display);
    if (err) fail("protocol/connection error %d", err);

    for (i = 0; i < NPTR; i++)
        printf("SUMMARY ptr%d enters=%d leaves=%d motions=%d buttons=%d axes=%d frames=%d\n", i,
               ptrs[i].enters, ptrs[i].leaves, ptrs[i].motions, ptrs[i].buttons, ptrs[i].axes, ptrs[i].frames);
    for (i = 0; i < NKBD; i++)
        printf("SUMMARY kbd%d keymaps=%d enters=%d leaves=%d keys=%d mods=%d\n", i,
               kbds[i].keymaps, kbds[i].enters, kbds[i].leaves, kbds[i].keys, kbds[i].mods);
    for (i = 1; i < NPTR; i++)
        if (ptrs[i].enters != ptrs[0].enters || ptrs[i].leaves != ptrs[0].leaves
            || ptrs[i].motions != ptrs[0].motions || ptrs[i].buttons != ptrs[0].buttons
            || ptrs[i].axes != ptrs[0].axes)
            fail("ptr%d event stream differs from ptr0", i);
    for (i = 1; i < NKBD; i++)
        if (kbds[i].enters != kbds[0].enters || kbds[i].leaves != kbds[0].leaves
            || kbds[i].keys != kbds[0].keys || kbds[i].mods != kbds[0].mods
            || kbds[i].keymaps != kbds[0].keymaps)
            fail("kbd%d event stream differs from kbd0", i);
    printf("RESULT %s%s%s\n", failures[0] ? "FAIL" : "ok", failures[0] ? " " : "", failures);
    return failures[0] ? 1 : 0;
}
