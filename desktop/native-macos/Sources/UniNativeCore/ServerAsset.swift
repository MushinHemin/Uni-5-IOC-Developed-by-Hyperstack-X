import Foundation

public enum ServerAsset {
    /// Only public image assets on this Uni origin are fetched. Never attach a bearer token.
    public static func image(_ relative: String, from endpoint: ServerAddress, limit: Int = 2 * 1024 * 1024) async -> Data? {
        guard relative.range(of: #"^/uploads/(stickers|avatars|banners|post-images)/[a-zA-Z0-9_.-]+\.(png|jpg|jpeg|gif|webp)$"#,
                             options: .regularExpression) != nil, !relative.contains(".."),
              (1...5 * 1024 * 1024).contains(limit) else { return nil }
        let request = URLRequest(url: endpoint.url.appendingPathComponent(String(relative.dropFirst())), timeoutInterval: 10)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 12
        let session = URLSession(configuration: configuration, delegate: DirectConnectionDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        guard let (bytes, raw) = try? await session.bytes(for: request),
              let response = raw as? HTTPURLResponse, response.statusCode == 200,
              response.mimeType?.hasPrefix("image/") == true, response.expectedContentLength <= Int64(limit) else { return nil }
        do {
            var result = Data()
            for try await byte in bytes {
                if Task.isCancelled || result.count >= limit { return nil }
                result.append(byte)
            }
            return result.isEmpty ? nil : result
        } catch {
            return nil
        }
    }
}
