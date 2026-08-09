/*
 * mapsteam -- interactive lizard-mode button mapper.
 *
 * Opens every evdev node for a vendor:product (default: Steam Controller puck
 * 28de:1304), prompts for each physical control, waits for the next EV_KEY
 * press (or optional pointer activity), and writes a JSON map.
 *
 * Modes:
 *   (default)   guided session: prompt → wait → record → next
 *   --arm NAME  wait for one control named NAME, append to JSON, exit
 *               (for chat-driven mapping: agent says "press A", runs --arm A)
 *   --show      print the current JSON file and exit
 *
 * Build: gcc -O2 -Wall -Wextra -std=c11 -o mapsteam mapsteam.c
 *
 * Keep Steam quit while mapping -- it steals the pad out of lizard mode.
 */

#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <linux/input.h>
#include <sys/ioctl.h>
#include <sys/stat.h>

#define MAX_NODES 32
#define MAX_BINDINGS 64
#define DEFAULT_ID "28de:1304"
#define DEFAULT_OUT "steam-lizard-map.json"

typedef struct {
    int  fd;
    char node[PATH_MAX];
    char name[256];
} node_t;

typedef struct {
    char control[64];
    char node[PATH_MAX];
    char name[256];
    char type[16];   /* "key" or "rel" */
    unsigned code;
    char label[64];
    int  value;
    bool skipped;
} binding_t;

typedef struct {
    const char *id;
    const char *prompt;
    bool accept_rel; /* true for trackpad / stick-as-mouse checks */
} step_t;

/* Physical controls we care about for the greeter. Order is the guided path. */
static const step_t STEPS[] = {
    { "face_a",       "A (bottom face button)",           false },
    { "face_b",       "B (right face button)",            false },
    { "face_x",       "X (left face button) — may be inert in lizard mode", false },
    { "face_y",       "Y (top face button) — may be inert in lizard mode",  false },
    { "dpad_up",      "stick or left-pad UP",             false },
    { "dpad_down",    "stick or left-pad DOWN",           false },
    { "dpad_left",    "stick or left-pad LEFT",           false },
    { "dpad_right",   "stick or left-pad RIGHT",          false },
    { "bumper_l",     "left bumper — may be inert",       false },
    { "bumper_r",     "right bumper — may be inert",      false },
    { "back",         "Back / View (left of Steam button)", false },
    { "start",        "Start / Menu (right of Steam button)", false },
    { "guide",        "Steam / guide button — may be inert", false },
    { "trigger_r",    "right trigger FULL pull (expect mouse left)", false },
    { "trigger_l",    "left trigger FULL pull (expect mouse right)", false },
    { "grip_l",       "left grip — may be inert",         false },
    { "grip_r",       "right grip — may be inert",        false },
    { "right_pad",    "RIGHT trackpad — move it (pointer)", true },
    { "left_pad",     "LEFT trackpad click or swipe",     true },
};
static const int N_STEPS = (int)(sizeof(STEPS) / sizeof(STEPS[0]));

static volatile sig_atomic_t g_stop = 0;
static void on_signal(int sig) { (void)sig; g_stop = 1; }

