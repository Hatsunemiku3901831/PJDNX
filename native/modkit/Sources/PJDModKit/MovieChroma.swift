import CoreVideo
import Foundation

// Four luma values share one chroma pair in 4:2:0. Averaging saturated edges
// before quantization can lose an entire color channel on small jacket details.
private struct ColorBlock {
    typealias Plane = SIMD4<Float>
    let r, g, b: Plane
    var y = Plane.zero
    var cb: Float = 0, cr: Float = 0
    var error = Float.infinity
    var channelLoss = SIMD3<Float>.zero

    init(_ top: UnsafePointer<UInt8>, _ bottom: UnsafePointer<UInt8>) {
        r = Plane(Float(top[2]), Float(top[6]), Float(bottom[2]), Float(bottom[6]))
        g = Plane(Float(top[1]), Float(top[5]), Float(bottom[1]), Float(bottom[5]))
        b = Plane(Float(top[0]), Float(top[4]), Float(bottom[0]), Float(bottom[4]))
        if r == .zero && g == .zero && b == .zero { return }
        let rg = r - g, bg = b - g, rb = r - b
        // The per-pixel absolute errors change slope at the observed R-G,
        // B-G and R-B differences. Consider their intersections in this block.
        for i in 0..<4 {
            for j in 0..<4 {
                fit(rg[i], bg[j])
                if i != j {
                    fit(rg[i], rg[i] - rb[j])
                    fit(bg[i] + rb[j], bg[i])
                }
            }
        }
    }

    private mutating func fit(_ red: Float, _ blue: Float) {
        let luma = 0.2126 * red + 0.0722 * blue
        let u = max(-112, min(112, ((blue-luma) * (224 / (255 * 1.8556))).rounded(.toNearestOrEven)))
        let v = max(-112, min(112, ((red-luma) * (224 / (255 * 1.5748))).rounded(.toNearestOrEven)))
        let dr = v * (255 * 1.5748 / 224), db = u * (255 * 1.8556 / 224)
        let dg = -(0.2126 * dr + 0.0722 * db) / 0.7152
        func channelError(_ target: Plane, _ decoded: Plane) -> Plane {
            let diff = pointwiseMin(Plane(repeating: 255), pointwiseMax(.zero, decoded.rounded(.toNearestOrEven))) - target
            return pointwiseMax(diff, -diff)
        }
        // Pick the closest representable luma for the shared BT.709 chroma.
        func trial(_ level: Plane) -> (Plane, Plane) {
            let code = pointwiseMin(Plane(repeating: 219), pointwiseMax(.zero, (level * (219 / 255)).rounded(.toNearestOrEven)))
            let level = code * (255 / 219)
            let redLoss = channelError(r, level + dr)
            let greenLoss = channelError(g, level + dg)
            let blueLoss = channelError(b, level + db)
            return (code, 5 * redLoss + 4 * greenLoss + 6 * blueLoss)
        }
        var (codes, loss) = trial(g - dg)
        for (candidate, other) in [trial(r - dr), trial(b - db)] {
            codes.replace(with: candidate, where: other .< loss)
            loss = pointwiseMin(loss, other)
        }
        let total = loss.sum()
        if total < error {
            error = total
            y = codes
            cb = u
            cr = v
            let level = y * (255 / 219)
            channelLoss = SIMD3(channelError(r, level + dr).sum(), channelError(g, level + dg).sum(),
                                channelError(b, level + db).sum())
        }
    }
}

func movieFrame(_ bgra: CVPixelBuffer) throws -> (pixels: CVPixelBuffer, maxQP: Int) {
    let width = CVPixelBufferGetWidth(bgra), height = CVPixelBufferGetHeight(bgra)
    let properties = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
    var output: CVPixelBuffer?
    let status = CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, properties, &output)
    guard status == kCVReturnSuccess, let output else { throw ModKitError("cannot create 4:2:0 frame: \(status)") }
    CVPixelBufferLockBaseAddress(output, [])
    defer { CVPixelBufferUnlockBaseAddress(output, []) }
    let source = CVPixelBufferGetBaseAddress(bgra)!.assumingMemoryBound(to: UInt8.self)
    let luma = CVPixelBufferGetBaseAddressOfPlane(output, 0)!.assumingMemoryBound(to: UInt8.self)
    let chroma = CVPixelBufferGetBaseAddressOfPlane(output, 1)!.assumingMemoryBound(to: UInt8.self)
    let strideRGB = CVPixelBufferGetBytesPerRow(bgra)
    let strideY = CVPixelBufferGetBytesPerRowOfPlane(output, 0)
    let strideUV = CVPixelBufferGetBytesPerRowOfPlane(output, 1)
    var loss = SIMD3<Float>.zero
    for row in stride(from: 0, to: height, by: 2) {
        for x in stride(from: 0, to: width, by: 2) {
            let start = source + row * strideRGB + x * 4
            let block = ColorBlock(start, start + strideRGB)
            loss += block.channelLoss
            let y = luma + row * strideY + x, uv = chroma + row / 2 * strideUV + x
            y[0] = UInt8(16 + block.y[0])
            y[1] = UInt8(16 + block.y[1])
            y[strideY] = UInt8(16 + block.y[2])
            y[strideY+1] = UInt8(16 + block.y[3])
            uv[0] = UInt8(128 + block.cb)
            uv[1] = UInt8(128 + block.cr)
        }
    }
    // H.264 quantization steps double every six QP. Budget one RGB level at
    // QP 21, reserving the rest for the jacket's own 4:2:0 reconstruction loss.
    let remaining = max(0.25, 2 - loss.max() / Float(width * height))
    return (output, 21 + Int(floor(6 * log2(remaining))))
}
