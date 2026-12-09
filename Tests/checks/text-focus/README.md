# `text-focus`

**Checks:** `AppTextFocusReader.decide` (`Sources/SillHost/AppTextFocusReader.swift`) decides whether
a tap in a streamed app should show or hide the iOS software keyboard from the focused AX element,
its frame, the hit-tested AX element, whether focus moved, and whether the app was already frontmost.
Covers Electron/Chromium chat apps (such as Antigravity) where clicking blank areas leaves DOM focus
in the composer, placeholder overlays inside an empty input box, interactive buttons that move focus
to an editor, and apps whose focused element has no frame or no value.

**Compiles:** `Sources/SillHost/AppTextFocusReader.swift` with `main.swift` (CoreGraphics,
ApplicationServices, Foundation).
