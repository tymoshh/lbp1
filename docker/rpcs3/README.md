# lbp1:rpcs3 — headless RPCS3 PS3 "ground truth" oracle

Image `lbp1:rpcs3` packages the official RPCS3 Linux AppImage (pinned release
`0.0.44-20769`, build tag `build-33afa21ffc9df88724b54fe610661dff569353ef`)
so LittleBigPlanet **BCES00611 (APP_VER 01.25)** can be booted headlessly and
used to capture PS3 behavioural oracle data: full logs, screenshots, RSX
captures (`.rrc.gz`), cellAudio dumps, and GDB/RSP access to guest
memory/registers.

Note: task brief said `BCES00141`; verified with `grep -a` on
`lbp1disc/PS3_GAME/PARAM.SFO`: `TITLE_ID=BCES00611`, `APP_VER=01.25`,
`VERSION=01.01`, `PS3_SYSTEM_VER=03.1500`. All scripts are title-agnostic.

No game data, firmware, keys or ISOs are baked into the image. Build context
is this directory (`docker/rpcs3/`) only; the image is GPL-2.0 because it
contains the unmodified RPCS3 AppImage extraction.

## Quick start

```bash
# build (from the repo's docker/ directory; context is docker/rpcs3 only)
docker build -t lbp1:rpcs3 rpcs3

# self-check (no /disc, firmware or GPU needed)
docker run --rm lbp1:rpcs3 smoke.sh
```

The real orchestration lives in `docker/compose.yml` (service `rpcs3`,
profile `oracle`). It uses the same layout as the commands below:

| Container path | Source | Contents |
|---|---|---|
| `/disc` | bind, ro | local untracked `lbp1disc/` directory (disc dump: `PS3_GAME/`, `PS3_UPDATE/PS3UPDAT.PUP`, `PS3_DISC.SFB`) |
| `/iso/lbp1.iso` | bind, ro | optional local untracked `lbp1.iso` (not needed when `/disc` is mounted) |
| `/work` | bind, rw | repo working tree (compose; the oracle scripts do not require it) |
| `/out` | bind, rw | host `out/` directory: logs, audio, screenshots, captures |
| `/config` | named volume **`lbp1-rpcs3-config`** | RPCS3 config + firmware + caches + in-run outputs |

Compose sets `HOME=/tmp`, `XDG_CONFIG_HOME=/config`, `XDG_CACHE_HOME=/config`.
RPCS3 therefore uses `/config/rpcs3/` for **both** config and cache/logs:
`config.yml`, `vfs.yml`, `dev_flash/`, `dev_hdd0/`, `RPCS3.log`,
`cache/`, `audio_*.wav`, `screenshots/`, `captures/`. This is the only named
volume used (`lbp1-rpcs3-config`); `/out` is the only writable bind mount.
The image runs as non-root user `dev` (UID/GID build args, default
1000:1000; `docker build --build-arg UID=$(id -u) --build-arg GID=$(id -g) ...`).
Standalone without the compose env, the scripts fall back to
`$HOME/.config/rpcs3` / `$HOME/.cache/rpcs3` (the image's `dev` home is
`/var/lib/dev`).

Recommended flags for the game container (mirrors compose; no port published
by default):

```bash
# /path/to/lbp1disc = the local untracked lbp1disc/ directory (repo working tree)
# /path/to/out      = local out/ directory (created before docker run)
docker run --rm \
  -v /path/to/lbp1disc:/disc:ro \
  -v /path/to/out:/out \
  -v lbp1-rpcs3-config:/config \
  -e HOME=/tmp \
  -e XDG_CONFIG_HOME=/config \
  -e XDG_CACHE_HOME=/config \
  --ulimit memlock=-1:-1 \
  lbp1:rpcs3 /usr/local/bin/run-lbp.sh 60
```

`--ulimit memlock=-1:-1` is strongly recommended: without it RPCS3 logs
`Failed to set RLIMIT_MEMLOCK size to 2 GiB` and later
`VM: Failed to lock sudo memory ... Consider increasing your system limits`
for each `sys_mmapper` allocation (it still boots, but warns constantly).
Verified that `--ulimit memlock=-1:-1` removes the RLIMIT warning.

### Opt-in GDB/RSP port

The template enables the RPCS3 GDB/RSP server at `0.0.0.0:2345` inside the
container so it can be reached **only if you explicitly publish it**.

> **WARNING: RPCS3's GDB/RSP server is UNAUTHENTICATED** (no password, no TLS;
> it exposes guest memory, registers and execution control). Do not expose it
> beyond a trusted host/network. If you need it, publish it on loopback only:

```bash
docker run --rm \
  -v /path/to/lbp1disc:/disc:ro \
  -v /path/to/out:/out \
  -v lbp1-rpcs3-config:/config \
  -e HOME=/tmp \
  -e XDG_CONFIG_HOME=/config \
  -e XDG_CACHE_HOME=/config \
  -p 127.0.0.1:2345:2345 \
  lbp1:rpcs3 /usr/local/bin/run-lbp.sh 60
```

Do **not** publish the port on all host interfaces (never omit the
`127.0.0.1:` loopback bind). Never publish it on an untrusted network.

## Files in `docker/rpcs3/`

