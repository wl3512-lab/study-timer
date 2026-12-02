import SwiftUI
import MetalKit

/// The panel orb: full Retina, 2×2 supersampled, Display P3, up to 120 Hz.
/// It stops drawing once a frozen state (paused, away, idle) has settled,
/// and while the popover is closed.
final class OrbMTKView: MTKView, MTKViewDelegate {
    private let renderer: OrbRenderer
    private var animator = OrbAnimator()
    private var modeSetAt = CACurrentMediaTime()
    private var lastFrame = CACurrentMediaTime()
    var palette = OrbPalette.holo
    var background = OrbBackground.menuLight

    var mode: OrbMode = .idle {
        didSet {
            modeSetAt = CACurrentMediaTime()
            if window != nil && animator.isAnimating(for: mode) { isPaused = false }
        }
    }

    init(renderer: OrbRenderer) {
        self.renderer = renderer
        super.init(frame: .zero, device: renderer.device)
        delegate = self
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        framebufferOnly = true
        layer?.isOpaque = false
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        preferredFramesPerSecond = NSScreen.main?.maximumFramesPerSecond ?? 60
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        lastFrame = CACurrentMediaTime()
        isPaused = window == nil
    }

    /// The break clock keeps running between SwiftUI updates.
    private func liveMode(_ now: CFTimeInterval) -> OrbMode {
        if case .brk(let e) = mode { return .brk(elapsed: e + (now - modeSetAt)) }
        return mode
    }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        animator.step(dt: now - lastFrame, mode: liveMode(now))
        lastFrame = now
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let cmd = renderer.queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        let size = drawableSize
        let u = animator.uniforms(pixels: SIMD2(Float(size.width), Float(size.height)), palette: palette,
                                  background: background, look: 0.45, zoom: 2.3, aa: 2)
        renderer.encode(enc, uniforms: u)
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
        if !animator.isAnimating(for: mode) { isPaused = true }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
}

struct OrbMetalView: NSViewRepresentable {
    let renderer: OrbRenderer
    var mode: OrbMode
    var palette: OrbPalette
    var background: OrbBackground

    func makeNSView(context: Context) -> OrbMTKView { OrbMTKView(renderer: renderer) }

    func updateNSView(_ v: OrbMTKView, context: Context) {
        v.palette = palette
        v.background = background
        v.mode = mode
    }
}

/// What views use: the Metal orb with a soft contact shadow, or a plain
/// gradient sphere if this Mac has no Metal device.
struct OrbSurface: View {
    var mode: OrbMode
    var palette: OrbPalette = .holo
    var background: OrbBackground
    var size: CGFloat = 220

    var body: some View {
        ZStack {
            Ellipse()
                .fill(Color(red: 0.27, green: 0.24, blue: 0.43).opacity(0.14))
                .frame(width: size * 0.45, height: size * 0.07)
                .blur(radius: 7)
                .offset(y: size * 0.33)
            if let r = OrbRenderer.shared {
                OrbMetalView(renderer: r, mode: mode, palette: palette, background: background)
            } else {
                let c = palette.stops.map { Color(red: Double($0.x), green: Double($0.y), blue: Double($0.z)) }
                Circle()
                    .fill(RadialGradient(colors: [.white, c[1], c[2]], center: .init(x: 0.35, y: 0.3),
                                         startRadius: 2, endRadius: size * 0.3))
                    .frame(width: size * 0.5, height: size * 0.5)
                    .opacity(mode == .away || mode == .paused ? 0.55 : 1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
