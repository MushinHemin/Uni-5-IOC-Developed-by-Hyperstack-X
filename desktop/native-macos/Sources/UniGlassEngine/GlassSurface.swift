import AppKit
import Metal
import ImageIO

import QuartzCore
import SwiftUI

public struct GlassSurface: NSViewRepresentable {
    let renderer: GlassRenderer
    let frame: CGRect
    let viewport: CGSize
    let radius: CGFloat
    let role: GlassRole
    let optics: GlassMaterial
    let quality: GlassQuality
    let dark: Bool
    let textRect: CGRect
    let metaRect: CGRect
    let textLight: Bool
    let metaLight: Bool

    public init(renderer: GlassRenderer, frame: CGRect, viewport: CGSize, radius: CGFloat, role: GlassRole,
                optics: GlassMaterial, quality: GlassQuality, dark: Bool, textRect: CGRect = .zero,
                metaRect: CGRect = .zero, textLight: Bool = true, metaLight: Bool = true) {
        self.renderer = renderer
        self.frame = frame
        self.viewport = viewport
        self.radius = radius
        self.role = role
        self.optics = optics
        self.quality = quality
        self.dark = dark
        self.textRect = textRect
        self.metaRect = metaRect
        self.textLight = textLight
        self.metaLight = metaLight
    }

    public func makeNSView(context: Context) -> GlassLayerView { GlassLayerView(renderer: renderer) }

    public func updateNSView(_ view: GlassLayerView, context: Context) {
        view.setUniforms(GlassUniforms(surface: self), scale: quality.scale)
    }
}

fileprivate struct GlassUniforms: Equatable {
    var bounds: SIMD4<Float>
    var mapping: SIMD4<Float>
    var text: SIMD4<Float>
    var meta: SIMD4<Float>
    var optical: SIMD4<Float>
    var tone: SIMD4<Float>
    var options: SIMD4<Float>

    init(surface: GlassSurface) {
        let m = surface.optics.normalized
        let scale = surface.role.scaling
        let viewport = surface.viewport
        let extent = (max(viewport.width, viewport.height) + 56) * 1.02
        bounds = SIMD4(Float(surface.frame.minX), Float(surface.frame.minY), Float(surface.frame.width), Float(surface.frame.height))
        mapping = SIMD4(Float((viewport.width - extent) / 2), Float((viewport.height - extent) / 2),
                        Float(extent), Float(extent))
        text = Self.edges(surface.textRect)
        meta = Self.edges(surface.metaRect)
        optical = SIMD4(Float(surface.radius), Float(m.strength * scale.strength), Float(m.range),
                        Float(min(42, m.blur * scale.blur)))
        tone = SIMD4(Float(m.highlight), Float(m.saturation), Float(m.dispersion), Float(m.thickness))
        let inkFlags = (surface.textLight ? 2 : 0) + (surface.metaLight ? 1 : 0)
        options = SIMD4(surface.dark ? 1 : 0, Float(inkFlags),
                        Float(min(0.95, m.tint * scale.tint)), surface.quality.kernel)
        if m.preset == .adaptive { options.z += 2 }
        options.w += surface.role.rawValue * 4
    }

    private static func edges(_ rect: CGRect) -> SIMD4<Float> {
        SIMD4(Float(rect.minX), Float(rect.minY), Float(rect.maxX), Float(rect.maxY))
    }
}

@MainActor
public final class GlassLayerView: NSView {
    private let renderer: GlassRenderer
    fileprivate let surfaceLayer = CAMetalLayer()
    fileprivate var uniforms: GlassUniforms?
    private var qualityScale: Double = 1
    private var backingSize = CGSize.zero
    private var backingScale: CGFloat = 0
    fileprivate private(set) var needsDrawing = false
    fileprivate private(set) var isRendering = false

    fileprivate init(renderer: GlassRenderer) {
        self.renderer = renderer
        super.init(frame: .zero)
        surfaceLayer.device = renderer.device
        surfaceLayer.pixelFormat = .bgra8Unorm
        surfaceLayer.framebufferOnly = true
        surfaceLayer.isOpaque = false
        surfaceLayer.maximumDrawableCount = 3
        surfaceLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        wantsLayer = true
        layer = surfaceLayer
    }