static const char *key_label(unsigned code) {
    switch (code) {
    case KEY_UP: return "KEY_UP";
    case KEY_DOWN: return "KEY_DOWN";
    case KEY_LEFT: return "KEY_LEFT";
    case KEY_RIGHT: return "KEY_RIGHT";
    case KEY_ENTER: return "KEY_ENTER";
    case KEY_KPENTER: return "KEY_KPENTER";
    case KEY_SPACE: return "KEY_SPACE";
    case KEY_ESC: return "KEY_ESC";
    case KEY_BACKSPACE: return "KEY_BACKSPACE";
    case KEY_TAB: return "KEY_TAB";
    case KEY_PAGEUP: return "KEY_PAGEUP";
    case KEY_PAGEDOWN: return "KEY_PAGEDOWN";
    case KEY_HOME: return "KEY_HOME";
    case KEY_END: return "KEY_END";
    case KEY_LEFTSHIFT: return "KEY_LEFTSHIFT";
    case KEY_LEFTCTRL: return "KEY_LEFTCTRL";
    case KEY_LEFTALT: return "KEY_LEFTALT";
    case KEY_LEFTMETA: return "KEY_LEFTMETA";
    case KEY_F1: return "KEY_F1";
    case KEY_F2: return "KEY_F2";
    case KEY_F3: return "KEY_F3";
    case KEY_F4: return "KEY_F4";
    case BTN_LEFT: return "BTN_LEFT";
    case BTN_RIGHT: return "BTN_RIGHT";
    case BTN_MIDDLE: return "BTN_MIDDLE";
    case BTN_SIDE: return "BTN_SIDE";
    case BTN_EXTRA: return "BTN_EXTRA";
    default: return NULL;
    }
}

static const char *rel_label(unsigned code) {
    switch (code) {
    case REL_X: return "REL_X";
    case REL_Y: return "REL_Y";
    case REL_WHEEL: return "REL_WHEEL";
    case REL_HWHEEL: return "REL_HWHEEL";
    default: return NULL;
    }
}

static int parse_id(const char *spec, unsigned *vendor, unsigned *product) {
    return sscanf(spec, "%x:%x", vendor, product) == 2;
}

static int open_nodes(unsigned vendor, unsigned product, node_t *out, int max) {
    struct dirent **list;
    int n = scandir("/dev/input", &list, NULL, alphasort);
    if (n < 0) {
        perror("scandir");
        return -1;
    }

    int count = 0;
    for (int i = 0; i < n; i++) {
        if (strncmp(list[i]->d_name, "event", 5) != 0) {
            free(list[i]);
            continue;
        }
        char path[PATH_MAX];
        snprintf(path, sizeof(path), "/dev/input/%s", list[i]->d_name);
        free(list[i]);

        int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) continue;

        struct input_id id;
        memset(&id, 0, sizeof(id));
        if (ioctl(fd, EVIOCGID, &id) < 0 ||
            id.vendor != vendor || id.product != product) {
            close(fd);
            continue;
        }

        if (count >= max) {
            close(fd);
            continue;
        }
        out[count].fd = fd;
        snprintf(out[count].node, sizeof(out[count].node), "%s", path);
        if (ioctl(fd, EVIOCGNAME(sizeof(out[count].name)), out[count].name) < 0)
            snprintf(out[count].name, sizeof(out[count].name), "<unnamed>");
        count++;
    }
    free(list);
    return count;
}

static void drain_noise(node_t *nodes, int n) {
    struct input_event ev;
    for (int i = 0; i < n; i++) {
        while (read(nodes[i].fd, &ev, sizeof(ev)) == (ssize_t)sizeof(ev))
            ;
    }
}

/* Wait until no EV_KEY/EV_REL activity for quiet_ms, so a resting stick does
 * not bleed into the next binding. Caps total wait at quiet_ms * 20. */
static void wait_quiet(node_t *nodes, int n, int quiet_ms) {
    int silent_for = 0;
    int waited = 0;
    const int slice = 50;
    const int max_wait = quiet_ms * 20;

    while (silent_for < quiet_ms && waited < max_wait && !g_stop) {
        drain_noise(nodes, n);

        struct pollfd pfds[MAX_NODES];
        for (int i = 0; i < n; i++) {
            pfds[i].fd = nodes[i].fd;
            pfds[i].events = POLLIN;
            pfds[i].revents = 0;
        }
        int rc = poll(pfds, n, slice);
        waited += slice;
        if (rc > 0) {
            silent_for = 0;
            drain_noise(nodes, n);
        } else {
            silent_for += slice;
        }
    }
}

/* Direction keys the stick / left-pad emit in lizard mode. When mapping a
 * face/menu button we ignore these so a restless stick cannot steal the slot. */
