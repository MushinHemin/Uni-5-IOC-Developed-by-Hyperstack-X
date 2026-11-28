import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

public struct ImageResourceID: Hashable, Sendable {
    public let scope: String
    public let name: String

    public init(scope: String, name: String) {
        self.scope = scope
        self.name = name
    }
}

public actor ImageResources {
    public static let shared = ImageResources()

    public struct Statistics: Sendable {
        public let memoryBytes: Int
        public let memoryEntries: Int
        public let diskBytes: Int
        public let hits: Int
        public let misses: Int
    }

    private struct Variant: Hashable, Sendable {
        let resource: ImageResourceID
        let pixels: Int
    }

    private struct Entry {
        let image: CGImage
        let bytes: Int
        var usedAt: UInt64
    }

    private let bytesLimit: Int
    private let diskLimit: Int
    private let root: URL?
    private var raster: [Variant: Entry] = [:]
    private var pending: [Variant: Task<CGImage?, Never>] = [:]
    private var generation = 0
    private var total = 0
    private var stamp: UInt64 = 0
    private var hits = 0
    private var misses = 0

    public init(memoryLimit: Int = 32 * 1024 * 1024, diskLimit: Int = 32 * 1024 * 1024,
                diskDirectory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                    .appendingPathComponent("com.hyperstackx.uni.native.velocity-v1", isDirectory: true)) {
        self.bytesLimit = max(0, memoryLimit)
        self.diskLimit = max(0, diskLimit)
        root = diskDirectory
    }

    public func thumbnail(for resource: ImageResourceID, pixels: Int, publicAsset: Bool = false,
                          load: @escaping @Sendable () async -> Data?) async -> CGImage? {
        let variant = Variant(resource: resource, pixels: min(1200, max(16, pixels)))
        stamp += 1
        if var entry = raster[variant] {
            hits += 1
            entry.usedAt = stamp
            raster[variant] = entry
            return entry.image
        }
        if let active = pending[variant] {
            hits += 1
            return await active.value
        }
        misses += 1
        let version = generation
        let preview = Task { [weak self] () -> CGImage? in
            await self?.loadThumbnail(variant, publicAsset: publicAsset, generation: version, load: load)
        }
        pending[variant] = preview
        let image = await preview.value
        guard generation == version else { return nil }
        pending[variant] = nil
        if let image {
            let size = image.bytesPerRow * image.height
            if size <= bytesLimit {
                raster[variant] = Entry(image: image, bytes: size, usedAt: stamp)
                total += size
                evict(to: bytesLimit)
            }
        }
        return image
    }

    private func loadThumbnail(_ variant: Variant, publicAsset: Bool, generation version: Int,
                               load: @Sendable () async -> Data?) async -> CGImage? {
        let resource = variant.resource
        if publicAsset, let source = cachedPublicAsset(resource),
           let image = Self.decode(source, pixels: variant.pixels) { return image }
        guard let source = await load(), !Task.isCancelled, version == generation,
              let image = Self.decode(source, pixels: variant.pixels) else { return nil }
        if publicAsset { storePublicAsset(source, for: resource) }
        return image
    }

    // Original bytes are returned for export, independently of display dimensions.
    public func original(from dataURI: String, limit: Int) -> (Data, CGImage)? {
        guard let bytes = Self.imageData(dataURI, limit: limit),
              let image = Self.decode(bytes, pixels: nil) else { return nil }
        return (bytes, image)
    }

    public func avatar(scope: String, dataURI: String, pixels: Int) async -> CGImage? {
        guard dataURI.hasPrefix("data:image/"), dataURI.utf8.count <= 7_000_000 else { return nil }
        let id = ImageResourceID(scope: scope, name: "avatar:" + digest(dataURI))
        return await thumbnail(for: id, pixels: pixels) { Self.imageData(dataURI, limit: 5 * 1024 * 1024) }
    }

    public func releaseMemory() {
        generation += 1
        for task in pending.values { task.cancel() }
        pending.removeAll()
        raster.removeAll()
        total = 0
    }

    public func clear(scope: String) {
        releaseMemory()
        if let root, regularDirectory(root), let folder = scopeDirectory(scope), regularDirectory(folder) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    public func statistics() -> Statistics {
        Statistics(memoryBytes: total, memoryEntries: raster.count,
                   diskBytes: diskFiles().reduce(0) { $0 + $1.size }, hits: hits, misses: misses)
    }

    public nonisolated static func imageData(_ dataURI: String, limit: Int) -> Data? {
        guard limit > 0, limit <= 5 * 1024 * 1024, dataURI.hasPrefix("data:image/"),
              dataURI.utf8.count <= 4 * ((limit + 2) / 3) + 128, let comma = dataURI.firstIndex(of: ","),
              dataURI[..<comma].hasSuffix(";base64"),
              let decoded = Data(base64Encoded: String(dataURI[dataURI.index(after: comma)...]), options: .ignoreUnknownCharacters),
              !decoded.isEmpty, decoded.count <= limit else { return nil }
        return decoded
    }

    private func evict(to limit: Int) {
        while total > limit, let key = raster.min(by: { $0.value.usedAt < $1.value.usedAt })?.key {
            if let prior = raster.removeValue(forKey: key) { total -= prior.bytes }
        }
    }

    private nonisolated static func decode(_ data: Data, pixels: Int?) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...16_384).contains(width), (1...16_384).contains(height),
              width * height <= 36_000_000 else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
          kCGImageSourceThumbnailMaxPixelSize: pixels ?? max(width, height)]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private func scopeDirectory(_ scope: String) -> URL? {
        root?.appendingPathComponent(digest(scope), isDirectory: true)
    }

    private func file(for resource: ImageResourceID) -> URL? {
        scopeDirectory(resource.scope)?.appendingPathComponent(digest(resource.name))
    }

    private func digest(_ string: String) -> String {
        SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func regularDirectory(_ url: URL) -> Bool {
        guard let keys = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return keys.isDirectory == true && keys.isSymbolicLink == false
    }

    private func cachedPublicAsset(_ resource: ImageResourceID) -> Data? {
        guard let root, regularDirectory(root), let directory = scopeDirectory(resource.scope), regularDirectory(directory),
              let url = file(for: resource),
              let keys = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]),
              keys.isRegularFile == true, keys.isSymbolicLink == false, let size = keys.fileSize,
              (1...5 * 1024 * 1024).contains(size),
              let written = keys.contentModificationDate, Date().timeIntervalSince(written) < 24 * 3600 else { return nil }
        return try? Data(contentsOf: url)
    }

    private func storePublicAsset(_ bytes: Data, for resource: ImageResourceID) {
        guard let root, let directory = scopeDirectory(resource.scope), let file = file(for: resource),
              bytes.count <= min(diskLimit, 5 * 1024 * 1024) else { return }
        let fm = FileManager.default
        do {
            for folder in [root, directory] where !regularDirectory(folder) {
                try fm.createDirectory(at: folder, withIntermediateDirectories: false,
                                       attributes: [.posixPermissions: 0o700])
                guard regularDirectory(folder) else { return }
            }
            if let keys = try? file.resourceValues(forKeys: [.isSymbolicLinkKey]), keys.isSymbolicLink == true { return }
            try bytes.write(to: file, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            let files = diskFiles().sorted { $0.date < $1.date }
            var occupancy = files.reduce(0) { $0 + $1.size }
            for entry in files where occupancy > diskLimit {
                if (try? fm.removeItem(at: entry.url)) != nil { occupancy -= entry.size }
            }
        } catch { }
    }

    private func diskFiles() -> [(url: URL, size: Int, date: Date)] {
        guard let root, regularDirectory(root),
              let rows = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        return rows.filter(regularDirectory).flatMap { folder in
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        }.compactMap { file in
            guard let metadata = try? file.resourceValues(forKeys: keys), metadata.isRegularFile == true,
                  metadata.isSymbolicLink == false, let size = metadata.fileSize else { return nil }
            return (file, size, metadata.contentModificationDate ?? .distantPast)
        }
    }
}
