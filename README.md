<div align="center">
  <img src="reclaim/src-tauri/icons/icon.png" alt="Reclaim" width="128" />
  <h1>Reclaim &nbsp;·&nbsp; Large File Mover</h1>
  <p><em>Move large files off your Mac to an external drive — safely, on a schedule,<br/>with symlinks so everything just keeps working.</em></p>
</div>

<!-- Prefer a screenshot hero? Save your window shot to reclaim/docs/screenshot.png
     and drop this line right under the </div> above:
     <p align="center"><img src="reclaim/docs/screenshot.png" alt="Reclaim dashboard" width="820" /></p> -->

Moves large files (videos by default) off your Mac's internal disk onto
**ExternalDrive**, preserving folder structure and **never touching cloud files**
(Dropbox, Google Drive, iCloud).

Two parts:

- **[`move-large-files.sh`](move-large-files.sh)** — the engine. Safe by default,
  leaves symlinks so moved files keep working, runs daily via launchd.
- **[`reclaim/`](reclaim)** — **Reclaim**, a small Tauri desktop app that wraps the
  script with a dashboard (reclaimed space, disk/drive/schedule status, live log,
  one-click Dry Run / Move / Re-link). A prebuilt `.dmg` ships on the
  [Releases](../../releases) page. See [reclaim/README.md](reclaim/README.md).

> Paths in the script and app are hard-coded to this Mac (username, drive name).
> Edit the `CONFIG` block in the script and the constants at the top of
> [`reclaim/src-tauri/src/lib.rs`](reclaim/src-tauri/src/lib.rs) for your own setup.

## Download the app

Grab **Reclaim_0.1.0_aarch64.dmg** from the [Releases](../../releases) page
(Apple Silicon), open it, and drag Reclaim to Applications.

> **Heads up — the app is unsigned.** On first launch macOS will say it "cannot be
> opened because Apple cannot check it for malicious software." That's expected:
> right-click the app → **Open** → **Open** once, and it runs normally from then on.
> (Or run `xattr -dr com.apple.quarantine /Applications/Reclaim.app`.)
>
> Removing that warning entirely requires code-signing + notarization through a paid
> Apple Developer account ($99/yr). **Without that, the right-click-Open step is the
> most we can do for now** — it's a one-time thing per machine.

## Usage

```bash
# See what WOULD move — safe, changes nothing:
./move-large-files.sh

# Actually move them (leaves a symlink at each original path):
./move-large-files.sh --go

# Include ALL large files, not just videos:
./move-large-files.sh --go --all

# Move without leaving symlinks:
./move-large-files.sh --go --no-symlink

# Re-create symlinks for files that were already moved:
./move-large-files.sh --relink
```

## How it keeps your files safe

- **Dry run by default.** No `--go` = it only prints what it would do.
- **rsync, not delete.** Each file is copied to the drive and verified, and the
  local original is removed *only after* a successful copy. Interrupt it or fill
  the drive and your original is untouched.
- **Skips cloud files.** Anything under `Library/CloudStorage` (Dropbox/Drive)
  or `Mobile Documents` (iCloud) is ignored.
- **Skips online-only files.** If a file isn't fully downloaded to disk (a cloud
  placeholder), it's left alone so opening it doesn't trigger a huge download.
- **Skips in-progress files.** Anything modified in the last 10 minutes is
  skipped, so it never grabs a file that's still recording or downloading.
- **Skips app internals.** CapCut caches, Photos/Final Cut libraries, `.app`
  bundles, git repos, `node_modules`, etc.
- **Logs every move** to `ExternalDrive/OffloadedFromMac/_move-logs/` as CSV, so
  you can always find where a file went.

## Symlinks — moved files "just keep working"

After a file is moved, a **symlink** is left at its original path pointing to the
copy on ExternalDrive. So Finder, apps, and projects that reference the old
location keep opening the file transparently — it just lives on the drive now.

- The symlink is tiny; the real bytes are on the drive.
- `find -type f` ignores symlinks, so moved files are **never re-processed**.
- **Unplug the drive** and those symlinks go dead until you reconnect it — that's
  the tradeoff for offloading. Reconnect the drive and they work again.
- Turn it off per-run with `--no-symlink`, or set `LEAVE_SYMLINK=0` in the config.
- `--relink` rebuilds symlinks from the move logs — handy if you moved files
  before this feature existed, or deleted a symlink by accident. It only creates
  a link where nothing currently exists (it never clobbers a real file).

## Where files go

A file at `~/Downloads/big.mp4` moves to:

```
/Volumes/ExternalDrive/OffloadedFromMac/Downloads/big.mp4
```

The folder layout under your home is mirrored, so nothing gets jumbled together.

## Configuration

Edit the `CONFIG` block at the top of `move-large-files.sh`:

- `SOURCES` — which folders to scan (default: Downloads, Desktop, Movies, Documents)
- `MIN_SIZE_MB` — size threshold (default: 200 MB)
- `MIN_AGE_MINUTES` — how "settled" a file must be (default: 10 min)
- `LEAVE_SYMLINK` — leave a symlink at the original path after moving (default: on)
- `VIDEO_EXTS` — which extensions count as video
- `EXCLUDE_FRAGMENTS` — path fragments to always skip

## Running it daily (installed)

A macOS **launchd** job runs the script in `--go` mode every day at **12:00 noon**.
If the Mac is asleep or off at noon, it runs at the next wake. If ExternalDrive
isn't plugged in, the script exits cleanly and does nothing.

- **Job label:** `com.alfred.large-file-mover`
- **Installed at:** `~/Library/LaunchAgents/com.alfred.large-file-mover.plist`
- **Run log:** `~/Library/Logs/large-file-mover.log`
- **Move history:** `ExternalDrive/OffloadedFromMac/_move-logs/*.csv`

### Manage it

```bash
# Check it's registered
launchctl list | grep large-file-mover

# Change the schedule / settings: edit the plist in this project, copy it over,
# then reload:
cp com.alfred.large-file-mover.plist ~/Library/LaunchAgents/
launchctl unload ~/Library/LaunchAgents/com.alfred.large-file-mover.plist
launchctl load  -w ~/Library/LaunchAgents/com.alfred.large-file-mover.plist

# Turn OFF the daily automation
launchctl unload ~/Library/LaunchAgents/com.alfred.large-file-mover.plist
rm ~/Library/LaunchAgents/com.alfred.large-file-mover.plist

# Run it by hand any time (safe to repeat):
./move-large-files.sh          # dry run
./move-large-files.sh --go     # move now
```