| File | Purpose |
|---|---|
| `Dockerfile` | multi-stage: fetch+verify+extract official AppImage, then Ubuntu 24.04 runtime |
| `rpcs3-wrapper.sh` | `/usr/local/bin/rpcs3` → `/opt/rpcs3/AppRun` (extracted AppImage, no FUSE) |
| `smoke.sh` | `/usr/local/bin/smoke.sh` self-check (user, version/help, software Vulkan, Xvfb+xdotool, templates) |
| `install-firmware.sh` | `/usr/local/bin/install-firmware.sh [PUP]` → installs PUP into the config volume's `dev_flash` via `timeout ${FW_TIMEOUT:-600} rpcs3 --headless --installfw` |
| `run-lbp.sh` | `/usr/local/bin/run-lbp.sh [SECONDS]` → boots disc headlessly (`MODE=vulkan` under Xvfb or `MODE=headless`), collects `/out` artifacts |
| `dev-flash-path.sh` | `/usr/local/bin/dev-flash-path.sh` → prints the `dev_flash` path (host volume path via docker CLI or container path) |
| `config/config.yml` | oracle config seed (passed via `--config`; partial YAML, comments document each non-default key) |
| `config/vfs.yml` | VFS mapping seed (copied into config volume if missing) |
| `config/GuiConfigs/CurrentSettings.ini` | GUI settings seed for `--no-gui` (shortcuts incl. custom stop hotkey, no welcome dialog) |
| `config/asound.conf` | ALSA null default PCM copied to `/etc/asound.conf` so Cubeb opens without a sound device and audio dumping works |
| `ORACLE-TODO.md` | companion note (not copied into the image): changes needed in `ps3recomp`'s `rpcs3_oracle` tooling for `build_diff_test.sh` on x86-64 |

### Config template overrides (in `config/config.yml`)

RPCS3 decodes only the keys present; everything else keeps its built-in
default. Non-default (or oracle-critical) keys:

- `Core/PPU Decoder: Recompiler (LLVM)`, `SPU Decoder: Recompiler (LLVM)` —
  defaults, pinned for reproducibility. Override SPU Decoder to
  `Interpreter (static)` for a slow interpreter oracle run.
- `Video/Renderer: Vulkan` — used by `--no-gui`. `--headless` forces it to
  Null in `fixup_settings()` (RPCS3 only supports Null headless).
- `Video/Resolution: 1280x720`, `Aspect ratio: 16:9`, `Frame limit: Auto`,
  `VSync Mode: Disabled` — pinned/default 720p, no synthetic vsync throttling.
- `Video/Shader Mode: Async Recompiler (multi-threaded)` — **non-default and
  required for lavapipe** (default `Async Recompiler with Shader Interpreter`
  preloads all interpreter pipeline variants synchronously in
  `VKGSRender::on_init()` on the RSX thread; under Mesa lavapipe this blocks
  PPU start for >80 s). `Shader Compiler Threads: 4` (non-default, default
  0=auto=12) leaves CPU for PPU/SPU/lavapipe.
- `Vulkan/Adapter` is omitted → auto-selects the first adapter
  (`llvmpipe (LLVM 20.1.2, 256 bits)` in this image).
- `Audio/Renderer: Cubeb` (default), `Audio/Dump to file: true` (non-default),
  `Music Handler: "Null"` (non-default; default Qt), `Audio Provider:
  CellAudio` **(default)**, `Audio Format: Stereo` **(default)**. With
  `/etc/asound.conf` (ALSA null PCM), Cubeb opens without a sound card and
  pulls the ring buffer; `Renderer: Null` never calls the write callback and
  produces **empty** WAVs.
- `Input/Output/Keyboard: "Null"`, `Mouse: "Null"` (non-default; default
  Basic), `Camera: "Null"` — no host input devices; pad input still uses
  RPCS3's separate keyboard pad handler (see Input below).
- `System/Language: English (US)`, `License Area: SCEA` (defaults, explicit).
- `Net/Internet enabled: Disconnected`, `PSN status: Disconnected`,
  `UPNP Enabled: false` — no network/PSN; no auto-update path exists in
  `--headless`/`--no-gui` (the updater is GUI main-window only).
- `Miscellaneous/Exit RPCS3 when process finishes: true` (non-default),
  `Start games in fullscreen mode: true` (default; in `--no-gui` matches the
  1280x720 Xvfb screen), `Automatically start games after boot: true` (default),
  `Pause Emulation During Home Menu: false` **(default)**.
- `Miscellaneous/GDB Server: 0.0.0.0:2345` — default is `127.0.0.1:2345`;
  `0.0.0.0` is needed inside container networking if you explicitly publish
  the port. Empty disables; non-IPv4 string is a Unix socket path.
  **WARNING: unauthenticated** — see "Opt-in GDB/RSP port" above; publish
  only as `-p 127.0.0.1:2345:2345` on a trusted host. Verified working (see
  GDB below).
- `Miscellaneous/Show capture hints`, `Show PPU compilation hint`,
  `Show shader compilation hint`, `Show trophy/RPCN popups`,
  `Show autosave/autoload hint`, `Show pressure/analog/mouse-keyboard hints`,
  `Show fatal error hints`: all `false` (mostly non-default) so overlays do
  not pollute screenshots and no GUI prompt state affects the game.
