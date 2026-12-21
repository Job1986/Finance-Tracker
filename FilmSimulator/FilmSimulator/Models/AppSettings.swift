import Foundation
import Combine

/// Everything the renderer needs besides the film stock.
struct RenderOptions: Equatable {
    var intensity: Double = 1          // 0 = original, 1 = full film look
    var grainScale: Double = 1         // multiplier on the stock's grain
    var dateStamp: Bool = false
    var date: Date = Date()
    var body: CameraBody = CameraBody.all[0]
    var aperture: Double = 2.8
    var focalLength: Double = 35       // mm, 35mm-equivalent
    var depthOfField: Bool = true      // simulate lens blur
    var focusDisparity: Double? = nil  // in-focus plane (1/m); nil = no depth map
    var leakSeed: Int = 0
    var frameNumber: Int = 1
}

/// App-wide settings, persisted in UserDefaults.
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var stockID: String { didSet { defaults.set(stockID, forKey: Keys.stock) } }
    @Published private(set) var bodyID: String { didSet { defaults.set(bodyID, forKey: Keys.body) } }
    @Published var aperture: Double { didSet { defaults.set(aperture, forKey: Keys.aperture) } }
    @Published var focalLength: Double { didSet { defaults.set(focalLength, forKey: Keys.focal) } }
    @Published var intensity: Double { didSet { defaults.set(intensity, forKey: Keys.intensity) } }
    @Published var grainScale: Double { didSet { defaults.set(grainScale, forKey: Keys.grain) } }
    @Published var dateStamp: Bool { didSet { defaults.set(dateStamp, forKey: Keys.date) } }
    @Published var highResolution: Bool { didSet { defaults.set(highResolution, forKey: Keys.highRes) } }
    @Published var showGrid: Bool { didSet { defaults.set(showGrid, forKey: Keys.grid) } }
    @Published var depthEffect: Bool { didSet { defaults.set(depthEffect, forKey: Keys.depth) } }
    @Published private(set) var frameNumber: Int { didSet { defaults.set(frameNumber, forKey: Keys.frame) } }
    @Published private(set) var leakSeed = Int.random(in: 0..<100_000)

    private enum Keys {
        static let stock = "stockID"
        static let body = "bodyID"
        static let aperture = "aperture"
        static let focal = "focalLength"
        static let intensity = "intensity"
        static let grain = "grainScale"
        static let date = "dateStamp"
        static let highRes = "highResolution"
        static let grid = "showGrid"
        static let depth = "depthEffect"
        static let frame = "frameNumber"
    }

    init() {
        let defaults = UserDefaults.standard
        let firstBody = CameraBody.all[0]
        defaults.register(defaults: [
            Keys.stock: firstBody.suggestedStock,
            Keys.body: firstBody.id,
            Keys.aperture: firstBody.defaultAperture,
            Keys.focal: firstBody.focalLength,
            Keys.intensity: 1.0,
            Keys.grain: 1.0,
            Keys.date: false,
            Keys.highRes: false,
            Keys.grid: false,
            Keys.depth: true,
            Keys.frame: 1,
        ])
        stockID = defaults.string(forKey: Keys.stock) ?? firstBody.suggestedStock
        bodyID = defaults.string(forKey: Keys.body) ?? firstBody.id
        aperture = defaults.double(forKey: Keys.aperture)
        focalLength = defaults.double(forKey: Keys.focal)
        intensity = defaults.double(forKey: Keys.intensity)
        grainScale = defaults.double(forKey: Keys.grain)
        dateStamp = defaults.bool(forKey: Keys.date)
        highResolution = defaults.bool(forKey: Keys.highRes)
        showGrid = defaults.bool(forKey: Keys.grid)
        depthEffect = defaults.bool(forKey: Keys.depth)
        frameNumber = defaults.integer(forKey: Keys.frame)
    }

    var stock: FilmStock { FilmStock.byID(stockID) }
    var cameraBody: CameraBody { CameraBody.byID(bodyID) }

    /// Switching bodies loads its lens, default aperture and matching film.
    func selectBody(_ id: String) {
        let body = CameraBody.byID(id)
        bodyID = body.id
        focalLength = body.focalLength
        aperture = body.defaultAperture
        stockID = body.suggestedStock
    }

    /// Advance the film after a shot (new frame number, new light leak).
    func advanceFrame() {
        frameNumber = frameNumber >= 36 ? 1 : frameNumber + 1
        leakSeed = Int.random(in: 0..<100_000)
    }

    func renderOptions(date: Date = Date(), focusDisparity: Double? = nil) -> RenderOptions {
        RenderOptions(intensity: intensity, grainScale: grainScale, dateStamp: dateStamp, date: date,
                      body: cameraBody, aperture: aperture, focalLength: focalLength,
                      depthOfField: depthEffect, focusDisparity: focusDisparity,
                      leakSeed: leakSeed, frameNumber: frameNumber)
    }
}
