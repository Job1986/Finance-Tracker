import SwiftUI

/// Color expressed around a 0.5 neutral gray (used for soft-light split toning).
struct RGB: Hashable {
    var r: Double
    var g: Double
    var b: Double

    static let neutral = RGB(r: 0.5, g: 0.5, b: 0.5)
}

/// A film "recipe": every parameter the renderer needs to emulate a stock.
struct FilmStock: Identifiable, Hashable {
    enum Kind: String {
        case negative = "Color Negative"
        case slide = "Slide"
        case cine = "Cine"
        case mono = "B&W"
        case special = "Special"
    }

    let id: String
    let name: String
    let iso: Int
    let kind: Kind
    let blurb: String
    let canister: UInt32

    var exposure: Double = 0          // EV
    var warmth: Double = 0            // -1 (cool) ... 1 (warm)
    var tint: Double = 0              // -1 (green) ... 1 (magenta)
    var saturation: Double = 1
    var contrast: Double = 1
    var curve: [Double] = [0, 0.25, 0.5, 0.75, 1]   // outputs at 0, .25, .5, .75, 1
    var shadowTint: RGB = .neutral
    var shadowAmount: Double = 0
    var highlightTint: RGB = .neutral
    var highlightAmount: Double = 0
    var monochrome: RGB? = nil        // channel-mix weights for B&W
    var grain: Double = 0.2           // 0 ... 1
    var grainSize: Double = 1
    var halation: Double = 0          // red glow around highlights
    var vignette: Double = 0

    var canisterColor: Color { Color(hex: canister) }

    /// Whether the label on the canister should be dark or light.
    var canisterIsLight: Bool {
        let r = Double((canister >> 16) & 0xFF) / 255
        let g = Double((canister >> 8) & 0xFF) / 255
        let b = Double(canister & 0xFF) / 255
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.6
    }
}