- `Miscellaneous/Silence All Logs: false`.
- `Log/".*": Trace` — **non-default**: RPCS3 treats channel keys containing
  regex metacharacters as regexes (`util/logs.cpp set_level`), so this enables
  every log channel at Trace (HLE calls/NIDs, syscalls, unimplemented TODOs,
  RSX, PPU/SPU, GDB, shortcuts, ...). Default is Notice.
  **`run-lbp.sh` defaults to `LOG_LEVEL=notice` and strips this top-level
  `Log:` block from the effective config it passes**, so the shipped default
  does not write GBs; set `LOG_LEVEL=trace` to keep all channels at Trace.
  Invoking `rpcs3 --config` directly with the template uses Trace as written.
  **Size warning:** with `LOG_LEVEL=trace` measured ~660 MB / 30 s in
  `--headless` and ~2.1 GB / 85 s in `--no-gui` Vulkan on this host. Default
  `LOG_LEVEL=notice` measured **1,081,130 bytes / 9,409 lines** (1.08 MB) in
  the final 30 s cold-cache headless run (954,673 bytes / 8,417 lines on
  another run).

`vfs.yml` mirrors RPCS3's defaults with `$(EmulatorDir)` =
`$XDG_CONFIG_HOME/rpcs3/` (`/config/rpcs3/` under compose), so `dev_flash` is
at `/config/rpcs3/dev_flash`. The disc is not mapped there: booting
`/disc/PS3_GAME/USRDIR/EBOOT.BIN` makes RPCS3 find `PS3_DISC.SFB` and mount
`/disc` as `/dev_bdvd` automatically (verified in log: `/dev_bdvd/PS3_GAME/...`
opens resolve to the read-only mount).

`run-lbp.sh` writes the effective config it actually uses to
`/out/config.effective.yml` (template with the `Log:` block stripped when
`LOG_LEVEL=notice`, copied as-is when `LOG_LEVEL=trace`).

## Firmware (`install-firmware.sh`)

```bash
docker run --rm \
  -v /path/to/lbp1disc:/disc:ro \
  -v lbp1-rpcs3-config:/config \
  -e HOME=/tmp \
  -e XDG_CONFIG_HOME=/config \
  -e XDG_CACHE_HOME=/config \
  lbp1:rpcs3 /usr/local/bin/install-firmware.sh
```

- Installs `/disc/PS3_UPDATE/PS3UPDAT.PUP` (or `$1`) with
  `timeout "${FW_TIMEOUT:-600}" rpcs3 --headless --installfw` into
  `/config/rpcs3/dev_flash` (the persistent `lbp1-rpcs3-config` volume).
  Never run at image build time; no firmware is in the image.
- `FW_TIMEOUT` (default 600 s) bounds the installer; exit code 124 prints an
  explicit timeout error with the partial `dev_flash` path (tested with
  `FW_TIMEOUT=1` → rc 124 + message). Failure of `mkdir`/seed `cp`/PUP `stat`
  and missing/empty `version.txt` or `liblv2.sprx` are checked explicitly.
- Tested with the user's own disc PUP (268,435,456 bytes):
  - **Firmware version: `3.15`** (`vsh/etc/version.txt` starts
    `release:03.1500:build:38031,20091206:tetsu@tetsu-linux18.rd`), 996
    files, 170 MB, `sys/external/liblv2.sprx` present.
  - This is the old Dec-2009 firmware shipped on the LBP1 disc (matches
    PARAM.SFO `PS3_SYSTEM_VER=03.1500`). RPCS3 boots the game with it, but it
    is far older than 4.93; if a later title/revision needs newer modules,
    pass a newer official PUP to `install-firmware.sh <path>` yourself (no new
    PUP was downloaded or baked in).
  - Quirk: `rpcs3 --headless --installfw` completes the installation, then
    **aborts with SIGABRT/exit 134 during headless teardown** (`fixed_typemap`
    assertion). The script treats success as presence of a non-empty
    `dev_flash/vsh/etc/version.txt` plus `dev_flash/sys/external/liblv2.sprx`,
    not the exit code; the install is complete despite the teardown abort.
  - Headless fatal errors in RPCS3 call `std::abort()` (exit 134) rather than
    returning a clean status; scripts account for this.

### Exposing `dev_flash` to other containers (`PS3_DEV_FLASH`)

`ps3recomp` looks for the extracted firmware via `PS3_DEV_FLASH`
(`sys_fs.c`: `/dev_flash/...` → `$PS3_DEV_FLASH/...`). With the compose
layout (`lbp1-rpcs3-config:/config` and `XDG_CONFIG_HOME=/config`), the
firmware is at `/config/rpcs3/dev_flash` inside the volume (volume-relative
path `rpcs3/dev_flash`). The compose services `wine-runner` and `linux-vk`
already use `PS3_DEV_FLASH=/config/rpcs3/dev_flash` with the same volume
mounted at `/config`.

Portable way to expose it read-only to another container (tested):

```bash
docker run --rm -v lbp1-rpcs3-config:/config:ro \
  -e PS3_DEV_FLASH=/config/rpcs3/dev_flash <other-image> <cmd>
```

