# `shortcut-unlock`

**Checks:** `ShortcutUnlock.decide` (`Sources/SillHost/ShortcutUnlock.swift`) decides whether an
authenticated app-shortcut unlock request launches `mac-unlock`, waits silently, or reports a
failure. Verifies that an already-unlocked console or a post-success settle window ignores duplicate
requests instead of failing with a cooldown error, that running requests coalesce, that clearing
timestamps after an unlock permits immediate re-unlock on a subsequent lock, and that genuinely
failed or ineffective attempts still respect the failure cooldown.

**Compiles:** `Sources/SillHost/ShortcutUnlock.swift` with `main.swift` (Foundation, CoreGraphics).
