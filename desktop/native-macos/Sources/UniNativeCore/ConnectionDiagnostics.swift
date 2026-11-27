import Foundation

public struct ConnectionIssue: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case offline, dns, tls, unreachable, timeout, tunnel, http, upgrade, engineIO, socketIO, ended, oversized
    }

    public enum Phase: String, Sendable {
        case http = "HTTPS / HTTP"
        case upgrade = "WebSocket Upgrade"
        case engine = "Engine.IO 4"
        case namespace = "Socket.IO 默认命名空间"
        case active = "实时连接"
    }

    public let kind: Kind
    public let phase: Phase
    public let code: String?

    public init(_ kind: Kind, phase: Phase, code: String? = nil) {
        self.kind = kind
        self.phase = phase
        self.code = code
    }

    public var detail: String {
        let message: String
        switch kind {
        case .offline: message = "当前网络不可用，等待网络恢复。"
        case .dns: message = "无法解析服务器域名。请检查服务器地址和 DNS。"
        case .tls: message = "TLS 握手或证书验证失败。请检查证书、服务器名称及系统时间。"
        case .unreachable: message = "无法建立网络连接。服务可能离线，请检查地址、端口和网络。"
        case .timeout: message = "该阶段超时。请检查网络、隧道或反向代理。"
        case .tunnel: message = "ngrok 入口可达，但隧道端点离线。请由部署方核实隧道。"
        case .http: message = "服务器或代理拒绝了 HTTP 请求。请核对根地址、服务状态和代理配置。"
        case .upgrade: message = "HTTP 探测未能确认 WebSocket 升级。请检查代理的 Upgrade 支持。"
        case .engineIO: message = "响应与 Engine.IO 4 握手不匹配。请核对服务及 /socket.io/ 路由。"
        case .socketIO: message = "Socket.IO 默认命名空间没有完成连接，请核对服务版本。"
        case .ended: message = "实时连接已中断。"
        case .oversized: message = "服务端返回的数据包超过 32 MiB。可用 Web 客户端查看富媒体历史。"
        }
        return phase.rawValue + " · " + message + (code.map { "（" + $0 + "）" } ?? "")
    }

    var permitsRetry: Bool {
        switch kind {
        case .tls, .engineIO, .socketIO, .oversized: false
        case .http: code == "HTTP 429" || code?.hasPrefix("HTTP 5") == true
        default: true
        }
    }

    static func network(_ error: Error, phase: Phase) -> Self {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            let code = URLError.Code(rawValue: ns.code)
            let category: Kind
            switch code {
            case .notConnectedToInternet, .dataNotAllowed: category = .offline
            case .cannotFindHost, .dnsLookupFailed: category = .dns
            case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
                 .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection: category = .tls
            case .timedOut: category = .timeout
            case .dataLengthExceedsMaximum: category = .oversized
            case .cannotConnectToHost: category = .unreachable
            case .networkConnectionLost: category = .ended
            default: category = phase == .active ? .ended : .upgrade
            }
            return Self(category, phase: phase, code: "URL \(ns.code)")
        }
        if ns.domain == NSPOSIXErrorDomain {
            let kind: Kind = phase == .active ? .ended : .unreachable
            return Self(kind, phase: phase, code: "POSIX \(ns.code)")
        }
        if error is DecodingError { return Self(phase == .namespace ? .socketIO : .engineIO, phase: phase) }
        if phase == .active { return Self(.ended, phase: phase, code: "系统错误 \(ns.code)") }
        return Self(.upgrade, phase: phase, code: "系统错误 \(ns.code)")
    }
}

public enum ConnectionStatus: Equatable, Sendable {
    case idle, connecting(ConnectionIssue.Phase), connected, retrying(Int, Int), waitingForNetwork, sleeping, stopped

    public var label: String {
        switch self {
        case .idle: "未连接"
        case .connecting(let phase): "正在连接 · " + phase.rawValue
        case .connected: "已连接"
        case .retrying(let attempt, let seconds): "第 \(attempt) 次重连 · 约 \(seconds) 秒后"
        case .waitingForNetwork: "等待网络恢复"
        case .sleeping: "等待 Mac 唤醒"
        case .stopped: "连接已停止"
        }
    }
}

