# Orb Engine (sub-project 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the running panel's glow/ring and the menu bar ring icon with the approved liquid glass orb. The orb is drawn with Metal and animated through the focus, break, phone, away and paused states.

**Architecture:** The orb logic is pure Swift and unit-tested; nothing in it touches Metal or AppKit:
- `OrbMode` says what the timer is doing.
- `OrbAnimator` eases the orb toward that state.
- `OrbUniforms` is what the shader reads.

One `OrbRenderer` owns the Metal pipeline, with a shader ported from the mockup GLSL and compiled at runtime. It draws into two places:
- An `MTKView` in the panel: full Retina, 2×2 supersampled, Display P3, up to 120 Hz.
- An offscreen 72 px image for the menu bar, redrawn at 15 fps only while the orb is moving.

`PhoneBridge` learns two new optional fields, `seconds` and `away`, so the orb can count down and freeze.

**Tech Stack:** Swift 5, SwiftUI, AppKit, Metal + MetalKit (macOS 13+). Built with `swiftc` through `menubar/build.sh`. Tests use the app's built-in `--test` self-test (`runTests()` in `StudyTimerBar.swift`).

**Spec:** `docs/superpowers/specs/2026-12-01-orb-redesign-design.md`, section 1.
**Not in this plan:**
- The faces. They get their own plan (1b), because the shapes in `faces-v5.html` need their own port.
- The settings UI for colors and motion. That's sub-project 2; this plan uses the Holo palette and motion 2.35.

**Commits:** end every commit message with
```
Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

**Build + test command (used in every task):**
```bash
cd ~/study-timer/menubar && ./build.sh && ./StudyTimerBar.app/Contents/MacOS/StudyTimerBar --test | tail -5
```
Expected when green: the last line is `All passed`.

---

## File structure

| File | Responsibility |
|---|---|
| `menubar/Orb.swift` (new) | `OrbMode`, `orbMode(...)`, `orbCaption`, `breathingIn`, `OrbPalette`, `OrbBackground`, `OrbUniforms`, `OrbAnimator`, `runOrbTests`. Pure, no Metal. |
| `menubar/OrbShader.swift` (new) | `orbShaderSource`: the Metal shader as a string. |
| `menubar/OrbRenderer.swift` (new) | `OrbRenderer`: device, pipeline, `encode`, offscreen `image(...)`, `writeOrbSnapshots`. |
| `menubar/OrbView.swift` (new) | `OrbMTKView` (panel orb), `OrbSurface` (SwiftUI wrapper + fallback + contact shadow), `FrostedFill`. |
| `menubar/MenuBarOrb.swift` (new) | `MenuBarOrb`: 15 fps animator, 18 pt image with the time-left ring. |
| `menubar/PhoneBridge.swift` | + `seconds` / `away` fields, `phoneSeconds`, `isAway`, injectable `notifier`, `runBridgeTests`. |
| `menubar/StudyTimerBar.swift` | `runTests` calls the new tests; `RunningView` uses `OrbSurface`; buttons become frosted; `updateButton` uses `MenuBarOrb`; `--orb-snapshot` flag. |
| `menubar/build.sh` | Compile the new files. |

---

### Task 0: Prepare the branch

**Files:** none

- [ ] **Step 1: Look at the pre-existing uncommitted change** (it is not ours)

Run: `cd ~/study-timer && git status --short && git diff menubar/StudyTimerBar.swift`
Expected: a 9-line diff in `menubar/StudyTimerBar.swift` that we did not write.

- [ ] **Step 2: Ask Lucy what to do with it.** Either she commits it on its own first, or it gets stashed (`git stash push menubar/StudyTimerBar.swift -m "lucy pre-orb"`). Do not continue until the file has no unknown changes, because every later commit touches this file.

- [ ] **Step 3: Branch**

```bash
cd ~/study-timer && git switch -c orb-engine
```

- [ ] **Step 4: Confirm the baseline is green**

Run the build + test command. Expected: `All passed`.

---

### Task 1: Orb model (pure logic) + tests

**Files:**
- Create: `menubar/Orb.swift`
- Modify: `menubar/build.sh` (both `swiftc` lines)
- Modify: `menubar/StudyTimerBar.swift:584` (`runTests`, just before `print(failures == 0 ...`)

- [ ] **Step 1: Add the new files to the build.** In `menubar/build.sh`, replace the two `swiftc` lines with:

```zsh
SRC=("$TMP/main.swift" Offer.swift PhoneBridge.swift Orb.swift OrbShader.swift OrbRenderer.swift OrbView.swift MenuBarOrb.swift)
swiftc -O -swift-version 5 -target arm64-apple-macos13 "${SRC[@]}" -o "$TMP/arm64"
swiftc -O -swift-version 5 -target x86_64-apple-macos13 "${SRC[@]}" -o "$TMP/x86_64"
```

Then create empty placeholders so the build keeps working until each later task fills them in:

```bash
cd ~/study-timer/menubar && for f in OrbShader OrbRenderer OrbView MenuBarOrb; do echo "// filled in by a later task" > $f.swift; done
```

- [ ] **Step 2: Write the failing tests.** Create `menubar/Orb.swift` containing only the tests:

```swift
import Foundation
import simd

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
}
```

- [ ] **Step 3: Call it from `runTests`.** In `menubar/StudyTimerBar.swift`, directly above `print(failures == 0 ? "All passed" : "\(failures) failed")` (line ~584), add:

```swift
    runOrbTests(check)
