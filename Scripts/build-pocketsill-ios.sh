#!/bin/bash
# Build the phone client for the current Mac's Remote Login account.
set -euo pipefail
cd "$(dirname "$0")/.."
keys=$(awk '{print $1 " " $2}' /etc/ssh/ssh_host_{ed25519,ecdsa}_key.pub | paste -sd ',' -)
exec xcodebuild -project iOSClient/Sill.xcodeproj -scheme Sill -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath .build/ios \
  "POCKETSILL_HOST=$(scutil --get LocalHostName).local" "POCKETSILL_USER=$(id -un)" \
  "POCKETSILL_KEYS=$keys" "$@" build
