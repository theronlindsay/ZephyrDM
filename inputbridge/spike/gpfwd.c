/*
 * gpfwd -- forward real gamepad events to a virtual keyboard.
 *
 * SDDM greeter QML cannot read /dev/input/event* joysticks directly until the
 * QML plugin lands. This helper EVIOCGRAB's capability-classified gamepads and
 * emits the key vocabulary Main.qml / GamepadMode already handle.
 *
 * Steam Controller lizard nodes (keyboard/mouse) are intentionally left alone:
 * grabbing them steals seat input and breaks physical keyboard typing into the
 * greeter. Lizard keys/mouse reach the focused TextInput / UI natively.
 *
 * Build: gcc -O2 -Wall -Wextra -std=c11 -o gpfwd gpfwd.c
 */

#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/input.h>
#include <linux/uinput.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <sys/time.h>

#define MAX_DEV 32
#define VALVE_VENDOR 0x28de
#define DEADZONE_FRAC 0.24

#define BITS_PER_LONG (sizeof(unsigned long) * 8)
#define NLONGS(x) (((x) + BITS_PER_LONG - 1) / BITS_PER_LONG)
#define TEST_BIT(bit, array) \
    (((array)[(bit) / BITS_PER_LONG] >> ((bit) % BITS_PER_LONG)) & 1)

static volatile sig_atomic_t g_stop = 0;
static void on_sig(int s) { (void)s; g_stop = 1; }

typedef enum {
    KIND_GAMEPAD = 1,
} kind_t;

typedef struct {
    int32_t min, max, deadzone;
    int last_dir;
    bool present;
} axis_t;

typedef struct {
    int fd;
    char node[PATH_MAX];
    char name[256];
    struct input_id id;
    kind_t kind;
    axis_t abs[ABS_CNT];
} device_t;

static device_t g_devs[MAX_DEV];
static int g_ndevs;
static int g_ui = -1;

static bool classify_gamepad(int fd) {
    unsigned long keybits[NLONGS(KEY_CNT)];
    unsigned long absbits[NLONGS(ABS_CNT)];
    memset(keybits, 0, sizeof(keybits));
    memset(absbits, 0, sizeof(absbits));
    if (ioctl(fd, EVIOCGBIT(EV_KEY, sizeof(keybits)), keybits) < 0) return false;
    if (ioctl(fd, EVIOCGBIT(EV_ABS, sizeof(absbits)), absbits) < 0) return false;
    bool face = TEST_BIT(BTN_SOUTH, keybits) || TEST_BIT(BTN_A, keybits);
    bool stick = TEST_BIT(ABS_X, absbits) && TEST_BIT(ABS_Y, absbits);
    bool hat = TEST_BIT(ABS_HAT0X, absbits) && TEST_BIT(ABS_HAT0Y, absbits);
    bool dpad = TEST_BIT(BTN_DPAD_UP, keybits);
    return face && (stick || hat || dpad);
}

/* Skip all Valve Software nodes: Steam Controller lizard kb/mouse (1304) and
 * Steam Input virtual Xbox pads (11ff, etc.). Real GameSir/xpad stays. */
static bool is_steam_virtual(const struct input_id *id) {
    return id->vendor == VALVE_VENDOR;
}

static void load_axes(device_t *d) {
    static const int tracked[] = { ABS_X, ABS_Y, ABS_RX, ABS_RY, ABS_HAT0X, ABS_HAT0Y };
    for (size_t i = 0; i < sizeof(tracked) / sizeof(tracked[0]); i++) {
        int axis = tracked[i];
        struct input_absinfo info;
        if (ioctl(d->fd, EVIOCGABS(axis), &info) < 0) continue;
        if (info.minimum == 0 && info.maximum == 0) continue;
        axis_t *st = &d->abs[axis];
        st->present = true;
        st->min = info.minimum;
        st->max = info.maximum;
        st->last_dir = 0;
        int32_t range = info.maximum - info.minimum;
        if (range <= 2) st->deadzone = 0;
        else {
            int32_t floor_dz = (int32_t)(range * DEADZONE_FRAC / 2.0);
            st->deadzone = info.flat > floor_dz ? info.flat : floor_dz;
        }
    }
}

