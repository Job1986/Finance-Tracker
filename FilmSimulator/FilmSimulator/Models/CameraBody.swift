import CoreGraphics

/// A camera "body": frame format, lens, optical character and print border.
///
/// The lens focal length is a 35mm-equivalent value; together with the chosen
/// aperture it drives how much the background melts away (depth of field).
struct CameraBody: Identifiable, Hashable {
    enum Border: Hashable { case none, rebate, instant }

    let id: String
    let name: String
    let format: String          // label shown on the card, e.g. "6×6"
    let icon: String            // SF Symbol
    let blurb: String
    let aspect: Double          // long side / short side
    let focalLength: Double     // mm, 35mm-equivalent
    let maxAperture: Double     // widest f-stop
    let defaultAperture: Double
    var dofBoost: Double = 1    // >1 = larger format → shallower depth of field
    var vignette: Double = 0
    var cornerSoftness: Double = 0
    var lightLeak: Double = 0
    var border: Border = .none
    let suggestedStock: String
}

extension CameraBody {
    static let all: [CameraBody] = [
        CameraBody(id: "rangefinder", name: "Rangefinder", format: "35mm", icon: "camera",
                   blurb: "เลนส์ 35mm f/2 คม กะทัดรัด สายสตรีท",
                   aspect: 1.5, focalLength: 35, maxAperture: 2, defaultAperture: 2.8,
                   vignette: 0.1, suggestedStock: "portrait400"),
        CameraBody(id: "slr50", name: "SLR 50", format: "35mm", icon: "camera.aperture",
                   blurb: "เลนส์ 50mm f/1.4 หลังละลาย ขอบฟิล์มดำมีชื่อฟิล์ม",
                   aspect: 1.5, focalLength: 50, maxAperture: 1.4, defaultAperture: 2,
                   vignette: 0.08, border: .rebate, suggestedStock: "chrome"),
        CameraBody(id: "compact", name: "Point & Shoot", format: "35mm", icon: "camera.fill",
                   blurb: "กล้องคอมแพคยุค 90 ขอบนุ่ม มุมมืดนิดๆ",
                   aspect: 1.5, focalLength: 32, maxAperture: 3.5, defaultAperture: 3.5,
                   vignette: 0.25, cornerSoftness: 0.2, suggestedStock: "golden200"),
        CameraBody(id: "halfframe", name: "Half Frame", format: "Half", icon: "rectangle.split.2x1",
                   blurb: "ครึ่งเฟรม 28mm เกรนเยอะขึ้น ขอบฟิล์มดำ",
                   aspect: 4.0 / 3.0, focalLength: 28, maxAperture: 3.5, defaultAperture: 4,
                   vignette: 0.2, cornerSoftness: 0.15, border: .rebate, suggestedStock: "green400"),
        CameraBody(id: "tlr66", name: "TLR 6×6", format: "6×6", icon: "square",
                   blurb: "ฟอร์แมตกลางสี่เหลี่ยมจัตุรัส ระยะชัดตื้น หน้าชัดหลังเบลอ",
                   aspect: 1, focalLength: 50, maxAperture: 2.8, defaultAperture: 2.8,
                   dofBoost: 1.8, vignette: 0.2, suggestedStock: "portrait400"),
        CameraBody(id: "medium67", name: "Medium 6×7", format: "6×7", icon: "rectangle",
                   blurb: "ฟอร์แมตกลาง 6×7 รายละเอียดสูง โบเก้นุ่ม",
                   aspect: 1.24, focalLength: 55, maxAperture: 3.5, defaultAperture: 4,
                   dofBoost: 2.0, vignette: 0.1, suggestedStock: "pastel160"),
        CameraBody(id: "panorama", name: "Panorama", format: "65:24", icon: "pano",
                   blurb: "พาโนรามากว้าง 65:24 บนฟิล์ม 35mm",
                   aspect: 65.0 / 24.0, focalLength: 28, maxAperture: 4, defaultAperture: 5.6,
                   vignette: 0.3, border: .rebate, suggestedStock: "chrome"),
        CameraBody(id: "cinewide", name: "Cine Wide", format: "2.39:1", icon: "film",
                   blurb: "สัดส่วนจอหนัง 2.39:1 เลนส์ 40mm f/2",
                   aspect: 2.39, focalLength: 40, maxAperture: 2, defaultAperture: 2,
                   dofBoost: 1.3, vignette: 0.15, suggestedStock: "cine800t"),
        CameraBody(id: "instant", name: "Instant", format: "Instant", icon: "photo.artframe",
                   blurb: "ฟิล์มโพลารอยด์ กรอบขาว ขอบนุ่ม",
                   aspect: 1, focalLength: 40, maxAperture: 8, defaultAperture: 11,
                   vignette: 0.25, cornerSoftness: 0.3, border: .instant, suggestedStock: "golden200"),
        CameraBody(id: "toy", name: "Toy Plastic", format: "6×6", icon: "camera.metering.center.weighted",
                   blurb: "กล้องพลาสติก มุมมืดจัด ขอบเบลอ แสงรั่ว",
                   aspect: 1, focalLength: 40, maxAperture: 8, defaultAperture: 8,
                   vignette: 0.7, cornerSoftness: 0.55, lightLeak: 0.6, suggestedStock: "expired98"),
    ]

