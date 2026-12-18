#!/usr/bin/env bash
# =============================================================
#  copy_photos_gui.sh — Core copy logic driven by GUI args
#  Usage: copy_photos_gui.sh <source> <destination> <days> <filecount> [locked_only 0|1]
#         copy_photos_gui.sh --count <source> <days> [locked_only 0|1]
# =============================================================

set -uo pipefail

# ── Date-based file selection (creation date, calendar-day cutoff) ────
# cutoff_epoch <days_back> -> epoch seconds for local midnight, N days ago
cutoff_epoch() {
  date -j -v-"$1"d -f "%Y-%m-%d %H:%M:%S" "$(date +%Y-%m-%d) 00:00:00" +%s
}

# file_created_epoch <path> -> creation (birth) time, falls back to mtime
# if the filesystem doesn't expose birth time
file_created_epoch() {
  local b
  b="$(stat -f%B "$1" 2>/dev/null || echo 0)"
  [[ -z "$b" || "$b" == "0" ]] && b="$(stat -f%m "$1" 2>/dev/null || echo 0)"
  echo "$b"
}

# File extensions to always skip (camera index/thumbnail files, not photos)
EXCLUDED_EXTENSIONS=(dat dsc)

# is_excluded_extension <path> -> true if its extension is in EXCLUDED_EXTENSIONS
is_excluded_extension() {
  local ext="${1##*.}"
  ext="$(printf '%s' "$ext" | tr '[:upper:]' '[:lower:]')"
  local x
  for x in "${EXCLUDED_EXTENSIONS[@]}"; do
    [[ "$ext" == "$x" ]] && return 0
  done
  return 1
}

# is_locked <path> -> true if the Finder "Locked" flag (uchg, 0x2) is set.
# Camera-protected (read-only) files on FAT/exFAT cards show up this way too.
is_locked() {
  local flags
  flags="$(stat -f%f "$1" 2>/dev/null || echo 0)"
  (( flags & 2 ))
}

# list_matching_files <src_dir> <days_back> -> NUL-separated paths, sorted
# (only locked files when LOCKED_ONLY=1)
list_matching_files() {
  local src="$1" days="$2" cutoff
  cutoff="$(cutoff_epoch "$days")"
  while IFS= read -r -d '' f; do
    is_excluded_extension "$f" && continue
    if [[ "${LOCKED_ONLY:-0}" == "1" ]]; then is_locked "$f" || continue; fi
    [[ "$(file_created_epoch "$f")" -ge "$cutoff" ]] && printf '%s\0' "$f"
  done < <(find "$src" -type f -print0 2>/dev/null | sort -z)
}

# ── Count-only mode (used by build_app.sh's pre-scan) ──────────────────
if [[ "${1:-}" == "--count" ]]; then
  SRC="${2%/}"
  DAYS="${3:-1}"
  LOCKED_ONLY="${4:-0}"
  [[ "$DAYS" =~ ^[0-9]+$ ]] || DAYS=1
  count=0
  if [[ -d "$SRC" ]]; then
    while IFS= read -r -d '' f; do
      [[ "$(basename "$f")" == *.* ]] || continue
      (( count++ ))
    done < <(list_matching_files "$SRC" "$DAYS")
  fi
  echo "$count"
  exit 0
fi

SRC="${1:-}"
DST="${2:-}"
DAYS="${3:-1}"
FILECOUNT="${4:-}"
LOCKED_ONLY="${5:-0}"

# ── Validate inputs ───────────────────────────────────────────
if [[ -z "$SRC" || -z "$DST" ]]; then
  osascript -e 'display alert "Photo Copy Error" message "Source or destination folder was not provided." as critical'
  exit 1
fi

SRC="${SRC%/}"
DST="${DST%/}"

if [[ ! -d "$SRC" ]]; then
  osascript -e "display alert \"Photo Copy Error\" message \"Source folder not found:\n$SRC\" as critical"
  exit 1