static int open_uinput(void) {
    int fd = open("/dev/uinput", O_WRONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        perror("open /dev/uinput");
        return -1;
    }
    ioctl(fd, UI_SET_EVBIT, EV_KEY);
    const int keys[] = {
        KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT,
        KEY_ENTER, KEY_ESC, KEY_BACKSPACE, KEY_TAB, KEY_Y,
        KEY_A, KEY_B, KEY_X,
        KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9, KEY_0,
    };
    for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++)
        ioctl(fd, UI_SET_KEYBIT, keys[i]);

    struct uinput_setup setup;
    memset(&setup, 0, sizeof(setup));
    snprintf(setup.name, sizeof(setup.name), "ZephyrDM Gamepad Forwarder");
    setup.id.bustype = BUS_VIRTUAL;
    setup.id.vendor  = 0x0001;
    setup.id.product = 0x0001;
    if (ioctl(fd, UI_DEV_SETUP, &setup) < 0 || ioctl(fd, UI_DEV_CREATE) < 0) {
        perror("uinput setup");
        close(fd);
        return -1;
    }
    return fd;
}

static void emit_key(int code, int value) {
    if (g_ui < 0 || code <= 0) return;
    struct input_event ev;
    memset(&ev, 0, sizeof(ev));
    gettimeofday(&ev.time, NULL);
    ev.type = EV_KEY;
    ev.code = code;
    ev.value = value;
    if (write(g_ui, &ev, sizeof(ev)) < 0) return;
    ev.type = EV_SYN;
    ev.code = SYN_REPORT;
    ev.value = 0;
    write(g_ui, &ev, sizeof(ev));
}

/* Pulse a key (press+release) for navigation edges and face buttons. */
static void tap_key(int code) {
    emit_key(code, 1);
    emit_key(code, 0);
}

static int map_gamepad_key(uint16_t code) {
    switch (code) {
    case BTN_SOUTH: return KEY_ENTER;      /* confirm (A) */
    case BTN_EAST:  return KEY_ESC;        /* back (B) */
    case BTN_WEST:  return -1;             /* X — unused (do not toggle pad) */
    case BTN_NORTH: return KEY_Y;          /* Y — swap pin / keyboard */
    case BTN_TL:    return KEY_BACKSPACE;  /* delete */
    case BTN_TR:    return KEY_ENTER;      /* confirm (shoulder) */
    case BTN_START: return KEY_ENTER;
    case BTN_SELECT:return KEY_TAB;
    case BTN_DPAD_UP:    return KEY_UP;
    case BTN_DPAD_DOWN:  return KEY_DOWN;
    case BTN_DPAD_LEFT:  return KEY_LEFT;
    case BTN_DPAD_RIGHT: return KEY_RIGHT;
    default: return -1;
    }
}

static void handle_abs(device_t *d, uint16_t code, int32_t value) {
    if (code >= ABS_CNT || !d->abs[code].present) return;
    axis_t *st = &d->abs[code];
    int32_t center = (st->min + st->max) / 2;
    int32_t rel = value - center;
    int dir = 0;
    if (rel > st->deadzone) dir = 1;
    else if (rel < -st->deadzone) dir = -1;
    if (dir == st->last_dir) return;
    st->last_dir = dir;
    if (dir == 0) return;

    int key = -1;
    switch (code) {
    case ABS_X: case ABS_HAT0X: case ABS_RX:
        key = dir > 0 ? KEY_RIGHT : KEY_LEFT; break;
    case ABS_Y: case ABS_HAT0Y: case ABS_RY:
        key = dir > 0 ? KEY_DOWN : KEY_UP; break;
    default: return;
    }
    tap_key(key);
}

