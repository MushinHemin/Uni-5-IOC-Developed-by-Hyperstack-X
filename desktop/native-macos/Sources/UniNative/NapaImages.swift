import AppKit
import ImageIO
import UniformTypeIdentifiers
import SwiftUI
import UniNativeCore
import UniCacheCore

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

    init?(pasteboard: NSPasteboard, limit: Int) throws {
        if let jpeg = pasteboard.data(forType: NSPasteboard.PasteboardType("public.jpeg")), !jpeg.isEmpty {
            guard jpeg.count <= limit else { throw Failure("剪贴板图片超过 5 MB。") }
            self.name = "剪贴板图片.jpg"
            self.bytes = jpeg
            self.mime = "image/jpeg"
            return
        }
        if let png = pasteboard.data(forType: .png), !png.isEmpty {
            guard png.count <= limit else { throw Failure("剪贴板图片超过 5 MB。") }
            self.name = "剪贴板图片.png"
            self.bytes = png
            self.mime = "image/png"
            return
        }
        guard let tiff = pasteboard.data(forType: .tiff) else { return nil }
        guard tiff.count <= 50 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(tiff as CFData, nil) else { throw Failure("无法读取剪贴板图片。") }
        let settings = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1650] as CFDictionary
        let encoded = NSMutableData()
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, settings),
              let destination = CGImageDestinationCreateWithData(encoded, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure("无法编码剪贴板图片。")
        }
        CGImageDestinationAddImage(destination, thumbnail, nil)
        guard CGImageDestinationFinalize(destination), encoded.length <= limit else { throw Failure("剪贴板图片超过 5 MB。") }
        self.name = "剪贴板图片.png"
        self.bytes = encoded as Data
        self.mime = "image/png"
    }

    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}

private struct NapaCacheScopeKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    var napaCacheScope: String? {
        get { self[NapaCacheScopeKey.self] }
        set { self[NapaCacheScopeKey.self] = newValue }
    }
}

struct NapaMessageImage: View {
    let id: String
    let content: String
    let open: () -> Void
    @Environment(\.napaCacheScope) private var scope
    @Environment(\.displayScale) private var scale
    @NapaState private var image: NSImage?

    var body: some View {
        Button(action: open) {
            if let image {
                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 330, maxHeight: 250)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                Label("图片消息", systemImage: "photo").padding(8)
            }
        }
        .buttonStyle(.plain).accessibilityLabel("打开图片原图")
        .task(id: requestID) { await load() }
    }

    private var requestID: String { [scope ?? "", id, String(Double(scale))].joined(separator: "/") }

    private func load() async {
        guard let scope else { image = nil; return }
        let key = ImageResourceID(scope: scope, name: "chat:" + id)
        let pixels = Int(400 * scale)
        let limit = ChatSession.maximumImageBytes
        let uri = content
        let result = await ImageResources.shared.thumbnail(for: key, pixels: pixels) {
            ImageResources.imageData(uri, limit: limit)
        }
        if !Task.isCancelled { image = result.map(NSImage.preview) }
    }
}

extension NSImage {
    static func preview(_ image: CGImage) -> NSImage {
        NSImage(cgImage: image, size: .init(width: image.width, height: image.height))
    }
}

struct AuroraServerImage: View {
    let path: String
    let endpoint: ServerAddress?
    var size: CGFloat = 72
    var isPostImage = false
    @Environment(\.napaCacheScope) private var scope
    @Environment(\.displayScale) private var scale
    @NapaState private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit().accessibilityLabel(isPostImage ? "帖子图片" : "表情")
            } else {
                NapaIcon(name: isPostImage ? "photo" : "sticker", size: 22)
                    .accessibilityLabel(isPostImage ? "帖子图片预览" : "表情预览")
            }
        }
        .frame(width: size, height: size)
        .task(id: requestID) { await load() }
    }

    private var requestID: String { [scope ?? "", path, String(Double(scale))].joined(separator: "/") }

    private func load() async {
        image = nil
        guard let scope, let endpoint else { return }
        let key = ImageResourceID(scope: scope, name: "asset:" + path)
        let pixels = Int(size * scale)
        let path = self.path
        let limit = isPostImage ? ChatSession.maximumImageBytes : 2 * 1024 * 1024
        let result = await ImageResources.shared.thumbnail(for: key, pixels: pixels, publicAsset: isPostImage) {
            await ServerAsset.image(path, from: endpoint, limit: limit)
        }
        if !Task.isCancelled { image = result.map(NSImage.preview) }
    }
}

struct FidelityImageViewer: View {
    let content: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.napa) private var style
    @NapaState private var zoom = 1.0
    @GestureState private var pinch = 1.0
    @NapaState private var source: Data?
    @NapaState private var original: NSImage?
    @NapaState private var notice: String?

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Text("图片预览").font(.headline)
                Spacer()
                Button { setZoom(zoom / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                    .accessibilityLabel("缩小")
                Button("\(Int(zoom * 100))%") { setZoom(1) }.help("恢复适合窗口")
                Button { setZoom(zoom * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                    .accessibilityLabel("放大")
                Button("保存原图", action: save).disabled(source == nil)
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let original {
                GeometryReader { proxy in
                    let fit = min(proxy.size.width / max(1, original.size.width),
                                  proxy.size.height / max(1, original.size.height))
                    let scale = min(5, max(1, zoom * pinch))
                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: original).resizable().scaledToFit()
                            .frame(width: original.size.width * fit * scale,
                                   height: original.size.height * fit * scale)
                            .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                            .accessibilityLabel("消息原图")
                    }
                    .gesture(MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { zoom = min(5, max(1, zoom * $0.magnification)) })
                }
                .background(.black.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
            } else {
                ContentUnavailableView("无法读取原图", systemImage: "photo")
            }
            if let notice { Text(notice).foregroundStyle(.red) }
        }
        .padding(16)
        .frame(minWidth: 560, idealWidth: 780, minHeight: 420, idealHeight: 560)
        .task {
            guard let (data, decoded) = await ImageResources.shared.original(from: content, limit: ChatSession.maximumImageBytes),
                  !Task.isCancelled else { return }
            source = data
            original = NSImage.preview(decoded)
        }
    }

    private func setZoom(_ value: Double) {
        withAnimation(style.motion.mediaZoom) { zoom = min(5, max(1, value)) }
    }

    private func save() {
        guard let source,
              let image = CGImageSourceCreateWithData(source as CFData, nil),
              let identifier = CGImageSourceGetType(image),
              let type = UTType(identifier as String) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = "Uni 图片"
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            do { try source.write(to: url, options: .atomic) }
            catch { notice = "保存图片失败。\(error.localizedDescription)" }
        }
    }
}