fi

if [[ ! -d "$DST" ]]; then
  mkdir -p "$DST" || {
    osascript -e "display alert \"Photo Copy Error\" message \"Could not create destination folder:\n$DST\" as critical"
    exit 1
  }
fi

[[ "$DAYS" =~ ^[0-9]+$ ]] || DAYS=1

# ── Show in-progress notification immediately ─────────────────
# This fires as soon as the copy starts, before any files are touched
PROGRESS_MSG="Copying ${FILECOUNT} file(s)…\n\nClick Stop Copy to cancel."
osascript -e "display notification \"Copying ${FILECOUNT} file(s) — please wait…\" with title \"Photo Copy In Progress\""

# Show ONE persistent progress dialog with a Stop Copy button. It stays open
# (no refresh, no focus-stealing) until the user clicks Stop Copy or we close
# it ourselves once the copy finishes. "giving up after" is just a 24h safety
# net in case something goes wrong closing it.
osascript -e "display dialog \"${PROGRESS_MSG}\" with title \"Photo Copy In Progress\" buttons {\"Stop Copy\"} default button \"Stop Copy\" giving up after 86400" &>/dev/null &
DIALOG_PID=$!
STOPPED=false

# ── Scan for files (creation date, calendar-day cutoff) ────────
FILES=()
while IFS= read -r -d '' f; do
  filename="$(basename "$f")"
  [[ "$filename" == *.* ]] || continue
  FILES+=("$f")
done < <(list_matching_files "$SRC" "$DAYS")

TOTAL=${#FILES[@]}

if [[ $TOTAL -eq 0 ]]; then
  kill "$DIALOG_PID" 2>/dev/null || true
  KIND="files"
  [[ "$LOCKED_ONLY" == "1" ]] && KIND="locked files"
  osascript -e "display alert \"No Files Found\" message \"No $KIND were found in the last $DAYS day(s).\nTry increasing the number of days.\" as warning"
  exit 0
fi

# ── Copy files ────────────────────────────────────────────────
COPIED=0
SKIPPED=0
ERRORS=0

for src_file in "${FILES[@]}"; do
  # If the dialog process has already exited on its own (we haven't killed it
  # yet), the user must have clicked Stop Copy.
  if ! kill -0 "$DIALOG_PID" 2>/dev/null; then
    STOPPED=true
    break
  fi

  filename="$(basename "$src_file")"
  dst_file="${DST}/${filename}"

  if [[ -e "$dst_file" ]]; then
    src_size=$(stat -f%z "$src_file")
    dst_size=$(stat -f%z "$dst_file")
    if [[ "$src_size" == "$dst_size" ]]; then
      (( SKIPPED++ )) || true
      continue
    fi
  fi

  if rsync -a --no-whole-file "$src_file" "$dst_file" 2>/dev/null; then
    (( COPIED++ )) || true
  else
    (( ERRORS++ )) || true
  fi
done

# ── Dismiss in-progress dialog (closes it if the user hasn't already) ──
kill "$DIALOG_PID" 2>/dev/null || true
wait "$DIALOG_PID" 2>/dev/null || true

# ── Completion alert ──────────────────────────────────────────
MSG="Copied: $COPIED  |  Skipped (duplicates): $SKIPPED  |  Errors: $ERRORS"

if $STOPPED; then
  osascript -e "display alert \"Photo Copy Stopped\" message \"Copy was stopped early.\n\n$MSG\" as warning"
elif [[ $ERRORS -gt 0 ]]; then
  osascript -e "display alert \"Photo Copy Complete\" message \"$MSG\" as warning"
else
  osascript -e "display notification \"$MSG\" with title \"Photo Copy Complete\" subtitle \"$COPIED file(s) copied to $(basename "$DST")\""
  osascript -e "display alert \"Photo Copy Complete\" message \"$MSG\""
fi
