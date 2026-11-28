import AVFoundation
import Combine
import Foundation
import LiveKitWebRTC
import UniNativeCore

public struct CallPresentation: Equatable {
    public enum Phase: Equatable {
        case permission, incoming, outgoing, connecting, connected, reconnecting, ending, ended
    }

    public let peer: CallPeer
    public var phase: Phase
    public var muted = false
    public var busy = false
    public var startedAt: Date?
    public var notice: String?
}

@MainActor
public final class CallTelemetry: ObservableObject {
    @Published public fileprivate(set) var sample: CallMediaSample?
}

@MainActor
public final class UniCallController: ObservableObject {
    @Published public private(set) var presentation: CallPresentation?
    public let telemetry = CallTelemetry()
    public var media: CallMediaSample? { telemetry.sample }
    public var metersVisible: () -> Bool = { true }
    @Published public private(set) var inputs: [CallAudioRoute] = []
    @Published public private(set) var outputs: [CallAudioRoute] = []
    public var canUseMicrophone: () -> Bool = { true }

    private let session: ChatSession
    private let microphoneAccess: () async -> Bool
    private let makeFactory: () -> LKRTCPeerConnectionFactory
    private var subscription: AnyCancellable?
    private var active: Attempt?
    private var hideTask: Task<Void, Never>?

    private final class Attempt {
        var id: String?
        var revision = -1
        var latest: CallSnapshot?
        var resumeKey: String?
        var mediaAuthorized = false
        var transportLost = false
        var round: Round?
        var deadline: Task<Void, Never>?
        var metrics: Task<Void, Never>?

        let owner: String
        let direction: CallSnapshot.Direction

        init(owner: String, direction: CallSnapshot.Direction, id: String? = nil) {
            self.owner = owner
            self.direction = direction
            self.id = id
        }
    }

    private final class Round {
        let number: Int
        var peer: VoicePeer?
        var incoming: [CallSignal] = []
        var earlyICE: [CallICE] = []
        var outgoing: [CallICE] = []
        var sentCandidates: Set<String> = []
        var localSent = false
        var remoteSet = false
        var negotiated = false
        var reported = false
        var preparing = true
        var processing = false
        var operation: Task<Void, Never>?
        var retry: Task<Void, Never>?

        init(_ number: Int) { self.number = number }
    }

    public convenience init(session: ChatSession) {
        self.init(session: session, microphoneAccess: {
            await AVCaptureDevice.requestAccess(for: .audio)
        }, makeFactory: {
            LKRTCPeerConnectionFactory(audioDeviceModuleType: .audioEngine, bypassVoiceProcessing: false,
                                       encoderFactory: nil, decoderFactory: nil, audioProcessingModule: nil)
        })
    }

    init(session: ChatSession, microphoneAccess: @escaping () async -> Bool,
         makeFactory: @escaping () -> LKRTCPeerConnectionFactory) {
        self.session = session
        self.microphoneAccess = microphoneAccess
        self.makeFactory = makeFactory
        subscription = session.callTransport.sink { [weak self] in self?.receive($0) }
    }

    public var isActive: Bool { active != nil }

    public func start(_ peer: CallPeer) {
        guard active == nil, session.supportsCalls, let me = session.user, peer.id != me.id else { return }
        let call = Attempt(owner: me.id, direction: .outgoing)
        show(call, peer: peer, phase: .permission)
        guard canUseMicrophone() else { finish(call, "请先结束语音消息录制"); return }
        Task { [weak self, weak call] in
            guard let self, let call else { return }
            guard await microphoneAccess() else { finish(call, "无法使用麦克风。请检查系统麦克风权限。"); return }
            guard active === call else { return }
            call.mediaAuthorized = true
            let payload = ["targetId": peer.id, "requestId": UUID().uuidString]
            do {
                let reply: CallReply
                do { reply = try await session.requestCall(.start, payload: payload) }
                catch CallTransportError.timeout {
                    guard active === call else { return }
                    reply = try await session.requestCall(.start, payload: payload)
                }
                guard let id = reply.id else { throw CallTransportError.invalidResponse }
                guard active === call else { _ = try? await session.requestCall(.end, payload: ["id": id]); return }
                call.id = id
                if call.latest == nil { await synchronize(call) }
            } catch { finish(call, error.localizedDescription) }
        }
    }

