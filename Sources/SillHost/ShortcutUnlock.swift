import Foundation
import CoreGraphics

/// Only an explicit app shortcut on an authenticated session reaches this helper.
@MainActor
package final class ShortcutUnlock {
    nonisolated package static let accountLoginOnly = Bundle.main.bundleIdentifier == "com.wentangpeng.pocketsill.helper"
    package static let preference = "PocketSill.allowShortcutUnlock"
    private var running = false
    private var lastAttempt: ContinuousClock.Instant?

    func request(failed: @escaping @MainActor (String) -> Void) {
        guard UserDefaults.standard.bool(forKey: Self.preference) else {
            failed("请在 Mac 的 PocketSill 设备设置中启用快捷方式解锁。")
            return
        }
        let helper = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/mac-unlock")
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            failed("Mac 缺少可执行的 ~/.local/bin/mac-unlock。")
            return
        }
        guard !running else { return } // all clients observe the same confirmed unlock
        guard lastAttempt.map({ $0.duration(to: .now) >= .seconds(30) }) ?? true else {
            failed("刚刚尝试过解锁，请稍后再试。")
            return
        }
        // The stream gate treats an unknown reading conservatively as locked. Only
        // positive evidence that this user's console is locked may start the helper.
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              (session["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue == true,
              (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true else {
            // If the owner has just unlocked it, the normal window list will resume the shortcut.
            return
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
                if code != 0 { failed("Mac 解锁工具返回 \(code)。请检查 MacUnlock 的配置后再试。") }
            }
        }
        do {
            try process.run()
            running = true
            lastAttempt = .now
        } catch {
            failed("启动 Mac 解锁工具失败：\(error.localizedDescription)")
        }
    }
}
