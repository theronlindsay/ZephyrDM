/*
 * gpprobe -- gamepad discovery and permission spike for ZephyrDM.
 *
 * Answers the Milestone 1 question: can a process running as the greeter's
 * unprivileged user read gamepad events on Fedora KDE?
 *
 * Deliberately built on raw evdev ioctls with no dependencies beyond libc and
 * the kernel UAPI headers, so it can run in a minimal environment (and so we
 * can tell whether the real plugin needs libevdev at all).
 *
 * Modes:
 *   --list    enumerate every event node, classify it, report open errno
 *   --perms   permission summary only; exit 0 if any gamepad is readable
 *   --watch   stream normalized events from all readable gamepads
 *   --raw N   dump raw events from /dev/input/eventN, whatever its type
 *   --capture vid:pid   stream from every node owned by one device
 *
 * --raw exists to characterize devices that are not gamepads but that we may
 * want to treat as one -- notably a Steam Controller in lizard mode, which
 * emits keyboard and mouse events the kernel has no gamepad driver for.
 *
 * Build: gcc -O2 -Wall -Wextra -o gpprobe gpprobe.c
 */

#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <linux/input.h>
#include <sys/ioctl.h>

#define MAX_DEVICES 64
#define RESCAN_INTERVAL_MS 2000

/* Fraction of each axis's reported range treated as dead.
 *
 * This is a floor, not a fallback. Measured on real hardware: a GameSir pad on
 * the xpad driver reports flat=128 against a 65535-wide range -- 0.2%, which is
 * the driver's placeholder rather than a real measurement, and far below the
 * drift of an actual wireless stick. Honouring such a hint would let a resting
 * controller flip the greeter into gamepad mode. So we take whichever is
 * larger, the driver's hint or this floor. */
#define DEFAULT_DEADZONE_FRACTION 0.24

#define BITS_PER_LONG (sizeof(unsigned long) * 8)
#define NLONGS(x) (((x) + BITS_PER_LONG - 1) / BITS_PER_LONG)
#define TEST_BIT(bit, array) \
    (((array)[(bit) / BITS_PER_LONG] >> ((bit) % BITS_PER_LONG)) & 1)

/* Normalized actions the QML layer will eventually see, so the greeter never
 * touches a raw button code. */
typedef enum {
    ACT_NONE = 0,
    ACT_UP, ACT_DOWN, ACT_LEFT, ACT_RIGHT,
    ACT_CONFIRM, ACT_BACK, ACT_ALT, ACT_MENU,
    ACT_SHOULDER_L, ACT_SHOULDER_R,
    ACT_START, ACT_SELECT, ACT_GUIDE,
} action_t;

static const char *action_name(action_t a) {
    switch (a) {
    case ACT_UP:         return "dpadUp";
    case ACT_DOWN:       return "dpadDown";
    case ACT_LEFT:       return "dpadLeft";
    case ACT_RIGHT:      return "dpadRight";
    case ACT_CONFIRM:    return "confirm";
    case ACT_BACK:       return "back";
    case ACT_ALT:        return "alt";
    case ACT_MENU:       return "menu";
    case ACT_SHOULDER_L: return "shoulderL";
    case ACT_SHOULDER_R: return "shoulderR";
    case ACT_START:      return "start";
    case ACT_SELECT:     return "select";
    case ACT_GUIDE:      return "guide";
    default:             return "none";
    }
}

/* Kernel gamepad spec (Documentation/input/gamepad.rst) button mapping.
 * BTN_SOUTH is the bottom face button on every in-tree driver: A on Xbox,
 * Cross on DualSense, B on a Switch Pro pad held in its native orientation.
 * Mapping by position rather than by label is what makes one table work
 * across all three. */
static action_t map_button(uint16_t code) {
    switch (code) {
    case BTN_SOUTH:  return ACT_CONFIRM;
    case BTN_EAST:   return ACT_BACK;
    case BTN_WEST:   return ACT_ALT;
    case BTN_NORTH:  return ACT_MENU;
    case BTN_TL:     return ACT_SHOULDER_L;
    case BTN_TR:     return ACT_SHOULDER_R;
    case BTN_START:  return ACT_START;
    case BTN_SELECT: return ACT_SELECT;
    case BTN_MODE:   return ACT_GUIDE;
    /* Some pads report the D-pad as discrete keys instead of a hat. */
    case BTN_DPAD_UP:    return ACT_UP;
    case BTN_DPAD_DOWN:  return ACT_DOWN;
    case BTN_DPAD_LEFT:  return ACT_LEFT;
    case BTN_DPAD_RIGHT: return ACT_RIGHT;
    default:         return ACT_NONE;
    }
}

