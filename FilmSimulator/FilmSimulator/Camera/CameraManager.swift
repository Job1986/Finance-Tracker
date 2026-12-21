import AVFoundation
import CoreImage
import UIKit

/// Owns the capture session: live frames (+ live depth) for the film preview,
/// and full-quality stills with an embedded depth map for lens blur.
final class CameraManager: NSObject, ObservableObject {
    enum Status { case unknown, unauthorized, running, failed }

    @Published private(set) var status: Status = .unknown
    @Published private(set) var minZoom: Double = 1          // displayed zoom (1× = 24mm)
    @Published private(set) var maxZoom: Double = 1
    @Published private(set) var currentZoom: Double = 1
    @Published private(set) var exposureBias: Float = 0
    @Published private(set) var flashSupported = false
    @Published var flashOn = false
    @Published private(set) var depthAvailable = false
    @Published private(set) var processingCount = 0
    @Published private(set) var shutterCount = 0
    @Published private(set) var lastThumbnail: UIImage?
    @Published var lastError: String?

    /// 35mm-equivalent focal length of the 1× (main) camera on iPhone 17 Pro.
    static let mainFocalLength = 24.0

    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "film.camera.session")
    private let videoQueue = DispatchQueue(label: "film.camera.video", qos: .userInteractive)
    private let processingQueue = DispatchQueue(label: "film.camera.processing", qos: .userInitiated)

    private let videoOutput = AVCaptureVideoDataOutput()
    private let depthOutput = AVCaptureDepthDataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private var synchronizer: AVCaptureDataOutputSynchronizer?
    private var device: AVCaptureDevice?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var isConfigured = false
    private var zoomMultiplier: Double = 1          // displayed zoom = videoZoomFactor * multiplier
    private var maxDimensions = CMVideoDimensions(width: 0, height: 0)
    private var standardDimensions = CMVideoDimensions(width: 0, height: 0)

    // Live state shared with the render loop.
    private let frameLock = NSLock()
    private var _latestFrame: CIImage?
    private var _latestDepth: CIImage?
    private var _focusDisparity: Double?
    private var _focusPoint = CGPoint(x: 0.5, y: 0.5)   // portrait source, top-left normalized
    private var _snapFocus = false

    struct LiveFrame {
        let image: CIImage
        let depth: CIImage?
        let focusDisparity: Double?
    }

    var latest: LiveFrame? {
        frameLock.lock(); defer { frameLock.unlock() }
        guard let image = _latestFrame else { return nil }
        return LiveFrame(image: image, depth: _latestDepth, focusDisparity: _focusDisparity)
    }

    var focusDisparity: Double? {
        frameLock.lock(); defer { frameLock.unlock() }
        return _focusDisparity
    }

    private struct PendingCapture {
        let stock: FilmStock
        let options: RenderOptions
    }
    private let pendingLock = NSLock()
    private var pending: [Int64: PendingCapture] = [:]

    // MARK: - Lifecycle

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            sessionQueue.async { self.startSession() }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                if granted {
                    self.sessionQueue.async { self.startSession() }
                } else {
                    DispatchQueue.main.async { self.status = .unauthorized }
                }
            }
        default:
            status = .unauthorized
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func startSession() {
        if !isConfigured {
            guard configure() else {
                DispatchQueue.main.async { self.status = .failed }
                return
            }
            configureDepthFormat()
        }
        if !session.isRunning { session.startRunning() }
        DispatchQueue.main.async { self.status = .running }
    }

    private func configure() -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo

        let device = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        guard let device,
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return false }
        session.addInput(input)
        self.device = device

        guard session.canAddOutput(photoOutput) else { return false }
        session.addOutput(photoOutput)

        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(videoOutput) else { return false }
        session.addOutput(videoOutput)

        if let connection = videoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90   // portrait preview frames
        }

        // Live depth (dual-camera disparity) for the depth-of-field preview.
        if !device.activeFormat.supportedDepthDataFormats.isEmpty, session.canAddOutput(depthOutput) {
            session.addOutput(depthOutput)
            depthOutput.isFilteringEnabled = true
            depthOutput.alwaysDiscardsLateDepthData = true
            let sync = AVCaptureDataOutputSynchronizer(dataOutputs: [videoOutput, depthOutput])
            sync.setDelegate(self, queue: videoQueue)
            synchronizer = sync
        } else {
            videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        }

        // Photo quality: up to 48MP on iPhone 17 Pro, plus depth for lens blur.
        photoOutput.maxPhotoQualityPrioritization = .quality
        if photoOutput.isDepthDataDeliverySupported {
            photoOutput.isDepthDataDeliveryEnabled = true
        }
        let dims = device.activeFormat.supportedMaxPhotoDimensions
        if let largest = dims.max(by: { area($0) < area($1) }) {
            photoOutput.maxPhotoDimensions = largest
            maxDimensions = largest
            standardDimensions = dims.filter { area($0) <= 13_000_000 }.max(by: { area($0) < area($1) }) ?? largest
        }

        rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        zoomMultiplier = Double(device.displayVideoZoomFactorMultiplier)

        do {
            try device.lockForConfiguration()
            device.videoZoomFactor = min(max(CGFloat(1 / zoomMultiplier), device.minAvailableVideoZoomFactor),
                                         device.maxAvailableVideoZoomFactor)
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.unlockForConfiguration()
        } catch {}

        NotificationCenter.default.addObserver(self, selector: #selector(subjectAreaChanged),
                                               name: AVCaptureDevice.subjectAreaDidChangeNotification, object: device)

        let minDisplay = Double(device.minAvailableVideoZoomFactor) * zoomMultiplier
        let maxDisplay = min(Double(device.maxAvailableVideoZoomFactor) * zoomMultiplier, 10)
        let flash = photoOutput.supportedFlashModes.contains(.on)
        DispatchQueue.main.async {
            self.minZoom = minDisplay
            self.maxZoom = maxDisplay
            self.flashSupported = flash
        }
        isConfigured = true
        return true
    }

    private func configureDepthFormat() {
        guard synchronizer != nil, let device else { return }
        let disparityFormats = device.activeFormat.supportedDepthDataFormats.filter {
            let type = CMFormatDescriptionGetMediaSubType($0.formatDescription)
            return type == kCVPixelFormatType_DisparityFloat16 || type == kCVPixelFormatType_DisparityFloat32
        }
        guard let best = disparityFormats.max(by: {
            CMVideoFormatDescriptionGetDimensions($0.formatDescription).width
                < CMVideoFormatDescriptionGetDimensions($1.formatDescription).width
        }) else { return }
        do {
            try device.lockForConfiguration()
            device.activeDepthDataFormat = best
            device.unlockForConfiguration()
        } catch {}
    }

    private func area(_ d: CMVideoDimensions) -> Int { Int(d.width) * Int(d.height) }

    /// After a tap-to-focus, return to continuous AF when the scene changes.
    @objc private func subjectAreaChanged() {
        sessionQueue.async {
            guard let device = self.device else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5)
                    device.focusMode = .continuousAutoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5)
                }
                device.isSubjectAreaChangeMonitoringEnabled = false
                device.unlockForConfiguration()
            } catch {}
        }
        frameLock.lock()
        _focusPoint = CGPoint(x: 0.5, y: 0.5)
        frameLock.unlock()
    }

    // MARK: - Controls

    /// Sets the lens by 35mm-equivalent focal length (13mm ultra-wide … 200mm).
    func setFocalLength(_ mm: Double) {
        setZoom(mm / Self.mainFocalLength)
    }

    func setZoom(_ display: Double) {
        currentZoom = display
        sessionQueue.async {
            guard let device = self.device else { return }
            let factor = CGFloat(display / self.zoomMultiplier)
            let clamped = min(max(factor, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
            do {
                try device.lockForConfiguration()
                device.ramp(toVideoZoomFactor: clamped, withRate: 16)
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func setExposureBias(_ bias: Float) {
        exposureBias = bias
        sessionQueue.async {
            guard let device = self.device else { return }
            let value = min(max(bias, device.minExposureTargetBias), device.maxExposureTargetBias)
            do {
                try device.lockForConfiguration()
                device.setExposureTargetBias(value, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {}
        }
    }

    /// `point` is normalized (0...1, top-left) in the portrait source frame.
    /// Sets autofocus/exposure and the depth-of-field focal plane.
    func focus(at point: CGPoint) {
        frameLock.lock()
        _focusPoint = point
        _snapFocus = true          // jump to the new plane on the next depth frame
        frameLock.unlock()

        let poi = CGPoint(x: point.y, y: 1 - point.x)   // portrait → sensor (landscape) coordinates
        sessionQueue.async {
            guard let device = self.device else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = poi
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = poi
                    device.exposureMode = .continuousAutoExposure
                }
                device.isSubjectAreaChangeMonitoringEnabled = true
                device.unlockForConfiguration()
            } catch {}
        }
    }

    // MARK: - Capture

    func capture(stock: FilmStock, options: RenderOptions, highResolution: Bool) {
        let flash = flashOn
        sessionQueue.async {
            guard self.session.isRunning else { return }
            let settings: AVCapturePhotoSettings
            if self.photoOutput.availablePhotoCodecTypes.contains(.hevc) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            } else {
                settings = AVCapturePhotoSettings()
            }

            // Depth is only needed when the lens blur uses it; 48MP + depth is kept apart.
            let wantsDepth = options.depthOfField && self.photoOutput.isDepthDataDeliveryEnabled && !highResolution
            if wantsDepth {
                settings.isDepthDataDeliveryEnabled = true
                settings.embedsDepthDataInPhoto = true
            }
            if self.maxDimensions.width > 0 {
                settings.maxPhotoDimensions = (highResolution && !wantsDepth) ? self.maxDimensions : self.standardDimensions
            }
            settings.photoQualityPrioritization = .quality
            if flash, self.photoOutput.supportedFlashModes.contains(.on) {
                settings.flashMode = .on
            }
            if let connection = self.photoOutput.connection(with: .video), let rc = self.rotationCoordinator {
                let angle = rc.videoRotationAngleForHorizonLevelCapture
                if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
            }

            self.pendingLock.lock()
            self.pending[settings.uniqueID] = PendingCapture(stock: stock, options: options)
            self.pendingLock.unlock()

            DispatchQueue.main.async { self.processingCount += 1 }
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    private func takePending(_ id: Int64) -> PendingCapture? {
        pendingLock.lock(); defer { pendingLock.unlock() }
        return pending.removeValue(forKey: id)
    }

    private func finishProcessing(error: String? = nil) {
        DispatchQueue.main.async {
            self.processingCount = max(0, self.processingCount - 1)
            if let error { self.lastError = error }
        }
    }

    // MARK: - Frames

    private func storeFrame(_ buffer: CVPixelBuffer) {
        let image = CIImage(cvPixelBuffer: buffer)
        frameLock.lock()
        _latestFrame = image
        frameLock.unlock()
    }

    private func storeDepth(_ depthData: AVDepthData) {
        let disparity = depthData.depthDataType == kCVPixelFormatType_DisparityFloat32
            ? depthData
            : depthData.converting(toDepthDataType: kCVPixelFormatType_DisparityFloat32)
        let map = disparity.depthDataMap
        // Depth arrives in sensor (landscape) orientation; the preview is portrait.
        let image = CIImage(cvPixelBuffer: map).oriented(.right)

        frameLock.lock()
        let point = _focusPoint
        let previous = _snapFocus ? nil : _focusDisparity
        frameLock.unlock()

        let sampled = Self.sampleDisparity(map, portraitPoint: point)
        var focus = previous
        if let sampled {
            // Smooth so the focal plane doesn't flicker.
            focus = previous.map { $0 * 0.6 + sampled * 0.4 } ?? sampled
        }

        frameLock.lock()
        _latestDepth = image
        _focusDisparity = focus
        if sampled != nil { _snapFocus = false }
        frameLock.unlock()

        if !depthAvailable {
            DispatchQueue.main.async { self.depthAvailable = true }
        }
    }

    /// Mean disparity in a 5×5 patch around a portrait-normalized point.
    private static func sampleDisparity(_ map: CVPixelBuffer, portraitPoint p: CGPoint) -> Double? {
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        let w = CVPixelBufferGetWidth(map)
        let h = CVPixelBufferGetHeight(map)
        let rowBytes = CVPixelBufferGetBytesPerRow(map)
        let sx = Int(p.y * CGFloat(w))
        let sy = Int((1 - p.x) * CGFloat(h))
        var sum: Float = 0
        var count = 0
        for dy in -2...2 {
            for dx in -2...2 {
                let x = min(max(sx + dx, 0), w - 1)
                let y = min(max(sy + dy, 0), h - 1)
                let v = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float32.self)[x]
                if v.isFinite && v > 0 {
                    sum += v
                    count += 1
                }
            }
        }
        return count > 0 ? Double(sum / Float(count)) : nil
    }
}

// MARK: - Live frames

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        storeFrame(buffer)
    }
}

extension CameraManager: AVCaptureDataOutputSynchronizerDelegate {
    func dataOutputSynchronizer(_ synchronizer: AVCaptureDataOutputSynchronizer,
                                didOutput collection: AVCaptureSynchronizedDataCollection) {
        if let video = collection.synchronizedData(for: videoOutput) as? AVCaptureSynchronizedSampleBufferData,
           !video.sampleBufferWasDropped,
           let buffer = CMSampleBufferGetImageBuffer(video.sampleBuffer) {
            storeFrame(buffer)
        }
        if let depth = collection.synchronizedData(for: depthOutput) as? AVCaptureSynchronizedDepthData,
           !depth.depthDataWasDropped {
            storeDepth(depth.depthData)
        }
    }
}

// MARK: - Stills

extension CameraManager: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        DispatchQueue.main.async { self.shutterCount += 1 }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard let job = takePending(photo.resolvedSettings.uniqueID) else { return }
        if let error {
            finishProcessing(error: error.localizedDescription)
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            finishProcessing(error: "อ่านข้อมูลรูปไม่ได้")
            return
        }

        processingQueue.async {
            let renderer = FilmRenderer.shared
            guard let source = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
                self.finishProcessing(error: "ถอดรหัสรูปไม่ได้")
                return
            }
            let depth = job.options.depthOfField ? renderer.disparity(from: data) : nil
            let rendered = renderer.render(source, stock: job.stock, options: job.options,
                                           depth: depth, seed: Int.random(in: 0..<100_000))
            guard let output = renderer.exportData(rendered, sourceProperties: source.properties) else {
                self.finishProcessing(error: "แปลงไฟล์รูปไม่สำเร็จ")
                return
            }
            let thumb = renderer.uiImage(renderer.downscale(rendered, maxSide: 240))

            PhotoSaver.save(output) { result in
                if let thumb { self.lastThumbnail = thumb }
                if case .failure(let err) = result {
                    self.finishProcessing(error: err.localizedDescription)
                } else {
                    self.finishProcessing()
                }
            }
        }
    }
}
