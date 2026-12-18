#!/usr/bin/env bash
# =============================================================
#  build_app.sh — Builds "Photo Copy.app" on your Mac
#  Run once from the same folder as copy_photos_gui.sh
# =============================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
HELPER="$SCRIPT_DIR/copy_photos_gui.sh"
ICON_SRC="$SCRIPT_DIR/AppIcon.png"
APP_NAME="Photo Copy"
APP_PATH="$SCRIPT_DIR/${APP_NAME}.app"

if [[ ! -f "$HELPER" ]]; then
  echo "✖  copy_photos_gui.sh not found next to this script."
  exit 1
fi

rm -rf "$APP_PATH"
echo "Building \"${APP_NAME}.app\"..."

TMP_AS="/tmp/photo_copy_build.applescript"
rm -f "$TMP_AS"

printf '%s\n' \
'use AppleScript version "2.4"' \
'use framework "AppKit"' \
'use scripting additions' \
'' \
'on run' \
'  set helperScript to (path to resource "copy_photos_gui.sh") as text' \
'  set helperPosix to POSIX path of helperScript' \
'' \
'  -- 1. Pick source folder' \
'  try' \
'    set srcAlias to (choose folder with prompt "Select your SD card or source folder:" default location (POSIX file "/Volumes"))' \
'    set srcPath to POSIX path of srcAlias' \
'    if srcPath ends with "/" then set srcPath to text 1 thru -2 of srcPath' \
'  on error' \
'    return' \
'  end try' \
'' \
'  -- 2. Pick destination folder' \
'  try' \
'    set dstAlias to (choose folder with prompt "Select the destination folder for your photos:")' \
'    set dstPath to POSIX path of dstAlias' \
'    if dstPath ends with "/" then set dstPath to text 1 thru -2 of dstPath' \
'  on error' \
'    return' \
'  end try' \
'' \
'  -- 3. Ask how many days back, and whether to copy only locked files' \
'  set opts to my askOptions()' \
'  if opts is missing value then return' \
'  set {daysBack, lockedOnly} to opts' \
'  if daysBack is "" then set daysBack to "1"' \
'  set lockedFlag to "0"' \
'  set lockedLabel to "No"' \
'  if lockedOnly then' \
'    set lockedFlag to "1"' \
'    set lockedLabel to "Yes"' \
'  end if' \
'' \
'  -- 4. Pre-scan: count matching files' \
'  set countCmd to "bash " & quoted form of helperPosix & " --count " & quoted form of srcPath & " " & quoted form of daysBack & " " & lockedFlag' \
'  try' \
'    set fileCount to do shell script countCmd' \
'  on error' \
'    set fileCount to "0"' \
'  end try' \
'' \
'  -- 5. Confirm with file count' \
'  set confirmMsg to "Ready to copy photos." & return & return & "Source:      " & srcPath & return & "Destination: " & dstPath & return & "Days back:   " & daysBack & return & "Locked only: " & lockedLabel & return & "Files found: " & fileCount' \
'  set confirmResult to display dialog confirmMsg with title "Photo Copy" buttons {"Quit", "Start Copy"} default button "Start Copy"' \
'  if button returned of confirmResult is "Quit" then return' \
'' \
'  -- 6. Run the copy — the shell script shows its own in-progress' \
'  --    notification and completion alert when done' \
'  do shell script "bash " & quoted form of helperPosix & " " & quoted form of srcPath & " " & quoted form of dstPath & " " & quoted form of daysBack & " " & quoted form of fileCount & " " & lockedFlag' \
'' \
'end run' \
'' \
'-- Window with a days-back field and a checkbox.' \
'-- Returns {daysText, lockedOnly}, or missing value on Quit.' \
'on askOptions()' \
'  set theAlert to current application'\''s NSAlert'\''s alloc()'\''s init()' \
'  theAlert'\''s setMessageText:"How many days back should photos be copied?"' \
'  theAlert'\''s setInformativeText:"Enter 0 for today only, 1 for yesterday and today, etc. Based on file creation date."' \
'  theAlert'\''s addButtonWithTitle:"Scan"' \
'  theAlert'\''s addButtonWithTitle:"Quit"' \
'' \
'  set theView to current application'\''s NSView'\''s alloc()'\''s initWithFrame:(current application'\''s NSMakeRect(0, 0, 300, 56))' \
'  set daysField to current application'\''s NSTextField'\''s alloc()'\''s initWithFrame:(current application'\''s NSMakeRect(0, 30, 300, 24))' \
'  daysField'\''s setStringValue:"1"' \
'  set lockBox to current application'\''s NSButton'\''s alloc()'\''s initWithFrame:(current application'\''s NSMakeRect(0, 0, 300, 20))' \
'  lockBox'\''s setButtonType:(current application'\''s NSSwitchButton)' \
'  lockBox'\''s setTitle:"Copy only locked files"' \
'  theView'\''s addSubview:daysField' \
'  theView'\''s addSubview:lockBox' \
'  theAlert'\''s setAccessoryView:theView' \
'  theAlert'\''s |window|()'\''s setInitialFirstResponder:daysField' \
'' \
'  current application'\''s NSApplication'\''s sharedApplication()'\''s activateIgnoringOtherApps:true' \
'  if (theAlert'\''s runModal()) as integer is not 1000 then return missing value' \
'  return {(daysField'\''s stringValue()) as text, ((lockBox'\''s state()) as integer) is 1}' \
'end askOptions' \
> "$TMP_AS"

osacompile -o "$APP_PATH" "$TMP_AS"
rm -f "$TMP_AS"

RESOURCES_DIR="$APP_PATH/Contents/Resources"
cp "$HELPER" "$RESOURCES_DIR/copy_photos_gui.sh"
chmod +x "$RESOURCES_DIR/copy_photos_gui.sh"

# ── App icon ──────────────────────────────────────────────────
if [[ -f "$ICON_SRC" ]]; then
  echo "Building app icon..."
  ICONSET_DIR="/tmp/photo_copy_icon.iconset"
  rm -rf "$ICONSET_DIR"
  mkdir -p "$ICONSET_DIR"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ICON_SRC" --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
    double=$(( size * 2 ))
    sips -z "$double" "$double" "$ICON_SRC" --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
  rm -rf "$ICONSET_DIR"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP_PATH/Contents/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :CFBundleIconFile AppIcon" "$APP_PATH/Contents/Info.plist"
  touch "$APP_PATH"
else
  echo "⚠  No icon found at $ICON_SRC — skipping custom icon."
fi

echo ""
echo "✔  Built: $APP_PATH"
echo ""
echo "Next steps:"
echo "  • Double-click \"${APP_NAME}.app\" to launch"
echo "  • Or drag it to your Applications folder"
echo "  • On first launch macOS may show a security prompt — right-click → Open"
echo ""
