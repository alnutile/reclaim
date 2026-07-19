#!/usr/bin/env bash
#
# move-large-files.sh
# ---------------------
# Moves large files (videos by default) off your Mac's internal disk and onto
# the ExternalDrive volume, preserving folder structure and NEVER touching
# cloud-synced files (Dropbox, Google Drive, iCloud).
#
# SAFE BY DEFAULT: running it with no flags does a DRY RUN — it only prints what
# it *would* move. Add --go to actually move files.
#
#   ./move-large-files.sh              # dry run: show what would move
#   ./move-large-files.sh --go         # move files, leaving a symlink behind
#   ./move-large-files.sh --go --all   # include ALL large files, not just videos
#   ./move-large-files.sh --go --no-symlink   # move without leaving symlinks
#   ./move-large-files.sh --relink     # (re)create symlinks for already-moved files
#
# How it moves: uses rsync, which copies the file to the drive, verifies it
# arrived intact, and only THEN deletes the local original. If the drive fills
# up or the transfer is interrupted, your original file is left untouched.
#
# Symlinks: after a successful move, a symlink is left at the original path
# pointing to the file on ExternalDrive — so Finder, apps, and projects that
# reference the old location keep working transparently (while the drive is
# plugged in). Unplug the drive and those symlinks simply go dead until it's
# reconnected. Disable with --no-symlink.
#
# Every move is recorded to a log/CSV so you can always find where a file went.
#
set -euo pipefail

# ============================================================================
# CONFIG — edit these to taste
# ============================================================================

# Where files go. A dated mirror of your home folder is created underneath.
DEST_ROOT="/Volumes/ExternalDrive/OffloadedFromMac"

# Folders to scan for large files (top-level under your home).
SOURCES=(
  "$HOME/Downloads"
  "$HOME/Desktop"
  "$HOME/Movies"
  "$HOME/Documents"
)

# Minimum size to move, in megabytes. Files smaller than this are ignored.
MIN_SIZE_MB=200

# Only move files untouched for at least this many minutes (avoids grabbing a
# file that's still recording / downloading / being written right now).
MIN_AGE_MINUTES=10

# Leave a symlink at the original location after moving (1 = yes, 0 = no).
# Can be overridden per-run with --no-symlink.
LEAVE_SYMLINK=1

# Video extensions (used unless --all is passed).
VIDEO_EXTS=(mp4 mov mkv avi m4v wmv flv webm mpg mpeg m2ts ts)

# Path fragments to ALWAYS skip. Cloud storage, app data, caches, code repos,
# and anything that would break an app if moved out from under it.
EXCLUDE_FRAGMENTS=(
  "/Library/"                 # includes CloudStorage (Dropbox/Drive) + app support
  "/Mobile Documents/"        # iCloud Drive
  "/.Trash/"
  "/node_modules/"
  "/.git/"
  "/CapCut/"                  # video editor working files/cache
  "/superwhisper/"           # app recordings it manages itself
  "/Final Cut"                # FCP libraries are bundles; don't split them
  ".fcpbundle/"
  ".photoslibrary/"          # Photos library bundle
  ".app/"                     # application bundles
)

# ============================================================================
# END CONFIG
# ============================================================================

GO=0
ALL=0
RELINK=0
for arg in "$@"; do
  case "$arg" in
    --go)          GO=1 ;;
    --all)         ALL=1 ;;
    --no-symlink)  LEAVE_SYMLINK=0 ;;
    --relink)      RELINK=1 ;;
    -h|--help)
      grep '^#' "$0" | sed 's/^# \{0,1\}//' | head -30
      exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

# --- Preflight -------------------------------------------------------------
if [ ! -d "$(dirname "$DEST_ROOT")" ]; then
  echo "❌ ExternalDrive is not mounted (expected $(dirname "$DEST_ROOT")). Plug it in and retry." >&2
  exit 1
fi
mkdir -p "$DEST_ROOT"

LOG_DIR="$DEST_ROOT/_move-logs"
mkdir -p "$LOG_DIR"

