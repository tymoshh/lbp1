#!/usr/bin/env bash
# Boot LittleBigPlanet BCES00611 (APP_VER 01.25) in RPCS3 as the PS3 oracle
# and collect data.  Note: task brief said BCES00141; verified with grep -a
# on PARAM.SFO.
#
# Usage:
#   run-lbp.sh [SECONDS]
#
# Environment:
#   MODE=vulkan|headless   default vulkan
#       vulkan   : `rpcs3 --no-gui` under Xvfb with the Vulkan renderer on
#                  Mesa lavapipe (software).  Enables F12 screenshots and
#                  Alt+C RSX (.rrc) captures via synthetic X11 key presses.
#       headless : `rpcs3 --headless` with the Null renderer (no X, no RSX
#                  output): fastest log-only oracle run (HLE/syscall/trace log,
#                  audio dump still produced by cellAudio).
#   DURATION=SECONDS       default 60 (same as positional arg)
#   BOOT=/path             default /disc/PS3_GAME/USRDIR/EBOOT.BIN
#                          (/disc or /disc/PS3_GAME also work)
#   OUT=/out               output directory (rw)
#   RPCS3_ORACLE_CONFIG=   config yml override (default: seeded template)
#   LOG_LEVEL=notice|trace default notice (Trace enables all channels, huge)
#   MIN_FREE_GB=10         abort before boot if $OUT has less free space
#   SHOT_TIMES="10 20 30"  seconds at which to press F12 (vulkan mode)
#   CAPTURE_TIMES="25"     seconds at which to press Alt+C (vulkan mode);
#                          emulation is resumed with Ctrl+P ~2s later because
#                          RPCS3 pauses the emulator to write an RSX capture
#   KEY_EVENTS="15:Return 20:x"
#                          optional timed xdotool key presses (vulkan mode) for
#                          deterministic pad input via RPCS3's default
#                          keyboard pad handler (Return=Start, x=Cross, ...)
#   NO_GRACEFUL=1          skip stop shortcut / graceful stop
#
# Outputs (in $OUT):
#   RPCS3.log                  full RPCS3 log (notice by default; all channels
#                              at Trace when LOG_LEVEL=trace)
#   config.effective.yml       effective config passed to RPCS3
#   rpcs3-stdout.log           stdout/stderr of the RPCS3 process
#   audio/*.wav                cellAudio dumps (32-bit float WAV; header
#                              finalized by this script if RPCS3 was killed)
#   screenshots/*.png          F12 screenshots (vulkan mode only)
#   captures/*.rrc.gz          Alt+C RSX captures (vulkan mode only)
set -euo pipefail

DURATION="${1:-${DURATION:-60}}"
case "$DURATION" in (*[!0-9]*|'') echo "ERROR: duration must be an integer number of seconds: '$DURATION'" >&2; exit 2;; esac

MODE="${MODE:-vulkan}"
BOOT="${BOOT:-/disc/PS3_GAME/USRDIR/EBOOT.BIN}"
OUT="${OUT:-/out}"
SEED_DIR="/usr/local/share/rpcs3-oracle/config"
CFG="${RPCS3_ORACLE_CONFIG:-$SEED_DIR/config.yml}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rpcs3"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/rpcs3"
SHOT_TIMES="${SHOT_TIMES:-10 20 30 45 60}"
CAPTURE_TIMES="${CAPTURE_TIMES:-25}"
KEY_EVENTS="${KEY_EVENTS:-}"
LOG_LEVEL="${LOG_LEVEL:-notice}"
MIN_FREE_GB="${MIN_FREE_GB:-10}"

case "$LOG_LEVEL" in
    notice|trace) ;;
    *) echo "ERROR: LOG_LEVEL must be 'notice' or 'trace' (got '$LOG_LEVEL')" >&2; exit 2;;
esac
case "$MIN_FREE_GB" in
    *[!0-9]*|'') echo "ERROR: MIN_FREE_GB must be an integer number of GB (got '$MIN_FREE_GB')" >&2; exit 2;;
esac

mkdir -p "$CONFIG_DIR/GuiConfigs" "$CACHE_DIR" "$OUT/audio" "$OUT/screenshots" "$OUT/captures"

