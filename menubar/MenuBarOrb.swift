import AppKit

/// The 18 pt menu bar orb (no ring: the orb itself is the icon).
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
    private var cached: NSImage?

    /// `visible`: the orb is actually in the menu bar (not "time only") and
    /// drawn with Metal. When it isn't, the 15 fps timer doesn't run.
    func update(mode: OrbMode, progress: Double, visible: Bool) {
        if mode != self.mode { cached = nil }
        self.mode = mode
        modeSetAt = Date()
        if !visible {
            timer?.invalidate()
            timer = nil
        } else if animator.isAnimating(for: mode) { startTimer() }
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
                                  look: 0.7, zoom: 1.15, aa: 1, minBreak: 0.55, breakPalette: .mint)
        let orb = OrbRenderer.shared?.image(pixels: px, uniforms: u)
        let img = NSImage(size: NSSize(width: pt, height: pt), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            if let orb {
                ctx.draw(orb, in: rect)
            } else {
                ctx.setFillColor(NSColor(calibratedRed: 0.72, green: 0.66, blue: 1, alpha: 0.9).cgColor)
                ctx.fillEllipse(in: rect.insetBy(dx: 3, dy: 3))
            }
            return true
        }
        img.isTemplate = false
        img.accessibilityDescription = "Study Timer"
        cached = img
        return img
    }

}
