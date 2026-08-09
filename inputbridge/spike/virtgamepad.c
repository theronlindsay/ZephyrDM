/*
 * virtgamepad -- synthesizes an Xbox-style gamepad via /dev/uinput.
 *
 * Part of the ZephyrDM Milestone 1 spike. Lets us exercise the whole input
 * path -- udev tagging, uaccess ACL, capability classification, deadzone and
 * debounce -- with no physical controller, and gives CI something to test
 * against on a headless runner.
 *
 * It advertises the Xbox 360 pad's USB IDs (045e:028e) because that is the
 * layout every in-tree driver normalizes toward, so a consumer that handles
 * this device correctly handles the common case correctly.
 *
 * Build: gcc -O2 -Wall -Wextra -o virtgamepad virtgamepad.c
 * Usage: ./virtgamepad [--hold SECONDS] [--script]
 */

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include <linux/uinput.h>
#include <sys/ioctl.h>

#define VENDOR_MICROSOFT 0x045e
#define PRODUCT_XBOX360  0x028e

#define STICK_MIN (-32768)
#define STICK_MAX  32767
#define STICK_FLAT 4096     /* driver-reported deadzone hint */

static const int g_buttons[] = {
    BTN_SOUTH, BTN_EAST, BTN_NORTH, BTN_WEST,
    BTN_TL, BTN_TR, BTN_SELECT, BTN_START, BTN_MODE,
    BTN_THUMBL, BTN_THUMBR,
};

static const int g_sticks[] = { ABS_X, ABS_Y, ABS_RX, ABS_RY };
static const int g_hats[]   = { ABS_HAT0X, ABS_HAT0Y };

static int setup_abs(int fd, int code, int min, int max, int flat) {
    struct uinput_abs_setup s;
    memset(&s, 0, sizeof(s));
    s.code = code;
    s.absinfo.minimum = min;
    s.absinfo.maximum = max;
    s.absinfo.flat = flat;
    s.absinfo.fuzz = 0;
    s.absinfo.value = (min + max) / 2;
    return ioctl(fd, UI_ABS_SETUP, &s);
}

static int create_device(void) {
    int fd = open("/dev/uinput", O_WRONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        fprintf(stderr, "open /dev/uinput: %s\n", strerror(errno));
        if (errno == EACCES)
            fprintf(stderr, "  (needs write access -- uaccess ACL or the 'input' group)\n");
        return -1;
    }

    if (ioctl(fd, UI_SET_EVBIT, EV_KEY) < 0) goto fail;
    for (size_t i = 0; i < sizeof(g_buttons) / sizeof(g_buttons[0]); i++) {
        if (ioctl(fd, UI_SET_KEYBIT, g_buttons[i]) < 0) goto fail;
    }

    if (ioctl(fd, UI_SET_EVBIT, EV_ABS) < 0) goto fail;
    for (size_t i = 0; i < sizeof(g_sticks) / sizeof(g_sticks[0]); i++) {
        if (ioctl(fd, UI_SET_ABSBIT, g_sticks[i]) < 0) goto fail;
        if (setup_abs(fd, g_sticks[i], STICK_MIN, STICK_MAX, STICK_FLAT) < 0) goto fail;
    }
    for (size_t i = 0; i < sizeof(g_hats) / sizeof(g_hats[0]); i++) {
        if (ioctl(fd, UI_SET_ABSBIT, g_hats[i]) < 0) goto fail;
        if (setup_abs(fd, g_hats[i], -1, 1, 0) < 0) goto fail;
    }

    struct uinput_setup setup;
    memset(&setup, 0, sizeof(setup));
    setup.id.bustype = BUS_USB;
    setup.id.vendor  = VENDOR_MICROSOFT;
    setup.id.product = PRODUCT_XBOX360;
    setup.id.version = 0x0114;
    snprintf(setup.name, sizeof(setup.name), "ZephyrDM Virtual Gamepad");

    if (ioctl(fd, UI_DEV_SETUP, &setup) < 0) goto fail;
    if (ioctl(fd, UI_DEV_CREATE) < 0) goto fail;

    return fd;

fail:
    fprintf(stderr, "uinput configuration failed: %s\n", strerror(errno));
    close(fd);
    return -1;
}