static bool is_dpad_key(unsigned code) {
    return code == KEY_UP || code == KEY_DOWN ||
           code == KEY_LEFT || code == KEY_RIGHT;
}

/* Wait for the next meaningful event. Returns 1 on hit, 0 on skip/timeout,
 * -1 on fatal. skip_fd is STDIN when interactive; -1 for --arm.
 * ignore_dpad: skip arrow keys (use when mapping non-dpad controls). */
static int wait_event(node_t *nodes, int nnodes, bool accept_rel,
                      bool ignore_dpad, int skip_fd, int timeout_ms,
                      binding_t *out) {
    for (;;) {
        if (g_stop) return 0;

        struct pollfd pfds[MAX_NODES + 1];
        int nfds = 0;
        for (int i = 0; i < nnodes; i++) {
            pfds[nfds].fd = nodes[i].fd;
            pfds[nfds].events = POLLIN;
            pfds[nfds].revents = 0;
            nfds++;
        }
        if (skip_fd >= 0) {
            pfds[nfds].fd = skip_fd;
            pfds[nfds].events = POLLIN;
            pfds[nfds].revents = 0;
            nfds++;
        }

        int rc = poll(pfds, nfds, timeout_ms);
        if (rc < 0) {
            if (errno == EINTR) continue;
            perror("poll");
            return -1;
        }
        if (rc == 0) return 0; /* timeout */

        if (skip_fd >= 0 && pfds[nnodes].revents & POLLIN) {
            char buf[64];
            if (read(skip_fd, buf, sizeof(buf)) > 0)
                return 0; /* user skipped */
        }

        for (int i = 0; i < nnodes; i++) {
            if (!(pfds[i].revents & POLLIN)) continue;

            struct input_event ev;
            while (read(nodes[i].fd, &ev, sizeof(ev)) == (ssize_t)sizeof(ev)) {
                if (ev.type == EV_SYN || ev.type == EV_MSC) continue;

                if (ev.type == EV_KEY && ev.value == 1) {
                    if (ignore_dpad && is_dpad_key(ev.code))
                        continue;
                    memset(out, 0, sizeof(*out));
                    snprintf(out->node, sizeof(out->node), "%s", nodes[i].node);
                    snprintf(out->name, sizeof(out->name), "%s", nodes[i].name);
                    snprintf(out->type, sizeof(out->type), "key");
                    out->code = ev.code;
                    out->value = ev.value;
                    const char *lbl = key_label(ev.code);
                    if (lbl)
                        snprintf(out->label, sizeof(out->label), "%s", lbl);
                    else
                        snprintf(out->label, sizeof(out->label), "code_%u", ev.code);
                    return 1;
                }

                if (accept_rel && ev.type == EV_REL &&
                    (ev.value > 3 || ev.value < -3)) {
                    memset(out, 0, sizeof(*out));
                    snprintf(out->node, sizeof(out->node), "%s", nodes[i].node);
                    snprintf(out->name, sizeof(out->name), "%s", nodes[i].name);
                    snprintf(out->type, sizeof(out->type), "rel");
                    out->code = ev.code;
                    out->value = ev.value;
                    const char *lbl = rel_label(ev.code);
                    if (lbl)
                        snprintf(out->label, sizeof(out->label), "%s", lbl);
                    else
                        snprintf(out->label, sizeof(out->label), "code_%u", ev.code);
                    return 1;
                }
            }
        }
    }
}

static void json_escape(const char *in, char *out, size_t outsz) {
    size_t j = 0;
    for (size_t i = 0; in[i] && j + 2 < outsz; i++) {
        if (in[i] == '"' || in[i] == '\\') {
            out[j++] = '\\';
            out[j++] = in[i];
        } else if ((unsigned char)in[i] < 0x20) {
            continue;
        } else {
            out[j++] = in[i];
        }
    }
    out[j] = '\0';
}

