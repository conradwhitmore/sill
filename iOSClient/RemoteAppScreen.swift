import SwiftUI
import StreamProtocol

/// A home-screen app shortcut owns the entire content area in either orientation.
struct RemoteAppScreen: View {
    @ObservedObject var client: StreamClient
    @State private var input = InputOverlayProxy()
    @State private var zoom = StreamZoomModel()
    @State private var keyboardShown = false
    @State private var commands = false
    @State private var menuOpen = false
    @State private var openKeyboardAfterSheet = false
    @AppStorage(StreamClient.pictureInPictureKey) private var pictureInPicture = PictureInPicturePolicy.defaultOn
    @AppStorage(StreamClient.pictureInPictureBottomPercentKey) private var bottomPercent = PictureInPicturePolicy.fullHeight
    @AppStorage(StreamClient.pictureInPictureSkipInputKey) private var skipInputArea = false

    private var pictureCrop: PictureInPicturePolicy.Crop {
        .init(heightPercent: bottomPercent, skipInputArea: skipInputArea)
    }

    var body: some View {
        GeometryReader { visible in
            GeometryReader { full in
                let portrait = full.size.height > full.size.width
                let viewport = portrait ? full.size : visible.size
                // Align the bottom of the full portrait window with the top of the keyboard.
                // The image and its input overlay share the same frame and translation.
                surface
                    .frame(width: viewport.width, height: viewport.height)
                    .offset(y: portrait ? min(0, visible.size.height - full.size.height) : 0)
                    .task(id: viewport) {
                        if client.lastViewport != nil {
                            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                        }
                        client.sendViewport(Viewport(width: viewport.width, height: viewport.height,
                                                     scale: 1, fps: StreamClient.wantedFPS()))
                    }
            }
            .ignoresSafeArea(.all, edges: .bottom)
        }
        .clipped()
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .ignoresSafeArea(.container, edges: .vertical)
        .onAppear {
            let proxy = input
            client.onCaretMayMove = { [weak proxy] in proxy?.caretMayHaveMoved() }
            client.setPointerLayout(portrait: false)
        }
        .onReceive(HardwareKeyboardMonitor.shared.$attached) { input.update(attached: $0) }
        .onChange(of: client.appTextFocus) { _, focus in
            guard !commands, let focus, focus.window == client.targetWindow?.id else { return }
            input.setKeyboard(shown: focus.editable && !HardwareKeyboardMonitor.shared.attached)
        }
        .onChange(of: client.shortcutBundleID) { _, _ in
            input.setKeyboard(shown: false)
            zoom.reset()
        }
        .onChange(of: client.lockWhy) { _, why in
            if why != nil { commands = false; input.setKeyboard(shown: false) }
        }
        .accessibilityAction(named: "App 菜单") { commands = true }
        .sheet(isPresented: $commands, onDismiss: {
            if openKeyboardAfterSheet {
                openKeyboardAfterSheet = false
                input.setKeyboard(shown: true)
            }
        }) {
            List {
                if client.menus.hasMenus {
                    Label("App 菜单", systemImage: "menubar.rectangle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay { MacMenuTrigger(client: client, open: $menuOpen, onOpen: {}, onClose: { commands = false }) }
                }
                Button {
                    openKeyboardAfterSheet = !keyboardShown
                    input.setKeyboard(shown: false)
                    commands = false
                } label: {
                    Label(keyboardShown ? "收起键盘" : "显示键盘", systemImage: "keyboard")
                }
                if PictureInPicture.supported {
                    Toggle(isOn: $pictureInPicture) {
                        Label("画中画", systemImage: "pip")
                    }
                    .onChange(of: pictureInPicture) { _, _ in
                        client.pictureInPicturePreferenceChanged()
                    }
                    if pictureInPicture {
                        Toggle("跳过底部输入区（\(PictureInPicturePolicy.inputAreaPercent)%）", isOn: $skipInputArea)
                            .onChange(of: skipInputArea) { _, _ in
                                client.pictureInPicturePreferenceChanged()
                            }
                        VStack(alignment: .leading, spacing: 8) {
                            let title = skipInputArea ? "输入区上方显示" : "画中画显示底部"
                            LabeledContent(title, value: "\(pictureCrop.heightPercent)%")
                            Slider(value: Binding(
                                get: { Double(pictureCrop.heightPercent) },
                                set: { bottomPercent = Int($0.rounded()) }
                            ), in: Double(PictureInPicturePolicy.bottomPercentRange.lowerBound)...Double(PictureInPicturePolicy.fullHeight - pictureCrop.skippedBottomPercent), step: 1)
                            .accessibilityLabel(title)
                            .accessibilityValue("\(pictureCrop.heightPercent)%")
                        }
                        .onChange(of: bottomPercent) { _, _ in
                            client.pictureInPicturePreferenceChanged()
                        }
                    }
                }
                let windows = client.windows.filter { $0.bundleID == client.shortcutBundleID }
                if windows.count > 1 {
                    Section(client.destination.name) {
                        ForEach(windows) { window in
                            Button(window.title.isEmpty ? window.appName : window.title) {
                                client.select(.window(window.id))
                                commands = false
                            }
                        }
                    }
                }
            }
            .presentationDetents([.medium]).presentationDragIndicator(.visible)
        }
    }

    private var surface: some View {
        ZStack {
            Color.black
            ZoomedStreamView(client: client, zoom: zoom)
            InputOverlay(videoSize: client.videoSize, send: { event in
                if client.targetWindow != nil { client.sendInput(event) }
            }, setOwnPointer: { client.setOwnPointer($0, from: $1) },
            proxy: input, isKeyboardShown: $keyboardShown,
            macRepeatsKeys: { KeyTyping.macRepeats(keyRepeat: client.hostKeyRepeat) },
            readZoom: { zoom.zoom }, writeZoom: { zoom.set($0) },
            showAppCommands: { commands = true })
            .allowsHitTesting(client.targetWindow != nil && client.shortcutMessage == nil)
            if client.targetWindow == nil || client.shortcutMessage != nil {
                Color.black
                if client.shortcutMessage == nil {
                    VStack(spacing: 16) {
                        Text(client.destination.name).font(.title2)
                        Button("重新打开") { client.beginAppShortcut(client.destination) }
                    }
                }
            }
        }
    }
}
