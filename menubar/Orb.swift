import Foundation
import simd

// The glass orb's state, as pure logic. The Metal side only reads OrbUniforms.

enum OrbMode: Equatable {
    case idle, focus, paused, away, finished
    case brk(elapsed: Double)        // seconds into the break, drives the breathing
    case phone(seconds: Double)      // how long the phone has been up
}

func orbMode(phase: PhaseState?, paused: Bool, phoneSeconds: Double?, away: Bool, breakElapsed: Double) -> OrbMode {
    guard let phase else { return .idle }
    switch phase {
    case .notStarted: return .idle
    case .finished: return .finished
    case .focus, .brk: break
    }
    if paused { return .paused }
    if phase == .focus, let s = phoneSeconds { return .phone(seconds: s) }
    if away { return .away }
    return phase == .brk ? .brk(elapsed: max(0, breakElapsed)) : .focus
}

/// 5 s breathing: in for 2.5 s, out for 2.5 s.
func breathingIn(elapsed: Double) -> Bool {
    elapsed.truncatingRemainder(dividingBy: 5) < 2.5
}

/// The line under the time while the orb is in a special state.
func orbCaption(_ mode: OrbMode) -> String? {
    switch mode {
    case .phone(let s): return s >= 15 ? "put the phone down" : "phone · \(Int((15 - s).rounded(.up)))s"
    case .away: return "away"
    case .brk(let e): return breathingIn(elapsed: e) ? "break · breathe in" : "break · breathe out"
    default: return nil
    }
}

struct OrbPalette {
    var stops: [SIMD3<Float>]    // exactly 4

    init(_ hexes: [UInt32]) {
        stops = hexes.map { SIMD3(Float(($0 >> 16) & 0xFF) / 255, Float(($0 >> 8) & 0xFF) / 255, Float($0 & 0xFF) / 255) }
    }

    static let holo  = OrbPalette([0xFFB3DF, 0xB8A9FF, 0x8FDCFF, 0xD8FFF4])
    static let mint  = OrbPalette([0x9FF0D4, 0x8FDCFF, 0xC9FFF0, 0xB8F5E0])
    static let angry = OrbPalette([0xFF2A3D, 0xFF5A1F, 0xC0127A, 0xFF8A5C])
}

/// The colors behind the orb, which the glass refracts.
struct OrbBackground {
    var top: SIMD3<Float>
    var bottom: SIMD3<Float>

    init(top: SIMD3<Float>, bottom: SIMD3<Float>) { self.top = top; self.bottom = bottom }

    /// From a theme's background color: a slightly darker (or, on dark themes, lighter) bottom.
    init(bg: UInt32, dark: Bool) {
        let c = OrbPalette([bg, bg, bg, bg]).stops[0]
        top = c
        bottom = dark ? simd_min(c + 0.04, SIMD3(repeating: 1)) : c * 0.96
    }

    static let menuLight = OrbBackground(top: SIMD3(0.965, 0.96, 0.98), bottom: SIMD3(0.925, 0.918, 0.952))
    static let menuDark  = OrbBackground(top: SIMD3(0.17, 0.17, 0.19), bottom: SIMD3(0.14, 0.14, 0.16))
}

/// Must match `struct OrbU` in OrbShader.swift field for field (144 bytes).
struct OrbUniforms {
    var R: SIMD2<Float>
    var T: Float, S: Float, B: Float, BR: Float, A: Float, DIM: Float, ZM: Float, AA: Float
    var C0: SIMD4<Float>, C1: SIMD4<Float>, C2: SIMD4<Float>, C3: SIMD4<Float>
    var BG0: SIMD4<Float>, BG1: SIMD4<Float>
}

/// Eases the orb toward its state. Time constants come from the approved mockups.
struct OrbAnimator {
    var speed = 2.35                         // liquid motion (Lucy's pick)
    private(set) var clock = 0.0
    private(set) var brk = 0.0               // 0 = liquid, 1 = one breathing sphere
    private(set) var anger = 0.0
    private(set) var dim = 0.0
    private(set) var breath = 0.0

    struct Goals { var brk = 0.0, anger = 0.0, dim = 0.0 }