static int write_json(const char *path, unsigned vendor, unsigned product,
                      const binding_t *binds, int nbinds) {
    FILE *f = fopen(path, "w");
    if (!f) {
        perror(path);
        return -1;
    }

    fprintf(f,
            "{\n"
            "  \"device\": {\n"
            "    \"vendor\": \"0x%04x\",\n"
            "    \"product\": \"0x%04x\",\n"
            "    \"note\": \"Steam Controller lizard mode (Steam not running)\"\n"
            "  },\n"
            "  \"bindings\": [\n",
            vendor, product);

    for (int i = 0; i < nbinds; i++) {
        const binding_t *b = &binds[i];
        char esc_name[512], esc_node[PATH_MAX * 2];
        json_escape(b->name, esc_name, sizeof(esc_name));
        json_escape(b->node, esc_node, sizeof(esc_node));

        fprintf(f, "    {\n");
        fprintf(f, "      \"control\": \"%s\",\n", b->control);
        if (b->skipped) {
            fprintf(f, "      \"skipped\": true\n");
        } else {
            fprintf(f, "      \"skipped\": false,\n");
            fprintf(f, "      \"type\": \"%s\",\n", b->type);
            fprintf(f, "      \"code\": %u,\n", b->code);
            fprintf(f, "      \"label\": \"%s\",\n", b->label);
            fprintf(f, "      \"node\": \"%s\",\n", esc_node);
            fprintf(f, "      \"device_name\": \"%s\"\n", esc_name);
        }
        fprintf(f, "    }%s\n", (i + 1 < nbinds) ? "," : "");
    }

    fprintf(f, "  ]\n}\n");
    fclose(f);
    return 0;
}

/* Load existing bindings from a previous --arm run so we can append.
 * Minimal parser: good enough for files we ourselves wrote. */
static int load_bindings(const char *path, binding_t *binds, int max) {
    FILE *f = fopen(path, "r");
    if (!f) return 0;

    char *text = NULL;
    size_t len = 0;
    {
        fseek(f, 0, SEEK_END);
        long sz = ftell(f);
        fseek(f, 0, SEEK_SET);
        if (sz < 0 || sz > 1 << 20) {
            fclose(f);
            return 0;
        }
        text = malloc((size_t)sz + 1);
        if (!text) {
            fclose(f);
            return 0;
        }
        len = fread(text, 1, (size_t)sz, f);
        text[len] = '\0';
        fclose(f);
    }

    int n = 0;
    const char *p = text;
    while (n < max && (p = strstr(p, "\"control\"")) != NULL) {
        binding_t *b = &binds[n];
        memset(b, 0, sizeof(*b));

        if (sscanf(p, " \"control\" : \"%63[^\"]\"", b->control) != 1 &&
            sscanf(p, "\"control\": \"%63[^\"]\"", b->control) != 1) {
            p += 9;
            continue;
        }

        const char *block_end = strchr(p, '}');
        if (!block_end) break;
        char block[1024];
        size_t blen = (size_t)(block_end - p);
        if (blen >= sizeof(block)) blen = sizeof(block) - 1;
        memcpy(block, p, blen);
        block[blen] = '\0';

        if (strstr(block, "\"skipped\": true") || strstr(block, "\"skipped\":true")) {
            b->skipped = true;
        } else {
            char type[16] = "", label[64] = "", node[PATH_MAX] = "", name[256] = "";
            unsigned code = 0;
            sscanf(block, "%*[^t]type\": \"%15[^\"]\"", type);
            /* more reliable scans: */
            const char *t = strstr(block, "\"type\"");
            if (t) sscanf(t, "\"type\": \"%15[^\"]\"", type);
            t = strstr(block, "\"code\"");
            if (t) sscanf(t, "\"code\": %u", &code);
            t = strstr(block, "\"label\"");
            if (t) sscanf(t, "\"label\": \"%63[^\"]\"", label);
            t = strstr(block, "\"node\"");
            if (t) sscanf(t, "\"node\": \"%511[^\"]\"", node);
            t = strstr(block, "\"device_name\"");
            if (t) sscanf(t, "\"device_name\": \"%255[^\"]\"", name);
            snprintf(b->type, sizeof(b->type), "%s", type);
            b->code = code;
            snprintf(b->label, sizeof(b->label), "%s", label);
            snprintf(b->node, sizeof(b->node), "%s", node);
            snprintf(b->name, sizeof(b->name), "%s", name);
        }
        n++;
        p = block_end + 1;
    }

    free(text);
    return n;
}

