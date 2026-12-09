#!/bin/bash
# AppTextFocusReader.decide (Sources/SillHost/AppTextFocusReader.swift): keyboard show/hide rule
# for taps inside an editor, on placeholder overlays, on non-blurring whitespace, and on buttons
# that move focus into an editor. Compiled alone with swiftc (ApplicationServices).
#   Tests/checks/text-focus/run.sh             compile and run the check
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
swiftc -O Sources/SillHost/AppTextFocusReader.swift "$here/main.swift" -o "$out/check"
"$out/check"
