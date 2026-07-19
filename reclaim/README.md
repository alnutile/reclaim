# Reclaim — Large File Mover UI

A small Tauri desktop app that wraps [`move-large-files.sh`](../move-large-files.sh)
with a dashboard: see reclaimed space, disk/drive/schedule status, a live activity
log, and a one-click **Dry Run** / **Move Now**.

The script is still the source of truth for *what* moves and *how safely* — this
app only displays status and triggers/streams runs.

(Named "Reclaim" to avoid colliding with the existing **Vitals** system-monitor
app already installed in /Applications.)

## Run in development

```bash
cd reclaim
npm install
npm run tauri dev      # opens the window with live reload
```

## Build a real .app

```bash
cd reclaim
npm run tauri build
# → src-tauri/target/release/bundle/macos/Reclaim.app
#   (and a .dmg under .../bundle/dmg/)
```

Copy `Reclaim.app` to `/Applications` and double-click it like any Mac app.
Because it's built locally and unsigned, the first launch may need a
right-click → **Open** to get past Gatekeeper.

## How it works

**Backend** (`src-tauri/src/lib.rs`) exposes three commands:

- `get_status` — internal-disk usage (`df` on the Data volume), ExternalDrive
  connection + free space, and whether the launchd daily job is loaded.
- `get_history` — reads every `moves_*.csv` under
  `ExternalDrive/OffloadedFromMac/_move-logs/` → total files, total bytes freed,
  and a recent-moves list.
- `run_mover(live)` — runs the shell script (`--go` when `live`), streaming each
  output line to the UI as a `mover-log` event and a final `mover-done` with the
  exit code. Only one run at a time.

**Frontend** (`src/`) is plain HTML/CSS/JS (no framework). `main.js` includes a
dev-only mock of the Tauri API so the UI can be previewed in a normal browser;
that shim is inert inside the real app.

## Paths

Paths are hard-coded near the top of `src-tauri/src/lib.rs` to match the script
(`SCRIPT_PATH`, `DRIVE_MOUNT`, `LOG_DIR`, `LAUNCHD_LABEL`). If you relocate the
project or rename the drive, update them there and in `move-large-files.sh`.
