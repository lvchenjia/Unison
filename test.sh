#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p build
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 \
  Sources/AudioControl.swift \
  Sources/AudioBackend.swift \
  Sources/LaunchAtLogin.swift \
  Sources/VolumeFeedback.swift \
  Sources/VolumeKeyTap.swift \
  Sources/VolumeState.swift \
  Sources/VolumeModel.swift \
  Sources/SoundPanelLayout.swift \
  Tests/main.swift \
  -o build/multivol-tests
./build/multivol-tests
