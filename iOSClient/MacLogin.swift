import Citadel
import Foundation
import Network
import Security
import SwiftUI

struct MacLoginProfile {
    static let accountMode = Bundle.main.bundleIdentifier == "com.wentangpeng.pocketsill"
    static let local = MacLoginProfile()
    let host: String
    let user: String
    let keys: [String]

    private init() {
        let info = Bundle.main.infoDictionary ?? [:]
        host = info["PocketSillHost"] as? String ?? ""
        user = info["PocketSillUser"] as? String ?? ""
        keys = (info["PocketSillKeys"] as? String ?? "").split(separator: ",").map(String.init)
    }

    private var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "PocketSill.RemoteLogin",
         kSecAttrAccount as String: "\(user)@\(host)"]
    }

    func storedPassword() throws -> String? {
        var query = item
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let password = String(data: data, encoding: .utf8) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status == errSecSuccess ? errSecDecode : status))
        }
        return password
    }

    func remember(_ password: String) throws {
        let value = [kSecValueData as String: Data(password.utf8)] as [String: Any]
        var status = SecItemUpdate(item as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var new = item.merging(value) { _, b in b }
            new[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(new as CFDictionary, nil)
        }
        if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

/// Both ends of this local socket belong to the iOS app. All bytes that leave the phone
/// travel in one exec channel on the SSH connection authenticated by the Mac.
final class MacLoginBridge {
    private let ssh: SSHClient
    private var listener: NWListener?
    private var peer: NWConnection?
    private let path: String
    #if targetEnvironment(simulator)
    private let directory: URL
    #endif
    private let io = DispatchQueue(label: "PocketSill.MacLogin")

    init(_ ssh: SSHClient) {
        self.ssh = ssh
        #if targetEnvironment(simulator)
        // CoreSimulator's container path alone exceeds sockaddr_un.sun_path.
        directory = URL(fileURLWithPath: "/tmp/ps-" + UUID().uuidString)
        path = directory.appendingPathComponent("s").path
        #else
        path = FileManager.default.temporaryDirectory.appendingPathComponent("p" + UUID().uuidString.prefix(8)).path
        #endif
    }

    // Listener ownership and lifecycle callbacks use the main queue. Bytes flow on io.
    func start(ready: @escaping (NWEndpoint) -> Void, ended: @escaping () -> Void) throws {
        guard path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else { throw POSIXError(.ENAMETOOLONG) }
        #if targetEnvironment(simulator)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        #endif
        let endpoint = NWEndpoint.unix(path: path)
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = endpoint
        let listener = try NWListener(using: params)
        self.listener = listener
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready(endpoint)
            case .failed: ended()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self, self.peer == nil else { connection.cancel(); return }
            self.peer = connection
            self.listener?.cancel()
            connection.start(queue: self.io)
            let ssh = self.ssh
            Task {
                do { try await Self.relay(ssh, connection) } catch { }
                connection.cancel()
                await MainActor.run { ended() }
            }
        }
        listener.start(queue: .main)
    }

    func close() {
        listener?.cancel()
        peer?.cancel()
        unlink(path)
        #if targetEnvironment(simulator)
        rmdir(directory.path)
        #endif
        Task { [ssh] in try? await ssh.close() }
    }

    private static func relay(_ ssh: SSHClient, _ local: NWConnection) async throws {
        // AppleScript's launch starts a stopped helper without sending a running one
        // AppKit's reopen event, which the menu bar app handles by showing Settings.
        let command = #"""
        /usr/bin/osascript -e 'launch application id "com.wentangpeng.pocketsill.helper"' >/dev/null || exit 1
        i=0; while [ ! -S "$HOME/.pocketsill/session.sock" ] && [ "$i" -lt 50 ]; do /bin/sleep 0.1; i=$((i+1)); done
        exec /usr/bin/nc -U "$HOME/.pocketsill/session.sock"
        """#
        try await ssh.withExec(command) { inbound, outbound in
            let writer = Task {
                do {
                    while let data = try await read(local) {
                        try await outbound.write(.init(bytes: data))
                    }
                } catch { }
                try? await ssh.close() // wake the remote reader on local EOF
            }
            defer { local.cancel(); writer.cancel() }
            for try await output in inbound {
                switch output {
                case .stdout(let bytes):
                    try await write(Data(bytes.readableBytesView), to: local)
                case .stderr: throw POSIXError(.ECONNABORTED)
                }
            }
        }
    }

    private static func read(_ c: NWConnection) async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            c.receive(minimumIncompleteLength: 1, maximumLength: 32768) { data, _, _, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: data) }
            }
        }
    }

    private static func write(_ data: Data, to c: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            c.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }
}

extension StreamClient {
    static func savedDestination() -> SillLinks.Destination {
        if let raw = UserDefaults.standard.string(forKey: "PocketSill.lastAppURL"),
           let url = URL(string: raw), let target = SillLinks.destination(in: url) { return target }
        return .app("ChatGPT")
    }

    var usesImmersiveControls: Bool { MacLoginProfile.accountMode && destination != .macOS }

    func startMacLogin(password: String? = nil) {
        guard !connected, !accountBusy, accountBridge == nil else { return }
        let profile = MacLoginProfile.local
        guard !profile.host.isEmpty, !profile.user.isEmpty, !profile.keys.isEmpty else {
            accountMessage = "此版本缺少 Mac 配置，请使用 build-pocketsill-ios.sh 重新构建。"
            return
        }
        let credential: String?
        do { credential = try password ?? profile.storedPassword() }
        catch {
            accountNeedsPassword = false
            accountMessage = "iPhone 暂时无法读取已保存的密码。"
            return
        }
        guard let secret = credential, !secret.isEmpty else {
            accountNeedsPassword = true
            return
        }
        accountNeedsPassword = false
        accountBusy = true
        accountMessage = nil
        accountTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let keys = try SSHHostKeyValidator.trustedKeys(Set(profile.keys.map { try .init(openSSHPublicKey: $0) }))
                #if targetEnvironment(simulator) && DEBUG
                let port = Int(ProcessInfo.processInfo.environment["POCKETSILL_TEST_SSH_PORT"] ?? "") ?? 22
                #else
                let port = 22
                #endif
                let ssh = try await SSHClient.connect(host: profile.host, port: port,
                    authenticationMethod: .passwordBased(username: profile.user, password: secret),
                    hostKeyValidator: keys, reconnect: .never, connectTimeout: .seconds(12))
                if Task.isCancelled { try? await ssh.close(); return }
                let bridge = MacLoginBridge(ssh)
                self.accountBridge = bridge
                if password != nil { try profile.remember(secret) }
                try bridge.start(ready: { [weak self, weak bridge] endpoint in
                    guard let self, let bridge, self.accountBridge === bridge else { return }
                    if !self.connect(to: endpoint, name: profile.host) { self.disconnect() }
                }, ended: { [weak self, weak bridge] in
                    guard let self, let bridge, self.accountBridge === bridge else { return }
                    self.disconnect()
                    self.accountMessage = "Mac 的屏幕共享连接已结束。"
                })
            } catch {
                guard !Task.isCancelled else { return }
                self.closeMacLogin()
                if (error as NSError).domain == NSOSStatusErrorDomain {
                    self.accountMessage = "iPhone 钥匙串未能保存密码，请解锁 iPhone 后重试。"
                } else if error is InvalidHostKey {
                    self.accountMessage = "Mac 的 SSH 主机密钥已更改，请在这台 Mac 上重新构建 PocketSill。"
                } else if error as? SSHClientError == .unsupportedPasswordAuthentication {
                    self.accountMessage = "Mac 的远程登录服务没有启用密码登录。"
                } else if error as? SSHClientError == .allAuthenticationOptionsFailed || error is AuthenticationFailed {
                    self.accountNeedsPassword = true
                    self.accountMessage = "Mac 未接受保存的登录密码。可在这里更新。"
                } else {
                    self.accountMessage = "未能连接 \(profile.host)。请确认 Mac 可达并已开启远程登录。"
                }
            }
        }
    }

    func closeMacLogin() {
        accountTask?.cancel()
        accountTask = nil
        accountBridge?.close()
        accountBridge = nil
        accountBusy = false

    }
}

struct MacLoginView: View {
    @ObservedObject var client: StreamClient
    @State private var password = ""
    var body: some View {
        VStack(spacing: 18) {
            Text(client.destination.name).font(.title.bold())
            if client.accountBusy {
                ProgressView()
            } else if client.accountNeedsPassword {
                Text("保存 \(MacLoginProfile.local.user) 的 Mac 登录密码")
                SecureField("Mac 登录密码", text: $password)
                    .textContentType(.password).textFieldStyle(.roundedBorder)
                    .onSubmit(login)
                Button("保存并打开", action: login).buttonStyle(.borderedProminent)
                    .disabled(password.isEmpty)
            } else if client.accountMessage != nil {
                Button("重新连接") { client.startMacLogin() }
            } else {
                ProgressView()
            }
            if let message = client.accountMessage { Text(message).font(.callout) }
        }
        .padding(28).frame(maxWidth: 440)
    }

    private func login() {
        client.startMacLogin(password: password)
        password = ""
    }
}
