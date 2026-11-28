#!/bin/zsh
# Builds the Mac app and puts it in /Applications. Run from anywhere: mac/install.sh
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.local/bin:/opt/homebrew/bin:$PATH"

xcodegen generate --quiet
# -skipPackagePluginValidation: SwiftTerm (the terminal in the Claude panel) has a build step Xcode would otherwise stop to ask about.
xcodebuild -project LukeOS.xcodeproj -scheme LukeOS -configuration Release \
  -derivedDataPath build -destination 'platform=macOS' -allowProvisioningUpdates \
  -skipPackagePluginValidation -quiet build

app="build/Build/Products/Release/LukeOS.app"
# Quit the running app, and keep the old web-wrapper app aside the first time.
osascript -e 'tell application id "com.lewisdesign.lukeos.mac" to quit' 2>/dev/null || true
if [[ -d /Applications/LukeOS.app ]]; then
  old=$(defaults read /Applications/LukeOS.app/Contents/Info CFBundleIdentifier 2>/dev/null || echo "")
  if [[ "$old" != "com.lewisdesign.lukeos.mac" ]]; then
    osascript -e "tell application id \"$old\" to quit" 2>/dev/null || true
    rm -rf "/Applications/LukeOS (old).app"
    mv /Applications/LukeOS.app "/Applications/LukeOS (old).app"
  else
    rm -rf /Applications/LukeOS.app
  fi
fi
cp -R "$app" /Applications/LukeOS.app
echo "Installed /Applications/LukeOS.app"
[[ "${1:-}" == "--open" ]] && open /Applications/LukeOS.app