public struct EndpointDiagnostic: Equatable, Sendable {
    public let http: String
    public let realtime: String
    public let issue: ConnectionIssue?
}

public enum ReconnectSchedule {
    public static func seconds(attempt: Int, jitter: Double) -> Double {
        let nominal = Double(1 << min(max(attempt - 1, 0), 6))
        return min(60, nominal * min(1.2, max(0.8, jitter)))
    }
}

public enum ConnectionDiagnostics {
    struct HTTPResult: Sendable {
        let value: String
        let issue: ConnectionIssue?
    }

    public static func check(_ endpoint: ServerAddress) async -> EndpointDiagnostic {
        async let remote = httpCheck(endpoint)
        let websocket = await UniSocket.probe(endpoint)
        let response = await remote
        let issue = websocket.flatMap { issue in
            issue.phase == .upgrade && issue.kind != .tls ? response.issue ?? issue : issue
        }
        return EndpointDiagnostic(http: response.value,
                                  realtime: websocket.map { $0.detail } ?? "WebSocket Upgrade、Engine.IO 4 和 Socket.IO 握手通过",
                                  issue: issue)
    }

    static func httpCheck(_ endpoint: ServerAddress) async -> HTTPResult {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 7
        config.timeoutIntervalForResource = 8
        let session = URLSession(configuration: config, delegate: DirectConnectionDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: endpoint.pollingURL, cachePolicy: .reloadIgnoringLocalCacheData)
        // This only bypasses ngrok's browser warning page. System TLS settings still apply.
        if endpoint.url.host?.hasSuffix(".ngrok-free.dev") == true {
            request.setValue("UniNative-Aurora", forHTTPHeaderField: "ngrok-skip-browser-warning")
        }

        do {
            let (stream, raw) = try await session.bytes(for: request)
            guard let response = raw as? HTTPURLResponse else {
                return HTTPResult(value: "收到非 HTTP 响应", issue: ConnectionIssue(.http, phase: .http))
            }
            var body = Data()
            for try await byte in stream {
                body.append(byte)
                if body.count >= 16_384 { break }
            }
            let code = "HTTP \(response.statusCode)"
            let text = String(decoding: body, as: UTF8.self)
            let header = response.value(forHTTPHeaderField: "ngrok-error-code")
            let prefix = endpoint.url.scheme == "https" ? "HTTPS/TLS 验证通过 · " : "本机 HTTP · "
            if text.contains("ERR_NGROK_3200") || header == "ERR_NGROK_3200" {
                return HTTPResult(value: prefix + code + " · ERR_NGROK_3200",
                                  issue: ConnectionIssue(.tunnel, phase: .http, code: "ERR_NGROK_3200"))
            }
            guard response.statusCode == 200 else {
                return HTTPResult(value: prefix + code, issue: ConnectionIssue(.http, phase: .http, code: code))
            }
            if case .open = try? SocketWire.decode(text),
               let opening = try? JSONSerialization.jsonObject(with: Data(text.dropFirst().utf8)) as? [String: Any],
               let sid = opening["sid"] as? String {
                // End the anonymous poll immediately. The probe never authenticates or modifies application data.
                if var parts = URLComponents(url: endpoint.pollingURL, resolvingAgainstBaseURL: false) {
                    parts.queryItems?.append(URLQueryItem(name: "sid", value: sid))
                    if let url = parts.url {
                        var close = URLRequest(url: url, timeoutInterval: 2)
                        close.httpMethod = "POST"
                        close.httpBody = Data("1".utf8)
                        close.setValue("text/plain", forHTTPHeaderField: "Content-Type")
                        _ = try? await session.data(for: close)
                    }
                }
                return HTTPResult(value: prefix + code + " · Engine.IO 4 轮询可达", issue: nil)
            }
            return HTTPResult(value: prefix + code + " · 非 Engine.IO 握手",
                              issue: ConnectionIssue(.engineIO, phase: .http, code: code))
        } catch {
            let issue = ConnectionIssue.network(error, phase: .http)
            return HTTPResult(value: issue.detail, issue: issue)
        }
    }
}