    public func accept() {
        guard let call = active, let id = call.id, presentation?.phase == .incoming, presentation?.busy == false else { return }
        guard canUseMicrophone() else { presentation?.notice = "请先结束语音消息录制"; return }
        presentation?.busy = true
        presentation?.notice = nil
        Task { [weak self, weak call] in
            guard let self, let call else { return }
            let permitted = await microphoneAccess()
            guard active === call, presentation?.phase == .incoming else { return }
            guard permitted else {
                presentation?.busy = false
                presentation?.notice = "无法使用麦克风。请检查系统麦克风权限。"
                return
            }
            call.mediaAuthorized = true
            do {
                let response = try await session.requestCall(.accept, payload: ["id": id])
                if let snapshot = response.state { apply(snapshot) }
                else if active === call, call.latest?.state == .ringing { await synchronize(call) }
            } catch CallTransportError.timeout {
                await synchronize(call)
            } catch {
                if active === call { finish(call, error.localizedDescription) }
            }
            if active === call, presentation?.phase == .incoming { presentation?.busy = false }
        }
    }

    public func end() {
        guard let call = active else { return }
        let ringingCallee = call.direction == .incoming && call.latest?.state == .ringing
        let action: CallAction = ringingCallee ? .decline : .end
        closeMedia(call)
        guard let id = call.id, !call.transportLost else { finish(call, "通话已结束"); return }
        presentation?.phase = .ending
        presentation?.busy = true
        Task { [weak self, weak call] in
            guard let self, let call else { return }
            do {
                _ = try await session.requestCall(action, payload: ["id": id])
                finish(call, ringingCallee ? "已拒绝来电" : "通话已结束")
            } catch {
                finish(call, "已停止本地通话。\(error.localizedDescription)。")
            }
        }
    }

    public func toggleMute() {
        guard let call = active, var display = presentation,
              display.phase == .connected || display.phase == .reconnecting else { return }
        display.muted.toggle()
        presentation = display
        call.round?.peer?.mute(display.muted)
    }

    public func refreshAudioRoutes() {
        guard let peer = active?.round?.peer, presentation?.phase == .connected else { return }
        inputs = peer.routes(input: true)
        outputs = peer.routes(input: false)
    }

    public func chooseAudioRoute(_ id: String, input: Bool) {
        guard let call = active, let peer = call.round?.peer, presentation?.phase == .connected else { return }
        if !peer.chooseRoute(id, input: input) {
            presentation?.notice = "切换音频设备失败，设备可能已断开。"
        } else { presentation?.notice = nil }
        refreshAudioRoutes()
    }

    private func receive(_ event: CallTransportEvent) {
        switch event {
        case .state(let state):
            apply(state)
        case .signal(let signal):
            guard let call = active, call.id == signal.id, !call.transportLost,
                  let round = call.round, round.number == signal.round, round.incoming.count < 100 else { return }
            round.incoming.append(signal)
            processSignals(call, round)
        case .disconnected(let recoverable):
            guard let call = active else { return }
            guard recoverable, call.resumeKey != nil, call.mediaAuthorized, (call.latest?.round ?? 0) > 0 else {
                finish(call, "信令连接已断开")
                return
            }
            if call.transportLost { return }
            call.transportLost = true
            closeMedia(call)
            presentation?.phase = .reconnecting
            presentation?.busy = false
            setDeadline(call, milliseconds: 18_500, resynchronize: false)
        case .authorized(let userID):
            guard let call = active, call.transportLost else { return }
            guard call.owner == userID, let id = call.id, let key = call.resumeKey else {
                finish(call, "无法恢复通话身份")
                return
            }
            Task { [weak self, weak call] in
                guard let self, let call else { return }
                do {
                    let reply = try await session.requestCall(.resume, payload: ["id": id, "resumeKey": key])
                    if let snapshot = reply.state { apply(snapshot) }
                } catch { finish(call, error.localizedDescription) }
            }
        }
    }

    private func show(_ call: Attempt, peer: CallPeer, phase: CallPresentation.Phase) {
        hideTask?.cancel()
        active = call
        telemetry.sample = nil
        presentation = CallPresentation(peer: peer, phase: phase)
    }

