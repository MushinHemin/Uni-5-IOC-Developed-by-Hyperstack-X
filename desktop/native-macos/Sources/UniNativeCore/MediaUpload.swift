import Foundation

enum MediaUpload {
    static let maximumImageBytes = 5 * 1024 * 1024
    static let maximumVoiceBytes = 3 * 1024 * 1024
    static let imageTypes = ["image/png", "image/jpeg", "image/gif", "image/webp"]

    private struct Reply: Decodable {
        let ticket: String?
        let error: String?
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func ticket(for data: Data, mime: String, event: String, endpoint: ServerAddress, token: String) async throws -> String {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: configuration, delegate: DirectConnectionDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: endpoint.url.appendingPathComponent("api/media"))
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(mime, forHTTPHeaderField: "Content-Type")
        request.setValue(event, forHTTPHeaderField: "X-Uni-Media-Event")
        let (responseData, response) = try await session.upload(for: request, from: data)
        let result = try? JSONDecoder().decode(Reply.self, from: responseData)
        if let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
           let ticket = result?.ticket, ticket.hasPrefix("upload:") {
            return ticket
        }
        throw Failure(message: result?.error ?? "服务端没有确认媒体上传。")
    }
}