    static func goals(for mode: OrbMode) -> Goals {
        switch mode {
        case .brk: return Goals(brk: 1)
        case .phone(let s):
            if s >= 15 { return Goals(anger: 1) }
            let warm = max(0, (s - 8) / 7)       // the last 7 s of the 15 s countdown
            return Goals(anger: 0.35 * warm * warm)
        case .paused, .away: return Goals(dim: 1)
        case .idle: return Goals(dim: 0.5)
        case .focus, .finished: return Goals()
        }
    }

    static func isFrozen(_ mode: OrbMode) -> Bool {
        mode == .paused || mode == .away || mode == .idle || mode == .finished
    }

    mutating func step(dt rawDt: Double, mode: OrbMode) {
        let dt = min(max(rawDt, 0), 0.1)        // a bad timestamp never jumps or freezes the orb
        let g = Self.goals(for: mode)
        var angerRate = 1.2                     // calming down is slow
        if case .phone(let s) = mode { angerRate = s >= 15 ? 3 : 4 }
        anger += (g.anger - anger) * min(1, dt * angerRate)
        brk += (g.brk - brk) * min(1, dt * 1.6)
        dim += (g.dim - dim) * min(1, dt * 2)
        if !Self.isFrozen(mode) {
            clock += dt * speed * (1 - 0.75 * brk) * (1 + 0.7 * anger)
        }
        if case .brk(let e) = mode {
            breath = brk * (0.5 - 0.5 * cos(2 * Double.pi * e / 5))
        } else {
            breath *= max(0, 1 - dt * 3)
        }
    }

    /// False once a frozen state has fully settled, so views can stop redrawing.
    func isAnimating(for mode: OrbMode) -> Bool {
        if !Self.isFrozen(mode) { return true }
        let g = Self.goals(for: mode)
        return abs(g.anger - anger) > 0.002 || abs(g.brk - brk) > 0.002
            || abs(g.dim - dim) > 0.002 || breath > 0.002
    }

    /// minBreak keeps the buds tucked in (the menu bar uses 0.55);
    /// breakPalette fades the colors toward it during a break (the menu bar uses mint).
    func uniforms(pixels: SIMD2<Float>, palette: OrbPalette, background: OrbBackground,
                  look: Float, zoom: Float, aa: Float,
                  minBreak: Float = 0, breakPalette: OrbPalette? = nil) -> OrbUniforms {
        let a = Float(anger), b = Float(brk)
        var base = palette.stops
        if let bp = breakPalette { base = zip(base, bp.stops).map { simd_mix($0, $1, SIMD3(repeating: b)) } }
        let c = zip(base, OrbPalette.angry.stops).map { simd_mix($0, $1, SIMD3(repeating: a)) }
        return OrbUniforms(
            R: pixels, T: Float(clock), S: look, B: minBreak + (1 - minBreak) * b, BR: Float(breath),
            A: a, DIM: Float(dim), ZM: zoom, AA: aa,
            C0: SIMD4(c[0], 1), C1: SIMD4(c[1], 1), C2: SIMD4(c[2], 1), C3: SIMD4(c[3], 1),
            BG0: SIMD4(background.top, 1), BG1: SIMD4(background.bottom, 1))
    }
}

// ===== Orb tests (called from runTests) =====