extension FilmStock {
    static let all: [FilmStock] = [
        FilmStock(
            id: "portrait400", name: "Portrait 400", iso: 400, kind: .negative,
            blurb: "โทนผิวอบอุ่น นุ่ม คอนทราสต์ต่ำ เหมาะถ่ายคน",
            canister: 0xD9A441,
            warmth: 0.35, tint: 0.05, saturation: 0.88, contrast: 0.95,
            curve: [0.04, 0.26, 0.51, 0.76, 0.97],
            shadowTint: RGB(r: 0.42, g: 0.50, b: 0.56), shadowAmount: 0.5,
            highlightTint: RGB(r: 0.62, g: 0.54, b: 0.44), highlightAmount: 0.5,
            grain: 0.25, halation: 0.10, vignette: 0.15
        ),
        FilmStock(
            id: "golden200", name: "Golden 200", iso: 200, kind: .negative,
            blurb: "เหลืองทองแบบแดดเย็น สีอิ่ม ฟีลวันหยุด",
            canister: 0xF2B90F,
            warmth: 0.6, saturation: 1.15, contrast: 1.05,
            curve: [0.03, 0.24, 0.52, 0.78, 0.98],
            shadowTint: RGB(r: 0.55, g: 0.48, b: 0.42), shadowAmount: 0.3,
            highlightTint: RGB(r: 0.68, g: 0.55, b: 0.36), highlightAmount: 0.6,
            grain: 0.3, halation: 0.12, vignette: 0.2
        ),
        FilmStock(
            id: "vivid50", name: "Vivid 50", iso: 50, kind: .slide,
            blurb: "ฟิล์มสไลด์ สีจัด คอนทราสต์สูง เงาฟ้าเข้ม เหมาะวิว",
            canister: 0x2E7D32,
            warmth: 0.05, saturation: 1.45, contrast: 1.25,
            curve: [0.0, 0.20, 0.50, 0.80, 1.0],
            shadowTint: RGB(r: 0.42, g: 0.44, b: 0.60), shadowAmount: 0.45,
            grain: 0.12, grainSize: 0.8, vignette: 0.3
        ),
        FilmStock(
            id: "cine800t", name: "Cine 800T", iso: 800, kind: .cine,
            blurb: "ฟิล์มหนัง Tungsten โทนเย็น เงาเขียวน้ำเงิน แสงไฟมีฮาโลแดง",
            canister: 0x1F3A5F,
            warmth: -0.55, tint: -0.05, saturation: 0.95, contrast: 1.05,
            curve: [0.05, 0.25, 0.50, 0.77, 0.96],
            shadowTint: RGB(r: 0.36, g: 0.54, b: 0.58), shadowAmount: 0.7,
            highlightTint: RGB(r: 0.62, g: 0.50, b: 0.42), highlightAmount: 0.4,
            grain: 0.4, halation: 0.55, vignette: 0.2
        ),
        FilmStock(
            id: "chrome", name: "Muted Chrome", iso: 100, kind: .slide,
            blurb: "สีหม่น คอนทราสต์ชัด ฟีลสารคดี/สตรีท",
            canister: 0x6B6B6B,
            saturation: 0.72, contrast: 1.12,
            curve: [0.05, 0.23, 0.50, 0.76, 0.95],
            shadowTint: RGB(r: 0.44, g: 0.50, b: 0.54), shadowAmount: 0.5,
            highlightTint: RGB(r: 0.56, g: 0.52, b: 0.46), highlightAmount: 0.3,
            grain: 0.15, vignette: 0.12
        ),
        FilmStock(
            id: "green400", name: "Green 400", iso: 400, kind: .negative,
            blurb: "ฟิล์มร้านถ่ายรูปยุค 90 อมเขียว ใบไม้สด",
            canister: 0x2E9E5B,
            warmth: -0.05, tint: -0.25, saturation: 1.1, contrast: 1.05,
            curve: [0.03, 0.25, 0.51, 0.77, 0.98],
            shadowTint: RGB(r: 0.42, g: 0.58, b: 0.50), shadowAmount: 0.55,
            highlightTint: RGB(r: 0.54, g: 0.54, b: 0.46), highlightAmount: 0.25,
            grain: 0.35, halation: 0.08, vignette: 0.1
        ),
        FilmStock(
            id: "pastel160", name: "Pastel 160", iso: 160, kind: .negative,
            blurb: "สว่าง ฟุ้ง พาสเทล โอเวอร์นิดๆ ฟีลงานแต่ง",
            canister: 0x9FC5C9,
            exposure: 0.2, warmth: -0.1, tint: 0.05, saturation: 0.8, contrast: 0.85,
            curve: [0.08, 0.30, 0.56, 0.80, 0.98],
            shadowTint: RGB(r: 0.44, g: 0.54, b: 0.56), shadowAmount: 0.45,
            highlightTint: RGB(r: 0.54, g: 0.52, b: 0.50), highlightAmount: 0.3,
            grain: 0.2, vignette: 0.05
        ),
        FilmStock(
            id: "expired98", name: "Expired '98", iso: 200, kind: .special,
            blurb: "ฟิล์มหมดอายุ สีเพี้ยนชมพูส้ม ดำซีด เกรนหนา",
            canister: 0x8B4A3C,
            exposure: 0.15, warmth: 0.3, tint: 0.25, saturation: 0.78, contrast: 0.9,
            curve: [0.12, 0.30, 0.52, 0.74, 0.90],
            shadowTint: RGB(r: 0.58, g: 0.42, b: 0.56), shadowAmount: 0.6,
            highlightTint: RGB(r: 0.66, g: 0.56, b: 0.38), highlightAmount: 0.55,
            grain: 0.55, grainSize: 1.3, halation: 0.2, vignette: 0.35
        ),
        FilmStock(
            id: "disposable", name: "Disposable", iso: 400, kind: .special,
            blurb: "กล้องใช้แล้วทิ้ง ขอบมืด สีสด ลองเปิดตัวพิมพ์วันที่ดู",
            canister: 0xE4572E,
            warmth: 0.25, saturation: 1.15, contrast: 1.15,
            curve: [0.04, 0.24, 0.52, 0.79, 0.97],
            shadowTint: RGB(r: 0.44, g: 0.52, b: 0.48), shadowAmount: 0.35,
            highlightTint: RGB(r: 0.62, g: 0.55, b: 0.42), highlightAmount: 0.45,
            grain: 0.45, grainSize: 1.2, halation: 0.15, vignette: 0.5
        ),
        FilmStock(
            id: "mono400", name: "Mono 400", iso: 400, kind: .mono,
            blurb: "ขาวดำคลาสสิก คอนทราสต์จัด เกรนชัด สายสตรีท",
            canister: 0x3A3A3A,
            contrast: 1.3,
            curve: [0.02, 0.20, 0.50, 0.80, 0.98],
            monochrome: RGB(r: 0.30, g: 0.60, b: 0.10),
            grain: 0.55, grainSize: 1.2, vignette: 0.2
        ),
        FilmStock(
            id: "silver100", name: "Silver 100", iso: 100, kind: .mono,
            blurb: "ขาวดำเนียน โทนเทาละเอียด อมอุ่นนิดๆ แบบกระดาษอัด",
            canister: 0xB8BCC2,
            contrast: 1.05,
            curve: [0.04, 0.25, 0.50, 0.76, 0.97],
            highlightTint: RGB(r: 0.54, g: 0.51, b: 0.47), highlightAmount: 0.3,
            monochrome: RGB(r: 0.25, g: 0.65, b: 0.10),
            grain: 0.15, grainSize: 0.8, vignette: 0.1
        ),
        FilmStock(
            id: "noir3200", name: "Noir 3200", iso: 3200, kind: .mono,
            blurb: "ขาวดำดุดัน ดำสนิท เกรนหยาบ ถ่ายกลางคืน",
            canister: 0x1A1A1A,
            contrast: 1.45,
            curve: [0.0, 0.14, 0.48, 0.84, 1.0],
            shadowTint: RGB(r: 0.47, g: 0.49, b: 0.54), shadowAmount: 0.3,
            monochrome: RGB(r: 0.40, g: 0.50, b: 0.10),
            grain: 0.85, grainSize: 1.6, vignette: 0.4
        ),
    ]

    static func byID(_ id: String) -> FilmStock {
        all.first { $0.id == id } ?? all[0]
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