`dev-flash-path.sh` prints the path:
- inside the container under compose env: `/config/rpcs3/dev_flash`
  (standalone image env: `$XDG_CONFIG_HOME/rpcs3/dev_flash`);
- on the host with docker CLI: `docker volume inspect -f '{{.Mountpoint}}'
  lbp1-rpcs3-config` + `/rpcs3/dev_flash` (falls back to `<mp>/dev_flash` for a
  volume populated by a standalone layout).
Prefer the named-volume read-only mount above over bind-mounting the host
path (SELinux/rootless/portability).

## `run-lbp.sh`

```bash
run-lbp.sh [SECONDS]        # default 60; env DURATION=...
```

Environment: `MODE=vulkan|headless` (default `vulkan`), `BOOT` (default
`/disc/PS3_GAME/USRDIR/EBOOT.BIN`; `/disc` or `/disc/PS3_GAME` also work via
`GetElfPathFromDir`), `OUT=/out`, `RPCS3_ORACLE_CONFIG=<config yml>`,
`LOG_LEVEL=notice|trace` (default `notice`), `MIN_FREE_GB=10` (guard),
`SHOT_TIMES="10 20 30 45 60"` (F12), `CAPTURE_TIMES="25"` (Alt+C),
`KEY_EVENTS="40:Return"` (timed pad keys, vulkan mode), `NO_GRACEFUL=1`.

- **Disk-space guard:** before boot it checks `df` free space on `$OUT` and
  aborts non-zero if < `MIN_FREE_GB` (default 10 GB, env override). Tested:
  with `MIN_FREE_GB=999999` it exits 1 with
  `ERROR: not enough free space on /out: 84 GB free, need at least 999999 GB`.
  On this host a normal run prints `==> free space on /out: 84 GB (minimum
  10 GB)`.
- **Log level:** `LOG_LEVEL=notice` (default) generates
  `$OUT/config.effective.yml` from the template with the top-level `Log:`
  block stripped (RPCS3 defaults to Notice per channel), keeping runs small.
  `LOG_LEVEL=trace` uses the template as-is (`Log: ".*": Trace`).
- `MODE=vulkan` (default): starts a private `Xvfb :<free>` (1280x720x24),
  runs `rpcs3 --no-gui --fullscreen --game-screen 0 --config <effective>
  <boot>`. The Qt game window (`gs_frame`, fullscreen) is found with `xdotool`
  and receives synthetic key events; at the scheduled times run-lbp presses:
  - **F12** → RPCS3 screenshot (`/config/rpcs3/screenshots/<SERIAL>/<SERIAL>_screenshot_<time>.png`);
  - **Alt+C** → RPCS3 RSX capture (`/config/rpcs3/captures/<SERIAL>_<time>_capture.rrc.gz`);
    **capture pauses emulation**, so run-lbp sends **Ctrl+P** ~2 s later to
    resume (verified log: `Emulation is being paused...` then
    `Emulation has been resumed!`);
  - `KEY_EVENTS` keys → default keyboard pad handler (see Input);
  - **Ctrl+Shift+Q** (custom shortcut seeded in `CurrentSettings.ini`) →
    `Emu.GracefulShutdown()`; `Exit RPCS3 when process finishes: true` makes
    RPCS3 exit cleanly. Verified exit code 0 (with fallback SIGTERM/SIGKILL
    if it does not stop within 20 s).
- `MODE=headless`: `rpcs3 --headless --config <effective> <boot>`, no X
  server, RPCS3 forces Video Renderer = Null. Produces logs + audio dump, no
  RSX output (no screenshots/captures possible). Stops with SIGTERM
  (exit 143); `run-lbp.sh` patches the audio WAV header if RPCS3 did not
  close it.
- Outputs in `/out`: `RPCS3.log` (copied from `/config/rpcs3/RPCS3.log`),
  `config.effective.yml`, `rpcs3-stdout.log`, `TTY.log`, `xvfb.log`,
  `audio/*.wav`, `screenshots/*.png`, `captures/*.rrc.gz`.
- Seeding: `vfs.yml` and `GuiConfigs/CurrentSettings.ini` are copied from
  `/usr/local/share/rpcs3-oracle/config/` into the config volume only if
  absent; `config.yml` is passed with `--config` (via the generated
  effective copy) and never overwrites the volume's config.
- Runs the game unmodified; a cold cache pays PPU/SPU LLVM compilation on the
  first run. After the cache volume has the objects, boot to the intro video
  is ~11–13 s on this 12-core host; a cold first headless run did not finish
  PPU compilation within 60 s (the next run was fast). Allow a few minutes
  for the first boot or do a warm-up run.

### Permissions / named volume

`/config` and `/config/rpcs3` exist in the image owned by the built UID/GID
(default 1000:1000) with mode **0755** (no 1777 world-writable directories;
`/var/lib/dev/.config/rpcs3` and `/var/lib/dev/.cache/rpcs3` are also 0755
owned by that UID). Docker initialises a fresh `lbp1-rpcs3-config` volume from
the image's `/config`, so UID 1000 can write immediately. Verified with
`-u 1000:1000 -v <new volume>:/config -e XDG_CONFIG_HOME=/config -e
XDG_CACHE_HOME=/config`: `/config` and `/config/rpcs3` came up `dev:dev`
drwxr-xr-x and a write probe succeeded. If the host UID differs, build with
`--build-arg UID=... --build-arg GID=...` before the volume is first created
(or fix ownership of an existing volume once).