    required init?(coder: NSCoder) { nil }

    override public func hitTest(_ point: NSPoint) -> NSView? { nil }

    fileprivate func setUniforms(_ value: GlassUniforms, scale: Double) {
        if uniforms == value && qualityScale == scale { return }
        uniforms = value
        qualityScale = scale
        needsDrawing = true
        resizeAndSchedule()
    }

    override public func layout() {
        super.layout()
        resizeAndSchedule()
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            center.addObserver(self, selector: #selector(revealIfNeeded),
                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        needsDrawing = true
        resizeAndSchedule()
    }

    override public func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resizeAndSchedule()
    }

    @objc private func revealIfNeeded() {
        if window?.occlusionState.contains(.visible) == true { resizeAndSchedule() }
    }

    private func resizeAndSchedule() {
        guard let window, uniforms != nil, bounds.width > 0, bounds.height > 0 else { return }
        let scale = window.backingScaleFactor * qualityScale
        let size = CGSize(width: min(4096, ceil(bounds.width * scale)), height: min(4096, ceil(bounds.height * scale)))
        if backingSize != size || backingScale != window.backingScaleFactor {
            backingSize = size
            backingScale = window.backingScaleFactor
            surfaceLayer.contentsScale = backingScale
            surfaceLayer.drawableSize = size
            needsDrawing = true
        }
        if needsDrawing && !isRendering && window.occlusionState.contains(.visible) { renderer.invalidate(self) }
    }

    fileprivate func didScheduleDrawing() {
        needsDrawing = false
        isRendering = true
    }

    fileprivate func didFinishDrawing() {
        isRendering = false
        if needsDrawing && window?.occlusionState.contains(.visible) == true { renderer.invalidate(self) }
    }
}

@MainActor
public final class GlassRenderer {
    public static let version = "2.0"

    public struct Timing: Sendable {
        public let millisecond: Double
        public let surfaces: Int
        public let pixels: Int
    }

    fileprivate let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let texture: MTLTexture
    private let wallpaperLuminance: [Float]
    private let pending = NSHashTable<GlassLayerView>.weakObjects()
    private var scheduled = false
    public private(set) var activeBatches = 0
    public var recordsTiming = false
    private var timings: [Timing] = []

    public struct Resources: Sendable {
        fileprivate let device: MTLDevice
        fileprivate let queue: MTLCommandQueue
        fileprivate let pipeline: MTLRenderPipelineState
        fileprivate let pixels: Data
        fileprivate let width: Int
        fileprivate let height: Int
        fileprivate let luminance: [Float]
    }