    static func byID(_ id: String) -> CameraBody {
        all.first { $0.id == id } ?? all[0]
    }

    static let apertureStops: [Double] = [1.4, 2, 2.8, 4, 5.6, 8, 11, 16]

    var availableApertures: [Double] {
        Self.apertureStops.filter { $0 >= maxAperture - 0.01 }
    }
}

// MARK: - Frame geometry

struct FrameInsets: Hashable {
    var left: CGFloat = 0
    var top: CGFloat = 0
    var right: CGFloat = 0
    var bottom: CGFloat = 0
}

struct FrameLayout {
    /// Crop of the source frame (pixels; centered, so y-direction is irrelevant).
    let crop: CGRect
    /// Border around the cropped image in the final print.
    let insets: FrameInsets
    let outputSize: CGSize
}

extension CameraBody {
    /// Where the photo sits once cropped to this body's format and printed with its border.
    func layout(for source: CGSize) -> FrameLayout {
        let w = source.width, h = source.height
        let a = CGFloat(aspect)
        var cw = w, ch = h
        if w >= h {
            if w / h > a { cw = (h * a).rounded() } else { ch = (w / a).rounded() }
        } else {
            if h / w > a { ch = (w * a).rounded() } else { cw = (h / a).rounded() }
        }
        let crop = CGRect(x: ((w - cw) / 2).rounded(.down), y: ((h - ch) / 2).rounded(.down),
                          width: cw, height: ch)
        let s = min(cw, ch)
        let insets: FrameInsets
        switch border {
        case .none:
            insets = FrameInsets()
        case .rebate:
            let b = (s * 0.055).rounded()
            insets = FrameInsets(left: b, top: b, right: b, bottom: b)
        case .instant:
            let side = (s * 0.06).rounded()
            insets = FrameInsets(left: side, top: side, right: side, bottom: (s * 0.24).rounded())
        }
        let output = CGSize(width: cw + insets.left + insets.right,
                            height: ch + insets.top + insets.bottom)
        return FrameLayout(crop: crop, insets: insets, outputSize: output)
    }

    /// Width / height of the final print for a source of the given shape.
    func outputAspect(for source: CGSize) -> CGFloat {
        let size = layout(for: source).outputSize
        return size.width / size.height
    }

    /// Maps a tap on the print (normalized, top-left origin) back into the source frame.
    /// Returns nil when the point lands on the border.
    func sourcePoint(forOutput p: CGPoint, sourceSize: CGSize) -> CGPoint? {
        let l = layout(for: sourceSize)
        let x = p.x * l.outputSize.width - l.insets.left
        let y = p.y * l.outputSize.height - l.insets.top
        guard x >= 0, y >= 0, x <= l.crop.width, y <= l.crop.height else { return nil }
        return CGPoint(x: (l.crop.minX + x) / sourceSize.width,
                       y: (l.crop.minY + y) / sourceSize.height)
    }
}
