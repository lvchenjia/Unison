#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Unison.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -target arm64-apple-macos13.0 \
  Sources/AudioControl.swift \
  Sources/AudioBackend.swift \
  Sources/LaunchAtLogin.swift \
  Sources/VolumeFeedback.swift \
  Sources/VolumeKeyTap.swift \
  Sources/VolumeState.swift \
  Sources/VolumeModel.swift \
  Sources/Components.swift \
  Sources/HUD.swift \
  Sources/SoundPanelLayout.swift \
  Sources/SoundPanelView.swift \
  Sources/DockExposeMonitor.swift \
  Sources/SoundPanelController.swift \
  Sources/StatusIconView.swift \
  Sources/SettingsView.swift \
  Sources/SettingsWindowController.swift \
  Sources/MenuPanel.swift \
  Sources/AppDelegate.swift \
  Sources/main.swift \
  -o "$APP/Contents/MacOS/Unison"

cp Info.plist "$APP/Contents/Info.plist"
cp Sources/Assets/*.png "$APP/Contents/Resources/"

# Speaker glyphs used by the system volume HUD (OSDUIHelper's own PDF assets).
OSD_RES="/System/Library/CoreServices/OSDUIHelper.app/Contents/Resources"
cp "$OSD_RES/Volume.pdf" "$APP/Contents/Resources/Volume.pdf"
cp "$OSD_RES/Mute.pdf" "$APP/Contents/Resources/Mute.pdf"

# Use a stable local code-signing identity so TCC/Accessibility records a
# certificate-based designated requirement instead of the ad-hoc cdhash.
# Rebuilding with the same identity keeps the granted permission valid.
SIGN_IDENTITY="${UNISON_SIGN_IDENTITY:-Unison Local}"
if security find-identity -p codesigning 2>/dev/null | grep -q "\"$SIGN_IDENTITY\""; then
  codesign --force --timestamp=none --sign "$SIGN_IDENTITY" --identifier local.multivol "$APP"
else
  echo "warning: code-signing identity '$SIGN_IDENTITY' not found; falling back to ad-hoc signing" >&2
  codesign --force --sign - --identifier local.multivol "$APP"
fi

echo "Built $APP"