static void drain(device_t *d) {
    struct input_event ev;
    ssize_t r;
    while ((r = read(d->fd, &ev, sizeof(ev))) == (ssize_t)sizeof(ev)) {
        if (ev.type == EV_KEY) {
            if (ev.value == 2) continue;
            int key = map_gamepad_key(ev.code);
            if (key < 0) continue;
            /* Holdable keys: forward press/release. Navigation from buttons too. */
            if (ev.value == 1 || ev.value == 0)
                emit_key(key, ev.value);
        } else if (ev.type == EV_ABS) {
            handle_abs(d, ev.code, ev.value);
        }
    }
    if (r < 0 && errno != EAGAIN) {
        fprintf(stderr, "[%s] gone (%s)\n", d->name, strerror(errno));
        if (d->fd >= 0) {
            ioctl(d->fd, EVIOCGRAB, 0);
            close(d->fd);
            d->fd = -1;
        }
    }
}

static int already_open(const char *path) {
    for (int i = 0; i < g_ndevs; i++)
        if (g_devs[i].fd >= 0 && strcmp(g_devs[i].node, path) == 0)
            return 1;
    return 0;
}

static void try_open(const char *path) {
    if (g_ndevs >= MAX_DEV || already_open(path)) return;

    int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return;

    device_t d;
    memset(&d, 0, sizeof(d));
    d.fd = fd;
    snprintf(d.node, sizeof(d.node), "%s", path);
    if (ioctl(fd, EVIOCGNAME(sizeof(d.name)), d.name) < 0)
        snprintf(d.name, sizeof(d.name), "<unnamed>");
    ioctl(fd, EVIOCGID, &d.id);

    /* Never grab our own uinput keyboard, Steam lizard kb/mouse, or Steam
     * Input virtual pads (28de:*). Real GameSir/xpad devices are kept. */
    if (strncmp(d.name, "ZephyrDM", 8) == 0 || is_steam_virtual(&d.id)) {
        close(fd);
        return;
    }

    if (!classify_gamepad(fd)) {
        close(fd);
        return;
    }

    d.kind = KIND_GAMEPAD;
    load_axes(&d);

    if (ioctl(fd, EVIOCGRAB, 1) < 0)
        fprintf(stderr, "warning: could not grab %s (%s) — may see double input\n",
                path, strerror(errno));

    fprintf(stderr, "  + GAMEPAD  %s (%s)\n", d.node, d.name);
    g_devs[g_ndevs++] = d;
}

static void scan(void) {
    struct dirent **list;
    int n = scandir("/dev/input", &list, NULL, alphasort);
    if (n < 0) return;
    for (int i = 0; i < n; i++) {
        if (strncmp(list[i]->d_name, "event", 5) == 0) {
            char path[PATH_MAX];
            snprintf(path, sizeof(path), "/dev/input/%s", list[i]->d_name);
            try_open(path);
        }
        free(list[i]);
    }
    free(list);
}

int main(void) {
    signal(SIGINT, on_sig);
    signal(SIGTERM, on_sig);

    g_ui = open_uinput();
    if (g_ui < 0)
        return 1;

    fprintf(stderr, "gpfwd: grabbing gamepads (lizard nodes pass through)\n");
    scan();
    if (g_ndevs == 0)
        fprintf(stderr, "gpfwd: no devices yet — waiting for hotplug\n");

    while (!g_stop) {
        struct pollfd pfds[MAX_DEV];
        int nfds = 0;
        device_t *owners[MAX_DEV];
        for (int i = 0; i < g_ndevs; i++) {
            if (g_devs[i].fd < 0) continue;
            pfds[nfds].fd = g_devs[i].fd;
            pfds[nfds].events = POLLIN;
            pfds[nfds].revents = 0;
            owners[nfds] = &g_devs[i];
            nfds++;
        }
        int rc = poll(pfds, nfds, 1500);
        if (rc < 0) {
            if (errno == EINTR) continue;
            perror("poll");
            break;
        }
        if (rc == 0) {
            scan();
            continue;
        }
        for (int i = 0; i < nfds; i++) {
            if (pfds[i].revents & (POLLIN | POLLERR | POLLHUP))
                drain(owners[i]);
        }
    }

    for (int i = 0; i < g_ndevs; i++) {
        if (g_devs[i].fd >= 0) {
            ioctl(g_devs[i].fd, EVIOCGRAB, 0);
            close(g_devs[i].fd);
        }
    }
    if (g_ui >= 0) {
        ioctl(g_ui, UI_DEV_DESTROY);
        close(g_ui);
    }
    return 0;
}