    public init(resources: Resources) throws {
        device = resources.device
        queue = resources.queue
        pipeline = resources.pipeline
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: resources.width,
                                                                  height: resources.height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let gpuTexture = device.makeTexture(descriptor: descriptor) else { throw CocoaError(.fileReadUnknown) }
        resources.pixels.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                gpuTexture.replace(region: MTLRegionMake2D(0, 0, resources.width, resources.height),
                                   mipmapLevel: 0, withBytes: base, bytesPerRow: resources.width * 4)
            }
        }
        texture = gpuTexture
        wallpaperLuminance = resources.luminance
    }

    public nonisolated static func prepare(shader: URL, wallpaper: URL) throws -> Resources {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw CocoaError(.featureUnsupported)
        }
        let lib = try device.makeLibrary(source: String(contentsOf: shader, encoding: .utf8), options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = lib.makeFunction(name: "uniGlassVertex")
        descriptor.fragmentFunction = lib.makeFunction(name: "uniGlassFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)

        // The source JPEG is static. Decode one bounded texture and upload once for all surfaces.
        let source = CGImageSourceCreateWithURL(wallpaper as CFURL, nil)
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2048] as CFDictionary
        guard let source, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // The shader expects straight sRGB in RGBA order. Decode the JPEG to an explicit
        // bitmap layout before handing it to Metal, regardless of the source's profile.
        let rowBytes = image.width * 4
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let color = CGColorSpace(name: CGColorSpace.sRGB) else { throw CocoaError(.fileReadCorruptFile) }
        // Core Graphics writes directly into the one Sendable CPU buffer handed to the renderer.
        // The bitmap context never escapes the lifetime of this mutable storage.
        var pixels = Data(count: rowBytes * image.height)
        let copied = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let address = raw.baseAddress,
                  let bitmap = CGContext(data: address, width: image.width, height: image.height, bitsPerComponent: 8,
                                         bytesPerRow: rowBytes, space: color, bitmapInfo: bitmapInfo) else { return false }
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard copied else { throw CocoaError(.fileReadCorruptFile) }
        var thumbnail = [UInt8](repeating: 0, count: 64 * 64 * 4)
        thumbnail.withUnsafeMutableBytes { raw in
            guard let preview = CGContext(data: raw.baseAddress, width: 64, height: 64, bitsPerComponent: 8,
                                          bytesPerRow: 64 * 4, space: color, bitmapInfo: bitmapInfo) else { return }
            preview.interpolationQuality = .high
            preview.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        func linear(_ byte: UInt8) -> Float {
            let value = Float(byte) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = stride(from: 0, to: thumbnail.count, by: 4).map { index in
            0.2126 * linear(thumbnail[index]) + 0.7152 * linear(thumbnail[index + 1]) + 0.0722 * linear(thumbnail[index + 2])
        }
        return Resources(device: device, queue: queue, pipeline: pipeline, pixels: pixels,
                         width: image.width, height: image.height, luminance: luminance)
    }

    public func prefersLightInk(at rect: CGRect, viewport: CGSize, dark: Bool) -> Bool {
        if dark { return true }
        guard viewport.width > 0, viewport.height > 0, !rect.isEmpty else { return false }
        let extent = (max(viewport.width, viewport.height) + 56) * 1.02
        let origin = CGPoint(x: (viewport.width - extent) / 2, y: (viewport.height - extent) / 2)
        for row in 0..<5 {
            let y = rect.minY + rect.height * CGFloat(row) / 4
            let v = min(63, max(0, Int(((y - origin.y) / extent * 63).rounded())))
            for column in 0..<9 {
                let x = rect.minX + rect.width * CGFloat(column) / 8
                let u = min(63, max(0, Int(((x - origin.x) / extent * 63).rounded())))
                if wallpaperLuminance[v * 64 + u] <= 0.25 { return true }
            }
        }
        return false
    }

    public func takeTimings() -> [Timing] {
        defer { timings.removeAll(keepingCapacity: true) }
        return timings
    }

    fileprivate func invalidate(_ view: GlassLayerView) {
        pending.add(view)
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in self?.flush() }
    }

    private func flush() {
        scheduled = false
        let layers = pending.allObjects
        pending.removeAllObjects()
        guard !layers.isEmpty, let buffer = queue.makeCommandBuffer() else { return }
        var submitted: [GlassLayerView] = []
        var pixels = 0
        for view in layers {
            guard view.needsDrawing, !view.isRendering, view.window?.occlusionState.contains(.visible) == true,
                  !view.isHiddenOrHasHiddenAncestor,
                  var uniforms = view.uniforms,
                  let drawable = view.surfaceLayer.nextDrawable() else { continue }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { continue }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<GlassUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            buffer.present(drawable)
            view.didScheduleDrawing()
            submitted.append(view)
            pixels += drawable.texture.width * drawable.texture.height
        }
        guard !submitted.isEmpty else { return }
        activeBatches += 1
        let views = submitted
        let measuredPixels = pixels
        let measure = recordsTiming
        buffer.addCompletedHandler { [weak self] command in
            let elapsed = (command.gpuEndTime - command.gpuStartTime) * 1000
            let record = measure && command.status == .completed && elapsed > 0
            Task { @MainActor in
                if let self { self.activeBatches -= 1 }
                views.forEach { $0.didFinishDrawing() }
                guard record, let self, self.timings.count < 5000 else { return }
                self.timings.append(Timing(millisecond: elapsed, surfaces: views.count, pixels: measuredPixels))
            }
        }
        buffer.commit()
    }
}