# Guard against writing multi-GB logs/captures into a nearly full disk.
if ! free_kb=$(df -Pk "$OUT" 2>/dev/null | awk 'NR==2 {print $4}'); then
    free_kb=""
fi
case "$free_kb" in
    *[!0-9]*|'')
        echo "ERROR: could not determine free space on $OUT with df" >&2
        exit 1
        ;;
esac
free_gb=$((free_kb / 1024 / 1024))
if [ "$free_gb" -lt "$MIN_FREE_GB" ]; then
    echo "ERROR: not enough free space on $OUT: ${free_gb} GB free, need at least ${MIN_FREE_GB} GB (override with MIN_FREE_GB=...)" >&2
    exit 1
fi
echo "==> free space on $OUT: ${free_gb} GB (minimum ${MIN_FREE_GB} GB)"

if [ ! -f "$BOOT" ]; then
    echo "ERROR: boot target not found: $BOOT" >&2
    echo "Mount the extracted disc read-only at /disc (expects PS3_GAME/USRDIR/EBOOT.BIN, PS3_DISC.SFB)." >&2
    exit 2
fi
if [ ! -f "$CFG" ]; then
    echo "ERROR: oracle config not found: $CFG" >&2
    exit 2
fi

# Generate the effective config: the checked-in template has Log: ".*": Trace
# ("Log: all").  By default LOG_LEVEL=notice strips that top-level Log block so
# the shipped default does not write GBs; LOG_LEVEL=trace uses the template as
# written (all channels at Trace).
EFFECTIVE_CFG="$OUT/config.effective.yml"
if [ "$LOG_LEVEL" = "trace" ]; then
    cp -f "$CFG" "$EFFECTIVE_CFG"