### Boot results (real measurements, 12 cores / 30 GB RAM, no GPU)

Mounted disc facts first: `PARAM.SFO` says **TITLE_ID `BCES00611`**,
TITLE `LittleBigPlanet`, `APP_VER 01.25`, `VERSION 01.01`,
`PS3_SYSTEM_VER 03.1500` (task brief said BCES00141; verified with
`grep -a` on PARAM.SFO). RPCS3 logs `Serial: BCES00611` and cache/output
paths use BCES00611; scripts are title-agnostic.

- **Review/final 30 s `MODE=headless` run** (compose layout, fresh temp
  volume with firmware 3.15, `LOG_LEVEL=notice`, cold cache): `Title:
  LittleBigPlanet™`, `Firmware version: 3.15`; log `RPCS3.log` **1,081,130
  bytes / 9,409 lines**; `config.effective.yml` 6,631 bytes;
  `audio/*.wav` 0 bytes (30 s cold cache
  was still in PPU LLVM precompilation; warm-cache runs below reach cellAudio
  and write MBs). Contrast: earlier `LOG_LEVEL=trace` 30 s headless run
  produced 660 MB / 5.6M lines. This proves the default notice level avoids
  GB logs.
- **Headless (Null renderer), trace template, 30 s** (warm cache):
  `Firmware version: 3.15`, `Title: LittleBigPlanet™`, SPU runtime built
  2739 functions at 5.7 s, RSX context created 6.3 s (Null), `cellAudioInit()`
  10.85 s, opens `/dev_bdvd/PS3_GAME/USRDIR/gamedata/videos/lbpintro.bik`
  (119 MB) at 11.0 s, Bink audio/Bink IO/FMOD threads start, game runs.
  Log with `LOG_LEVEL=trace`: 5.6M lines / 660 MB in 30 s. Audio: 3.9 MB
  silence + 13.5 MB with real samples (tail RMS 0.029, 248k nonzero samples).
- **`--no-gui` Vulkan (lavapipe) under Xvfb, 85 s** (warm cache):
  - `Found Vulkan-compatible GPU: 'llvmpipe (LLVM 20.1.2, 256 bits)' running
    on driver 25.2.8`, `Vulkan: Renderer initialized on device 'llvmpipe'`,
    1280x720 swapchain, 12 extensions enumerated.
  - SPU runtime built 2739 functions at 6.3 s; RSX context 6.9 s;
    `cellAudioInit()` 12.5 s; opens `lbpintro.bik` at 12.7 s (video/logos
    stage reached; no controller input needed to get there).
  - **3 F12 screenshots** (1280x720 RGBA PNG, 453–851 KB, non-uniform actual
    frames: e.g. average RGB (68,43,19), (57,57,43), (10,9,8)); this is the
    Bink intro video playing via cellVdec→RSX.
  - **1 Alt+C RSX capture** (`346 KB .rrc.gz`, version 6); `parse_rrc.py`
    parsed it: 904 replay commands, 6 memory blocks, 1 draw
    (`TRI_STRIP n=4 fp=0x07A5DB01`), 3 bound textures (one 1280x720, two
    640x360). Emulation paused for capture and resumed with Ctrl+P
    (`Emulation has been resumed!`), then continued to the next screenshot.
  - **Audio**: 4.5 MB initial silence + 49.6 MB stereo f32 48 kHz WAV with
    real Bink music/audio samples (RMS tail 0.043, max 0.355, 475k nonzero in
    last 10 s). Audio files are produced once (silence file) before
    `cellAudioInit()` and once after; both are valid.
  - Graceful stop via Ctrl+Shift+Q: exit code 0 in 86 s wall.
  - Warnings seen: `Your GPU does not support depth bounds testing` (lavapipe
    lacks it), missing `/usr/share/rpcs3/Icons/ui/*.png` overlays (harmless),
    `VM: Failed to lock sudo memory` (use `--ulimit memlock=-1:-1`).
- Peak performance was not measured beyond wall times; under lavapipe the
  intro runs (slowly) and is fully usable as an oracle for draws, video frames,
  audio and logs. A single boot test was capped at ~85–90 s in these runs.
- Note the host's `PERF:` lines show host-wide CPU/RAM (Docker shares
  `/proc`), not just the container.

## Hidden behaviours / RPCS3-version-specific findings

1. **`--headless` only supports the Null renderer.** RPCS3's
   `headless_application` throws for Vulkan/OpenGL in `init_gs_render`/
   `get_gs_frame`, and `fixup_settings` silently rewrites `Renderer` to Null
   with a warning. There is no GS frame/present path, so no screenshots/RSX
   captures in `--headless` (audio dump and GDB/live logs/state still work).
2. **`--no-gui` uses the normal `gui_application` + `gs_frame` Qt window.**
   It must have an X display (Xvfb works), and it supports Vulkan/lavapipe.
   This is the only mode that gives screenshots and RSX captures.