static void upsert_binding(binding_t *binds, int *nbinds, const binding_t *neu) {
    for (int i = 0; i < *nbinds; i++) {
        if (strcmp(binds[i].control, neu->control) == 0) {
            binds[i] = *neu;
            return;
        }
    }
    if (*nbinds < MAX_BINDINGS)
        binds[(*nbinds)++] = *neu;
}

static const step_t *find_step(const char *id) {
    for (int i = 0; i < N_STEPS; i++) {
        if (strcmp(STEPS[i].id, id) == 0)
            return &STEPS[i];
    }
    return NULL;
}

static void usage(const char *argv0) {
    fprintf(stderr,
            "usage:\n"
            "  %s [--id vendor:product] [--out file.json]\n"
            "  %s --arm <control> [--id v:p] [--out file.json] [--timeout SEC]\n"
            "  %s --show [--out file.json]\n"
            "\n"
            "controls: ",
            argv0, argv0, argv0);
    for (int i = 0; i < N_STEPS; i++)
        fprintf(stderr, "%s%s", STEPS[i].id, (i + 1 < N_STEPS) ? ", " : "\n");
    fprintf(stderr,
            "\nDuring a guided session: press the control, or press Enter to skip.\n"
            "Quit Steam first so the pad stays in lizard mode.\n");
}