typedef struct {
    int32_t min, max, flat;
    int32_t deadzone;
    int     last_dir;   /* -1, 0, +1: last emitted direction, for edge detection */
    bool    present;
} axis_state_t;

typedef struct {
    int          fd;
    char         node[PATH_MAX];
    char         name[256];
    struct input_id id;
    bool         is_gamepad;
    bool         is_lizard;   /* whitelisted keyboard/mouse pseudo-gamepad */
    int          open_errno;
    axis_state_t abs[ABS_CNT];
} device_t;

static device_t g_devs[MAX_DEVICES];
static int      g_ndevs;

/* Steam Controller puck. No in-tree gamepad driver for 28de:1304; firmware
 * lizard mode presents keyboard + mouse nodes. We treat those as a controller
 * without reverse-engineering hidraw. */
#define VALVE_VENDOR       0x28de
#define STEAM_PUCK_PRODUCT 0x1304

static bool is_lizard_id(const struct input_id *id) {
    return id->vendor == VALVE_VENDOR && id->product == STEAM_PUCK_PRODUCT;
}

/* Lizard-mode firmware bindings (Steam not running). X/Y/bumpers are inert
 * in this mode; stick and left-pad click emit arrows; triggers are mouse
 * buttons on the companion mouse node. */
static action_t map_lizard_key(uint16_t code) {
    switch (code) {
    case KEY_UP:    return ACT_UP;
    case KEY_DOWN:  return ACT_DOWN;
    case KEY_LEFT:  return ACT_LEFT;
    case KEY_RIGHT: return ACT_RIGHT;

    case KEY_ENTER:
    case KEY_KPENTER: return ACT_CONFIRM;          /* A */

    case KEY_ESC:       return ACT_BACK;           /* B and Start */
    case KEY_TAB:       return ACT_SELECT;         /* Back / View */
    case BTN_LEFT:      return ACT_CONFIRM;        /* RT full pull */
    case BTN_RIGHT:     return ACT_BACK;           /* LT full pull */

    default: return ACT_NONE;
    }
}

/* A device is a gamepad if it has the face-button cluster and at least one
 * two-dimensional control (stick or hat). Checking capability bits rather
 * than the udev ID_INPUT_JOYSTICK property keeps this working when udev
 * properties are unavailable, and rejects keyboards that happen to be tagged
 * as joysticks -- which this test machine actually has. */
static bool classify_gamepad(int fd) {
    unsigned long keybits[NLONGS(KEY_CNT)];
    unsigned long absbits[NLONGS(ABS_CNT)];

    memset(keybits, 0, sizeof(keybits));
    memset(absbits, 0, sizeof(absbits));

    if (ioctl(fd, EVIOCGBIT(EV_KEY, sizeof(keybits)), keybits) < 0) return false;
    if (ioctl(fd, EVIOCGBIT(EV_ABS, sizeof(absbits)), absbits) < 0) return false;

    bool has_face = TEST_BIT(BTN_SOUTH, keybits) || TEST_BIT(BTN_A, keybits);
    bool has_stick = TEST_BIT(ABS_X, absbits) && TEST_BIT(ABS_Y, absbits);
    bool has_hat = TEST_BIT(ABS_HAT0X, absbits) && TEST_BIT(ABS_HAT0Y, absbits);
    bool has_dpad_keys = TEST_BIT(BTN_DPAD_UP, keybits);

    return has_face && (has_stick || has_hat || has_dpad_keys);
}

static void load_axes(device_t *d) {
    static const int tracked[] = { ABS_X, ABS_Y, ABS_RX, ABS_RY, ABS_HAT0X, ABS_HAT0Y };

    for (size_t i = 0; i < sizeof(tracked) / sizeof(tracked[0]); i++) {
        int axis = tracked[i];
        struct input_absinfo info;

        if (ioctl(d->fd, EVIOCGABS(axis), &info) < 0) continue;
        if (info.minimum == 0 && info.maximum == 0) continue;

        axis_state_t *st = &d->abs[axis];
        st->present = true;
        st->min = info.minimum;
        st->max = info.maximum;
        st->flat = info.flat;
        st->last_dir = 0;

        int32_t range = info.maximum - info.minimum;
        /* Hats are already discrete (-1/0/1); no deadzone needed. */
        if (range <= 2) {
            st->deadzone = 0;
        } else {
            int32_t floor_dz = (int32_t)(range * DEFAULT_DEADZONE_FRACTION / 2.0);
            st->deadzone = (info.flat > floor_dz) ? info.flat : floor_dz;
        }
    }
}