3. **Default shader mode blocks lavapipe startup.** `Async Recompiler with
   Shader Interpreter` preloads pipelines in `VKGSRender::on_init()` before
   the RSX thread calls `Emu.RunPPU()`, spinning `RSX.W` workers compiling
   shader-interpreter variants under lavapipe. In an 80 s test PPU had still
   not started. `Shader Mode: Async Recompiler (multi-threaded)` (template
   default) boots immediately.
4. **`--no-gui` + `Renderer: Null` hangs after SPU cache build.** RPCS3's
   `progress_dialog_server` loops forever in `system_progress.cpp` (when
   `show_overlay_message` and `native_dlg` are both false/null and the text is
   cleared, `text1` is never cleared and the `continue` skips the break), so
   `g_progr_ptotal` stays non-zero and the PPU main thread blocks in
   `PPUThread.cpp` waiting for it. **Workaround: use `--headless` for
   Null/log-only runs and `--no-gui` only with Vulkan.**
5. **Screen capture hotkeys are GUI-window shortcuts only** (`gs_frame.cpp`:
   F12 `gw_screenshot`, Alt+C `gw_rsx_capture`). There is no CLI/config key
   for timed screenshots or captures in this RPCS3 version; `run-lbp.sh`
   synthesizes the hotkeys with `xdotool` into Xvfb. A `--window`-less
   headless run cannot trigger them.
6. **RSX capture pauses emulation** (`Emulation is being paused... (mark=0)`
   after `Capture successful`) and does not auto-resume; Ctrl+P (or RSP
   `vCont;c`) resumes. The CLI `--rsx-capture <path>` is for *loading/replaying*
   an existing capture, not creating one.
7. **Audio dumper requires a pulling backend.** `Audio/Renderer: Null` gives
   56-byte WAVs (header only) because `NullAudioBackend` never invokes the
   ring-buffer write callback; `Cubeb` with `/etc/asound.conf` (ALSA
   `type null`) opens successfully and produces real audio samples in both
   modes. On SIGTERM the WAV header is not finalized; `run-lbp.sh` writes the
   RIFF/data/fact sizes (verified). Even RPCS3's graceful close writes a RIFF
   size 12 bytes shorter than standard (it omits the FACT chunk in its RIFF
   size calculation); its `data` chunk size and `fact` sample count are
   correct, typical parsers use `data`. Keep this in mind for strict WAV
   validators.
8. **Headless exits via SIGABRT on fatal errors / teardown**, and the
   firmware installer aborts after a successful install. Do not rely on exit
   status for success in `--headless`; check files/log markers.
9. `QCommandLineParser: option not expecting values: "headless"` (and
   `"no-gui"`, `"fullscreen"`) is printed to stderr on every launch of this
   build, but the options do take effect; harmless.
10. The AppImage's bundled Qt has no FUSE requirement after extraction; the
    image includes the xcb platform plugin's excluded libs (`libxcb-*`,
    `libSM6`, `libICE6`, `libxkbcommon-x11`, libglvnd/EGL, etc.) and Mesa
    lavapipe (`mesa-vulkan-drivers`, `libvulkan1`). `vulkaninfo --summary`
    reports `llvmpipe (LLVM 20.1.2, 256 bits)` with no `/dev/dri`.

## Oracle capability answers

### (a) Frame/screenshot capture without GUI
- **`--headless`: impossible.** Null renderer, no `GSFrameBase`/swapchain,
  no `present_frame` path, no screenshot writer.
- **`--no-gui` + Xvfb + Vulkan (lavapipe): works.** F12 shortcut triggers
  `g_user_asked_for_screenshot`; `VKPresent::do_present` reads back the frame
  and `gs_frame::take_screenshot` saves a 1280x720 RGBA PNG under
  `/config/rpcs3/screenshots/<SERIAL>/`. Verified three distinct valid PNGs
  (453–851 KB) at 25/45/70 s after boot. `run-lbp.sh` presses F12 at
  `SHOT_TIMES` via `xdotool`. No CLI timed-screenshot option exists in this
  RPCS3 version; the shortcut + Xvfb is the practical headless solution.

### (b) RSX capture (`.rrc`, `.rrc.gz`) creation
- Triggered only by `g_user_asked_for_frame_capture = true`, set by:
  - game-window shortcut **Alt+C** (`gw_rsx_capture`, `gs_frame::handle_shortcut`)
    — works in `--no-gui` under Xvfb (verified), and by the GUI menu action
    (`main_window::actionCreate_RSX_Capture`).
- There is **no CLI/config/headless auto-capture**. `--headless` has no
  window/shortcut → cannot create captures directly.
- `run-lbp.sh` presses Alt+C at `CAPTURE_TIMES`; RPCS3 writes
  `/config/rpcs3/captures/<TITLEID>_<timestamp>_capture.rrc.gz` (gzip,
  `c_fc_version 6`), pauses emulation, and run-lbp resumes it with Ctrl+P.
  Verified: 346 KB capture parsed by `ps3recomp/tools/parse_rrc.py` as 904
  replay commands / 6 memory blocks / 1 draw / 3 textures. (An earlier
  capture was 393 KB → 907 replay commands.)
- Loading a capture back is `rpcs3 --rsx-capture <path>` (CLI flag is
  `--rsx-capture`, confirmation in `--help`).

