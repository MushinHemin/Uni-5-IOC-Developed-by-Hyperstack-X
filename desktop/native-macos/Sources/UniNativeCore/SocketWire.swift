import Foundation

// Uni uses the default Socket.IO namespace over Engine.IO 4.
enum SocketPacket {
    case open(interval: Int)
    case ping
    case connected
    case closed
    case event(name: String, arguments: [Any])
    case acknowledgement(id: Int, arguments: [Any])
    case ignored
}

enum WireError: LocalizedError {
    case malformed, timeout, closed, refused
    var errorDescription: String? {
        switch self {
        case .malformed: "服务端返回了无法识别的实时协议数据。"
        case .timeout: "实时连接超时。请检查网络或服务器地址。"
        case .closed: "实时连接已关闭。"
        case .refused: "服务器拒绝了实时连接。"
        }
    }
}

enum SocketWire {
    private struct Open: Decodable {
        let sid: String
        let pingInterval: Int
        let pingTimeout: Int
    }

    static func decode(_ frame: String) throws -> SocketPacket {
        switch frame.prefix(2) {
        case "40": return .connected
        case "41": return .closed
        case "44": throw WireError.refused
        case "42", "43":
            let fields = frame.dropFirst(2)
            if fields.hasPrefix("/") { return .ignored }
            let digits = fields.prefix { $0.isASCII && $0.isNumber }
            let payload = fields.dropFirst(digits.count)
            guard let args = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [Any] else {
                throw WireError.malformed
            }
            if frame.hasPrefix("42") {
                guard let name = args.first as? String else { throw WireError.malformed }
                return .event(name: name, arguments: Array(args.dropFirst()))
            }
            guard let id = Int(digits) else { throw WireError.malformed }
            return .acknowledgement(id: id, arguments: args)
        default:
            switch frame.first {
            case "0":
                let open = try JSONDecoder().decode(Open.self, from: Data(frame.dropFirst().utf8))
                guard !open.sid.isEmpty, (1...300_000).contains(open.pingInterval),
                      (1...300_000).contains(open.pingTimeout) else { throw WireError.malformed }
                return .open(interval: open.pingInterval + open.pingTimeout)
            case "1": return .closed
            case "2": return .ping
            default: return .ignored
            }
        }
    }

    static func event(_ name: String, payload: Any? = nil, ack: Int? = nil) throws -> String {
        var fields: [Any] = [name]
        if let payload { fields.append(payload) }
        let json = try JSONSerialization.data(withJSONObject: fields)
        return "42" + (ack.map(String.init) ?? "") + String(decoding: json, as: UTF8.self)
    }
}

private final class DirectConnectionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // The address entered by the user is the credential boundary.
        completionHandler(nil)
    }
}

@MainActor
final class UniSocket {
    private let session: URLSession
    private let socket: URLSessionWebSocketTask
    private var reader: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var heartbeatMilliseconds: Int?
    private var ready = false
    private var stopped = false
    var onPacket: ((SocketPacket) -> Void)?
    var onFailure: ((String) -> Void)?

    init(address: ServerAddress) {
        session = URLSession(configuration: .ephemeral, delegate: DirectConnectionDelegate(), delegateQueue: nil)
        socket = session.webSocketTask(with: address.webSocketURL)
        socket.maximumMessageSize = 32 * 1024 * 1024
    }

    func start() {
        socket.resume()
        setWatchdog(milliseconds: 12_000)
        reader = Task { [weak self, socket] in
            do {
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    guard let self, !stopped else { return }
                    if case .string(let frame) = message {
                        try await consume(SocketWire.decode(frame))
                    }
                }
            } catch {
                self?.fail(error)
            }
        }
    }

    func send(_ name: String, payload: Any? = nil, ack: Int? = nil) {
        do {
            guard ready, !stopped else { throw WireError.closed }
            let frame = try SocketWire.event(name, payload: payload, ack: ack)
            Task { [weak self, socket] in
                do { try await socket.send(.string(frame)) }
                catch { self?.fail(error) }
            }
        } catch {
            fail(error)
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        watchdog?.cancel()
        reader?.cancel()
        socket.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }

    private func consume(_ packet: SocketPacket) async throws {
        switch packet {
        case .open(let interval):
            guard heartbeatMilliseconds == nil else { throw WireError.malformed }
            heartbeatMilliseconds = interval
            try await socket.send(.string("40"))
        case .connected:
            guard let heartbeatMilliseconds, !ready else { throw WireError.malformed }
            ready = true
            setWatchdog(milliseconds: heartbeatMilliseconds)
            onPacket?(packet)
        case .ping:
            guard let heartbeatMilliseconds else { throw WireError.malformed }
            if ready { setWatchdog(milliseconds: heartbeatMilliseconds) }
            try await socket.send(.string("3"))
        case .closed: throw WireError.closed
        case .event, .acknowledgement:
            if ready { onPacket?(packet) }
        case .ignored: break
        }
    }

    private func setWatchdog(milliseconds: Int) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(milliseconds)) }
            catch { return }
            self?.fail(WireError.timeout)
        }
    }

    private func fail(_ error: Error) {
        guard !stopped else { return }
        stop()
        let message: String
        let networkError = error as NSError
        if let error = error as? WireError {
            message = error.localizedDescription
        } else if networkError.domain == NSURLErrorDomain && networkError.code == NSURLErrorDataLengthExceedsMaximum {
            message = "服务端返回的历史包超过 32 MB。请重新登录或使用 Web 客户端查看该会话。"
        } else if networkError.domain != NSURLErrorDomain {
            message = WireError.malformed.localizedDescription
        } else {
            message = "实时连接断开或无法建立。请检查服务器地址、证书和 WebSocket 支持。"
        }
        onFailure?(message)
    }
}
