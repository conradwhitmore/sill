import Foundation
import CoreGraphics

/// Only an explicit app shortcut on an authenticated session reaches this helper.
@MainActor
package final class ShortcutUnlock {
    nonisolated package static let accountLoginOnly = Bundle.main.bundleIdentifier == "com.wentangpeng.pocketsill.helper"
    package static let preference = "PocketSill.allowShortcutUnlock"
    nonisolated static let postSuccessGrace: Duration = .seconds(5)
    nonisolated static let failureCooldown: Duration = .seconds(30)

    enum Decision: Equatable {
        case run
        case ignore
        case fail(String)
    }

    private var running = false
    private var lastAttempt: ContinuousClock.Instant?
    private var lastSuccessExit: ContinuousClock.Instant?

    /// Pure decision rule for whether a shortcut unlock request should launch `mac-unlock`,
    /// wait quietly (already unlocked, in flight, or settling after a successful run), or fail.
    nonisolated static func decide(
        enabled: Bool,
        helperExecutable: Bool,
        screenLocked: Bool,
        running: Bool,
        sinceLastAttempt: Duration?,
        sinceLastSuccessExit: Duration?
    ) -> Decision {
        guard enabled else {
            return .fail("请在 Mac 的 PocketSill 设备设置中启用快捷方式解锁。")
        }
        guard helperExecutable else {
            return .fail("Mac 缺少可执行的 ~/.local/bin/mac-unlock。")
        }
        guard !running else { return .ignore } // all clients observe the same confirmed unlock
        // Check actual lock state before any cooldown: while SessionLock is finishing its
        // post-unlock settle window, the console is already unlocked and should never fail.
        guard screenLocked else { return .ignore }
        // Give loginwindow a brief grace window after a clean exit before treating still-locked
        // as an ineffective attempt.
        if let sinceLastSuccessExit, sinceLastSuccessExit < postSuccessGrace {
            return .ignore
        }
        if let sinceLastAttempt, sinceLastAttempt < failureCooldown {
            return .fail("刚刚尝试过解锁，请稍后再试。")
        }
        return .run
    }

    /// Confirmed unlocked: clear any prior failure/settle timestamps so a future lock unlocks immediately.
    func didUnlock() {
        lastAttempt = nil
        lastSuccessExit = nil
    }

    func request(onSucceeded: (@MainActor () -> Void)? = nil, failed: @escaping @MainActor (String) -> Void) {
        let enabled = UserDefaults.standard.bool(forKey: Self.preference)
        let helper = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/mac-unlock")
        let helperExecutable = FileManager.default.isExecutableFile(atPath: helper.path)
        // The stream gate treats an unknown reading conservatively as locked. Only
        // positive evidence that this user's console is locked may start the helper.
        let screenLocked: Bool = {
            guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
            return (session["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue == true
                && (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true
        }()
        if !running && !screenLocked {
            didUnlock()
        }
        let now = ContinuousClock.now
        let decision = Self.decide(
            enabled: enabled,
            helperExecutable: helperExecutable,
            screenLocked: screenLocked,
            running: running,
            sinceLastAttempt: lastAttempt.map { $0.duration(to: now) },
            sinceLastSuccessExit: lastSuccessExit.map { $0.duration(to: now) }
        )
        switch decision {
        case .ignore:
            return
        case .fail(let message):
            failed(message)
            return
        case .run:
            break
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        process.arguments = ["-u", helper.path, "unlock", "--authorize", "--clear-first"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        process.terminationHandler = { proc in
            let code = proc.terminationStatus
            Task { @MainActor in
                self.running = false
                if code == 0 {
                    self.lastSuccessExit = .now
                    onSucceeded?()
                } else {
                    self.lastSuccessExit = nil
                    failed("Mac 解锁工具返回 \(code)。请检查 MacUnlock 的配置后再试。")
                }
            }
        }
        do {
            try process.run()
            running = true
            lastAttempt = now
            lastSuccessExit = nil
        } catch {
            failed("启动 Mac 解锁工具失败：\(error.localizedDescription)")
        }
    }
}