### (c) GDB/RSP debug server (port 2345)
- Enabled by `Miscellaneous -> GDB Server` in `config.yml`: value
  `"127.0.0.1:2345"` (built-in default), `"0.0.0.0:2345"` in the template
  (so it is reachable inside container networking only when you explicitly
  publish it — opt-in loopback snippet above), empty string disables
  (`GDB Server is disabled.`), non-IPv4 string is used as a UNIX socket path.
  **The server is unauthenticated** (no auth/encryption); publish only
  `-p 127.0.0.1:2345:2345` on a trusted host.
  `gdb_server` is a `named_thread<gdb_thread>` (`Emu/GDB.h`); RPCS3's
  fixed_typemap constructs all referenced types during emulation init, so it
  starts in both `--headless` and `--no-gui` without a GUI debugger. Log:
  `{GDB Server} GDB: Started listening on '0.0.0.0:2345'.`
- Verified end-to-end with `ps3recomp/tools/rpcs3_probe/rsp.py` over a
  published loopback port (`-p 127.0.0.1:12345:2345`): connected,
  `qSupported` reply `PacketSize=1200`, discovered 71 registers (`r0..`,
  PPC64 big-endian), `g` returned 67 registers, `pc = 0x510ac4`, and `m`
  read at `0x10000` returned `7f454c46...` (guest ELF header; guest memory is
  accessible). Connecting pauses emulation (GDB thread calls `Emu.Pause()`),
  and RSP commands (`vCont;c`, `s`, `Z0` breakpoints, memory read/write) drive
  PPU state. Keep the TCP connection open when using `k`/closing: an early
  socket close makes the GDB thread throw `Error during socket read`; in
  headless, sending `k` while a game is running was also observed to race
  with `Emu.Pause()` (`concurrent access`), so run-lbp uses SIGTERM for
  headless shutdown and remembers Ctrl+Shift+Q for `--no-gui`.
- `rsp.py`/`probe.py`/`bp_test.py`/`trace.py` defaults to `127.0.0.1:2345`;
  use `-p` / RSPClient(port=...) when publishing to a different host port.

### (d) Deterministic input injection (pad)
- **`--no-gui` (Xvfb)**: works via RPCS3's **keyboard pad handler**. With no
  input config, `pad_thread` adds **Pad 0 = Keyboard**; default mapping is
  logged and is: `Start=Return`, `Select=Space`, `PS=Backspace`,
  `Cross=x`, `Circle=c`, `Square=z`, `Triangle=v`, `Left/Right/Up/Down` =
  arrow keys, `L1=Q, R1=E, L2=R, R2=T, L3=F, R3=G`, left stick `W/A/S/D`,
  right stick `Home/PgUp/End/PgDn/Del`. `keyboard_pad_handler` installs a Qt
  event filter on the `gs_frame` game window; synthetic X11 key events sent
  with `xdotool` to that window reach it (the same event path was verified
  with the F12/Alt+C/Ctrl+P/Ctrl+Shift+Q shortcuts). `run-lbp.sh` supports
  `KEY_EVENTS="15:Return 20:x ..."` to press keys at fixed seconds; tested
  that a `Return` event is delivered at 40 s. For custom mappings use
  `--input-config NAME` (**only supported with `--no-gui`**):
  it loads `/config/rpcs3/input_configs/NAME.yml`; fallback order is
  `input_configs/<NAME>.yml`, `input_configs/<TITLEID>/Default.yml`,
  `input_configs/<active-config>.yml` (configured in
  `input_configs/active_input_configurations.yml`), then
  `input_configs/Default.yml`. This is the practical deterministic pad
  scenario mechanism: script keys + screenshots/savestates.
- **`--headless`**: no QApplication/game window. `keyboard_pad_handler` gets
  a null target window (`Input: Trying to set pad handler to a null target
  window.` error in log); there is no virtual/fake pad scripting config in
  RPCS3 (pad backends are real host USB/evdev/SDL/XInput/keyboard handlers).
  So no keyboard/X11 pad injection in `--headless`. The GDB stub can read/
  write guest memory, but `cellPad` HLE synthesizes reports from the host
  `Pad` objects rather than reading guest pad structures, so raw memory writes
  are not a clean pad injection path. Use `--no-gui` + Xvfb + `KEY_EVENTS`
  for deterministic pad input; `--savestate <path>` can also jump to a fixed
  captured state.

### (e) Memory dump
- There is **no CLI/config "dump guest memory" option** in this RPCS3
  version, and the GUI memory viewer / kernel explorer / `guest_memory_dumper`
  are only created when the GUI main window exists (not in `--headless` or
  `--no-gui`).
- Available headless/no-gui paths:
  1. **GDB/RSP `m` reads** (proven above with `rsp.py`; can dump arbitrary
     ranges; remember connecting pauses the game and guest addresses are
     32-bit big-endian).
  2. **Savestates**: `Ctrl+S` (`gw_savestate`) in `--no-gui` saves a savestate
     into `/config/rpcs3/savestates/` (contains guest memory + CPU state);
     load with `rpcs3 --savestate <path>` / `--last-savestate`. (Not tested
     end-to-end here; no CLI save-savestate flag exists, so headless saving
     would need the GDB stub or a GUI shortcut.)
  3. **Persistent filesystem side effects**: `dev_hdd0/` and `dev_hdd1/` live
     under `/config/rpcs3/`; `/dev_hdd1/output` etc. can be inspected after a
     run. Disc is read-only.
  4. Frame/screenshot/RRC/audio artefacts from the sections above.

