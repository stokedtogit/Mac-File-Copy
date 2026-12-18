#!/usr/bin/env bash
# =============================================================
#  copy_photos.sh — Copy photos from SD card preserving dates
# =============================================================

set -uo pipefail

# ── Colors ────────────────────────────────────────────────────
BOLD='\033[1m'
DIM='\033[2m'
CYAN='\033[0;36m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
RED='\033[0;31m'
RESET='\033[0m'

# ── Helpers ───────────────────────────────────────────────────
print_header() {
  echo ""
  echo -e "${CYAN}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
  echo -e "${CYAN}${BOLD}  📷  SD Card Photo Copy Utility${RESET}"
  echo -e "${CYAN}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
  echo ""
}

prompt() {
  local var="$1"
  local msg="$2"
  local default="${3:-}"
  local input

  if [[ -n "$default" ]]; then
    echo -ne "${BOLD}${msg}${RESET} ${DIM}[${default}]${RESET}: "
  else
    echo -ne "${BOLD}${msg}${RESET}: "
  fi

  read -r -e input
  input="${input:-$default}"
  # Strip surrounding quotes
  input="${input#\'}" ; input="${input%\'}"
  input="${input#\"}" ; input="${input%\"}"
  # Strip trailing whitespace (macOS drag-and-drop adds a trailing space)
  input="$(echo -n "$input" | sed 's/[[:space:]]*$//')"
  # Remove backslash-escapes before spaces (e.g. /Volumes/NIKON\ Z6_3)
  input="${input//\\ / }"
  eval "$var=\"\$input\""
}

confirm() {
  echo -ne "${BOLD}$1${RESET} ${DIM}[y/N]${RESET}: "
  local input
  read -r input
  [[ "$input" =~ ^[Yy]$ ]]
}