static void send(int fd, uint16_t type, uint16_t code, int32_t value) {
    struct input_event ev;
    memset(&ev, 0, sizeof(ev));
    ev.type = type;
    ev.code = code;
    ev.value = value;
    if (write(fd, &ev, sizeof(ev)) != (ssize_t)sizeof(ev))
        fprintf(stderr, "write: %s\n", strerror(errno));
}

static void sync_report(int fd) { send(fd, EV_SYN, SYN_REPORT, 0); }

static void nap(int ms) {
    struct timespec ts = { ms / 1000, (long)(ms % 1000) * 1000000L };
    nanosleep(&ts, NULL);
}

static void tap(int fd, int code, const char *label) {
    printf("  -> button %s\n", label);
    fflush(stdout);
    send(fd, EV_KEY, code, 1); sync_report(fd);
    nap(80);
    send(fd, EV_KEY, code, 0); sync_report(fd);
    nap(220);
}

static void hat(int fd, int code, int value, const char *label) {
    printf("  -> hat %s\n", label);
    fflush(stdout);
    send(fd, EV_ABS, code, value); sync_report(fd);
    nap(80);
    send(fd, EV_ABS, code, 0); sync_report(fd);
    nap(220);
}

/* Deliberately includes a sub-deadzone stick nudge: a correct consumer must
 * emit nothing for it. That is the drift case that would otherwise flip the
 * greeter into gamepad mode while the controller sits untouched on a table. */
static void run_script(int fd) {
    printf("\nemitting scripted input:\n");

    tap(fd, BTN_SOUTH, "SOUTH (expect: confirm)");
    tap(fd, BTN_EAST,  "EAST  (expect: back)");

    hat(fd, ABS_HAT0Y, -1, "UP    (expect: dpadUp)");
    hat(fd, ABS_HAT0Y,  1, "DOWN  (expect: dpadDown)");
    hat(fd, ABS_HAT0X, -1, "LEFT  (expect: dpadLeft)");
    hat(fd, ABS_HAT0X,  1, "RIGHT (expect: dpadRight)");

    printf("  -> stick drift +2000 (expect: NOTHING, inside deadzone)\n");
    fflush(stdout);
    send(fd, EV_ABS, ABS_X, 2000); sync_report(fd);
    nap(300);
    send(fd, EV_ABS, ABS_X, 0); sync_report(fd);
    nap(300);

    printf("  -> stick full right (expect: dpadRight once, not repeated)\n");
    fflush(stdout);
    send(fd, EV_ABS, ABS_X, 30000); sync_report(fd);
    nap(600);
    send(fd, EV_ABS, ABS_X, 0); sync_report(fd);
    nap(300);

    printf("\nscript complete.\n");
}

int main(int argc, char **argv) {
    int hold = 5;
    int delay = 0;
    bool script = false;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--script") == 0) {
            script = true;
        } else if (strcmp(argv[i], "--hold") == 0 && i + 1 < argc) {
            hold = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--delay") == 0 && i + 1 < argc) {
            delay = atoi(argv[++i]);
        } else {
            fprintf(stderr, "usage: %s [--hold SECONDS] [--delay SECONDS] [--script]\n",
                    argv[0]);
            return 2;
        }
    }

    int fd = create_device();
    if (fd < 0) return 1;

    printf("created 'ZephyrDM Virtual Gamepad' (%04x:%04x)\n",
           VENDOR_MICROSOFT, PRODUCT_XBOX360);

    /* udev needs a moment to process the add event, apply ID_INPUT_JOYSTICK
     * and run the uaccess builtin before anything can open the node. */
    nap(700);

    /* --delay gives a consumer time to notice the hotplug before input starts.
     * Needing it at all is itself a finding: a consumer that discovers devices
     * by polling drops every event until its next rescan. */
    if (delay > 0) {
        printf("waiting %d second(s) for consumers to attach ...\n", delay);
        fflush(stdout);
        sleep(delay);
    }

    if (script) run_script(fd);

    printf("holding device for %d second(s) ...\n", hold);
    fflush(stdout);
    sleep(hold);

    ioctl(fd, UI_DEV_DESTROY);
    close(fd);
    printf("destroyed virtual gamepad.\n");
    return 0;
}
