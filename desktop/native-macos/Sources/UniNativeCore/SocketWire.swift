import Foundation

// Uni uses the default Socket.IO namespace over Engine.IO 4.
enum SocketPacket {
    case open(interval: Int)
    case ping
    case connected
    case closed
    case event(name: String, arguments: [Any])
    case chat(ChatWireEvent)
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
        case "40":
            let payload = try JSONSerialization.jsonObject(with: Data(frame.dropFirst(2).utf8)) as? [String: String]
            guard let sid = payload?["sid"], !sid.isEmpty else { throw WireError.malformed }
            return .connected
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

class DirectConnectionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // The address entered by the user is the credential boundary.
        completionHandler(nil)
    }
}

private final class WebSocketDelegate: DirectConnectionDelegate, URLSessionWebSocketDelegate {
    var onOpen: (@Sendable () -> Void)?
    var onClosed: (@Sendable (Error?) -> Void)?

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocolName: String?) {
        onOpen?()
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
                    reason: Data?) {
        onClosed?(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        onClosed?(error)
    }
}

@MainActor
final class UniSocket {
    private let session: URLSession
    private let socket: URLSessionWebSocketTask
    private var reader: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var heartbeatMilliseconds: Int?
    private let chatDecoder = ChatWireDecoder()
    private var ready = false
    private var stopped = false
    var onPacket: ((SocketPacket) -> Void)?
    private var phase: ConnectionIssue.Phase = .upgrade
    var onFailure: ((ConnectionIssue) -> Void)?
    var onPhase: ((ConnectionIssue.Phase) -> Void)?

    init(address: ServerAddress) {
        let delegate = WebSocketDelegate()
        session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        var request = URLRequest(url: address.webSocketURL)
        if address.url.host?.hasSuffix(".ngrok-free.dev") == true {
            request.setValue("UniNative-Aurora", forHTTPHeaderField: "ngrok-skip-browser-warning")
        }
        socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 32 * 1024 * 1024
        delegate.onClosed = { [weak self] error in
            Task { @MainActor in self?.fail(error ?? WireError.closed) }
        }
        delegate.onOpen = { [weak self] in
            Task { @MainActor in
                guard let self, !self.stopped, self.phase == .upgrade else { return }
                self.advance(.engine)
            }
        }
    }

    static func probe(_ address: ServerAddress) async -> ConnectionIssue? {
        let connection = UniSocket(address: address)
        return await withCheckedContinuation { result in
            connection.onPacket = { packet in
                if case .connected = packet {
                    connection.stop()
                    connection.onPacket = nil
                    connection.onFailure = nil
                    result.resume(returning: nil)
                }
            }
            connection.onFailure = { issue in
                connection.onPacket = nil
                connection.onFailure = nil
                result.resume(returning: issue)
            }
            connection.start()
        }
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
                        let packet: SocketPacket
                        do {
                            if ChatWireEvent.handles(frame), let decoded = try? await chatDecoder.decode(frame) {
                                packet = .chat(decoded)
                            } else { packet = try SocketWire.decode(frame) }
                        }
                        catch let error as WireError { throw error }
                        catch { throw WireError.malformed }
                        guard !stopped, !Task.isCancelled else { return }
                        try await consume(packet)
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
            // Enqueue related events in call order, such as typing=false before a room switch.
            socket.send(.string(frame)) { [weak self] error in
                guard let error else { return }
                Task { @MainActor in self?.fail(error) }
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
            advance(.namespace)
            try await socket.send(.string("40"))
        case .connected:
            guard let heartbeatMilliseconds, !ready else { throw WireError.malformed }
            ready = true
            advance(.active)
            setWatchdog(milliseconds: heartbeatMilliseconds)
            onPacket?(packet)
        case .ping:
            guard let heartbeatMilliseconds else { throw WireError.malformed }
            if ready { setWatchdog(milliseconds: heartbeatMilliseconds) }
            try await socket.send(.string("3"))
        case .closed: throw WireError.closed
        case .event, .chat, .acknowledgement:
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

    private func advance(_ phase: ConnectionIssue.Phase) {
        self.phase = phase
        onPhase?(phase)
    }

    private func fail(_ error: Error) {
        guard !stopped else { return }
        var issue: ConnectionIssue
        if let wire = error as? WireError {
            switch wire {
            case .timeout: issue = ConnectionIssue(.timeout, phase: phase)
            case .closed: issue = ConnectionIssue(.ended, phase: phase)
            case .refused: issue = ConnectionIssue(.socketIO, phase: .namespace)
            case .malformed: issue = ConnectionIssue(phase == .namespace ? .socketIO : .engineIO, phase: phase)
            }
        } else {
            issue = ConnectionIssue.network(error, phase: phase)
        }
        if phase == .upgrade, issue.kind != .tls,
           let status = (socket.response as? HTTPURLResponse)?.statusCode, status != 101 {
            issue = ConnectionIssue(.http, phase: .upgrade, code: "HTTP \(status)")
        }
        stop()
        onFailure?(issue)
    }
}
