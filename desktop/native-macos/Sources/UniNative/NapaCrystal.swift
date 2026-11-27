import AppKit
import MetalKit
import SwiftUI

struct NapaCrystalSurface: View {
    static var isAvailable: Bool { NapaCrystalRenderer.shared != nil }
    @Environment(\.napa) private var style
    @Environment(\.napaSize) private var viewport
    let radius: CGFloat
    let textRect: CGRect
    let metaRect: CGRect
    let metaLight: Bool

    var body: some View {
        if !style.reduceTransparency, let renderer = NapaCrystalRenderer.shared {
            GeometryReader { g in
                if viewport.width > 0, viewport.height > 0 {
                    CrystalView(renderer: renderer,
                                optics: CrystalOptics(frame: g.frame(in: .named("NapaStage")), viewport: viewport,
                                                      textRect: textRect, metaRect: metaRect, radius: radius,
                                                      glass: style.glass, dark: style.dark, metaLight: metaLight))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

private struct CrystalOptics: Equatable {
    var bounds: SIMD4<Float>
    var mapping: SIMD4<Float>
    var text: SIMD4<Float>
    var meta: SIMD4<Float>
    var lens: SIMD4<Float>
    var appearance: SIMD4<Float>

    init(frame: CGRect, viewport: CGSize, textRect: CGRect, metaRect: CGRect, radius: CGFloat,
         glass: Double, dark: Bool, metaLight: Bool) {
        let extent = (max(viewport.width, viewport.height) + 56) * 1.02
        bounds = SIMD4(Float(frame.minX), Float(frame.minY), Float(frame.width), Float(frame.height))
        mapping = SIMD4(Float((viewport.width - extent) / 2), Float((viewport.height - extent) / 2),
                        Float(extent), Float(extent))
        text = Self.edges(textRect)
        meta = Self.edges(metaRect)
        lens = SIMD4(Float(radius), Float(0.65 + 0.7 * glass), Float(3 * (0.5 + glass)), 0)
        appearance = SIMD4(dark ? 1 : 0, 1, (dark || metaLight) ? 1 : 0, 0)
    }

    private static func edges(_ rect: CGRect) -> SIMD4<Float> {
        SIMD4(Float(rect.minX), Float(rect.minY), Float(rect.maxX), Float(rect.maxY))
    }
}

private final class NapaCrystalRenderer {
    static let shared: NapaCrystalRenderer? = {
        do { return try NapaCrystalRenderer() }
        catch {
            #if DEBUG
            NSLog("Napa Crystal Metal fallback: %@", error.localizedDescription)
            #endif
            return nil
        }
    }()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let wallpaper: MTLTexture

    private init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let shader = Bundle.main.url(forResource: "NapaCrystal", withExtension: "metal"),
              let image = Bundle.main.url(forResource: "sonoma", withExtension: "jpg") else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let library = try device.makeLibrary(source: String(contentsOf: shader, encoding: .utf8), options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "vertexNapa")
        descriptor.fragmentFunction = library.makeFunction(name: "crystalNapa")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        wallpaper = try MTKTextureLoader(device: device).newTexture(URL: image, options: [
            .SRGB: false, .origin: MTKTextureLoader.Origin.topLeft
        ])
        self.device = device
        self.queue = queue
    }
}

private struct CrystalView: NSViewRepresentable {
    let renderer: NapaCrystalRenderer
    let optics: CrystalOptics

    func makeCoordinator() -> Coordinator { Coordinator(renderer: renderer, optics: optics) }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: renderer.device)
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.layer?.isOpaque = false
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {
        guard context.coordinator.optics != optics else { return }
        context.coordinator.optics = optics
        view.needsDisplay = true
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let renderer: NapaCrystalRenderer
        var optics: CrystalOptics
        init(renderer: NapaCrystalRenderer, optics: CrystalOptics) {
            self.renderer = renderer
            self.optics = optics
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            view.needsDisplay = true
        }

        func draw(in view: MTKView) {
            guard let pass = view.currentRenderPassDescriptor, let output = view.currentDrawable,
                  let command = renderer.queue.makeCommandBuffer(),
                  let drawing = command.makeRenderCommandEncoder(descriptor: pass) else { return }
            drawing.setRenderPipelineState(renderer.pipeline)
            drawing.setFragmentTexture(renderer.wallpaper, index: 0)
            drawing.setFragmentBytes(&optics, length: MemoryLayout<CrystalOptics>.stride, index: 0)
            drawing.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            drawing.endEncoding()
            command.present(output)
            command.commit()
        }
    }
}