## SPU-interpreter differential oracle (`ps3recomp/runtime/spu/tests`)

Checked without touching the real tree (copied the `rpcs3/` submodule, 35 MB,
to a tmp folder and ran the tooling on the copy):

- `build_diff_test.sh` defaults `RPCS3_SRC` to `$HERE/../../../../rpcs3` =
  `<repo>/rpcs3`, which is exactly the present shallow submodule, and invokes
  `rpcs3_oracle/extract.py <rpcs3 root> <out>/oracle_src.cpp`.
- **`extract.py` needs exactly four RPCS3 source files** (all present in the
  shallow non-recursive submodule):
  - `rpcs3/Emu/Cell/SPUInterpreter.cpp`
  - `rpcs3/Emu/Cell/SPUThread.cpp`
  - `rpcs3/Emu/Cell/SPUThread.h`
  - `rpcs3/Emu/Cell/SPUOpcodes.h`
  It ran successfully on the copy, producing `oracle_src.cpp` (~99 KB),
  `rpcs3_decls.h` (~3 KB) and `spu_optab.h` (~4.8 KB).
- **The shallow non-recursive submodule does _not_ suffice to build the
  oracle.** `oracle_shim.h` includes RPCS3 headers (`util/types.hpp`,
  `Utilities/StrFmt.h`, `util/asm.hpp`, `util/v128.hpp`, `util/simd.hpp`,
  `Utilities/BitField.h`, `Emu/Cell/SPUOpcodes.h`, `Emu/Cell/Common.h`), and
  `util/simd.hpp` → `Utilities/JIT.h` → `#include <asmjit/asmjit.h>`. All
  `rpcs3/3rdparty/*` submodules are uninitialized/empty in the current
  checkout. Compiling the extracted TU against a copy without 3rdparty fails:
  `Utilities/JIT.h:33:10: fatal error: asmjit/asmjit.h: No such file or
  directory`. Fetching only `3rdparty/asmjit/asmjit` at the pinned commit
  `416f7356967c...` into the copy resolves that include.
- Further x86-64 blockers found with this RPCS3 commit (`33afa21`) and the
  current `rpcs3_oracle` tooling are listed in **`ORACLE-TODO.md`** (NEON-only
  `_mm_srai_epi32` override in `oracle_shim.h`, strict `-std=c++20`
  `std::popcount(__uint128_t)` with libstdc++, and the leftover x86-only
  `optimized_shufb`/`build_function_asm` block in `extract.py`). Summary:
  `extract.py` works with the shallow submodule, but building/running
  `build_diff_test.sh` on x86-64 needs the asmjit submodule plus those oracle
  tooling fixes.

## Merge map

The Docker contract places this subtree at the repo's `docker/`:

```bash
cp -r .tmp/nssub-rpcs3-1/docker/rpcs3 docker/
```

No changes were made to the real tree or submodules; only
`.tmp/nssub-rpcs3-1/docker/rpcs3/` is produced by this subtask.
`ORACLE-TODO.md` is a companion note for `ps3recomp` work and is not copied
into the image; exclude it from the merge if a separate note is preferred.

## What failed / was not tested

- **Not tested:** full `build_diff_test.sh` run (blocked by the missing
  asmjit submodule + x86 oracle-shim/extract issues in `ORACLE-TODO.md`);
  only `extract.py` execution on a copy and partial compiles.
- **Not tested:** 4.93/newer firmware (only the user's disc PUP → 3.15 was
  installed; RPCS3 boots LBP1 with it); `--installpkg`; ISO boot via
  `/iso/lbp1.iso` (used `/disc`); real GPU (no `/dev/dri` on host; lavapipe
  only); savestate save/load; gameplay beyond the intro Bink video (a 30–85 s
  run reaches the intro video and draws its frames, not the main menu/level);
  end-to-end effect of injected pad keys on game state (key delivery event
  path verified; pad key mapping read from log/source).
- **Known void/failed approaches (kept as documentation):**
  `--headless` with Vulkan (RPCS3 rejects); `--no-gui` with Null (progress
  dialog hang); default shader mode under lavapipe (blocks PPU start during
  interpreter preload); `Audio/Renderer: Null` audio dump (empty WAV);
  `GDB k` from a running headless game (races with `Emu.Pause()`; use SIGTERM
  + WAV header fix); RPCS3 `--headless --installfw` exit status (always
  aborts 134 after success); `rsp.py` connection closure while using `k`
  (keep socket open).
- **Image size:** 1.07 GB (Ubuntu 24.04 + extracted AppImage ~293 MB + Mesa
  lavapipe/libLLVM + Xvfb/Qt xcb GPU-less runtime deps). No Docker build
  cache prune commands were run; only this image's tag `lbp1:rpcs3` and
  throwaway test volumes were used (test volumes and temp `/out` dirs were
  removed afterwards).