```

- [ ] **Step 4: Run to verify it fails**

Run the build + test command.
Expected: compile errors such as `cannot find 'OrbUniforms' in scope` and `cannot find 'orbMode' in scope`.

- [ ] **Step 5: Implement the model.** Add this to the top of `menubar/Orb.swift`, below the imports:

```swift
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
```

- [ ] **Step 6: Run to verify it passes**

Run the build + test command.
Expected: every `✓` line, including the new orb lines, and `All passed`.

- [ ] **Step 7: Commit**

```bash
cd ~/study-timer && git add menubar/Orb.swift menubar/OrbShader.swift menubar/OrbRenderer.swift menubar/OrbView.swift menubar/MenuBarOrb.swift menubar/build.sh menubar/StudyTimerBar.swift
git commit -m "Orb: state model and animator (pure logic + tests)"
```

---

### Task 2: Metal shader and renderer

**Files:**
- Replace: `menubar/OrbShader.swift`
- Replace: `menubar/OrbRenderer.swift`
- Modify: `menubar/Orb.swift` (append render tests to `runOrbTests`)
- Modify: `menubar/StudyTimerBar.swift:2938` (add the `--orb-snapshot` flag next to `--test`)

- [ ] **Step 1: Write the failing render tests.** Append inside `runOrbTests`, at the end:

```swift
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
```

- [ ] **Step 2: Run to verify it fails**

Run the build + test command.
Expected: compile error `cannot find 'OrbRenderer' in scope`.

- [ ] **Step 3: Write the shader.** Replace `menubar/OrbShader.swift` with:

```swift
// The glass orb, ported line for line from the approved WebGL mockups
// (.superpowers/brainstorm/.../menubar-v3.html, orb-states-v3.html), plus:
// 2×2 supersampling (AA), ambient occlusion where buds meet the body,
// more raymarch steps, and a premultiplied-alpha output.
let orbShaderSource = #"""
#include <metal_stdlib>
using namespace metal;

struct OrbU {
    float2 R; float T, S, B, BR, A, DIM, ZM, AA;
    float4 C0, C1, C2, C3, BG0, BG1;
};

struct VOut { float4 pos [[position]]; };

vertex VOut orbVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    VOut o; o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    return o;
}

static float smin(float a, float b, float k) {
    float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    return mix(b, a, h) - k * h * (1.0 - h);
}
static float pulse(float t, float per, float ph) {
    float x = fract(t / per + ph); float s = 0.5 - 0.5 * cos(6.2831 * x);
    return s * s * (3.0 - 2.0 * s);
}
static float pw(float x, float e) { return x > 0.0 ? pow(x, e) : 0.0; }

static float mapOrb(float3 p, constant OrbU& u) {
    float t = u.T;
    float w = (1.0 - 0.85 * u.B) * 0.045 * sin(3.1 * p.x + t * 0.9) * sin(2.7 * p.y + t * 0.7) * sin(2.9 * p.z + t * 0.8);
    float d = length(p) - (mix(0.62, 0.50, u.B) + 0.13 * u.BR) + w;
    float3 dirs[4] = { normalize(float3(0.9, 0.55, 0.2)), normalize(float3(-0.85, -0.6, 0.3)),
                       normalize(float3(-0.4, 0.95, -0.2)), normalize(float3(0.6, -0.8, -0.3)) };
    float rad[4] = { 0.2, 0.16, 0.13, 0.18 };
    for (int i = 0; i < 4; i++) {
        float o = pulse(t, 11.0 + float(i) * 1.7, float(i) * 0.27) * (1.0 - u.B);
        d = smin(d, length(p - dirs[i] * (0.35 + 0.62 * o)) - rad[i] * (1.0 - u.B), 0.28);
    }
    float3 q = normalize(p);
    float sp = sin(6.0 * q.x + t * 1.6) * sin(5.5 * q.y - t * 1.9) * sin(6.5 * q.z + t * 1.3);
    float sp2 = sin(4.0 * q.y + t * 1.1) * sin(4.5 * q.z - t * 1.4);
    d = smin(d, d - u.A * 0.24 * pw(sp, 1.5) - u.A * 0.06 * max(sp2, 0.0), 0.06);
    return d;
}

