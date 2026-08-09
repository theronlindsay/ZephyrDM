# Milestone 1 spike harness.
#
# Deliberately dependency-free: libc and kernel UAPI headers only. If the
# production plugin ends up needing nothing more than this, the greeter's
# input path adds zero runtime dependencies to the login screen.

CFLAGS ?= -O2 -Wall -Wextra -std=c11
BINS := gpprobe virtgamepad mapsteam gpfwd

.PHONY: all clean test perms capture install-tmp map capture-raw
all: $(BINS)

gpprobe: gpprobe.c
	$(CC) $(CFLAGS) -o $@ $<

virtgamepad: virtgamepad.c
	$(CC) $(CFLAGS) -o $@ $<

mapsteam: mapsteam.c
	$(CC) $(CFLAGS) -o $@ $<

gpfwd: gpfwd.c
	$(CC) $(CFLAGS) -o $@ $<

# End-to-end check against a synthetic controller. Ordering matters: the
# probe must be watching before the pad starts emitting, hence --delay.
test: $(BINS)
	@echo "== starting probe =="
	@timeout 20 ./gpprobe --watch > /tmp/zephyr-probe.log 2>&1 & \
	sleep 1; \
	./virtgamepad --hold 2 --delay 4 --script; \
	wait; \
	echo "== normalized output =="; \
	sed -n '/watching for input/,$$p' /tmp/zephyr-probe.log

# Guided Steam Controller mapping -> steam-lizard-map.json
# (mapsteam: waits for a deliberate press; ignores stick noise on face buttons)
capture: mapsteam
	./capture-steam.sh

# Interactive JSON mapper (same as make capture).
map: mapsteam
	./mapsteam --out steam-lizard-map.json

# Old noisy stream for debugging firmware output.
capture-raw: gpprobe
	./gpprobe --capture 28de:1304 --keys-only

perms: gpprobe
	./gpprobe --perms

# The greeter user cannot traverse a 0700 home directory, so testing as that
# user requires the binaries somewhere world-readable:
#   make install-tmp && sudo -u sddm /tmp/gpprobe --perms
install-tmp: $(BINS)
	install -m 0755 gpprobe /tmp/gpprobe
	install -m 0755 mapsteam /tmp/mapsteam
	install -m 0755 capture-steam.sh /tmp/capture-steam.sh
	@echo "installed to /tmp; now run: sudo -u sddm /tmp/gpprobe --perms"

clean:
	rm -f $(BINS)