# ============================================================================
# RELINK MODE — recreate symlinks for files that were already moved.
# Reads every move log and, for each entry whose original path is now empty
# (no file, no existing link), points a symlink at the copy on the drive.
# ============================================================================
if [ "$RELINK" -eq 1 ]; then
  echo "────────────────────────────────────────────────────────"
  echo " Re-link — restoring symlinks for offloaded files"
  echo "────────────────────────────────────────────────────────"
  RL_MADE=0; RL_HAVE=0; RL_MISSING=0
  for LOG in "$LOG_DIR"/*.csv; do
    [ -f "$LOG" ] || continue
    while IFS= read -r line; do
      case "$line" in "source_path,"*) continue ;; "") continue ;; esac
      # Peel fields from the right (size/time never contain commas); split the
      # remaining "source,dest" at the destination-root marker.
      rest="${line%,*}"            # drop moved_at
      rest2="${rest%,*}"           # drop size  -> "source,dest"
      case "$rest2" in
        *",${DEST_ROOT%/OffloadedFromMac}"* ) : ;;
        *) continue ;;
      esac
      src="${rest2%%,/Volumes/*}"
      dest="/Volumes/${rest2#*,/Volumes/}"

      if [ ! -f "$dest" ]; then
        echo "  ⚠️  copy missing on drive, skipping: ${dest}"
        RL_MISSING=$((RL_MISSING+1))
        continue
      fi
      if [ -e "$src" ] || [ -L "$src" ]; then
        RL_HAVE=$((RL_HAVE+1))     # something already there (real file or link)
        continue
      fi
      mkdir -p "$(dirname "$src")"
      if ln -s "$dest" "$src"; then
        echo "  🔗 linked: ${src/#$HOME/~}"
        RL_MADE=$((RL_MADE+1))
      fi
    done < "$LOG"
  done
  echo "────────────────────────────────────────────────────────"
  echo " ✅ Created $RL_MADE symlink(s).  $RL_HAVE already present, $RL_MISSING missing on drive."
  echo "────────────────────────────────────────────────────────"
  exit 0
fi

STAMP="$(date +%Y-%m-%d_%H%M%S)"
LOG_CSV="$LOG_DIR/moves_${STAMP}.csv"

if [ "$GO" -eq 1 ]; then
  echo "source_path,dest_path,size_bytes,moved_at" > "$LOG_CSV"
fi

# Build the find name-filter for the video extensions (bash 3.2 compatible).
EXT_EXPR=()
for e in "${VIDEO_EXTS[@]}"; do
  EXT_EXPR+=( -iname "*.${e}" -o )
done
unset 'EXT_EXPR[${#EXT_EXPR[@]}-1]'   # drop trailing -o

if [ "$ALL" -eq 1 ]; then
  MODE_DESC="ALL files"
else
  MODE_DESC="video files (${VIDEO_EXTS[*]})"
fi

echo "────────────────────────────────────────────────────────"
echo " Large File Mover"
echo "────────────────────────────────────────────────────────"
if [ "$GO" -eq 1 ]; then
  echo " MODE:       ⚡ LIVE — files will be moved"
else
  echo " MODE:       🧪 DRY RUN — nothing will be moved (add --go to move)"
fi
echo " Moving:     $MODE_DESC ≥ ${MIN_SIZE_MB}MB, untouched ≥ ${MIN_AGE_MINUTES}min"
echo " Destination:$DEST_ROOT/<mirrors your home folders>"
if [ "$LEAVE_SYMLINK" -eq 1 ]; then
  echo " Symlinks:   ON — original paths keep working (point to the drive)"
else
  echo " Symlinks:   off"
fi
echo " Skipping:   cloud (Dropbox/Drive/iCloud), app data, repos, in-progress files"
echo "────────────────────────────────────────────────────────"

is_excluded() {
  local p="$1"
  for frag in "${EXCLUDE_FRAGMENTS[@]}"; do
    case "$p" in *"$frag"*) return 0 ;; esac
  done
  return 1
}

# Is the file actually present on disk (not an online-only cloud placeholder)?
# Compares allocated blocks (physical) against logical size.
is_materialized() {
  local p="$1"
  local logical blocks physical
  logical=$(stat -f "%z" "$p" 2>/dev/null || echo 0)
  blocks=$(stat -f "%b" "$p" 2>/dev/null || echo 0)
  physical=$(( blocks * 512 ))
  [ "$logical" -eq 0 ] && return 0
  # Require at least 50% of the bytes to be physically present.
  [ "$(( physical * 2 ))" -ge "$logical" ]
}

# Leave a symlink at the (now-vacated) original path pointing to the drive copy.
leave_symlink() {
  local original="$1" target="$2"
  [ "$LEAVE_SYMLINK" -eq 1 ] || return 0
  [ -e "$original" ] && return 0   # never clobber something that's still there
  if ln -s "$target" "$original" 2>/dev/null; then
    echo "     ↳ left symlink at original location"
  fi
}

TOTAL_COUNT=0
TOTAL_BYTES=0
SKIPPED=0
LINKED=0

for SRC in "${SOURCES[@]}"; do
  [ -d "$SRC" ] || continue

  # NOTE: -type f skips the symlinks we leave behind, so moved files are never
  # reprocessed on later runs.
  if [ "$ALL" -eq 1 ]; then
    FIND_CMD=( find "$SRC" -type f -size +"${MIN_SIZE_MB}"M -mmin +"$MIN_AGE_MINUTES" )
  else
    FIND_CMD=( find "$SRC" -type f -size +"${MIN_SIZE_MB}"M -mmin +"$MIN_AGE_MINUTES" \( "${EXT_EXPR[@]}" \) )
  fi

  while IFS= read -r -d '' FILE; do
    if is_excluded "$FILE"; then
      continue
    fi
    if ! is_materialized "$FILE"; then
      echo "  ⏭  skip (online-only / not fully downloaded): ${FILE/#$HOME/~}"
      SKIPPED=$((SKIPPED+1))
      continue
    fi

    REL="${FILE#$HOME/}"                 # path relative to home
    DEST="$DEST_ROOT/$REL"
    SIZE=$(stat -f "%z" "$FILE")
    HSIZE=$(du -h "$FILE" | cut -f1)

    # Idempotent: if same-size file already at destination, treat as done.
    if [ -f "$DEST" ] && [ "$(stat -f "%z" "$DEST" 2>/dev/null)" = "$SIZE" ]; then
      echo "  ✓  already on drive: ${FILE/#$HOME/~}"
      if [ "$GO" -eq 1 ]; then
        rm -f "$FILE"
        leave_symlink "$FILE" "$DEST" && [ "$LEAVE_SYMLINK" -eq 1 ] && LINKED=$((LINKED+1))
      fi
      continue
    fi

    TOTAL_COUNT=$((TOTAL_COUNT+1))
    TOTAL_BYTES=$((TOTAL_BYTES+SIZE))

    if [ "$GO" -eq 1 ]; then
      echo "  ➜  moving ($HSIZE): ${FILE/#$HOME/~}"
      mkdir -p "$(dirname "$DEST")"
      # rsync copies + verifies, then removes the source only on success.
      if rsync -a --remove-source-files "$FILE" "$DEST"; then
        echo "$FILE,$DEST,$SIZE,$(date +%Y-%m-%dT%H:%M:%S)" >> "$LOG_CSV"
        if [ "$LEAVE_SYMLINK" -eq 1 ]; then
          leave_symlink "$FILE" "$DEST" && LINKED=$((LINKED+1))
        fi
      else
        echo "     ⚠️  transfer failed — original kept in place." >&2
        TOTAL_COUNT=$((TOTAL_COUNT-1))
        TOTAL_BYTES=$((TOTAL_BYTES-SIZE))
      fi
    else
      echo "  ➜  would move ($HSIZE): ${FILE/#$HOME/~}"
    fi
  done < <( "${FIND_CMD[@]}" -print0 2>/dev/null )
done

echo "────────────────────────────────────────────────────────"
HUMAN_TOTAL=$(awk -v b="$TOTAL_BYTES" 'BEGIN{split("B KB MB GB TB",u); s=1; while(b>=1024 && s<5){b/=1024;s++} printf "%.1f%s", b, u[s]}')
if [ "$GO" -eq 1 ]; then
  echo " ✅ Moved $TOTAL_COUNT file(s), $HUMAN_TOTAL freed.  Skipped $SKIPPED cloud/in-progress."
  if [ "$LEAVE_SYMLINK" -eq 1 ]; then
    echo " 🔗 Left $LINKED symlink(s) so original paths keep working."
  fi
  echo " 📝 Log: $LOG_CSV"
else
  echo " 🧪 Dry run: $TOTAL_COUNT file(s), $HUMAN_TOTAL would be freed.  Skipped $SKIPPED cloud/in-progress."
  echo "    Re-run with --go to actually move them."
fi
echo "────────────────────────────────────────────────────────"
