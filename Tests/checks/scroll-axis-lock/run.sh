#!/bin/bash
# ScrollAxisLock (Sources/SillHost/ScrollAxisLock.swift): horizontal axis locking and gain for
# phased trackpad scroll gestures, passthrough for vertical/diagonal pans, micro-gesture flushing,
# and horizontal momentum filtering. Compiled alone with swiftc (CoreGraphics and Foundation).
#   Tests/checks/scroll-axis-lock/run.sh             compile and run the check
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
swiftc -O Sources/SillHost/ScrollAxisLock.swift "$here/main.swift" -o "$out/check"
"$out/check"
