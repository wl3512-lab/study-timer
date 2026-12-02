import AppKit

/// The 18 pt menu bar orb with a thin time-left ring around it.
/// It redraws at 15 fps only while the orb is moving, and not at all once a
/// frozen state (paused, away, idle) has settled.
@MainActor
final class MenuBarOrb {
    static let shared = MenuBarOrb()

    var onFrame: (() -> Void)?
    private var animator = OrbAnimator()
    private var timer: Timer?
    private var last = Date()
    private var mode: OrbMode = .idle
    private var modeSetAt = Date()
    private var remaining = 1.0
    private var cached: NSImage?

    func update(mode: OrbMode, progress: Double) {
        let newRemaining = 1 - min(max(progress, 0), 1)
        if mode != self.mode || abs(newRemaining - remaining) > 0.005 { cached = nil }
        self.mode = mode
        modeSetAt = Date()
        remaining = newRemaining
        if animator.isAnimating(for: mode) { startTimer() }
    }

    private func startTimer() {
        guard timer == nil else { return }
        last = Date()
        let t = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.frame() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func liveMode() -> OrbMode {
        if case .brk(let e) = mode { return .brk(elapsed: e + Date().timeIntervalSince(modeSetAt)) }
        return mode
    }

    private func frame() {
        let now = Date()
        animator.step(dt: now.timeIntervalSince(last), mode: liveMode())
        last = now
        cached = nil
        onFrame?()
        if !animator.isAnimating(for: mode) {
            timer?.invalidate()
            timer = nil
        }
    }

    func image() -> NSImage {
        if let cached { return cached }
        let pt: CGFloat = 18, px = 72                         // 72 px rendered, drawn into 11 pt: supersampled
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let u = animator.uniforms(pixels: SIMD2(Float(px), Float(px)), palette: .holo,
                                  background: dark ? .menuDark : .menuLight,
                                  look: 0.7, zoom: 1.45, aa: 1, minBreak: 0.55, breakPalette: .mint)
        let orb = OrbRenderer.shared?.image(pixels: px, uniforms: u)
        let remaining = self.remaining
        let showRing = mode != .idle
        let ring: OrbPalette = animator.anger > 0.5 ? .angry : (animator.brk > 0.5 ? .mint : .holo)
        let img = NSImage(size: NSSize(width: pt, height: pt), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let inset = rect.width * 0.19
            if let orb {
                ctx.draw(orb, in: rect.insetBy(dx: inset, dy: inset))
            } else {
                ctx.setFillColor(NSColor(calibratedRed: 0.72, green: 0.66, blue: 1, alpha: 0.9).cgColor)
                ctx.fillEllipse(in: rect.insetBy(dx: inset + 1, dy: inset + 1))
            }
            if showRing { MenuBarOrb.drawRing(ctx, in: rect, remaining: remaining, palette: ring) }
            return true
        }
        img.isTemplate = false
        img.accessibilityDescription = "Study Timer"
        cached = img
        return img
    }

    /// A thin ring that runs down clockwise from the top, colored along its length.
    static func drawRing(_ ctx: CGContext, in rect: CGRect, remaining: Double, palette: OrbPalette) {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = rect.width / 2 - rect.width * 0.07
        ctx.setLineWidth(rect.width * 0.075)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(NSColor(calibratedRed: 0.59, green: 0.55, blue: 0.75, alpha: 0.22).cgColor)
        ctx.addArc(center: c, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
        let frac = min(max(remaining, 0), 1)
        guard frac > 0.001 else { return }
        let colors = palette.stops.map { NSColor(calibratedRed: CGFloat($0.x), green: CGFloat($0.y), blue: CGFloat($0.z), alpha: 1) }
        let steps = max(2, Int(48 * frac))
        for i in 0..<steps {
            let f0 = Double(i) / Double(steps), f1 = Double(i + 1) / Double(steps)
            let pos = f0 * Double(colors.count - 1)
            let k = Int(pos), mixAmt = CGFloat(pos - Double(k))
            let col = colors[k].blended(withFraction: mixAmt, of: colors[min(k + 1, colors.count - 1)]) ?? colors[k]
            ctx.setStrokeColor(col.cgColor)
            ctx.addArc(center: c, radius: r,
                       startAngle: .pi / 2 - 2 * .pi * frac * f0,
                       endAngle: .pi / 2 - 2 * .pi * frac * f1, clockwise: true)
            ctx.strokePath()
        }
    }
}
