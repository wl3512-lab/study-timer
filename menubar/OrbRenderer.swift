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
