import Foundation

var passed = 0
var failed = 0

func check(_ actual: ShortcutUnlock.Decision, _ expected: ShortcutUnlock.Decision, _ label: String, line: Int = #line) {
    if actual == expected {
        passed += 1
    } else {
        failed += 1
        print("FAIL line \(line): \(label): got \(actual), expected \(expected)")
    }
}

// 1. Disabled preference fails.
check(
    ShortcutUnlock.decide(
        enabled: false,
        helperExecutable: true,
        screenLocked: true,
        running: false,
        sinceLastAttempt: nil,
        sinceLastSuccessExit: nil
    ),
    .fail("请在 Mac 的 PocketSill 设备设置中启用快捷方式解锁。"),
    "disabled preference fails"
)

// 2. Missing helper fails.
check(
    ShortcutUnlock.decide(
        enabled: true,
        helperExecutable: false,
        screenLocked: true,
        running: false,
        sinceLastAttempt: nil,
        sinceLastSuccessExit: nil
    ),
    .fail("Mac 缺少可执行的 ~/.local/bin/mac-unlock。"),
    "missing helper fails"
)

// 3. Already running request ignores duplicate without error.
check(
    ShortcutUnlock.decide(
        enabled: true,
        helperExecutable: true,
        screenLocked: true,
        running: true,
        sinceLastAttempt: .seconds(1),
        sinceLastSuccessExit: nil
    ),
    .ignore,
    "in-flight unlock ignores duplicate"
)

// 4. Console already unlocked during SessionLock settle window ignores duplicate even within 30s of last attempt.
check(
    ShortcutUnlock.decide(
        enabled: true,
        helperExecutable: true,
        screenLocked: false,
        running: false,
        sinceLastAttempt: .seconds(2),
        sinceLastSuccessExit: .seconds(1)
    ),
    .ignore,
    "unlocked console during settle ignores duplicate instead of cooldown error"
)

// 5. Within post-success grace window (< 5s) while loginwindow finishes dismissing lock screen -> ignore.
check(
    ShortcutUnlock.decide(
        enabled: true,
        helperExecutable: true,
        screenLocked: true,
        running: false,
        sinceLastAttempt: .seconds(4),
        sinceLastSuccessExit: .seconds(2)
    ),
    .ignore,
    "post-success grace window ignores duplicate"
)

// 6. Still locked past post-success grace (>= 5s) and within failure cooldown (< 30s) -> cooldown error.
check(
    ShortcutUnlock.decide(
        enabled: true,
        helperExecutable: true,
        screenLocked: true,
        running: false,
        sinceLastAttempt: .seconds(10),
        sinceLastSuccessExit: .seconds(6)
    ),
    .fail("刚刚尝试过解锁，请稍后再试。"),
    "ineffective unlock still locked after grace hits cooldown"
)

// 7. Previous attempt failed (no success exit) and within 30s -> cooldown error.
check(
    ShortcutUnlock.decide(
        enabled: true,
        helperExecutable: true,
        screenLocked: true,
        running: false,
        sinceLastAttempt: .seconds(12),
        sinceLastSuccessExit: nil
    ),
    .fail("刚刚尝试过解锁，请稍后再试。"),
    "failed unlock within 30s hits cooldown"
)

// 8. Previous attempt failed, >= 30s elapsed -> allowed to retry.
check(
    ShortcutUnlock.decide(
        enabled: true,
        helperExecutable: true,
        screenLocked: true,
        running: false,
        sinceLastAttempt: .seconds(30),
        sinceLastSuccessExit: nil
    ),
    .run,
    "failed unlock after 30s can retry"
)

// 9. After confirmed unlock reset (sinceLastAttempt == nil), an immediate re-lock runs right away.
check(
    ShortcutUnlock.decide(
        enabled: true,
        helperExecutable: true,
        screenLocked: true,
        running: false,
        sinceLastAttempt: nil,
        sinceLastSuccessExit: nil
    ),
    .run,
    "fresh lock cycle after unlock runs immediately"
)

print("shortcut-unlock: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
