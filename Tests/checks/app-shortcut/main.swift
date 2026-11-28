import Foundation

// The production shortcut task drives these in-memory counterparts of discovery
// and the stream session. No lock or keyboard on the machine is touched.
struct SavedMac {
    let macID = "paired"
    let name = "Mac"
    var revoked: Bool?
    var newKey: Bool?
    var lastConnectedAt: Date?
    let pairedAt = Date()
}
struct Row {
    enum Route { case network, remote }
    enum Door { case plain, paired }
    var savedID = "paired"
    var route = Route.network
    var door = Door.paired
}
final class StreamClient {
    var shortcutTask: Task<Void, Never>?
    var shortcutID: UUID?
    var shortcutMessage: String?
    var shortcutError: String?
    var savedMacs = [SavedMac()]
    var session: SavedMac?
    var connected = false
    var remoteDial: Bool?
    var macs = [Row()]
    var sessionListed = false
    var shortcutConnectionBusy: Bool { session != nil || remoteDial != nil }
    enum DialReason { case tap }
    func dialSaved(_ id: String, why: DialReason) { actions.append("connect"); session = savedMacs.first }
    func dial(_ row: Row, macID: String?, tap: Bool) -> Bool {
        precondition(!tap)
        actions.append("connect")
        session = savedMacs.first
        return true
    }
    struct Settings { var host: Host? = Host() }
    struct Host { var sessionPaired: Bool? = true }
    var settings = Settings()
    var lockWhy: LockedMac.Why?
    var shortcutSupport = true
    var windows: [WindowInfo] = []
    var apps: [AppInfo] = []
    var active = StreamSource.none
    var shortcutBundleID: String?
    var actions: [String] = []

    func select(_ source: StreamSource) { actions.append("select"); active = source }
    func askForDesktopByItself() { precondition(shortcutID == nil); select(.desktop) }
    func launch(bundleID: String) { actions.append("legacy launch " + bundleID) }
    func send(_ kind: StreamMessageKind, payload: Data) {
        switch kind {
        case .shortcutUnlock:
            precondition(Wire.decode(UUID.self, from: payload) == shortcutID)
            actions.append("unlock")
        case .launchApp:
            let request = Wire.decode(LaunchApp.self, from: payload)!
            precondition(request.fromShortcut == true)
            actions.append("open " + request.bundleID)
        default: fatalError()
        }
    }
}

@main struct Check {
    @MainActor static func main() async throws {
        let link = SillLinks.destination(in: URL(string: "pocketsill:///remote-controller?name=ChatGPT")!)!
        let controls = SillLinks.destination(in: URL(string: "pocketsill:///remote-controller?name=macOS")!)!
        precondition(controls == .macOS)
        precondition(link == .app("ChatGPT"))
        precondition(SillLinks.destination(in: URL(string: "pocketsill:///remote-controller?name=Visual%20Studio%20Code")!) == .app("Visual Studio Code"))
        for bad in ["sill:///remote-controller?name=ChatGPT", "pocketsill://other/remote-controller?name=A",
                    "pocketsill:///remote-controller?name=", "pocketsill:///remote-controller?name=A&name=B"] {
            precondition(SillLinks.destination(in: URL(string: bad)!) == nil)
        }
        let app = AppInfo(name: "ChatGPT", bundleID: "com.openai.chat")
        let window = WindowInfo(id: 7, title: "Conversation", appName: app.name, bundleID: app.id, width: 600, height: 800)
        let c = StreamClient()
        func tick() async throws { try await Task.sleep(for: .milliseconds(300)) }
        c.beginAppShortcut(link)
        try await tick()
        precondition(c.actions == ["connect"])
        c.connected = true
        c.apps = [app]
        c.lockWhy = .screenLocked
        try await tick()
        precondition(c.actions == ["connect"]) // the admitted stream has not listed its windows yet
        c.sessionListed = true
        try await tick(); try await tick()
        precondition(c.actions == ["connect", "unlock"])
        c.lockWhy = nil
        try await tick(); try await tick()
        precondition(c.actions == ["connect", "unlock", "open " + app.id])
        c.windows = [window]
        try await tick(); try await tick()
        precondition(c.actions.last == "select" && c.shortcutID == nil && c.shortcutBundleID == app.id)
        c.savedMacs = []
        c.beginAppShortcut(link)
        try await tick()
        precondition(c.actions.count == 4 && c.shortcutID == nil) // warm link, active window
        c.lockWhy = .otherUser
        c.beginAppShortcut(link)
        try await tick()
        precondition(c.shortcutError != nil && c.actions.count == 4)
        c.lockWhy = .screenLocked
        c.shortcutSupport = false
        c.beginAppShortcut(link)
        try await tick()
        precondition(c.shortcutError != nil && c.actions.count == 4)
        c.lockWhy = nil
        c.windows = []; c.apps = []; c.active = .none
        c.beginAppShortcut(link)
        try await tick()
        c.cancelAppShortcut()
        c.apps = [app]
        try await tick()
        precondition(c.actions.count == 4)
        c.connected = false
        c.session = nil
        c.beginAppShortcut(link)
        try await tick()
        precondition(c.shortcutError != nil && c.shortcutID == nil)
        let official = StreamClient()
        official.connected = true
        official.sessionListed = true
        official.lockWhy = .screenLocked
        official.beginAppShortcut(controls)
        try await tick(); try await tick()
        precondition(official.actions == ["unlock"] && official.active == .none)
        official.lockWhy = nil
        try await tick()
        precondition(official.active == .desktop && official.actions == ["unlock", "select"])
        official.windows = [window]
        official.beginAppShortcut(link)
        try await tick(); try await tick()
        precondition(official.active == .window(window.id) && official.shortcutBundleID == app.id)
        official.beginAppShortcut(controls)
        try await tick()
        precondition(official.active == .window(window.id) && official.shortcutBundleID == nil)
        precondition(official.shortcutID == nil && official.actions == ["unlock", "select", "select"])
        var main = window
        main.bundleID = "com.openai.codex"
        var panel = main
        panel.id = 2019
        panel.title = "Computer Use Controls"
        panel.isSystemDialog = true
        var overlay = panel
        overlay.id = 2020
        overlay.title = "Computer Use"
        official.windows = [panel, overlay, main]
        official.active = .window(panel.id)
        official.beginAppShortcut(link)
        try await tick(); try await tick()
        precondition(official.shortcutID == nil && official.active == .window(main.id))
        precondition(official.windows.filter(\.allowsAutomaticAppSelection) == [main])
        var sameTitle = panel
        sameTitle.isSystemDialog = false
        precondition(sameTitle.allowsAutomaticAppSelection)
        print("ChatGPT window retained with both Computer Use panels present.")
        print("Official controller routing, unlock, default desktop and warm window reuse passed.")
        print("App shortcut URL, discovery, trust, unlock, launch, window selection, reuse and cancellation passed.")
    }
}