int main(int argc, char **argv) {
    const char *id_spec = DEFAULT_ID;
    const char *out_path = DEFAULT_OUT;
    const char *arm = NULL;
    bool show_only = false;
    int timeout_ms = -1; /* guided: wait forever; --arm default 30s */

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--id") == 0 && i + 1 < argc) {
            id_spec = argv[++i];
        } else if (strcmp(argv[i], "--out") == 0 && i + 1 < argc) {
            out_path = argv[++i];
        } else if (strcmp(argv[i], "--arm") == 0 && i + 1 < argc) {
            arm = argv[++i];
            if (timeout_ms < 0) timeout_ms = 30000;
        } else if (strcmp(argv[i], "--timeout") == 0 && i + 1 < argc) {
            timeout_ms = atoi(argv[++i]) * 1000;
        } else if (strcmp(argv[i], "--show") == 0) {
            show_only = true;
        } else if (strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "-h") == 0) {
            usage(argv[0]);
            return 0;
        } else {
            usage(argv[0]);
            return 2;
        }
    }

    if (show_only) {
        FILE *f = fopen(out_path, "r");
        if (!f) {
            fprintf(stderr, "no map at %s yet\n", out_path);
            return 1;
        }
        char buf[4096];
        size_t n;
        while ((n = fread(buf, 1, sizeof(buf), f)) > 0)
            fwrite(buf, 1, n, stdout);
        fclose(f);
        return 0;
    }

    unsigned vendor = 0, product = 0;
    if (!parse_id(id_spec, &vendor, &product)) {
        fprintf(stderr, "bad --id, expected vendor:product hex\n");
        return 2;
    }

    signal(SIGINT, on_signal);
    signal(SIGTERM, on_signal);

    node_t nodes[MAX_NODES];
    int nnodes = open_nodes(vendor, product, nodes, MAX_NODES);
    if (nnodes <= 0) {
        fprintf(stderr, "no readable nodes for %04x:%04x\n", vendor, product);
        fprintf(stderr, "Is the puck plugged in? Are you in the input/uaccess ACL?\n");
        return 1;
    }

    fprintf(stderr, "opened %d node(s) for %04x:%04x:\n", nnodes, vendor, product);
    for (int i = 0; i < nnodes; i++)
        fprintf(stderr, "  %-22s %s\n", nodes[i].node, nodes[i].name);

    binding_t binds[MAX_BINDINGS];
    int nbinds = load_bindings(out_path, binds, MAX_BINDINGS);

    if (arm) {
        const step_t *step = find_step(arm);
        if (!step) {
            fprintf(stderr, "unknown control '%s'\n", arm);
            usage(argv[0]);
            return 2;
        }

        fprintf(stderr, "\n>>> PRESS: %s\n", step->prompt);
        fprintf(stderr, "    (waiting up to %d s; Ctrl-C to abort)\n",
                timeout_ms / 1000);
        wait_quiet(nodes, nnodes, 300);
        drain_noise(nodes, nnodes);

        binding_t hit;
        bool ignore_dpad = strncmp(step->id, "dpad_", 5) != 0 &&
                           strcmp(step->id, "left_pad") != 0 &&
                           strcmp(step->id, "right_pad") != 0;
        int rc = wait_event(nodes, nnodes, step->accept_rel, ignore_dpad,
                            -1, timeout_ms, &hit);
        snprintf(hit.control, sizeof(hit.control), "%s", step->id);

        if (rc == 1) {
            fprintf(stderr, "    got %s %s (%u) on %s\n",
                    hit.type, hit.label, hit.code, hit.node);
            upsert_binding(binds, &nbinds, &hit);
        } else if (rc == 0) {
            fprintf(stderr, "    skipped / timeout\n");
            hit.skipped = true;
            upsert_binding(binds, &nbinds, &hit);
        } else {
            return 1;
        }

        if (write_json(out_path, vendor, product, binds, nbinds) != 0)
            return 1;
        fprintf(stderr, "wrote %s (%d binding(s))\n", out_path, nbinds);
        printf("%s\n", out_path);
        return rc == 1 ? 0 : 3;
    }

    /* Guided full session */
    fprintf(stderr, "\nGuided mapping. For each prompt:\n");
    fprintf(stderr, "  - press and release the control on the Steam Controller\n");
    fprintf(stderr, "  - or press Enter in this terminal to skip\n");
    fprintf(stderr, "Writing to %s\n\n", out_path);

    for (int s = 0; s < N_STEPS && !g_stop; s++) {
        const step_t *step = &STEPS[s];
        fprintf(stderr, "[%d/%d] PRESS: %s\n", s + 1, N_STEPS, step->prompt);
        wait_quiet(nodes, nnodes, 300);
        drain_noise(nodes, nnodes);

        binding_t hit;
        bool ignore_dpad = strncmp(step->id, "dpad_", 5) != 0 &&
                           strcmp(step->id, "left_pad") != 0 &&
                           strcmp(step->id, "right_pad") != 0;
        int rc = wait_event(nodes, nnodes, step->accept_rel, ignore_dpad,
                            STDIN_FILENO, -1, &hit);
        snprintf(hit.control, sizeof(hit.control), "%s", step->id);

        if (rc == 1) {
            fprintf(stderr, "         -> %s %s (%u) on %s\n\n",
                    hit.type, hit.label, hit.code, hit.node);
            upsert_binding(binds, &nbinds, &hit);
        } else {
            fprintf(stderr, "         -> skipped\n\n");
            hit.skipped = true;
            upsert_binding(binds, &nbinds, &hit);
        }

        write_json(out_path, vendor, product, binds, nbinds);
        /* Settle so a held button does not bleed into the next step. */
        usleep(200000);
        drain_noise(nodes, nnodes);
    }

    for (int i = 0; i < nnodes; i++)
        close(nodes[i].fd);

    fprintf(stderr, "Done. Map written to %s\n", out_path);
    printf("%s\n", out_path);
    return 0;
}