static int open_device(const char *node, device_t *out) {
    memset(out, 0, sizeof(*out));
    snprintf(out->node, sizeof(out->node), "%s", node);
    out->fd = -1;

    int fd = open(node, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        out->open_errno = errno;
        return -1;
    }

    if (ioctl(fd, EVIOCGNAME(sizeof(out->name)), out->name) < 0)
        snprintf(out->name, sizeof(out->name), "<unnamed>");
    ioctl(fd, EVIOCGID, &out->id);

    out->is_gamepad = classify_gamepad(fd);
    out->is_lizard = !out->is_gamepad && is_lizard_id(&out->id);
    if (!out->is_gamepad && !out->is_lizard) {
        close(fd);
        return -1;
    }

    out->fd = fd;
    if (out->is_gamepad)
        load_axes(out);
    return 0;
}

static int node_filter(const struct dirent *e) {
    return strncmp(e->d_name, "event", 5) == 0;
}

/* Scans /dev/input. If report is non-NULL, every node is described there,
 * including the ones we could not open -- that listing is the actual
 * deliverable of the permission spike. */
static void scan_devices(FILE *report) {
    struct dirent **list;
    int n = scandir("/dev/input", &list, node_filter, alphasort);
    if (n < 0) {
        fprintf(stderr, "cannot scan /dev/input: %s\n", strerror(errno));
        return;
    }

    int denied = 0, gamepads = 0, lizards = 0;

    for (int i = 0; i < n; i++) {
        char path[PATH_MAX];
        snprintf(path, sizeof(path), "/dev/input/%s", list[i]->d_name);
        free(list[i]);

        bool already = false;
        for (int j = 0; j < g_ndevs; j++) {
            if (g_devs[j].fd >= 0 && strcmp(g_devs[j].node, path) == 0) already = true;
        }
        if (already) continue;
        if (g_ndevs >= MAX_DEVICES) continue;

        device_t d;
        int rc = open_device(path, &d);

        if (report) {
            if (rc == 0 && d.is_gamepad) {
                fprintf(report, "  %-22s GAMEPAD  %04x:%04x  %s\n",
                        d.node, d.id.vendor, d.id.product, d.name);
                gamepads++;
            } else if (rc == 0 && d.is_lizard) {
                fprintf(report, "  %-22s LIZARD   %04x:%04x  %s\n",
                        d.node, d.id.vendor, d.id.product, d.name);
                lizards++;
            } else if (d.open_errno == EACCES || d.open_errno == EPERM) {
                fprintf(report, "  %-22s DENIED   (%s)\n", path, strerror(d.open_errno));
                denied++;
            } else if (d.open_errno != 0) {
                fprintf(report, "  %-22s ERROR    (%s)\n", path, strerror(d.open_errno));
            } else {
                fprintf(report, "  %-22s --       %s\n", path, d.name);
            }
        }

        if (rc == 0) {
            g_devs[g_ndevs++] = d;
        }
    }
    free(list);

    if (report) {
        fprintf(report,
                "\n  %d gamepad(s), %d lizard node(s) readable, %d node(s) permission-denied\n",
                gamepads, lizards, denied);
    }
}

static void emit(const device_t *d, action_t a, int value) {
    printf("[%s] %-10s %s\n", d->name, action_name(a), value ? "press" : "release");
    fflush(stdout);
}

/* Converts an absolute axis into discrete direction changes, emitting only on
 * transitions. Without this the greeter's focus would race across the screen
 * at the kernel's event rate while a stick is held. */
static void handle_abs(device_t *d, uint16_t code, int32_t value) {
    if (code >= ABS_CNT) return;
    axis_state_t *st = &d->abs[code];
    if (!st->present) return;

    int32_t center = (st->min + st->max) / 2;
    int32_t rel = value - center;
    int dir = 0;
    if (rel > st->deadzone) dir = 1;
    else if (rel < -st->deadzone) dir = -1;

    if (dir == st->last_dir) return;   /* still inside the same zone */
    st->last_dir = dir;
    if (dir == 0) return;              /* returned to center: no action */

    action_t a = ACT_NONE;
    switch (code) {
    case ABS_X: case ABS_HAT0X: case ABS_RX:
        a = (dir > 0) ? ACT_RIGHT : ACT_LEFT; break;
    case ABS_Y: case ABS_HAT0Y: case ABS_RY:
        a = (dir > 0) ? ACT_DOWN : ACT_UP; break;
    default: return;
    }
    emit(d, a, 1);
}