else
    awk '
        /^Log:[[:space:]]*(#.*)?$/ { skip=1; next }
        skip && /^[^[:space:]#]/ { skip=0 }
        !skip { print }
    ' "$CFG" > "$EFFECTIVE_CFG"
fi
if [ ! -s "$EFFECTIVE_CFG" ]; then
    echo "ERROR: failed to generate effective config $EFFECTIVE_CFG from $CFG" >&2
    exit 1
fi
if [ "$LOG_LEVEL" = "notice" ] && grep -Eq '^Log:' "$EFFECTIVE_CFG"; then
    echo "ERROR: failed to strip Log block from effective config $EFFECTIVE_CFG" >&2
    exit 1
fi

# Seed persistent config files into the config volume only if missing, so user
# edits in lbp1-rpcs3-config survive.
[ -f "$CONFIG_DIR/vfs.yml" ] || cp "$SEED_DIR/vfs.yml" "$CONFIG_DIR/vfs.yml"
[ -f "$CONFIG_DIR/GuiConfigs/CurrentSettings.ini" ] || \
    cp "$SEED_DIR/GuiConfigs/CurrentSettings.ini" "$CONFIG_DIR/GuiConfigs/CurrentSettings.ini"

if [ ! -f "$CONFIG_DIR/dev_flash/vsh/etc/version.txt" ]; then
    echo "WARNING: no firmware found in $CONFIG_DIR/dev_flash; run install-firmware.sh first." >&2
fi

# Finalize a WAV header that RPCS3 did not close (SIGTERM/SIGKILL) by filling
# the RIFF/data/fact sizes.  Format: 56-byte header + f32le interleaved data.
fix_wav_header() {
    local f="$1" size riff data ch block samples cur
    [ -f "$f" ] || return 0
    size=$(stat -c %s "$f")
    [ "$size" -gt 56 ] || return 0
    cur=$(od -An -tu4 -j4 -N4 "$f" | tr -d ' ')
    [ "$cur" = "0" ] || return 0
    data=$((size - 56))
    riff=$((size - 8))
    ch=$(od -An -tu2 -j22 -N2 "$f" | tr -d ' ')
    [ -n "$ch" ] && [ "$ch" -gt 0 ] 2>/dev/null || ch=2
    block=$((ch * 4))
    samples=$((data / block))
    write_u32() {
        local v="$1" off="$2" file="$3"
        printf "\\$(printf '%03o' $((v & 255)))\\$(printf '%03o' $(((v >> 8) & 255)))\\$(printf '%03o' $(((v >> 16) & 255)))\\$(printf '%03o' $(((v >> 24) & 255)))" \
            | dd of="$file" bs=1 seek="$off" conv=notrunc status=none
    }
    write_u32 "$riff" 4 "$f"
    write_u32 "$samples" 44 "$f"
    write_u32 "$data" 52 "$f"
    echo "    finalized WAV header: $(basename "$f") (${ch}ch, ${samples} samples, ${data} bytes)"
}

START_EPOCH=$(date +%s)
RUN_STAMP=$(date +%Y%m%d_%H%M%S)
XVFB_PID=""
RPCS3_PID=""
DISPLAY_NUM=""
LOG_MARKER=""

cleanup() {
    [ -n "${RPCS3_PID:-}" ] && kill -0 "$RPCS3_PID" 2>/dev/null && kill -KILL "$RPCS3_PID" 2>/dev/null || true
    [ -n "${XVFB_PID:-}" ] && kill -0 "$XVFB_PID" 2>/dev/null && kill -TERM "$XVFB_PID" 2>/dev/null || true
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Start RPCS3
# ---------------------------------------------------------------------------
echo "==> mode=$MODE duration=${DURATION}s boot=$BOOT"
echo "==> RPCS3 log: $CACHE_DIR/RPCS3.log -> $OUT/RPCS3.log"
echo "==> oracle config: $CFG (LOG_LEVEL=$LOG_LEVEL -> $EFFECTIVE_CFG)"

if [ "$MODE" = "vulkan" ]; then
    # Pick a free X display for Xvfb.
    for n in $(seq 90 130); do
        if [ ! -e "/tmp/.X11-unix/X$n" ] && [ ! -e "/tmp/.X$n-lock" ]; then DISPLAY_NUM="$n"; break; fi
    done
    [ -n "$DISPLAY_NUM" ] || { echo "ERROR: no free X display number" >&2; exit 1; }
    echo "==> starting Xvfb :$DISPLAY_NUM (1280x720x24)"
    Xvfb ":$DISPLAY_NUM" -screen 0 1280x720x24 -nolisten tcp -ac > "$OUT/xvfb.log" 2>&1 &
    XVFB_PID=$!
    export DISPLAY=":$DISPLAY_NUM"
    for _ in $(seq 1 50); do
        xdpyinfo >/dev/null 2>&1 && break
        sleep 0.1
    done
    xdpyinfo >/dev/null 2>&1 || { echo "ERROR: Xvfb failed to start; see $OUT/xvfb.log" >&2; exit 1; }

    rpcs3 --no-gui --fullscreen --game-screen 0 --config "$EFFECTIVE_CFG" "$BOOT" \
        > "$OUT/rpcs3-stdout.log" 2>&1 &
    RPCS3_PID=$!
else
    rpcs3 --headless --config "$EFFECTIVE_CFG" "$BOOT" \
        > "$OUT/rpcs3-stdout.log" 2>&1 &
    RPCS3_PID=$!
fi
echo "==> rpcs3 pid=$RPCS3_PID"

# ---------------------------------------------------------------------------
# Helpers for vulkan-mode hotkeys (screenshots / RSX capture / stop)
# ---------------------------------------------------------------------------
WIN=""
find_window() {
    [ -n "$DISPLAY" ] || return 1
    # Qt game window has _NET_WM_PID = rpcs3 PID; fall back to any mapped window.
    WIN="$(xdotool search --onlyvisible --pid "$RPCS3_PID" 2>/dev/null | head -n 1 || true)"
    if [ -z "$WIN" ]; then
        WIN="$(xdotool search --onlyvisible --class 'rpcs3|RPCS3' 2>/dev/null | head -n 1 || true)"
    fi
    [ -n "$WIN" ]
}

send_key() {
    local key="$1"
    [ "$MODE" = "vulkan" ] || return 0
    if [ -z "$WIN" ] || ! xdotool getwindowgeometry "$WIN" >/dev/null 2>&1; then
        find_window || return 0
    fi
    # XTEST goes to the focused window; --window uses XSendEvent (Qt may
    # ignore synthetic events, so try focus+XTEST first, then --window).
    xdotool windowfocus --sync "$WIN" 2>/dev/null || true
    xdotool key --clearmodifiers "$key" 2>/dev/null || \
        xdotool key --clearmodifiers --window "$WIN" "$key" 2>/dev/null || true
    echo "    [$(($(date +%s) - START_EPOCH))s] hotkey $key -> window ${WIN:-?}"
}

# NOTE: connecting to the GDB server pauses emulation, and sending RSP `k`
# from a running game in --headless was found to race with Emu.Pause()
# ("concurrent access"); headless runs are therefore stopped with SIGTERM and
# the WAV header is patched afterwards.  In --no-gui mode the Ctrl+Shift+Q
# shortcut performs a real graceful shutdown (verified exit code 0).

# ---------------------------------------------------------------------------
# Timed loop: fire scheduled hotkeys, watch for early exit / timeout
# ---------------------------------------------------------------------------
declare -A DONE_SHOT=() DONE_CAP=() DONE_KEY=()
PENDING_RESUME=0

while kill -0 "$RPCS3_PID" 2>/dev/null; do
    now=$(($(date +%s) - START_EPOCH))
    if [ "$now" -ge "$DURATION" ]; then break; fi

    if [ "$MODE" = "vulkan" ]; then
        for t in $SHOT_TIMES; do
            case "$t" in (*[!0-9]*|'') continue;; esac
            if [ "$now" -ge "$t" ] && [ -z "${DONE_SHOT[$t]:-}" ]; then
                if find_window; then
                    send_key F12
                    DONE_SHOT[$t]=1
                fi
            fi
        done
        for t in $CAPTURE_TIMES; do
            case "$t" in (*[!0-9]*|'') continue;; esac
            if [ "$now" -ge "$t" ] && [ -z "${DONE_CAP[$t]:-}" ]; then
                if find_window; then
                    send_key alt+c
                    DONE_CAP[$t]=1
                    PENDING_RESUME=$((now + 2))
                fi
            fi
        done
        if [ "$PENDING_RESUME" -gt 0 ] && [ "$now" -ge "$PENDING_RESUME" ]; then
            # RPCS3 pauses emulation while saving an RSX capture; resume it.
            if find_window; then
                echo "    [${now}s] resuming emulation after RSX capture (Ctrl+P)"
                send_key ctrl+p
            fi
            PENDING_RESUME=0
        fi
        for ev in $KEY_EVENTS; do
            et="${ev%%:*}"; ekey="${ev#*:}"
            case "$et" in (*[!0-9]*|'') continue;; esac
            [ "$et" != "$ev" ] || continue
            if [ "$now" -ge "$et" ] && [ -z "${DONE_KEY[$ev]:-}" ]; then
                if find_window; then
                    echo "    [${now}s] injecting pad key '$ekey' (event $ev)"
                    send_key "$ekey"
                    DONE_KEY[$ev]=1
                fi
            fi
        done
    fi
    sleep 0.25
done

if kill -0 "$RPCS3_PID" 2>/dev/null; then
    echo "==> duration reached (${DURATION}s), stopping RPCS3"
else
    echo "==> RPCS3 exited early after $(($(date +%s) - START_EPOCH))s"
fi

# ---------------------------------------------------------------------------
# Graceful stop: shortcut Ctrl+Shift+Q in vulkan mode, GDB kill in headless,
# then SIGTERM/SIGKILL fallback.  Graceful stop flushes logs and audio header.
# ---------------------------------------------------------------------------
if kill -0 "$RPCS3_PID" 2>/dev/null; then
    if [ "${NO_GRACEFUL:-0}" != "1" ]; then
        stopped=0
        if [ "$MODE" = "vulkan" ] && grep -qs '^game_window_stop=' "$CONFIG_DIR/GuiConfigs/CurrentSettings.ini"; then
            echo "==> requesting graceful shutdown (Ctrl+Shift+Q shortcut)"
            if find_window; then
                xdotool windowfocus --sync "$WIN" 2>/dev/null || true
                xdotool key --clearmodifiers ctrl+shift+q 2>/dev/null || true
            fi
            for _ in $(seq 1 80); do
                kill -0 "$RPCS3_PID" 2>/dev/null || { stopped=1; break; }
                sleep 0.25
            done
        fi
        [ "$stopped" = "1" ] && echo "==> RPCS3 stopped gracefully"
    fi
fi
if kill -0 "$RPCS3_PID" 2>/dev/null; then
    echo "==> sending SIGTERM"
    kill -TERM "$RPCS3_PID" 2>/dev/null || true
    for _ in $(seq 1 20); do
        kill -0 "$RPCS3_PID" 2>/dev/null || break
        sleep 0.25
    done
fi
if kill -0 "$RPCS3_PID" 2>/dev/null; then
    echo "==> sending SIGKILL"
    kill -KILL "$RPCS3_PID" 2>/dev/null || true
fi
RC=0
wait "$RPCS3_PID" 2>/dev/null || RC=$?
stop_watch=$(( $(date +%s) - START_EPOCH ))
echo "==> rpcs3 exit code: ${RC:-?} (wall ${stop_watch}s)"

# ---------------------------------------------------------------------------
# Collect outputs
# ---------------------------------------------------------------------------
sleep 0.5  # let the log writer / screenshot threads finish writing
if [ -f "$CACHE_DIR/RPCS3.log" ]; then
    cp -f "$CACHE_DIR/RPCS3.log" "$OUT/RPCS3.log"
    echo "==> copied log: $OUT/RPCS3.log ($(wc -l < "$OUT/RPCS3.log") lines, $(du -h "$OUT/RPCS3.log" | cut -f1))"
else
    echo "WARNING: $CACHE_DIR/RPCS3.log was not created" >&2
fi
[ -f "$CACHE_DIR/TTY.log" ] && cp -f "$CACHE_DIR/TTY.log" "$OUT/TTY.log" || true

# Audio dumps (RPCS3 writes ~/.cache/rpcs3/audio_<TITLEID>_<time>.wav)
shopt -s nullglob
for wav in "$CACHE_DIR"/audio_*.wav; do
    if [ "$(stat -c %Y "$wav")" -ge "$((START_EPOCH - 2))" ]; then
        dst="$OUT/audio/$(basename "$wav")"
        cp -f "$wav" "$dst"
        fix_wav_header "$dst"
    fi
done
shopt -u nullglob

# Screenshots (RPCS3 writes ~/.config/rpcs3/screenshots/<TID>/*.png)
if [ -d "$CONFIG_DIR/screenshots" ]; then
    find "$CONFIG_DIR/screenshots" -type f -name '*.png' -newermt "@$((START_EPOCH - 2))" \
        -exec cp -f {} "$OUT/screenshots/" \; 2>/dev/null || true
fi
# RSX captures (~/.config/rpcs3/captures/<TID>_<time>_capture.rrc.gz)
if [ -d "$CONFIG_DIR/captures" ]; then
    find "$CONFIG_DIR/captures" -type f \( -name '*.rrc.gz' -o -name '*.rrc' \) -newermt "@$((START_EPOCH - 2))" \
        -exec cp -f {} "$OUT/captures/" \; 2>/dev/null || true
fi

n_shots=$(find "$OUT/screenshots" -type f -name '*.png' -newermt "@$((START_EPOCH - 2))" 2>/dev/null | wc -l)
n_caps=$(find "$OUT/captures" -type f -newermt "@$((START_EPOCH - 2))" 2>/dev/null | wc -l)
n_wavs=$(find "$OUT/audio" -type f -name '*.wav' -newermt "@$((START_EPOCH - 2))" 2>/dev/null | wc -l)
echo "==> captured: log=$( [ -f "$OUT/RPCS3.log" ] && echo yes || echo no) audio=$n_wavs screenshots=$n_shots rsx_captures=$n_caps log_level=$LOG_LEVEL"

if [ -f "$OUT/RPCS3.log" ]; then
    echo "==> log summary:"
    grep -a -m1 -E 'Firmware version|Missing Firmware' "$OUT/RPCS3.log" | sed 's/^/    /' || true
    grep -a -m1 -E 'Serial:' "$OUT/RPCS3.log" | sed 's/^/    /' || true
    grep -a -m1 -E 'Title:' "$OUT/RPCS3.log" | sed 's/^/    /' || true
    awk '{ if ($0 ~ /^·E /) e++; if ($0 ~ /^·T /) t++; if ($0 ~ /^·F /) f++ } END { printf "    errors=%d todos/traces=%d fatal=%d lines=%d\n", e+0, t+0, f+0, NR }' "$OUT/RPCS3.log"
fi

# Leave the window alive if not stopped
exit 0
