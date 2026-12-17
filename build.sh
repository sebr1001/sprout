#!/bin/zsh
# Builds Sprout.app and puts it in /Applications.
# Usage: ./build.sh               (build and install)
#        ./build.sh --no-install
set -euo pipefail
cd "${0:A:h}"

swift build -c release
app="build/Sprout.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
bin="$(swift build -c release --show-bin-path)"
cp "$bin/Sprout" "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/Info.plist"
mkdir -p "$app/Contents/Resources"
cp Resources/Sprout.icns "$app/Contents/Resources/"
# The fonts for formulas in answers.
cp -R Resources/MathFonts "$app/Contents/Resources/"
# A quiet grey as the accent color, for what macOS draws itself, such as the selected chat in the sidebar; Sprout's
# own buttons are green. Needs actool, which comes with Xcode; without it macOS uses the system's accent color there.
if xcrun --find actool >/dev/null 2>&1 && xcrun actool Resources/Assets.xcassets --compile "$app/Contents/Resources" \
    --platform macosx --minimum-deployment-target 27.0 --accent-color AccentColor \
    --output-partial-info-plist build/assets-info.plist >/dev/null; then
  echo "Accent color: grey"
else
  echo "Note: no actool (part of Xcode), so macOS draws selections in the system's accent color."
fi

# Signed with the development certificate, so macOS keeps the microphone permission across rebuilds.
identity=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
codesign --force --sign "${identity:--}" "$app"

if [[ "${1:-}" != "--no-install" ]]; then
  rm -rf /Applications/Sprout.app
  cp -R "$app" /Applications/
  echo "Installed: /Applications/Sprout.app"
fi
