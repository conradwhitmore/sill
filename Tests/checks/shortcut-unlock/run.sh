#!/bin/bash
# ShortcutUnlock.decide (Sources/SillHost/ShortcutUnlock.swift): unlock request gating across
# unlocked settle windows, concurrent requests, post-success grace, unlock resets, and failure
# cooldowns. Compiled alone with swiftc (Foundation and CoreGraphics).
#   Tests/checks/shortcut-unlock/run.sh             compile and run the check
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
swiftc -O -package-name sill Sources/SillHost/ShortcutUnlock.swift "$here/main.swift" -o "$out/check"
"$out/check"
