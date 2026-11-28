import Foundation
import LiveKitWebRTC
import UniNativeCore

public struct CallMediaSample: Equatable {
    public let receivedPackets: Int
    public let sentPackets: Int
    public let secondsRoundTrip: Double?
    public let audioLevel: Double?
    public let localCandidateType: String?
}

public struct CallAudioRoute: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let isSelected: Bool
}

@MainActor
final class VoicePeer {
    private let factory: LKRTCPeerConnectionFactory
    private let delegate: PeerEvents
    private let connection: LKRTCPeerConnection
    private let track: LKRTCAudioTrack

    init(config: CallICEConfiguration, factory: LKRTCPeerConnectionFactory,
         state: @escaping @MainActor (LKRTCPeerConnectionState) -> Void,
         candidate: @escaping @MainActor (CallICE) -> Void) throws {
        self.factory = factory
        delegate = PeerEvents(state: state, candidate: candidate)
        let settings = LKRTCConfiguration()
        settings.sdpSemantics = .unifiedPlan
        settings.iceTransportPolicy = config.iceTransportPolicy == "relay" ? .relay : .all
        settings.iceServers = config.iceServers.map {
            LKRTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential)
        }
        let constraints = LKRTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let connection = factory.peerConnection(with: settings, constraints: constraints, delegate: delegate) else {
            throw Failure.setup
        }
        self.connection = connection
        let source = factory.audioSource(with: constraints)
        track = factory.audioTrack(with: source, trackId: "uni-voice")
        guard connection.add(track, streamIds: ["uni-audio"]) != nil else {
            connection.close()
            throw Failure.setup
        }
    }

    var state: LKRTCPeerConnectionState { connection.connectionState }
    func mute(_ muted: Bool) { track.isEnabled = !muted }

    func close() {
        track.isEnabled = false
        connection.delegate = nil
        connection.close()
    }

    func offer() async throws -> String {
        try await makeDescription(isOffer: true)
    }

    func answer() async throws -> String {
        try await makeDescription(isOffer: false)
    }

    private func makeDescription(isOffer: Bool) async throws -> String {
        let constraints = LKRTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let description: LKRTCSessionDescription = try await withCheckedThrowingContinuation { continuation in
            let completion: @Sendable (LKRTCSessionDescription?, Error?) -> Void = { value, error in
                if let error { continuation.resume(throwing: error) }
                else if let value { continuation.resume(returning: value) }
                else { continuation.resume(throwing: Failure.setup) }
            }
            if isOffer { connection.offer(for: constraints, completionHandler: completion) }
            else { connection.answer(for: constraints, completionHandler: completion) }
        }
        try Task.checkCancellation()
        try await connection.setLocalDescription(description)
        return description.sdp
    }

    func setRemote(_ sdp: String, isOffer: Bool) async throws {
        try await connection.setRemoteDescription(LKRTCSessionDescription(type: isOffer ? .offer : .answer, sdp: sdp))
    }

    func add(_ ice: CallICE) async throws {
        let candidate = LKRTCIceCandidate(sdp: ice.candidate, sdpMLineIndex: ice.sdpMLineIndex ?? 0, sdpMid: ice.sdpMid)
        try await connection.add(candidate)
    }

    func routes(input: Bool) -> [CallAudioRoute] {
        let module = factory.audioDeviceModule
        let selection: LKRTCIODevice? = input ? module.inputDevice : module.outputDevice
        return (input ? module.inputDevices : module.outputDevices).map {
            CallAudioRoute(id: $0.deviceId, name: $0.name, isSelected: selection?.deviceId == $0.deviceId)
        }
    }

    func chooseRoute(_ id: String, input: Bool) -> Bool {
        let module = factory.audioDeviceModule
        guard let device = (input ? module.inputDevices : module.outputDevices).first(where: { $0.deviceId == id }) else {
            return false
        }
        return input ? module.trySetInputDevice(device) : module.trySetOutputDevice(device)
    }

    func sample() async -> CallMediaSample {
        let report: LKRTCStatisticsReport = await withCheckedContinuation { continuation in
            connection.statistics { report in continuation.resume(returning: report) }
        }
        let stats = report.statistics.values
        let inbound = stats.first { $0.type == "inbound-rtp" && $0.values["kind"] as? String == "audio" }
        let outbound = stats.first { $0.type == "outbound-rtp" && $0.values["kind"] as? String == "audio" }
        let mediaSource = stats.first { $0.type == "media-source" && $0.values["kind"] as? String == "audio" }
        let selected = stats.lazy.compactMap {
            $0.type == "transport" ? $0.values["selectedCandidatePairId"] as? String : nil
        }.first
        let pair = selected.flatMap { report.statistics[$0] }
        let candidate = (pair?.values["localCandidateId"] as? String).flatMap { report.statistics[$0] }
        return CallMediaSample(
            receivedPackets: inbound?.values["packetsReceived"] as? Int ?? 0,
            sentPackets: outbound?.values["packetsSent"] as? Int ?? 0,
            secondsRoundTrip: pair?.values["currentRoundTripTime"] as? Double,
            audioLevel: mediaSource?.values["audioLevel"] as? Double,
            localCandidateType: candidate?.values["candidateType"] as? String
        )
    }

    private enum Failure: LocalizedError {
        case setup
        var errorDescription: String? { "无法初始化原生 WebRTC 音频" }
    }
}

private final class PeerEvents: NSObject, LKRTCPeerConnectionDelegate {
    private let state: @MainActor (LKRTCPeerConnectionState) -> Void
    private let candidate: @MainActor (CallICE) -> Void

    init(state: @escaping @MainActor (LKRTCPeerConnectionState) -> Void,
         candidate: @escaping @MainActor (CallICE) -> Void) {
        self.state = state
        self.candidate = candidate
    }

    func peerConnection(_ connection: LKRTCPeerConnection, didChange newState: LKRTCPeerConnectionState) {
        Task { @MainActor in state(newState) }
    }

    func peerConnection(_ connection: LKRTCPeerConnection, didGenerate candidate: LKRTCIceCandidate) {
        let value = CallICE(candidate: candidate.sdp, sdpMid: candidate.sdpMid,
                            sdpMLineIndex: candidate.sdpMLineIndex, usernameFragment: nil)
        Task { @MainActor in self.candidate(value) }
    }

    func peerConnection(_ connection: LKRTCPeerConnection, didChange stateChanged: LKRTCSignalingState) {}
    func peerConnection(_ connection: LKRTCPeerConnection, didAdd stream: LKRTCMediaStream) {}
    func peerConnection(_ connection: LKRTCPeerConnection, didRemove stream: LKRTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ connection: LKRTCPeerConnection) {}
    func peerConnection(_ connection: LKRTCPeerConnection, didChange newState: LKRTCIceConnectionState) {}
    func peerConnection(_ connection: LKRTCPeerConnection, didChange newState: LKRTCIceGatheringState) {}
    func peerConnection(_ connection: LKRTCPeerConnection, didRemove candidates: [LKRTCIceCandidate]) {}
    func peerConnection(_ connection: LKRTCPeerConnection, didOpen dataChannel: LKRTCDataChannel) {}
}
