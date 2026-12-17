# `scroll-axis-lock`

**Checks:** `ScrollAxisLock` (`Sources/SillHost/ScrollAxisLock.swift`) locks predominantly
horizontal phased scroll gestures to the X axis (zeroing vertical jitter and applying horizontal
gain), passes vertical and diagonal gestures through unchanged, flushes tiny micro-gestures on end,
and keeps momentum of a horizontal swipe locked to X without vertical drift.

**Compiles:** `Sources/SillHost/ScrollAxisLock.swift` with `main.swift` (CoreGraphics, Foundation).