static void drain(device_t *d) {
    struct input_event ev;
    ssize_t r;

    while ((r = read(d->fd, &ev, sizeof(ev))) == (ssize_t)sizeof(ev)) {
        if (ev.type == EV_KEY) {
            if (ev.value == 2) continue;             /* autorepeat */
            action_t a = d->is_lizard ? map_lizard_key(ev.code)
                                      : map_button(ev.code);
            if (a != ACT_NONE) emit(d, a, ev.value);
        } else if (ev.type == EV_ABS && d->is_gamepad) {
            handle_abs(d, ev.code, ev.value);
        }
        /* Lizard right-pad motion is EV_REL on the mouse node. Ignored here:
         * the greeter treats that as pointer input for keyboardMode, and must
         * not flip modes when the motion comes from a lizard device. */
    }

    if (r < 0 && errno != EAGAIN) {
        /* ENODEV on unplug: close and let the next rescan pick up a re-plug. */
        fprintf(stderr, "[%s] disconnected (%s)\n", d->name, strerror(errno));
        close(d->fd);
        d->fd = -1;
    }
}

static void print_identity(void) {
    printf("running as uid=%d euid=%d gid=%d\n", getuid(), geteuid(), getgid());

    gid_t groups[64];
    int n = getgroups(64, groups);
    printf("supplementary groups:");
    if (n <= 0) {
        printf(" (none)");
    } else {
        for (int i = 0; i < n; i++) printf(" %d", groups[i]);
    }
    printf("\n\n");
}

/* Human-readable names for the codes a lizard-mode controller is likely to
 * emit. Anything unlisted still prints numerically. */
static const char *key_label(uint16_t code) {
    switch (code) {
    case KEY_UP:        return "KEY_UP";
    case KEY_DOWN:      return "KEY_DOWN";
    case KEY_LEFT:      return "KEY_LEFT";
    case KEY_RIGHT:     return "KEY_RIGHT";
    case KEY_ENTER:     return "KEY_ENTER";
    case KEY_KPENTER:   return "KEY_KPENTER";
    case KEY_SPACE:     return "KEY_SPACE";
    case KEY_ESC:       return "KEY_ESC";
    case KEY_BACKSPACE: return "KEY_BACKSPACE";
    case KEY_TAB:       return "KEY_TAB";
    case KEY_PAGEUP:    return "KEY_PAGEUP";
    case KEY_PAGEDOWN:  return "KEY_PAGEDOWN";
    case KEY_HOME:      return "KEY_HOME";
    case KEY_END:       return "KEY_END";
    case KEY_LEFTSHIFT: return "KEY_LEFTSHIFT";
    case KEY_LEFTCTRL:  return "KEY_LEFTCTRL";
    case KEY_LEFTALT:   return "KEY_LEFTALT";
    case BTN_LEFT:      return "BTN_LEFT (mouse)";
    case BTN_RIGHT:     return "BTN_RIGHT (mouse)";
    case BTN_MIDDLE:    return "BTN_MIDDLE (mouse)";
    default:            return NULL;
    }
}

static const char *rel_label(uint16_t code) {
    switch (code) {
    case REL_X:      return "REL_X";
    case REL_Y:      return "REL_Y";
    case REL_WHEEL:  return "REL_WHEEL";
    case REL_HWHEEL: return "REL_HWHEEL";
    default:         return NULL;
    }
}

/* Opens every node belonging to one vendor:product and streams what they emit,
 * labelled by node. A lizard-mode Steam Controller spreads its output across
 * several keyboard and mouse nodes -- one pair per controller slot -- so
 * watching all of them at once avoids guessing which slot is live.
 *
 * Prefer mapsteam for building the whitelist table: this stream logs motion
 * too, and stick deflection is indistinguishable from arrow-key presses.
 *
 * Pass --keys-only (as argv after the id) to drop EV_REL pointer spam. */