    private func apply(_ state: CallSnapshot) {
        guard let identity = session.user?.id else { return }
        if state.state == .ringing && state.direction == .incoming,
           let prior = active, prior.direction == .outgoing, prior.id == nil {
            finish(prior, "已取消呼叫")
        }
        if active == nil, state.state == .ringing, state.direction == .incoming, let peer = state.peer {
            show(Attempt(owner: identity, direction: .incoming, id: state.id), peer: peer, phase: .incoming)
        }
        guard let call = active, call.owner == identity else { return }
        if call.id == nil, state.direction == .outgoing, state.peer?.id == presentation?.peer.id { call.id = state.id }
        guard call.id == state.id, state.revision >= call.revision else { return }
        call.revision = state.revision
        call.latest = state
        if state.state == .ended {
            finish(call, Self.resultMessage(state.reason))
            return
        }
        if presentation?.phase == .ending { return }
        call.resumeKey = state.resumeKey ?? call.resumeKey
        call.transportLost = false
        if let started = state.startedAt {
            presentation?.startedAt = Date(timeIntervalSinceNow: (started - state.serverTime) / 1000)
        }
        switch state.state {
        case .ringing: presentation?.phase = state.direction == .incoming ? .incoming : .outgoing
        case .connecting: presentation?.phase = .connecting
        case .reconnecting: presentation?.phase = .reconnecting
        case .connected:
            presentation?.phase = .connected
            presentation?.notice = nil
            refreshAudioRoutes()
        case .ended: break
        }
        if state.state != .ringing { presentation?.busy = false }
        if state.paused { closeMedia(call) }
        if state.deadline > 0 {
            setDeadline(call, milliseconds: Int(max(100, min(60_000, state.deadline - state.serverTime + 750))), resynchronize: true)
        } else { call.deadline?.cancel(); call.deadline = nil }
        if !state.paused, state.round > 0, call.mediaAuthorized, call.round?.number != state.round {
            prepare(call, roundNumber: state.round)
        }
    }

    private func prepare(_ call: Attempt, roundNumber: Int) {
        closeMedia(call)
        let round = Round(roundNumber)
        call.round = round
        round.operation = Task { [weak self, weak call, weak round] in
            guard let self, let call, let round, let id = call.id else { return }
            do {
                let reply = try await session.requestCall(.iceConfig, payload: ["id": id, "round": round.number])
                guard valid(call, round), let config = reply.config else { return }
                let peer = try VoicePeer(config: config, factory: makeFactory(),
                                         state: { [weak self, weak call, weak round] state in
                    if let call, let round { self?.updateICE(call, round, state: state) }
                }, candidate: { [weak self, weak call, weak round] candidate in
                    if let call, let round { self?.sendCandidate(candidate, call, round) }
                })
                round.peer = peer
                peer.mute(presentation?.muted == true)
                if call.direction == .outgoing {
                    let offer = try await peer.offer()
                    guard valid(call, round) else { return }
                    try await announce(offer, kind: .offer, call, round)
                }
                guard valid(call, round) else { return }
                round.preparing = false
                processSignals(call, round)
                startMetrics(call, round)
            } catch { negotiationFailed(call, round, error: error) }
        }
    }

    private func processSignals(_ call: Attempt, _ round: Round) {
        guard valid(call, round), !round.preparing, !round.processing, !round.incoming.isEmpty,
              let peer = round.peer else { return }
        round.processing = true
        round.operation = Task { [weak self, weak call, weak round] in
            guard let self, let call, let round else { return }
            defer { round.processing = false }
            do {
                while valid(call, round), !round.incoming.isEmpty {
                    let signal = round.incoming.removeFirst()
                    switch signal.kind {
                    case .ice:
                        guard let ice = signal.candidate else { continue }
                        if round.remoteSet { try? await peer.add(ice) }
                        else if round.earlyICE.count < 96 { round.earlyICE.append(ice) }
                    case .offer, .answer:
                        guard !round.remoteSet, let sdp = signal.sdp,
                              (signal.kind == .offer) == (call.direction == .incoming) else { continue }
                        try await peer.setRemote(sdp, isOffer: signal.kind == .offer)
                        guard valid(call, round) else { return }
                        round.remoteSet = true
                        for ice in round.earlyICE {
                            if !valid(call, round) { return }
                            try? await peer.add(ice)
                        }
                        round.earlyICE.removeAll()
                        if signal.kind == .offer {
                            let answer = try await peer.answer()
                            guard valid(call, round) else { return }
                            try await announce(answer, kind: .answer, call, round)
                        }
                        guard valid(call, round) else { return }
                        round.negotiated = true
                        updateICE(call, round, state: peer.state)
                    }
                }
            } catch { negotiationFailed(call, round, error: error) }
        }
    }

    private func announce(_ description: String, kind: CallSignal.Kind, _ call: Attempt, _ round: Round) async throws {
        guard let id = call.id, valid(call, round) else { return }
        _ = try await session.requestCall(.signal, payload: [
            "id": id, "round": round.number, "kind": kind.rawValue, "value": description
        ])
        guard valid(call, round) else { return }
        round.localSent = true
        let pending = round.outgoing
        round.outgoing.removeAll()
        for candidate in pending { emitCandidate(candidate, call, round) }
    }

    private func sendCandidate(_ candidate: CallICE, _ call: Attempt, _ round: Round) {
        guard valid(call, round), round.sentCandidates.count < 96,
              round.sentCandidates.insert(candidate.candidate + "|" + (candidate.sdpMid ?? "")).inserted else { return }
        if round.localSent { emitCandidate(candidate, call, round) }
        else { round.outgoing.append(candidate) }
    }

