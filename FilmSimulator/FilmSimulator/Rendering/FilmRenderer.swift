import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import Metal
import UIKit

/// Core Image pipeline: camera body (crop, lens, depth of field) → film stock → print.
///
/// Every size-dependent effect is expressed relative to the image dimensions,
/// so the low-res live preview matches the full-resolution capture.
final class FilmRenderer {
    static let shared = FilmRenderer()

    let device: MTLDevice?
    let context: CIContext
    let outputColorSpace = CGColorSpace(name: CGColorSpace.displayP3)!

    private let textLock = NSLock()
    private var textCache: [String: CIImage] = [:]

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)   // avoid Buddhist-era years
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "''yy MM dd"
        return f
    }()

    private init() {
        device = MTLCreateSystemDefaultDevice()
        let options: [CIContextOption: Any] = [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.displayP3)!,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false,
        ]
        if let device {
            context = CIContext(mtlDevice: device, options: options)
        } else {
            context = CIContext(options: options)
        }
    }

    // MARK: - Pipeline

    /// - Parameters:
    ///   - depth: optional disparity map (any resolution) covering the same view as `input`.
    func render(_ input: CIImage, stock: FilmStock, options: RenderOptions,
                depth: CIImage? = nil, seed: Int) -> CIImage {
        let body = options.body
        let source = input.transformed(by: CGAffineTransform(translationX: -input.extent.minX, y: -input.extent.minY))
        let layout = body.layout(for: source.extent.size)
        let crop = layout.crop
        let toOrigin = CGAffineTransform(translationX: -crop.minX, y: -crop.minY)

        // 1. Crop to the body's format
        var base = source.cropped(to: crop).transformed(by: toOrigin)
        let extent = base.extent
        let longSide = max(extent.width, extent.height)

        var disparity: CIImage?
        if let depth, depth.extent.width > 0, depth.extent.height > 0 {
            let d = depth.transformed(by: CGAffineTransform(translationX: -depth.extent.minX, y: -depth.extent.minY))
            disparity = d
                .transformed(by: CGAffineTransform(scaleX: source.extent.width / d.extent.width,
                                                   y: source.extent.height / d.extent.height))
                .cropped(to: crop)
                .transformed(by: toOrigin)
        }

        // 2. Lens: depth of field + corner softness
        base = applyLens(base, disparity: disparity, options: options)
        let original = base
        var img = base

        // 3. Exposure
        if stock.exposure != 0 {
            let f = CIFilter.exposureAdjust()
            f.inputImage = img
            f.ev = Float(stock.exposure)
            img = f.outputImage ?? img
        }

        // 4. White balance / tint as channel gains
        if stock.warmth != 0 || stock.tint != 0 {
            let w = CGFloat(stock.warmth), t = CGFloat(stock.tint)
            img = matrix(img,
                         r: CIVector(x: 1 + 0.10 * w, y: 0, z: 0, w: 0),
                         g: CIVector(x: 0, y: 1 - 0.08 * t, z: 0, w: 0),
                         b: CIVector(x: 0, y: 0, z: 1 - 0.12 * w, w: 0))
        }

        // 5. Black & white channel mix
        if let mono = stock.monochrome {
            let v = CIVector(x: mono.r, y: mono.g, z: mono.b, w: 0)
            img = matrix(img, r: v, g: v, b: v)
        }

        // 6. Saturation / contrast
        let cc = CIFilter.colorControls()
        cc.inputImage = img
        cc.saturation = Float(stock.monochrome == nil ? stock.saturation : 0)
        cc.contrast = Float(stock.contrast)
        cc.brightness = 0
        img = cc.outputImage ?? img

        // 7. Tone curve (lifted blacks = faded film base)
        let c = stock.curve
        let tc = CIFilter.toneCurve()
        tc.inputImage = img
        tc.point0 = CGPoint(x: 0.0, y: c[0])
        tc.point1 = CGPoint(x: 0.25, y: c[1])
        tc.point2 = CGPoint(x: 0.5, y: c[2])
        tc.point3 = CGPoint(x: 0.75, y: c[3])
        tc.point4 = CGPoint(x: 1.0, y: c[4])
        img = tc.outputImage ?? img

        // 8. Split toning
        if stock.shadowAmount > 0 {
            let mask = scaled(gamma(clamp(luminance(img, scale: -1, offset: 1)), 2), by: stock.shadowAmount)
            img = tone(img, color: stock.shadowTint, mask: mask)
        }
        if stock.highlightAmount > 0 {
            let mask = scaled(gamma(clamp(luminance(img, scale: 1, offset: 0)), 2), by: stock.highlightAmount)
            img = tone(img, color: stock.highlightTint, mask: mask)
        }

        // 9. Halation: red-orange glow bleeding from bright highlights
        if stock.halation > 0 {
            let threshold: CGFloat = 0.72
            let k = 1 / (1 - threshold)
            let h = CGFloat(stock.halation)
            var glow = clamp(luminance(img, scale: k, offset: -threshold * k))
            glow = matrix(glow,
                          r: CIVector(x: h, y: 0, z: 0, w: 0),
                          g: CIVector(x: h * 0.32, y: 0, z: 0, w: 0),
                          b: CIVector(x: h * 0.12, y: 0, z: 0, w: 0))
            glow = glow.clampedToExtent()
                .applyingGaussianBlur(sigma: longSide * 0.008)
                .cropped(to: extent)
            img = screen(glow, over: img)
        }

        // 10. Light leak (body)
        if body.lightLeak > 0 {
            img = applyLightLeak(img, amount: body.lightLeak, seed: options.leakSeed)
        }

        // 11. Grain
        let grainAmount = min(stock.grain * options.grainScale, 2)
        if grainAmount > 0.001, let random = CIFilter.randomGenerator().outputImage {
            let size = max(longSide / 2000 * stock.grainSize, 0.5)
            let ox = CGFloat((seed &* 7919) % 5000)
            let oy = CGFloat((seed &* 104_729) % 5000)
            var noise = random
                .transformed(by: CGAffineTransform(translationX: ox, y: oy))
                .transformed(by: CGAffineTransform(scaleX: size, y: size))
            if size > 1 {
                noise = noise.applyingGaussianBlur(sigma: size * 0.35)
            }
            let a = CGFloat(grainAmount * 0.22)
            let v = CIVector(x: a, y: 0, z: 0, w: 0)
            let bias = 0.5 - a / 2
            noise = matrix(noise, r: v, g: v, b: v,
                           a: CIVector(x: 0, y: 0, z: 0, w: 0),
                           bias: CIVector(x: bias, y: bias, z: bias, w: 1))
                .cropped(to: extent)
            let overlay = CIFilter.overlayBlendMode()
            overlay.inputImage = noise
            overlay.backgroundImage = img
            img = overlay.outputImage ?? img
        }

        // 12. Vignette (film + lens)
        let vignette = min(stock.vignette + body.vignette, 1)
        if vignette > 0 {
            let v = CIFilter.vignetteEffect()
            v.inputImage = img
            v.center = CGPoint(x: extent.midX, y: extent.midY)
            v.radius = Float(hypot(extent.width, extent.height) * 0.38)
            v.intensity = Float(vignette)
            v.falloff = 0.55
            img = v.outputImage ?? img
        }

        img = img.cropped(to: extent)

        // 13. Strength (mix with the un-filmed, lens-only image)
        if options.intensity < 0.999 {
            let d = CIFilter.dissolveTransition()
            d.inputImage = original
            d.targetImage = img
            d.time = Float(max(0, options.intensity))
            img = d.outputImage ?? img
        }

        // 14. Date stamp
        if options.dateStamp, let stamp = dateStamp(for: extent, date: options.date) {
            img = stamp.composited(over: img)
        }
        img = img.cropped(to: extent)

        // 15. Print border
        return applyBorder(img, layout: layout, body: body, stock: stock, frameNumber: options.frameNumber)
    }

    // MARK: - Lens

    /// Thin-lens depth of field: blur ∝ (f² / N) · |disparity − focus disparity|.
    private func applyLens(_ img: CIImage, disparity: CIImage?, options: RenderOptions) -> CIImage {
        let extent = img.extent
        let longSide = max(extent.width, extent.height)
        let body = options.body
        let f = options.focalLength / 1000                     // metres
        let n = max(options.aperture, 1)
        // circle of confusion as a fraction of the frame, per diopter of defocus
        let cocPerDiopter = (f * f / n) / 0.036 * body.dofBoost
        let maxFraction = 0.035
        var mask: CIImage?

        if options.depthOfField {
            if let disparity, let focus = options.focusDisparity {
                let s = CGFloat(cocPerDiopter / maxFraction)
                if s > 0.05 {
                    let df = CGFloat(focus)
                    let pos = CIVector(x: s, y: 0, z: 0, w: 0)
                    let neg = CIVector(x: -s, y: 0, z: 0, w: 0)
                    let behind = clamp(matrix(disparity, r: neg, g: neg, b: neg,
                                              bias: CIVector(x: s * df, y: s * df, z: s * df, w: 0)))
                    let front = clamp(matrix(disparity, r: pos, g: pos, b: pos,
                                             bias: CIVector(x: -s * df, y: -s * df, z: -s * df, w: 0)))
                    let both = CIFilter.maximumCompositing()
                    both.inputImage = behind
                    both.backgroundImage = front
                    mask = both.outputImage?
                        .clampedToExtent()
                        .applyingGaussianBlur(sigma: longSide * 0.003)
                        .cropped(to: extent)
                }
            } else {
                // No depth map: gentle optical falloff away from the centre.
                let strength = min(cocPerDiopter / maxFraction * 0.35, 0.8)
                if strength > 0.05 {
                    mask = radialMask(extent, inner: 0.35, outer: 0.9, strength: strength)
                }
            }
        }

        if body.cornerSoftness > 0 {
            let corners = radialMask(extent, inner: 0.45, outer: 1.0, strength: body.cornerSoftness)
            if let existing = mask {
                let m = CIFilter.maximumCompositing()
                m.inputImage = corners
                m.backgroundImage = existing
                mask = m.outputImage?.cropped(to: extent)
            } else {
                mask = corners
            }
        }

        guard let mask else { return img }
        let blur = CIFilter.maskedVariableBlur()
        blur.inputImage = img.clampedToExtent()
        blur.mask = mask
        blur.radius = Float(longSide * maxFraction / 2.5)
        return blur.outputImage?.cropped(to: extent) ?? img
    }

    private func radialMask(_ extent: CGRect, inner: CGFloat, outer: CGFloat, strength: Double) -> CIImage {
        let half = hypot(extent.width, extent.height) / 2
        let s = CGFloat(min(max(strength, 0), 1))
        let g = CIFilter.radialGradient()
        g.center = CGPoint(x: extent.midX, y: extent.midY)
        g.radius0 = Float(half * inner)
        g.radius1 = Float(half * outer)
        g.color0 = CIColor(red: 0, green: 0, blue: 0)
        g.color1 = CIColor(red: s, green: s, blue: s)
        return (g.outputImage ?? CIImage(color: .black)).cropped(to: extent)
    }

    private func applyLightLeak(_ img: CIImage, amount: Double, seed: Int) -> CIImage {
        let extent = img.extent
        var rng = SeededRandom(seed: UInt64(truncatingIfNeeded: seed))
        let fromLeft = rng.next() < 0.5
        let x = fromLeft ? extent.minX - extent.width * 0.08 : extent.maxX + extent.width * 0.08
        let y = extent.minY + extent.height * CGFloat(0.15 + 0.7 * rng.next())
        let reach = max(extent.width, extent.height)
        let a = CGFloat(amount)

        let warm = CIFilter.radialGradient()
        warm.center = CGPoint(x: x, y: y)
        warm.radius0 = 0
        warm.radius1 = Float(reach * CGFloat(0.45 + 0.35 * rng.next()))
        warm.color0 = CIColor(red: a, green: 0.36 * a, blue: 0.08 * a)
        warm.color1 = CIColor(red: 0, green: 0, blue: 0)

        let hot = CIFilter.radialGradient()
        hot.center = CGPoint(x: x, y: y + extent.height * CGFloat(rng.next() - 0.5) * 0.3)
        hot.radius0 = 0
        hot.radius1 = Float(reach * 0.22)
        hot.color0 = CIColor(red: 0.8 * a, green: 0.6 * a, blue: 0.25 * a)
        hot.color1 = CIColor(red: 0, green: 0, blue: 0)

        var out = img
        if let w = warm.outputImage { out = screen(w.cropped(to: extent), over: out) }
        if let h = hot.outputImage { out = screen(h.cropped(to: extent), over: out) }
        return out
    }

    // MARK: - Print border

    private func applyBorder(_ img: CIImage, layout: FrameLayout, body: CameraBody,
                             stock: FilmStock, frameNumber: Int) -> CIImage {
        guard body.border != .none else { return img }
        let insets = layout.insets
        let out = CGRect(origin: .zero, size: layout.outputSize)
        let paper: CIColor = body.border == .instant
            ? CIColor(red: 0.95, green: 0.94, blue: 0.91)
            : CIColor(red: 0.035, green: 0.03, blue: 0.028)
        let background = CIImage(color: paper).cropped(to: out)
        var result = img
            .transformed(by: CGAffineTransform(translationX: insets.left, y: insets.bottom))
            .composited(over: background)

        if body.border == .rebate {
            let size = (insets.top * 0.42).rounded()
            let ink = UIColor(red: 1.0, green: 0.62, blue: 0.22, alpha: 0.85)
            let label = "\(stock.name.uppercased())  \(stock.iso)"
            if let top = textImage(label, size: size, color: ink, monospaced: true) {
                let y = out.maxY - insets.top + (insets.top - top.extent.height) / 2
                result = top.transformed(by: CGAffineTransform(translationX: insets.left, y: y)).composited(over: result)
            }
            if let bottom = textImage("▸ \(frameNumber)   \(frameNumber)A", size: size, color: ink, monospaced: true) {
                let x = out.maxX - insets.right - bottom.extent.width
                let y = (insets.bottom - bottom.extent.height) / 2
                result = bottom.transformed(by: CGAffineTransform(translationX: x, y: y)).composited(over: result)
            }
        }
        return result.cropped(to: out)
    }

    // MARK: - Output helpers

    func cgImage(_ image: CIImage) -> CGImage? {
        context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: outputColorSpace)
    }

    func uiImage(_ image: CIImage) -> UIImage? {
        cgImage(image).map { UIImage(cgImage: $0) }
    }

    func downscale(_ image: CIImage, maxSide: CGFloat) -> CIImage {
        let side = max(image.extent.width, image.extent.height)
        guard side > maxSide else { return image }
        let f = CIFilter.lanczosScaleTransform()
        f.inputImage = image
        f.scale = Float(maxSide / side)
        f.aspectRatio = 1
        return f.outputImage ?? image
    }

    /// Disparity map embedded in a photo file (Portrait mode or depth capture), upright.
    func disparity(from data: Data) -> CIImage? {
        if let d = CIImage(data: data, options: [.auxiliaryDisparity: true, .applyOrientationProperty: true]) {
            return d
        }
        if let depth = CIImage(data: data, options: [.auxiliaryDepth: true, .applyOrientationProperty: true]) {
            let f = CIFilter.depthToDisparity()
            f.inputImage = depth
            return f.outputImage
        }
        return nil
    }

    /// Average value (red channel) around a normalized, top-left-origin point.
    func sample(_ image: CIImage, at p: CGPoint) -> Double? {
        let e = image.extent
        let x = e.minX + p.x * e.width
        let y = e.maxY - p.y * e.height
        let r = CGRect(x: floor(x) - 2, y: floor(y) - 2, width: 5, height: 5).intersection(e)
        guard !r.isEmpty else { return nil }
        let avg = CIFilter.areaAverage()
        avg.inputImage = image
        avg.extent = r
        guard let out = avg.outputImage else { return nil }
        var px = [Float](repeating: 0, count: 4)
        context.render(out, toBitmap: &px, rowBytes: 16,
                       bounds: CGRect(x: out.extent.minX, y: out.extent.minY, width: 1, height: 1),
                       format: .RGBAf, colorSpace: nil)
        return px[0].isFinite ? Double(px[0]) : nil
    }

    /// Encodes a rendered image as HEIF, keeping the source EXIF/GPS metadata.
    func exportData(_ image: CIImage, sourceProperties: [String: Any]) -> Data? {
        var props = sourceProperties
        props[kCGImagePropertyOrientation as String] = 1
        if var tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            props[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        props.removeValue(forKey: kCGImagePropertyPixelWidth as String)
        props.removeValue(forKey: kCGImagePropertyPixelHeight as String)
        props.removeValue(forKey: kCGImagePropertyMakerAppleDictionary as String)
        let tagged = image.settingProperties(props)

        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        if let heif = context.heifRepresentation(of: tagged, format: .RGBA8, colorSpace: outputColorSpace,
                                                 options: [quality: 0.92]) {
            return heif
        }
        return context.jpegRepresentation(of: tagged, colorSpace: outputColorSpace, options: [quality: 0.92])
    }

    // MARK: - Text

    private func dateStamp(for extent: CGRect, date: Date) -> CIImage? {
        let text = Self.stampFormatter.string(from: date)
        let size = (min(extent.width, extent.height) * 0.045).rounded()
        let color = UIColor(red: 1.0, green: 0.55, blue: 0.15, alpha: 0.95)
        guard let stamp = textImage(text, size: size, color: color, monospaced: false, glow: true) else { return nil }
        // Text starts at x = 0; the glow pads the extent equally on both sides.
        let textWidth = stamp.extent.maxX + stamp.extent.minX
        let x = extent.maxX - textWidth - extent.width * 0.06
        let y = extent.minY + extent.height * 0.045
        return stamp.transformed(by: CGAffineTransform(translationX: x, y: y))
    }

    /// Cached text rendering (origin at 0,0 unless `glow` pads it).
    private func textImage(_ text: String, size: CGFloat, color: UIColor,
                           monospaced: Bool, glow: Bool = false) -> CIImage? {
        let key = "\(text)|\(size)|\(monospaced)|\(glow)"
        textLock.lock()
        if let cached = textCache[key] { textLock.unlock(); return cached }
        textLock.unlock()

        let font: UIFont
        if monospaced {
            font = UIFont.monospacedSystemFont(ofSize: size, weight: .semibold)
        } else {
            font = UIFont(name: "DBLCDTempBlack", size: size)
                ?? UIFont.monospacedDigitSystemFont(ofSize: size, weight: .bold)
        }
        let attributed = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color,
            .kern: size * 0.08,
        ])
        let gen = CIFilter.attributedTextImageGenerator()
        gen.text = attributed
        gen.scaleFactor = 1
        guard let raw = gen.outputImage else { return nil }
        var image = raw.transformed(by: CGAffineTransform(translationX: -raw.extent.minX, y: -raw.extent.minY))
        if glow {
            let halo = image.applyingGaussianBlur(sigma: size * 0.18)
            image = image.composited(over: halo)
        }

        textLock.lock()
        if textCache.count > 64 { textCache.removeAll() }
        textCache[key] = image
        textLock.unlock()
        return image
    }

    // MARK: - Building blocks

    private func matrix(_ image: CIImage,
                        r: CIVector, g: CIVector, b: CIVector,
                        a: CIVector = CIVector(x: 0, y: 0, z: 0, w: 1),
                        bias: CIVector = CIVector(x: 0, y: 0, z: 0, w: 0)) -> CIImage {
        let f = CIFilter.colorMatrix()
        f.inputImage = image
        f.rVector = r
        f.gVector = g
        f.bVector = b
        f.aVector = a
        f.biasVector = bias
        return f.outputImage ?? image
    }

    /// Gray image of `scale * luma + offset` in every channel.
    private func luminance(_ image: CIImage, scale: CGFloat, offset: CGFloat) -> CIImage {
        let v = CIVector(x: 0.2126 * scale, y: 0.7152 * scale, z: 0.0722 * scale, w: 0)
        return matrix(image, r: v, g: v, b: v, bias: CIVector(x: offset, y: offset, z: offset, w: 0))
    }

    private func clamp(_ image: CIImage) -> CIImage {
        let f = CIFilter.colorClamp()
        f.inputImage = image
        f.minComponents = CIVector(x: 0, y: 0, z: 0, w: 0)
        f.maxComponents = CIVector(x: 1, y: 1, z: 1, w: 1)
        return f.outputImage ?? image
    }

    private func gamma(_ image: CIImage, _ power: Float) -> CIImage {
        let f = CIFilter.gammaAdjust()
        f.inputImage = image
        f.power = power
        return f.outputImage ?? image
    }

    private func scaled(_ mask: CIImage, by amount: Double) -> CIImage {
        let s = CGFloat(min(max(amount, 0), 1))
        return matrix(mask,
                      r: CIVector(x: s, y: 0, z: 0, w: 0),
                      g: CIVector(x: 0, y: s, z: 0, w: 0),
                      b: CIVector(x: 0, y: 0, z: s, w: 0))
    }

    private func screen(_ top: CIImage, over bottom: CIImage) -> CIImage {
        let f = CIFilter.screenBlendMode()
        f.inputImage = top
        f.backgroundImage = bottom
        return f.outputImage ?? bottom
    }

    /// Soft-light a solid color into the image, limited by a grayscale mask.
    private func tone(_ image: CIImage, color: RGB, mask: CIImage) -> CIImage {
        let solid = CIImage(color: CIColor(red: color.r, green: color.g, blue: color.b)).cropped(to: image.extent)
        let soft = CIFilter.softLightBlendMode()
        soft.inputImage = solid
        soft.backgroundImage = image
        let blend = CIFilter.blendWithMask()
        blend.inputImage = soft.outputImage
        blend.backgroundImage = image
        blend.maskImage = mask
        return blend.outputImage ?? image
    }
}

/// Small deterministic RNG so a light leak looks the same in preview and capture.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
}