static int capture_by_id(const char *spec, bool keys_only) {
    unsigned int want_vendor = 0, want_product = 0;
    if (sscanf(spec, "%x:%x", &want_vendor, &want_product) != 2) {
        fprintf(stderr, "expected vendor:product in hex, e.g. 28de:1304\n");
        return 2;
    }

    struct dirent **list;
    int n = scandir("/dev/input", &list, node_filter, alphasort);
    if (n < 0) {
        fprintf(stderr, "cannot scan /dev/input: %s\n", strerror(errno));
        return 1;
    }

    struct { int fd; char node[PATH_MAX]; char name[256]; } open_nodes[MAX_DEVICES];
    int count = 0, denied = 0;

    for (int i = 0; i < n; i++) {
        char path[PATH_MAX];
        snprintf(path, sizeof(path), "/dev/input/%s", list[i]->d_name);
        free(list[i]);
        if (count >= MAX_DEVICES) continue;

        int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) {
            if (errno == EACCES || errno == EPERM) denied++;
            continue;
        }

        struct input_id id;
        memset(&id, 0, sizeof(id));
        ioctl(fd, EVIOCGID, &id);
        if (id.vendor != want_vendor || id.product != want_product) {
            close(fd);
            continue;
        }

        open_nodes[count].fd = fd;
        snprintf(open_nodes[count].node, sizeof(open_nodes[count].node), "%s", path);
        if (ioctl(fd, EVIOCGNAME(sizeof(open_nodes[count].name)),
                  open_nodes[count].name) < 0)
            snprintf(open_nodes[count].name, sizeof(open_nodes[count].name), "<unnamed>");
        count++;
    }
    free(list);

    if (count == 0) {
        fprintf(stderr, "no readable nodes for %04x:%04x (%d permission-denied)\n",
                want_vendor, want_product, denied);
        return 1;
    }

    printf("capturing %04x:%04x across %d node(s)%s:\n",
           want_vendor, want_product, count,
           keys_only ? " (keys only)" : "");
    for (int i = 0; i < count; i++)
        printf("  %-22s %s\n", open_nodes[i].node, open_nodes[i].name);
    printf("\npress controller buttons (ctrl-c to stop) ...\n");
    printf("note: stick motion emits arrow keys; right pad emits mouse motion.\n\n");
    fflush(stdout);

    for (;;) {
        struct pollfd pfds[MAX_DEVICES];
        for (int i = 0; i < count; i++) {
            pfds[i].fd = open_nodes[i].fd;
            pfds[i].events = POLLIN;
            pfds[i].revents = 0;
        }

        if (poll(pfds, count, -1) < 0) {
            if (errno == EINTR) continue;
            perror("poll");
            return 1;
        }

        for (int i = 0; i < count; i++) {
            if (!(pfds[i].revents & POLLIN)) continue;

            struct input_event ev;
            while (read(open_nodes[i].fd, &ev, sizeof(ev)) == (ssize_t)sizeof(ev)) {
                if (ev.type == EV_SYN || ev.type == EV_MSC) continue;
                if (keys_only && ev.type != EV_KEY) continue;
                /* Autorepeat and key-up clutter button mapping. */
                if (ev.type == EV_KEY && ev.value != 1) continue;

                const char *short_node = strrchr(open_nodes[i].node, '/');
                short_node = short_node ? short_node + 1 : open_nodes[i].node;

                if (ev.type == EV_KEY) {
                    const char *lbl = key_label(ev.code);
                    printf("  %-9s EV_KEY  %-18s press\n", short_node,
                           lbl ? lbl : "(code)");
                    if (!lbl) printf("  %-9s         code=%u\n", short_node, ev.code);
                } else if (ev.type == EV_REL) {
                    const char *lbl = rel_label(ev.code);
                    if (ev.value > 3 || ev.value < -3)
                        printf("  %-9s EV_REL  %-18s %d\n", short_node,
                               lbl ? lbl : "(code)", ev.value);
                } else if (ev.type == EV_ABS) {
                    printf("  %-9s EV_ABS  code %-13u %d\n", short_node, ev.code, ev.value);
                }
                fflush(stdout);
            }
        }
    }
}

/* Dumps everything a single node emits, with no filtering or classification.
 * Used to discover what a device actually sends before deciding how to treat
 * it. */