static float3 nrm(float3 p, constant OrbU& u) {
    float2 e = float2(0.002, 0.0);
    return normalize(float3(mapOrb(p + e.xyy, u) - mapOrb(p - e.xyy, u),
                            mapOrb(p + e.yxy, u) - mapOrb(p - e.yxy, u),
                            mapOrb(p + e.yyx, u) - mapOrb(p - e.yyx, u)));
}

static float3 pal(float h, constant OrbU& u) {
    h = fract(h) * 4.0;
    if (h < 1.0) return mix(u.C0.rgb, u.C1.rgb, smoothstep(0.0, 1.0, h));
    if (h < 2.0) return mix(u.C1.rgb, u.C2.rgb, smoothstep(1.0, 2.0, h));
    if (h < 3.0) return mix(u.C2.rgb, u.C3.rgb, smoothstep(2.0, 3.0, h));
    return mix(u.C3.rgb, u.C0.rgb, smoothstep(3.0, 4.0, h));
}

static float3 bg(float2 q, constant OrbU& u) {
    return mix(u.BG0.rgb, u.BG1.rgb, clamp(0.5 - q.y * 0.35 + q.x * 0.1, 0.0, 1.0));
}

static float ao(float3 p, float3 n, constant OrbU& u) {
    float occ = 0.0, sca = 1.0;
    for (int i = 0; i < 5; i++) {
        float h = 0.02 + 0.06 * float(i);
        occ += (h - mapOrb(p + h * n, u)) * sca; sca *= 0.85;
    }
    return clamp(1.0 - 2.0 * occ, 0.0, 1.0);
}

static float4 shade(float2 uv, constant OrbU& u) {
    float3 ro = float3(0.0, 0.0, 3.2), rd = normalize(float3(uv, -2.6));
    float t = 0.0, md = 1e9; bool hit = false;
    for (int i = 0; i < 160; i++) {
        float3 p = ro + rd * t; float d = mapOrb(p, u); md = min(md, d);
        if (d < 0.0007) { hit = true; break; }
        t += d * (1.0 - 0.45 * u.A);
        if (t > 6.0) break;
    }
    if (!hit) {                                  // soft look: a faint colored halo
        float halo = u.S * 0.35 * exp(-md * 14.0);
        return float4(mix(u.C1.rgb, u.C0.rgb, 0.5), halo * (1.0 - u.DIM * 0.45));
    }
    float3 p = ro + rd * t, n = nrm(p, u), v = -rd;
    float nv = max(dot(n, v), 0.0);
    float fr = pow(1.0 - nv, 2.4);
    float h = dot(n, normalize(float3(0.4, 0.8, 0.3))) * 0.3 + p.y * 0.12 + u.T * 0.01;
    float3 L = normalize(float3(-0.5, 0.7, 0.6));
    float rl = max(dot(reflect(-L, n), v), 0.0);

    // glass: refraction of the panel behind, tinted, rainbow thin-film rim
    float3 refr = bg(uv + n.xy * 0.35, u);
    float3 tint = pal(h + 0.15, u);
    float3 film = pal(h + fr * 1.6, u);
    float3 glass = refr * mix(float3(1.0), tint, 0.45) + film * fr * 0.9;
    glass += pow(rl, 120.0) * 1.2 + pow(rl, 14.0) * 0.10;
    glass += float3(1.0) * pow(fr, 5.0) * 0.55;
    float ga = clamp(0.30 + 0.85 * fr + pow(rl, 120.0), 0.0, 1.0);

    // soft: milky, diffused
    float3 milk = mix(float3(1.0), pal(h + fr * 0.6, u), 0.42 + 0.35 * fr) * (0.86 + 0.14 * dot(n, L));
    milk += pow(rl, 10.0) * 0.18;

    float3 col = mix(glass, milk, u.S);
    float a = mix(ga, 0.94, u.S);
    col *= mix(0.72, 1.0, ao(p, n, u));          // soft shading where buds meet the body
    col = mix(col, pal(h + fr * 0.8, u) * (0.75 + 0.5 * fr), u.A * 0.75);
    a = mix(a, max(a, 0.9), u.A);
    col = mix(col, float3(dot(col, float3(0.33))), u.DIM * 0.6);
    a *= 1.0 - u.DIM * 0.45;
    return float4(col, a);
}

