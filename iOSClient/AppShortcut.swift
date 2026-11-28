import Foundation
import StreamProtocol

extension StreamClient {
    func cancelAppShortcut() {
        shortcutTask?.cancel()
        shortcutTask = nil
        shortcutID = nil
        shortcutMessage = nil
    }

    func endAppShortcut(error: String) {
        cancelAppShortcut()
        shortcutError = error
    }

    func beginAppShortcut(_ target: SillLinks.Destination) {
        cancelAppShortcut()
        shortcutError = nil
        shortcutBundleID = nil
        let request = UUID()
        shortcutID = request
        shortcutMessage = "正在打开 \(target.name)…"
        let startedConnected = connected
        shortcutTask = Task { @MainActor [weak self] in
            await self?.openShortcut(target, request: request, startedConnected: startedConnected)
        }
    }

    /// Use the session that owns the stream screen, including one already connecting.
    /// Only an idle cold start needs to find the last Mac and dial its normal stream.
    @MainActor private func openShortcut(_ target: SillLinks.Destination, request: UUID, startedConnected: Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(45))
        var usedSession = startedConnected
        var askedUnlock = false
        var opened = false
        var lastPick: ContinuousClock.Instant?
        var bundleID: String?
        var timeout = "Mac 暂时不可用。"

        while shortcutID == request, !Task.isCancelled, ContinuousClock.now < deadline {
            if !connected {
                if shortcutConnectionBusy {
                    usedSession = true
                } else if usedSession {
                    endAppShortcut(error: "Mac 连接已结束。")
                    return
                } else {
                    guard let mac = savedMacs.filter({ $0.revoked != true && $0.newKey != true }).max(by: {
                        ($0.lastConnectedAt ?? $0.pairedAt) < ($1.lastConnectedAt ?? $1.pairedAt)
                    }) else {
                        endAppShortcut(error: "当前没有可复用的 Mac 会话或连接记录。")
                        return
                    }
                    showShortcutMessage("正在连接 \(mac.name)…")
                    if let row = macs.first(where: { $0.savedID == mac.macID && ($0.route == .remote || $0.door != .plain) }) {
                        usedSession = true
                        if row.route == .remote {
                            dialSaved(mac.macID, why: .tap)
                        } else if !dial(row, macID: mac.macID, tap: false) {
                            endAppShortcut(error: "现有连接记录暂时无法使用。")
                            return
                        }
                    }
                }
            } else if sessionListed {
                usedSession = true
                switch lockWhy {
                case .otherUser:
                    endAppShortcut(error: "Mac 当前显示登录窗口或其他用户的会话。请先登录此账户。")
                    return
                case .screenLocked:
                    guard shortcutSupport else {
                        endAppShortcut(error: "请更新 Mac 上的 PocketSill Helper 后使用自动解锁。")
                        return
                    }
                    showShortcutMessage("正在解锁 Mac…")
                    timeout = "Mac 未确认解锁。请检查 MacUnlock 后再试。"
                    if !askedUnlock {
                        askedUnlock = true
                        send(.shortcutUnlock, payload: Wire.encode(request))
                    }
                case nil:
                    guard case .app(let name) = target else {
                        cancelAppShortcut()
                        if active == .none { askForDesktopByItself() }
                        return
                    }
                    showShortcutMessage("正在打开 \(name)…")
                    timeout = "Mac 没有显示 \(name) 的可共享窗口。"
                    let matches: (String) -> Bool = { $0.caseInsensitiveCompare(name) == .orderedSame }
                    if bundleID == nil {
                        let ids = Set(windows.filter { matches($0.appName) || matches($0.bundleID) }.map(\.bundleID)
                                      + apps.filter { matches($0.name) || matches($0.bundleID) }.map(\.bundleID))
                        if ids.count > 1 {
                            endAppShortcut(error: "Mac 上有多个同名 App，请在链接的 name 中使用 Bundle ID。")
                            return
                        }
                        bundleID = ids.first
                        if bundleID == nil { timeout = "在 Mac 上找不到 \(name)。" }
                    }
                    if let bundleID {
                        let siblings = windows.filter { $0.bundleID == bundleID }
                        let candidates = siblings.filter(\.allowsAutomaticAppSelection)
                        if case .window(let id) = active, candidates.contains(where: { $0.id == id }) {
                            shortcutBundleID = bundleID
                            cancelAppShortcut()
                            return
                        }
                        if let first = candidates.first, lastPick.map({ $0.duration(to: .now) >= .seconds(4) }) ?? true {
                            // A host may drop a pick during another source switch. Retry the window
                            // selection while it is listed, without launching an app a second time.
                            lastPick = .now
                            if shortcutSupport && candidates.count > 1 && siblings.count == candidates.count {
                                openShortcutApp(bundleID)
                            } else {
                                select(.window(first.id))
                            }
                        } else if candidates.isEmpty && !opened {
                            opened = true
                            if shortcutSupport { openShortcutApp(bundleID) } else { launch(bundleID: bundleID) }
                        }
                    }
                }
            }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        }
        if shortcutID == request { endAppShortcut(error: timeout) }
    }

    private func showShortcutMessage(_ message: String) {
        if shortcutMessage != message { shortcutMessage = message }
    }

    private func openShortcutApp(_ bundleID: String) {
        send(.launchApp, payload: Wire.encode(LaunchApp(bundleID: bundleID, fromShortcut: true)))
    }
}