# Pick a folder using fzf (preferred) or a /Volumes select menu (fallback)
# usage: pick_folder <var_name> <prompt_label> [start_dir]
pick_folder() {
  local var="$1"
  local label="$2"
  local start="${3:-$HOME}"
  local chosen=""

  if command -v fzf &>/dev/null; then
    echo -e "${BOLD}${label}${RESET} ${DIM}(fzf — type to filter, Enter to select, Tab to preview)${RESET}"
    # Use fzf to browse directories; start from $start
    chosen=$(find "$start" -maxdepth 5 -type d 2>/dev/null |       fzf --prompt="  📁 "           --height=40%           --border=rounded           --preview="ls {}"           --preview-window=right:40%:wrap           --bind="ctrl-h:reload(find $HOME -maxdepth 5 -type d 2>/dev/null)"           --bind="ctrl-v:reload(find /Volumes -maxdepth 3 -type d 2>/dev/null)"           --header="ctrl-h: home  ctrl-v: /Volumes  Esc: type manually") || true
  fi

  # fzf not installed or user pressed Esc — fall back to /Volumes menu for source,
  # or plain prompt for destination
  if [[ -z "$chosen" ]]; then
    # Show mounted /Volumes entries as a numbered list
    local vols=()
    while IFS= read -r -d '' v; do
      vols+=("$v")
    done < <(find /Volumes -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null)

    if [[ ${#vols[@]} -gt 0 ]]; then
      echo -e "${BOLD}${label}${RESET}"
      echo -e "${DIM}Mounted volumes:${RESET}"
      for i in "${!vols[@]}"; do
        echo -e "  ${BOLD}$(( i + 1 )))${RESET} ${vols[$i]}"
      done
      echo -e "  ${BOLD}0)${RESET} Type a path manually"
      echo ""
      echo -ne "${BOLD}Choice${RESET}: "
      read -r pick
      if [[ "$pick" =~ ^[1-9][0-9]*$ ]] && (( pick >= 1 && pick <= ${#vols[@]} )); then
        chosen="${vols[$(( pick - 1 ))]}"
      fi
    fi

    # Still empty — fall back to manual typed prompt
    if [[ -z "$chosen" ]]; then
      prompt chosen "$label"
    fi
  fi

  # Normalise the path
  chosen="${chosen%/}"
  chosen="$(echo -n "$chosen" | sed 's/[[:space:]]*$//')"
  eval "$var="\$chosen""
}

die() {
  echo -e "\n${RED}✖  Error: $*${RESET}\n" >&2
  exit 1
}

draw_progress() {
  local current=$1
  local total=$2
  local width=30
  local pct=$(( current * 100 / total ))
  local filled=$(( current * width / total ))
  local empty=$(( width - filled ))
  local bar=""
  for (( i=0; i<filled; i++ )); do bar+="█"; done
  for (( i=0; i<empty;  i++ )); do bar+="░"; done
  printf "\r  ${CYAN}${BOLD}[%s]${RESET} ${BOLD}%3d%%${RESET} ${DIM}(%d/%d)${RESET}   " \
    "$bar" "$pct" "$current" "$total"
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

scan_files() {
  echo ""
  echo -e "${CYAN}${BOLD}Scanning…${RESET}"
  local cutoff
  cutoff="$(cutoff_epoch "$DAYS")"
  FILES=()
  while IFS= read -r -d '' f; do
    is_excluded_extension "$f" && continue
    [[ "$(file_created_epoch "$f")" -ge "$cutoff" ]] && FILES+=("$f")
  done < <(find "$SRC" -type f -print0 2>/dev/null | sort -z)
  TOTAL=${#FILES[@]}
}

do_copy() {
  COPIED=0; SKIPPED=0; ERRORS=0
  echo ""
  for src_file in "${FILES[@]}"; do
    filename="$(basename "$src_file")"
    dst_file="${DST}/${filename}"

    if [[ -e "$dst_file" ]]; then
      src_size=$(stat -f%z "$src_file")
      dst_size=$(stat -f%z "$dst_file")
      if [[ "$src_size" == "$dst_size" ]]; then
        (( SKIPPED++ )) || true
        (( COPIED++ )) || true
        draw_progress "$COPIED" "$TOTAL"
        continue
      fi
    fi

    if cp -p "$src_file" "$dst_file" 2>/dev/null; then
      if command -v SetFile &>/dev/null; then
        BIRTH=$(GetFileInfo -d "$src_file" 2>/dev/null || true)
        [[ -n "$BIRTH" ]] && SetFile -d "$BIRTH" "$dst_file" 2>/dev/null || true
      fi
      (( COPIED++ )) || true
    else
      (( ERRORS++ )) || true
      (( COPIED++ )) || true
    fi
    draw_progress "$COPIED" "$TOTAL"
  done
  echo ""  # newline after progress bar
}

print_copy_summary() {
  local actual=$(( COPIED - SKIPPED - ERRORS ))
  echo ""
  echo -e "${CYAN}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
  echo -e "  ${GREEN}Done!${RESET}  Copied: ${BOLD}${actual}${RESET}  Skipped: ${BOLD}${SKIPPED}${RESET}  Errors: ${BOLD}${ERRORS}${RESET}"
  echo -e "${CYAN}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
  echo ""
}

# ── Main ──────────────────────────────────────────────────────
print_header

pick_folder SRC "Source folder (SD card path)" /Volumes
SRC="${SRC%/}"
[[ -d "$SRC" ]] || die "Source folder not found: $SRC"

pick_folder DST "Destination folder" /Volumes
DST="${DST%/}"
if [[ ! -d "$DST" ]]; then
  confirm "Destination does not exist. Create it?" || die "Aborted."
  mkdir -p "$DST"
  echo -e "${GREEN}✔  Created: $DST${RESET}"
fi

prompt DAYS "How many days back to copy? (0 = today only, by creation date)" "1"
[[ "$DAYS" =~ ^[0-9]+$ ]] || die "Days must be a non-negative integer."

# ── Main loop ─────────────────────────────────────────────────
while true; do

  scan_files

  if [[ $TOTAL -eq 0 ]]; then
    echo -e "${YELLOW}⚠  No matching files found.${RESET}"
    echo -e "${DIM}Try increasing the number of days or check the source path.${RESET}"
    echo ""
    prompt DAYS "How many days back to copy? (0 = today only, by creation date)" "$DAYS"
    [[ "$DAYS" =~ ^[0-9]+$ ]] || die "Days must be a non-negative integer."
    continue
  fi

  echo -e "${GREEN}✔  Found ${BOLD}${TOTAL}${RESET}${GREEN} file(s)${RESET}"
  echo ""

  confirm "Preview only? (dry run — no files will be copied)" && DRY_RUN=true || DRY_RUN=false

  if $DRY_RUN; then
    # ── Dry run: list files ──────────────────────────────────
    echo ""
    for src_file in "${FILES[@]}"; do
      echo -e "  ${DIM}[dry-run]${RESET} $(basename "$src_file")"
    done
    echo ""
    echo -e "${CYAN}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
    echo -e "  ${YELLOW}Dry run complete.${RESET} ${BOLD}${TOTAL}${RESET} file(s) would be copied."
    echo -e "${CYAN}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
    echo ""
    echo -e "  What would you like to do next?"
    echo -e "  ${BOLD}1)${RESET} Copy the files now"
    echo -e "  ${BOLD}2)${RESET} Change number of days and re-scan"
    echo -e "  ${BOLD}3)${RESET} Quit"
    echo ""
    echo -ne "${BOLD}Choice${RESET} ${DIM}[1/2/3]${RESET}: "
    read -r choice
    echo ""
    case "$choice" in
      1)
        do_copy
        print_copy_summary
        break
        ;;
      2)
        prompt DAYS "How many days back to copy? (0 = today only, by creation date)" "$DAYS"
        [[ "$DAYS" =~ ^[0-9]+$ ]] || die "Days must be a non-negative integer."
        continue
        ;;
      *)
        echo -e "${DIM}Goodbye!${RESET}\n"
        exit 0
        ;;
    esac
  else
    do_copy
    print_copy_summary
    break
  fi

done
