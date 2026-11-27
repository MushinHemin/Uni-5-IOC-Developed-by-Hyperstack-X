import AppKit
import ImageIO
import UniformTypeIdentifiers

struct NapaAttachment {
    let name: String
    let bytes: Data
    let mime: String

    init(url: URL, limit: Int) throws {
        guard url.isFileURL else { throw Failure("请拖入本机图片文件。") }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: limit + 1), !data.isEmpty, data.count <= limit,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source), let type = UTType(identifier as String),
              let mime = type.preferredMIMEType, ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(mime) else {
            throw Failure("可发送不超过 5 MB 的 JPG、PNG、GIF 或 WebP 图片。")
        }
        self.name = url.lastPathComponent
        self.bytes = data
        self.mime = mime
    }

    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}

enum NapaImagePreview {
    private static let cache = NSCache<NSString, NSImage>()

    static func thumbnail(id: String, content: String) -> NSImage? {
        let key = id as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard content.hasPrefix("data:image/"), content.count <= 7_100_000,
              let comma = content.firstIndex(of: ","),
              let data = Data(base64Encoded: String(content[content.index(after: comma)...]), options: .ignoreUnknownCharacters),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 900] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let preview = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        cache.totalCostLimit = 24 * 1024 * 1024
        cache.setObject(preview, forKey: key, cost: image.width * image.height * 4)
        return preview
    }
}