    private func emitCandidate(_ candidate: CallICE, _ call: Attempt, _ round: Round) {
        Task { [weak self, weak call, weak round] in
            guard let self, let call, let round, valid(call, round), let id = call.id else { return }
            _ = try? await session.requestCall(.signal, payload: [
                "id": id, "round": round.number, "kind": "ice", "value": candidate.socketValue
            ])
        }
    }

    private func updateICE(_ call: Attempt, _ round: Round, state: LKRTCPeerConnectionState) {
        guard valid(call, round) else { return }
        switch state {
        case .connected:
            round.retry?.cancel()
            round.retry = nil
            guard round.negotiated, !round.reported, let id = call.id else { return }
            round.reported = true
            Task { [weak self, weak call, weak round] in
                guard let self, let call, let round, valid(call, round) else { return }
                do { _ = try await session.requestCall(.connected, payload: ["id": id, "round": round.number]) }
                catch { negotiationFailed(call, round, error: error) }
            }
        case .disconnected:
            retry(call, round, after: 3_500)
        case .failed:
            retry(call, round, after: 300)
        default: break
        }
    }

    private func retry(_ call: Attempt, _ round: Round, after milliseconds: Int) {
        guard valid(call, round), round.retry == nil, let id = call.id else { return }
        round.retry = Task { [weak self, weak call, weak round] in
            do { try await Task.sleep(for: .milliseconds(milliseconds)) } catch { return }
            guard let self, let call, let round, valid(call, round) else { return }
            round.retry = nil
            _ = try? await session.requestCall(.retry, payload: ["id": id, "round": round.number])
        }
    }

    private func negotiationFailed(_ call: Attempt, _ round: Round, error: Error) {
        guard valid(call, round), !(error is CancellationError) else { return }
        // Avoid surfacing native SDP, candidate addresses or credentials from library errors.
        presentation?.notice = "当前媒体协商未完成，正在重新连接。"
        retry(call, round, after: 400)
    }

    private func setDeadline(_ call: Attempt, milliseconds: Int, resynchronize: Bool) {
        call.deadline?.cancel()
        call.deadline = Task { [weak self, weak call] in
            do { try await Task.sleep(for: .milliseconds(milliseconds)) } catch { return }
            guard let self, let call, active === call else { return }
            if resynchronize { await synchronize(call) }
            else { finish(call, "重新连接超时") }
        }
    }

    private func synchronize(_ call: Attempt) async {
        guard active === call, let id = call.id else { return }
        do {
            if let snapshot = try await session.requestCall(.sync, payload: ["id": id]).state {
                // Do not spin if a peer remained ringing after an uncertain accept.
                if call.direction == .incoming && snapshot.state == .ringing { call.mediaAuthorized = false }
                apply(snapshot)
            }
        } catch { finish(call, error.localizedDescription) }
    }

    private func startMetrics(_ call: Attempt, _ round: Round) {
        guard let peer = round.peer else { return }
        call.metrics = Task { [weak self, weak call, weak round, weak peer] in
            while !Task.isCancelled {
                let delay = self?.metersVisible() == false ? 1800 : 350
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, let call, let round, let peer, valid(call, round) else { return }
                if presentation?.phase == .connected {
                    let sample = await peer.sample()
                    guard valid(call, round) else { return }
                    if telemetry.sample != sample { telemetry.sample = sample }
                }
            }
        }
    }

    private func valid(_ call: Attempt, _ round: Round) -> Bool {
        active === call && call.round === round && !call.transportLost && call.latest?.paused == false
    }

    private func closeMedia(_ call: Attempt) {
        call.metrics?.cancel()
        call.metrics = nil
        call.round?.operation?.cancel()
        call.round?.retry?.cancel()
        call.round?.peer?.close()
        call.round = nil
        telemetry.sample = nil
        inputs = []
        outputs = []
    }

    private func finish(_ call: Attempt, _ message: String) {
        guard active === call else { return }
        call.deadline?.cancel()
        closeMedia(call)
        active = nil
        presentation?.phase = .ended
        presentation?.busy = false
        presentation?.notice = message
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            if self?.active == nil { self?.presentation = nil }
        }
    }

    private static func resultMessage(_ code: String?) -> String {
        switch code {
        case "declined": "来电已拒绝"
        case "missed": "对方未接听"
        case "answered-elsewhere": "已在其他设备接听"
        case "failed": "媒体连接中断"
        case "busy": "对方正在通话"
        case "offline": "对方当前离线"
        default: "语音通话已结束"
        }
    }
}