fragment float4 orbFragment(VOut in [[stage_in]], constant OrbU& u [[buffer(0)]]) {
    float2 fc = float2(in.pos.x, u.R.y - in.pos.y);      // flip to GL's bottom-left origin
    int n = max(1, int(u.AA));
    float4 acc = float4(0.0);
    for (int j = 0; j < n; j++) {
        for (int i = 0; i < n; i++) {
            float2 off = (float2(i, j) + 0.5) / float(n) - 0.5;
            float2 uv = (fc + off - 0.5 * u.R) / u.R.y * u.ZM;
            float4 c = shade(uv, u);
            acc += float4(c.rgb * c.a, c.a);              // premultiplied
        }
    }
    return acc / float(n * n);
}
"""#
```

- [ ] **Step 4: Write the renderer.** Replace `menubar/OrbRenderer.swift` with:

```swift
import AppKit
import Metal

/// Owns the Metal pipeline for the glass orb. One per app.
final class OrbRenderer {
    static let shared: OrbRenderer? = OrbRenderer()

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let lib = try device.makeLibrary(source: orbShaderSource, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = lib.makeFunction(name: "orbVertex")
            desc.fragmentFunction = lib.makeFunction(name: "orbFragment")
            let att = desc.colorAttachments[0]!
            att.pixelFormat = .bgra8Unorm
            att.isBlendingEnabled = true                       // premultiplied alpha over
            att.sourceRGBBlendFactor = .one
            att.sourceAlphaBlendFactor = .one
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipeline = try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            NSLog("Study Timer: orb shader failed: \(error)")
            return nil
        }
        self.device = device
        self.queue = queue
    }

    func encode(_ enc: MTLRenderCommandEncoder, uniforms: OrbUniforms) {
        var u = uniforms
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&u, length: MemoryLayout<OrbUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    /// Renders one frame offscreen (menu bar, tests, snapshots).
    func image(pixels: Int, uniforms: OrbUniforms) -> CGImage? {
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pixels, height: pixels, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]
        td.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let tex = device.makeTexture(descriptor: td), let cmd = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = tex
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encode(enc, uniforms: uniforms)
        enc.endEncoding()
        if tex.storageMode == .managed, let blit = cmd.makeBlitCommandEncoder() {
            blit.synchronize(resource: tex)
            blit.endEncoding()
        }
        cmd.commit()
        cmd.waitUntilCompleted()

        var bytes = [UInt8](repeating: 0, count: pixels * pixels * 4)
        tex.getBytes(&bytes, bytesPerRow: pixels * 4, from: MTLRegionMake2D(0, 0, pixels, pixels), mipmapLevel: 0)
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: pixels, height: pixels, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pixels * 4,
                       space: space, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // ----- helpers for tests -----

    private static func pixels(_ img: CGImage) -> [UInt8] {
        let w = img.width, h = img.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    /// Fraction of pixels that are mostly opaque.
    static func coverage(_ img: CGImage) -> Double {
        let px = pixels(img)
        var n = 0
        for i in stride(from: 3, to: px.count, by: 4) where px[i] > 60 { n += 1 }
        return Double(n) / Double(px.count / 4)
    }

    /// Average (red − blue) over opaque pixels, 0–1 scale.
    static func meanRedMinusBlue(_ img: CGImage) -> Double {
        let px = pixels(img)
        var sum = 0.0, n = 0
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 60 {
            sum += (Double(px[i]) - Double(px[i + 2])) / Double(px[i + 3]); n += 1
        }
        return n == 0 ? 0 : sum / Double(n)
    }
}

/// `--orb-snapshot <dir>`: writes focus / break / angry / away PNGs (440 px)
/// to compare side by side with the mockups.
func writeOrbSnapshots(to dir: String) -> Bool {
    guard let r = OrbRenderer.shared else { print("no Metal device"); return false }
    let bgd = OrbBackground.menuLight
    let cases: [(String, OrbMode)] = [("focus", .focus), ("break", .brk(elapsed: 2.5)),
                                      ("angry", .phone(seconds: 20)), ("away", .away)]
    for (name, mode) in cases {
        var a = OrbAnimator()
        a.step(dt: 0.05, mode: .focus)
        for _ in 0..<80 { a.step(dt: 0.05, mode: mode) }
        let u = a.uniforms(pixels: SIMD2(440, 440), palette: .holo, background: bgd, look: 0.45, zoom: 2.3, aa: 2)
        guard let img = r.image(pixels: 440, uniforms: u),
              let data = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { return false }
        let url = URL(fileURLWithPath: dir).appendingPathComponent("orb-\(name).png")
        do { try data.write(to: url) } catch { print("could not write \(url.path)"); return false }
        print("wrote \(url.path)")
    }
    return true
}
```

- [ ] **Step 5: Add the snapshot flag.** In `menubar/StudyTimerBar.swift`, directly after the `if CommandLine.arguments.contains("--test") { ... }` block (line ~2938), add:

```swift
if let i = CommandLine.arguments.firstIndex(of: "--orb-snapshot"), i + 1 < CommandLine.arguments.count {
    exit(writeOrbSnapshots(to: CommandLine.arguments[i + 1]) ? 0 : 1)
}
```

- [ ] **Step 6: Run to verify the tests pass**

Run the build + test command.
Expected: `✓ orb renders: covers 10–70% of the square`, `✓ angry orb is redder`, `All passed`.
If the shader fails to compile, the log shows `Study Timer: orb shader failed: <Metal error>`. Fix that exact line and re-run.

- [ ] **Step 7: Snapshot and compare by eye**

```bash
mkdir -p /tmp/orb-snap && ~/study-timer/menubar/StudyTimerBar.app/Contents/MacOS/StudyTimerBar --orb-snapshot /tmp/orb-snap && open /tmp/orb-snap
```
Expected: four PNGs. Each should match its state in `orb-states-v3.html`: a glass orb with a rainbow rim; one smooth sphere for break; red with soft spikes for angry; greyed and faded for away.

- [ ] **Step 8: Commit**

```bash
cd ~/study-timer && git add menubar/OrbShader.swift menubar/OrbRenderer.swift menubar/Orb.swift menubar/StudyTimerBar.swift
git commit -m "Orb: Metal shader (2x2 AA, AO) and offscreen renderer + snapshots"
```

---

### Task 3: Phone bridge reports seconds and away

**Files:**
- Modify: `menubar/PhoneBridge.swift` (header comment; `set(phone:)`; `isAlert`; the POST handler; add `set(away:)` and tests)
- Modify: `menubar/StudyTimerBar.swift` (`runTests`: call `runBridgeTests`)

- [ ] **Step 1: Write the failing tests.** Append to the end of `menubar/PhoneBridge.swift`:

```swift
// ===== Bridge tests (called from runTests) =====

@MainActor
func runBridgeTests(_ check: (String, Bool) -> Void) {
    let b = PhoneBridge.shared
    var fired = 0
    let saved = b.notifier
    b.notifier = { fired += 1 }
    b.set(phone: true, seconds: 10)
    check("phone 10 s: counting, not angry yet", (b.phoneSeconds.map { abs($0 - 10) < 0.5 } ?? false) && !b.isAlert && fired == 0)
    b.set(phone: true, seconds: 16)
    check("phone 16 s: angry + one notification", b.isAlert && fired == 1)
    b.set(phone: true, seconds: 19)
    check("same stretch: still one notification", fired == 1)
    b.set(phone: false)
    check("phone down clears it", b.phoneSeconds == nil && !b.isAlert)
    b.set(phone: true, seconds: nil)
    check("old sketch message (no seconds) counts as 20 s", b.isAlert && fired == 2)
    b.set(phone: false)
    b.set(away: true)
    check("away on", b.isAway)
    b.set(away: false)
    check("away off", !b.isAway)
    b.notifier = saved
}
```

And in `menubar/StudyTimerBar.swift`, under the `runOrbTests(check)` line added in Task 1:

```swift
    MainActor.assumeIsolated { runBridgeTests(check) }
```

- [ ] **Step 2: Run to verify it fails**

Run the build + test command.
Expected: compile errors such as `value of type 'PhoneBridge' has no member 'notifier'` and `extra argument 'seconds' in call`.

- [ ] **Step 3: Implement.** In `menubar/PhoneBridge.swift`:

Replace the header comment's message list with:
```swift
//   POST /phone {"phone": true, "seconds": 12}  phone up for 12 s (sent every few seconds while
//                                  it lasts; without "seconds" it means 20 s, the old sketch)
//   POST /phone {"phone": false}  phone down
//   POST /away  {"away": true|false}  you left the camera / came back
```

Replace `var isAlert: Bool { Date() < alertUntil }` with:
```swift
    private var phoneBase: (seconds: Double, at: Date)?
    private(set) var awayUntil = Date.distantPast
    /// Sends the "phone down?" notification. Tests swap it out.
    lazy var notifier: () -> Void = { [weak self] in self?.notify() }

    /// Seconds the phone has been up, while the sketch keeps reporting it.
    var phoneSeconds: Double? {
        guard let b = phoneBase, Date() < alertUntil else { return nil }
        return b.seconds + Date().timeIntervalSince(b.at)
    }
    /// 15 s or more: the orb is angry and the menu bar says "phone down?".
    var isAlert: Bool { (phoneSeconds ?? 0) >= 15 }
    var isAway: Bool { Date() < awayUntil }
```

Replace the whole `func set(phone: Bool) { ... }` with:
```swift
    func set(phone: Bool, seconds: Double? = nil) {
        if phone {
            let wasAlert = isAlert
            phoneBase = (seconds ?? 20, Date())
            alertUntil = Date().addingTimeInterval(15)      // clears itself with no news for 15 s
            if !wasAlert && isAlert { notifier() }          // one notification per phone stretch
        } else {
            alertUntil = .distantPast
            phoneBase = nil
            if Bundle.main.bundleIdentifier != nil {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["phone-down"])
            }
        }
        onChange?()
    }

    func set(away: Bool) {
        awayUntil = away ? Date().addingTimeInterval(15) : .distantPast
        onChange?()
    }
```

In `notify()`, change the body text from `"Your phone's been up for 20 seconds..."` to:
```swift
        content.body = "Your phone's been up for 15 seconds. Your focus timer is still going."
```

In the request handler, replace the `POST /phone` branch with these two branches:
```swift
            } else if first.hasPrefix("POST /phone") {
                let obj = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any]
                if let phone = obj?["phone"] as? Bool {
                    let seconds = obj?["seconds"] as? Double
                    DispatchQueue.main.async { MainActor.assumeIsolated { PhoneBridge.shared.set(phone: phone, seconds: seconds) } }
                } else { status = "400 Bad Request" }
            } else if first.hasPrefix("POST /away") {
                let obj = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any]
                if let away = obj?["away"] as? Bool {
                    DispatchQueue.main.async { MainActor.assumeIsolated { PhoneBridge.shared.set(away: away) } }
                } else { status = "400 Bad Request" }
```

- [ ] **Step 4: Run to verify it passes**

Run the build + test command.
Expected: the 7 bridge lines are `✓`, then `All passed`.

- [ ] **Step 5: Smoke-test the endpoint against the running app**

```bash
cd ~/study-timer/menubar && pkill -x StudyTimerBar; open StudyTimerBar.app
curl -s -o /dev/null -w "%{http_code}\n" -X POST localhost:8779/phone -d '{"phone":true,"seconds":10}'
curl -s -o /dev/null -w "%{http_code}\n" -X POST localhost:8779/away -d '{"away":true}'
curl -s -o /dev/null -w "%{http_code}\n" -X POST localhost:8779/phone -d '{"phone":false}'
```
Expected: `204` three times.

- [ ] **Step 6: Commit**

```bash
cd ~/study-timer && git add menubar/PhoneBridge.swift menubar/StudyTimerBar.swift
git commit -m "Phone bridge: seconds for the anger ramp, /away for the frozen orb"
```

---

### Task 4: Panel orb view (MTKView) with fallback and contact shadow

**Files:**
- Replace: `menubar/OrbView.swift`

- [ ] **Step 1: Write the view.** Replace `menubar/OrbView.swift` with:

```swift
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
```

- [ ] **Step 2: Build**

Run the build + test command.
Expected: it builds and prints `All passed`. Nothing uses the view yet.

- [ ] **Step 3: Commit**

```bash
cd ~/study-timer && git add menubar/OrbView.swift
git commit -m "Orb: panel MTKView (P3, 2x2 AA, up to 120 Hz, pauses when settled) + SwiftUI wrapper"
```

---

### Task 5: Put the orb in the running panel

**Files:**
- Modify: `menubar/StudyTimerBar.swift`, `RunningView.content(_:eff:now:)` (lines ~1797–1828)

- [ ] **Step 1: Replace the glow/ring block.** In `RunningView.content`, replace the whole block from `ZStack {` (the one starting with `Glow(tint:`) through `.accessibilityElement(children: .combine)` with:

```swift
            let mode = orbMode(phase: p.state, paused: model.isPaused,
                               phoneSeconds: PhoneBridge.shared.phoneSeconds,
                               away: PhoneBridge.shared.isAway,
                               breakElapsed: Double(session.brk * 60) - p.remaining)
            VStack(spacing: 4) {
                OrbSurface(mode: mode, background: OrbBackground(bg: currentTheme.bg, dark: currentTheme.dark))
                    .frame(height: 200)
                if p.state == .finished {
                    Text("done").font(Aura.display(34)).foregroundStyle(Aura.ink)
                } else {
                    Text(formatClock(p.remaining))
                        .font(Aura.mono(46))
                        .kerning(-1.5)
                        .monospacedDigit()
                        .foregroundStyle(model.isPaused ? Aura.muted : Aura.ink)
                }
                Text(orbCaption(mode) ?? nextLine(p, now: now))
                    .font(Aura.body(12))
                    .foregroundStyle(Aura.muted)
                    .textCase(orbCaption(mode) == nil ? nil : .uppercase)
                    .kerning(orbCaption(mode) == nil ? 0 : 1.4)
            }
            .accessibilityElement(children: .combine)
```

- [ ] **Step 2: Remove what is now unused.** Delete the line `let b = breath(elapsed: eff - session.startUtc, remaining: p.remaining, active: active)` in `content`. Leave the `Glow`, `ProgressRing` and `breath` definitions alone (`DialRing` and the setup screen still use some of them; sub-project 2 cleans them up). If `active` is now unused, the compiler warns about it; keep it if the round dots use it.

- [ ] **Step 3: Build and test**

Run the build + test command. Expected: `All passed`.

- [ ] **Step 4: Look at it.** Run `pkill -x StudyTimerBar; open ~/study-timer/menubar/StudyTimerBar.app`, start a 1-min focus / 1-min break session and open the popover. Then fake the states:

```bash
curl -s -X POST localhost:8779/phone -d '{"phone":true,"seconds":9}'    # caption counts down, orb starts warming
curl -s -X POST localhost:8779/phone -d '{"phone":true,"seconds":16}'   # angry: red, slow spikes
curl -s -X POST localhost:8779/phone -d '{"phone":false}'               # calms down slowly
curl -s -X POST localhost:8779/away  -d '{"away":true}'                 # freezes and dims
```
Expected:
- The orb matches `orb-states-v3.html`: liquid in focus, breathing in the break with a "BREAK · BREATHE IN/OUT" caption, the anger ramp, frozen when away.
- Edges are crisp on Retina.
- Activity Monitor shows the app's CPU near 0% while away or paused.

- [ ] **Step 5: Commit**

```bash
cd ~/study-timer && git add menubar/StudyTimerBar.swift
git commit -m "Running panel: the glass orb replaces the glow and ring"
```

---

### Task 6: Frosted glass buttons

**Files:**
- Modify: `menubar/OrbView.swift` (append `FrostedFill`)
- Modify: `menubar/StudyTimerBar.swift` (`GlassButton`, `InkButton`, `PillButton`, ~lines 1651–1712)

- [ ] **Step 1: Add the frosted fill.** Append to `menubar/OrbView.swift`:

```swift
/// Milky frosted glass: a soft shadow underneath, an inner highlight,
/// and a faint rainbow rim on the one primary button.
struct FrostedFill<S: InsettableShape>: View {
    let shape: S
    var primary = false

    private static var rim: [Color] {
        [0xFFD6EA, 0xD9D2FF, 0xC7ECFF, 0xE9FFE9, 0xFFF1C9, 0xFFD6EA].map {
            Color(red: Double(($0 >> 16) & 0xFF) / 255, green: Double(($0 >> 8) & 0xFF) / 255, blue: Double($0 & 0xFF) / 255)
        }
    }

    var body: some View {
        shape
            .fill(LinearGradient(colors: [Color.white.opacity(0.92), Color(red: 0.957, green: 0.949, blue: 0.973).opacity(0.70)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(
                shape.strokeBorder(
                    primary
                        ? AnyShapeStyle(AngularGradient(colors: Self.rim, center: .center, angle: .degrees(200)))
                        : AnyShapeStyle(LinearGradient(colors: [.white, Color(red: 0.86, green: 0.84, blue: 0.92).opacity(0.6)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing)),
                    lineWidth: 1.5))
            .overlay(shape.inset(by: 3).stroke(Color.white.opacity(0.9), lineWidth: 1.5).blur(radius: 1.5).offset(y: 1).mask(shape))
            .shadow(color: Color(red: 0.35, green: 0.31, blue: 0.51).opacity(0.22), radius: 11, y: 10)
            .shadow(color: Color(red: 0.35, green: 0.31, blue: 0.51).opacity(0.06), radius: 3, y: 3)
    }
}

let frostedInk = Color(red: 0.365, green: 0.349, blue: 0.439)    // #5d5970
let frostedIcon = Color(red: 0.655, green: 0.635, blue: 0.741)   // #a7a2bd
```

- [ ] **Step 2: Restyle the three buttons.** Their signatures stay the same, so no callers change. In `menubar/StudyTimerBar.swift`:

In `GlassButton.body`, replace the `Image(...)` chain with:
```swift
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(frostedIcon)
                .frame(width: 46, height: 46)
                .background(FrostedFill(shape: Circle()))
                .contentShape(Circle())
```

In `InkButton.body`, replace the `HStack { ... }` chain with:
```swift
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 11, weight: .bold))
                Text(title).font(Aura.body(14, .semibold)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(frostedInk)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(FrostedFill(shape: Capsule(), primary: true))
            .contentShape(Capsule())
```

In `PillButton.body`, replace the `Text(...)` chain with:
```swift
            Text(title)
                .font(Aura.body(12, .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(frostedInk)
                .padding(.horizontal, 14)
                .frame(height: height)
                .background(FrostedFill(shape: Capsule()))
                .contentShape(Capsule())
```

- [ ] **Step 3: Build and test**

Run the build + test command. Expected: `All passed`.

- [ ] **Step 4: Look at it.** Relaunch and open the running panel. Expected: pause/skip/end and the share buttons match the frosted buttons in `orb-glass-v4.html`. Only the main button has the rainbow rim, and no label wraps. Check the dark themes too, and note anything that looks off for Lucy (see the open question below).

- [ ] **Step 5: Commit**

```bash
cd ~/study-timer && git add menubar/OrbView.swift menubar/StudyTimerBar.swift
git commit -m "Buttons: frosted milky glass, rainbow rim on the primary"
```

---

### Task 7: Menu bar orb with the time-left ring

**Files:**
- Replace: `menubar/MenuBarOrb.swift`
- Modify: `menubar/StudyTimerBar.swift` (`AppDelegate`: `onFrame` wiring near line ~2754; `updateButton()` ~2865; delete `ringIcon` ~2907)

- [ ] **Step 1: Write `MenuBarOrb`.** Replace `menubar/MenuBarOrb.swift` with:

```swift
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
```

- [ ] **Step 2: Wire the frame callback.** In `AppDelegate`, directly under `PhoneBridge.shared.onChange = { [weak self] in self?.updateButton() }`, add:

```swift
        MenuBarOrb.shared.onFrame = { [weak self] in self?.updateButton() }
```

- [ ] **Step 3: Replace `updateButton()`.** Replace the whole function with:

```swift
    func updateButton() {
        guard let button = item?.button else { return }
        let orb = MenuBarOrb.shared
        guard let s = model.session, let p = model.phase else {
            orb.update(mode: .idle, progress: 0)
            button.image = orb.image()
            button.title = ""
            button.toolTip = "Study Timer"
            return
        }
        let mode = orbMode(phase: p.state, paused: model.isPaused,
                           phoneSeconds: PhoneBridge.shared.phoneSeconds,
                           away: PhoneBridge.shared.isAway,
                           breakElapsed: Double(s.brk * 60) - p.remaining)
        orb.update(mode: mode, progress: phaseProgress(s, p))

        // The webcam sketch has seen your phone for 15 s: the orb is angry and says so.
        if PhoneBridge.shared.isAlert {
            button.image = orb.image()
            button.title = " phone down?"
            button.toolTip = "Your webcam timer sees your phone"
            return
        }
        let time = p.state == .finished ? "done" : (model.barMinutes ? formatShort(p.remaining) : formatClock(p.remaining))
        switch model.barStyle {
        case .ringAndTime:
            button.image = orb.image()
            button.title = " \(time)"
        case .ring:
            button.image = orb.image()
            button.title = ""
        case .time:
            button.image = nil
            button.title = model.isPaused && p.state != .finished ? "\u{23F8}\u{FE0E} \(time)" : time
        }
        button.toolTip = p.state == .finished
            ? "Session finished"
            : "\(model.isPaused ? "Paused · " : "")Round \(max(1, p.round)) of \(s.rounds) · \(formatClock(p.remaining)) left"
    }
```

- [ ] **Step 4: Delete `ringIcon(progress:tint:template:)`** (~line 2907). Then run `grep -n "ringIcon\|templateSymbol" menubar/StudyTimerBar.swift`. Delete `templateSymbol` only if nothing else uses it.

- [ ] **Step 5: Build and test**

Run the build + test command. Expected: `All passed`.

- [ ] **Step 6: Look at it and measure CPU.** Relaunch, then check each of these:
- **Focus:** the menu bar shows the liquid orb in a rainbow ring that runs down.
- **Break:** the ring turns mint and the orb breathes.
- **Phone:** send `{"phone":true,"seconds":16}`. The orb turns red and the bar shows "phone down?".
- **Away:** send `{"away":true}`. The orb freezes and dims.
- **CPU:** run `top -l 2 -s 5 -pid $(pgrep -x StudyTimerBar) -stats cpu | tail -1` with the popover closed. Expected: under ~2% in focus, about 0% while paused or away.
- **Light vs dark:** compare against `menubar-v3.html` variant P on both menu bars.

- [ ] **Step 7: Commit**

```bash
cd ~/study-timer && git add menubar/MenuBarOrb.swift menubar/StudyTimerBar.swift
git commit -m "Menu bar: animated glass orb with time-left ring (15 fps only while moving)"
```

---

### Task 8: Final check against the mockups

**Files:** none (or small fixes found here, committed separately)

- [ ] **Step 1: Side-by-side check.**
  - Open `http://localhost:55629` with `orb-states-v3.html` and `menubar-v3.html`. Restart the brainstorm server if it's down; see the leg baton.
  - Put the app next to them. Compare every state on a Retina screen, on a light and a dark theme.
  - Fix any mismatch in the shader or the uniforms. Commit each fix as `Orb: match mockup <what>`.
- [ ] **Step 2: Full tests.** Run the build + test command. Expected: `All passed`.
- [ ] **Step 3: Show Lucy.** Send her screenshots of each state, panel and menu bar. Ask her to compare them with the mockups before merging `orb-engine` into `aura-menubar`. Don't push without her OK.

---

## Follow-ups (not in this plan)
- **Webcam sketch** (ml-arts-lock-in-handsfree repo): have it send `{"phone":true,"seconds":n}` from the first second the phone is seen, and `POST /away` when nobody is at the desk. Until then, the old message (sent after 20 s) still works: the orb goes straight to angry.
- **Plan 1b, faces:** port the SVG faces from `faces-v5.html` (focus A → B → C morphs, relaxed break, angry brows, confused away) to SwiftUI `Shape`s on `OrbSurface`.
- **Sub-project 2** (setup + settings) adds the color presets and the liquid motion slider. They feed `OrbPalette` and `OrbAnimator.speed`.

## Open question for Lucy (ask during Task 6)
- The redesign is light, frosted and pastel, but the app's default theme ("Aura") is dark. Should the redesign replace the old themes with light frosted glass, or keep the dark themes with the same orb? This plan keeps the themes and only restyles the orb and the buttons.