static int raw_dump(const char *nodearg) {
    char path[PATH_MAX];
    if (strncmp(nodearg, "/dev/", 5) == 0)
        snprintf(path, sizeof(path), "%s", nodearg);
    else
        snprintf(path, sizeof(path), "/dev/input/event%s", nodearg);

    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        fprintf(stderr, "open %s: %s\n", path, strerror(errno));
        return 1;
    }

    char name[256] = "<unnamed>";
    struct input_id id;
    memset(&id, 0, sizeof(id));
    ioctl(fd, EVIOCGNAME(sizeof(name)), name);
    ioctl(fd, EVIOCGID, &id);

    printf("raw dump of %s\n  name   : %s\n  ids    : %04x:%04x\n",
           path, name, id.vendor, id.product);
    printf("  gamepad: %s\n\npress buttons (ctrl-c to stop) ...\n\n",
           classify_gamepad(fd) ? "yes" : "no");
    fflush(stdout);

    struct input_event ev;
    while (read(fd, &ev, sizeof(ev)) == (ssize_t)sizeof(ev)) {
        if (ev.type == EV_SYN) continue;

        const char *tname = "?";
        switch (ev.type) {
        case EV_KEY: tname = "EV_KEY"; break;
        case EV_ABS: tname = "EV_ABS"; break;
        case EV_REL: tname = "EV_REL"; break;
        case EV_MSC: tname = "EV_MSC"; break;
        }
        printf("  %-6s code %3u (0x%03x)  value %d\n",
               tname, ev.code, ev.code, ev.value);
        fflush(stdout);
    }

    close(fd);
    return 0;
}

int main(int argc, char **argv) {
    const char *mode = (argc > 1) ? argv[1] : "--list";

    if (strcmp(mode, "--capture") == 0) {
        if (argc < 3) {
            fprintf(stderr, "usage: %s --capture <vendor:product> [--keys-only]\n", argv[0]);
            return 2;
        }
        bool keys_only = false;
        for (int i = 3; i < argc; i++) {
            if (strcmp(argv[i], "--keys-only") == 0) keys_only = true;
        }
        return capture_by_id(argv[2], keys_only);
    }

    if (strcmp(mode, "--raw") == 0) {
        if (argc < 3) {
            fprintf(stderr, "usage: %s --raw <event-number-or-path>\n", argv[0]);
            return 2;
        }
        return raw_dump(argv[2]);
    }

    if (strcmp(mode, "--perms") == 0) {
        print_identity();
        printf("scanning /dev/input ...\n");
        scan_devices(stdout);
        return g_ndevs > 0 ? 0 : 1;
    }

    if (strcmp(mode, "--list") == 0) {
        print_identity();
        printf("scanning /dev/input ...\n");
        scan_devices(stdout);
        for (int i = 0; i < g_ndevs; i++) {
            device_t *d = &g_devs[i];
            printf("\n%s (%s)%s\n", d->name, d->node,
                   d->is_lizard ? " [lizard]" : "");
            for (int a = 0; a < ABS_CNT; a++) {
                if (!d->abs[a].present) continue;
                printf("  axis 0x%02x  range %d..%d  flat %d  deadzone %d\n",
                       a, d->abs[a].min, d->abs[a].max,
                       d->abs[a].flat, d->abs[a].deadzone);
            }
        }
        return g_ndevs > 0 ? 0 : 1;
    }

    if (strcmp(mode, "--watch") != 0) {
        fprintf(stderr, "usage: %s [--list|--perms|--watch]\n", argv[0]);
        return 2;
    }

    print_identity();
    scan_devices(stdout);
    printf("\nwatching for input (ctrl-c to stop) ...\n\n");

    for (;;) {
        struct pollfd pfds[MAX_DEVICES];
        device_t *owners[MAX_DEVICES];
        nfds_t nfds = 0;

        for (int i = 0; i < g_ndevs; i++) {
            if (g_devs[i].fd < 0) continue;
            pfds[nfds].fd = g_devs[i].fd;
            pfds[nfds].events = POLLIN;
            pfds[nfds].revents = 0;
            owners[nfds] = &g_devs[i];
            nfds++;
        }

        /* Polling with a timeout doubles as the hotplug mechanism: a periodic
         * rescan. The production plugin will use a udev monitor fd instead so
         * it can sit in the same poll set. */
        int rc = poll(pfds, nfds, RESCAN_INTERVAL_MS);
        if (rc < 0) {
            if (errno == EINTR) continue;
            perror("poll");
            return 1;
        }
        if (rc == 0) {
            scan_devices(NULL);
            continue;
        }

        for (nfds_t i = 0; i < nfds; i++) {
            if (pfds[i].revents & (POLLIN | POLLERR | POLLHUP))
                drain(owners[i]);
        }
    }
}