func runOrbTests(_ check: (String, Bool) -> Void) {
    check("orb uniforms are 144 bytes (matches the Metal struct)", MemoryLayout<OrbUniforms>.stride == 144)

    check("no session → idle", orbMode(phase: nil, paused: false, phoneSeconds: nil, away: false, breakElapsed: 0) == .idle)
    check("not started → idle", orbMode(phase: .notStarted, paused: false, phoneSeconds: nil, away: false, breakElapsed: 0) == .idle)
    check("focus + phone → phone", orbMode(phase: .focus, paused: false, phoneSeconds: 3, away: false, breakElapsed: 0) == .phone(seconds: 3))
    check("break ignores the phone", orbMode(phase: .brk, paused: false, phoneSeconds: 3, away: false, breakElapsed: 7) == .brk(elapsed: 7))
    check("paused beats phone", orbMode(phase: .focus, paused: true, phoneSeconds: 30, away: false, breakElapsed: 0) == .paused)
    check("focus + away → away", orbMode(phase: .focus, paused: false, phoneSeconds: nil, away: true, breakElapsed: 0) == .away)
    check("finished → finished", orbMode(phase: .finished, paused: false, phoneSeconds: nil, away: false, breakElapsed: 0) == .finished)

    var a = OrbAnimator()
    a.step(dt: -1, mode: .focus)
    check("negative dt is ignored", a.clock == 0)
    a.step(dt: 10, mode: .focus)
    check("huge dt is clamped to 0.1 s", abs(a.clock - 0.1 * 2.35) < 1e-9)

    var p = OrbAnimator()
    for i in 0..<300 { p.step(dt: 0.05, mode: .phone(seconds: Double(i) * 0.05)) }
    check("phone: slightly angry (~0.35) just before 15 s", p.anger > 0.30 && p.anger < 0.36)
    for _ in 0..<40 { p.step(dt: 0.05, mode: .phone(seconds: 16)) }
    check("phone: fully angry 2 s after 15 s", p.anger > 0.99)
    for _ in 0..<20 { p.step(dt: 0.05, mode: .focus) }
    check("phone down: calms slower than it got angry", p.anger > 0.2 && p.anger < 0.4)

    var w = OrbAnimator()
    w.step(dt: 0.05, mode: .focus)
    let before = w.clock
    for _ in 0..<40 { w.step(dt: 0.05, mode: .away) }
    check("away: no motion", w.clock == before)
    check("away: dimmed", w.dim > 0.95)
    for _ in 0..<200 { w.step(dt: 0.05, mode: .away) }
    check("away: settles and stops animating", !w.isAnimating(for: .away))
    check("focus always animates", w.isAnimating(for: .focus))
    check("finished is still (no redraws)", OrbAnimator.isFrozen(.finished))

    var b = OrbAnimator()
    for _ in 0..<40 { b.step(dt: 0.05, mode: .brk(elapsed: 2.5)) }
    check("break: buds melt in", b.brk > 0.9)
    check("break: fully breathed in at 2.5 s", b.breath > 0.9)
    b.step(dt: 0.05, mode: .brk(elapsed: 0))
    check("break: breathed out at 0 s", b.breath < 0.05)

    check("breathe in 0–2.5 s, out 2.5–5 s", breathingIn(elapsed: 1) && !breathingIn(elapsed: 3) && breathingIn(elapsed: 6))
    check("caption: countdown", orbCaption(.phone(seconds: 10.2)) == "phone · 5s")
    check("caption: angry", orbCaption(.phone(seconds: 15)) == "put the phone down")
    check("caption: break", orbCaption(.brk(elapsed: 3)) == "break · breathe out")
    check("caption: focus has none", orbCaption(.focus) == nil)

    if let r = OrbRenderer.shared {
        var calm = OrbAnimator()
        calm.step(dt: 0.05, mode: .focus)
        let u = calm.uniforms(pixels: SIMD2(128, 128), palette: .holo, background: .menuLight, look: 0.45, zoom: 2.3, aa: 1)
        let cover = r.image(pixels: 128, uniforms: u).map(OrbRenderer.coverage) ?? 0
        check("orb renders: covers 10–70% of the square", cover > 0.10 && cover < 0.70)

        var mad = OrbAnimator()
        for _ in 0..<60 { mad.step(dt: 0.05, mode: .phone(seconds: 20)) }
        let ua = mad.uniforms(pixels: SIMD2(128, 128), palette: .holo, background: .menuLight, look: 0.45, zoom: 2.3, aa: 1)
        let redCalm = r.image(pixels: 128, uniforms: u).map(OrbRenderer.meanRedMinusBlue) ?? 0
        let redMad = r.image(pixels: 128, uniforms: ua).map(OrbRenderer.meanRedMinusBlue) ?? 0
        check("angry orb is redder", redMad > redCalm + 0.1)
    } else {
        print("· no Metal device: render checks skipped")
    }
}
