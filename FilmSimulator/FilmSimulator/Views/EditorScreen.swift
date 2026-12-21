import CoreImage
import PhotosUI
import SwiftUI

/// Apply a camera body + film stock to an existing photo from the library.
/// Portrait-mode photos carry a depth map, so the lens blur is real there.
struct EditorScreen: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    enum StripMode: String, CaseIterable { case camera = "กล้อง", film = "ฟิล์ม" }

    @State private var pickerItem: PhotosPickerItem?
    @State private var photo: LoadedPhoto?
    @State private var isLoading = false
    @State private var bodyID = CameraBody.all[0].id
    @State private var stockID = CameraBody.all[0].suggestedStock
    @State private var aperture = CameraBody.all[0].defaultAperture
    @State private var intensity: Double = 1
    @State private var focusPoint = CGPoint(x: 0.5, y: 0.5)   // source, top-left normalized
    @State private var focusDisparity: Double?
    @State private var stripMode: StripMode = .camera
    @State private var preview: UIImage?
    @State private var showOriginal = false
    @State private var isSaving = false
    @State private var toast: String?
    @State private var seed = Int.random(in: 0..<100_000)
    @State private var didLoadDefaults = false

    struct LoadedPhoto {
        let id = UUID()
        let full: CIImage
        let proxy: CIImage
        let fullDepth: CIImage?
        let original: UIImage?
        let date: Date
    }

    private struct RenderKey: Equatable {
        let photoID: UUID?
        let bodyID: String
        let stockID: String
        let aperture: Double
        let intensity: Double
        let grain: Double
        let dateStamp: Bool
        let depthEffect: Bool
        let focusDisparity: Double?
        let seed: Int
    }

    private var renderKey: RenderKey {
        RenderKey(photoID: photo?.id, bodyID: bodyID, stockID: stockID, aperture: aperture,
                  intensity: intensity, grain: settings.grainScale, dateStamp: settings.dateStamp,
                  depthEffect: settings.depthEffect, focusDisparity: focusDisparity, seed: seed)
    }

    private var cameraBody: CameraBody { CameraBody.byID(bodyID) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                imageArea
                if photo != nil { controls }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("แต่งรูปจากคลัง")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("ปิด") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Image(systemName: "photo.on.rectangle.angled")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving { ProgressView() } else { Text("บันทึก").bold() }
                    }
                    .disabled(photo == nil || isSaving)
                }
            }
            .overlay(alignment: .top) {
                if let toast {
                    Text(toast)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard !didLoadDefaults else { return }
            didLoadDefaults = true
            bodyID = settings.bodyID
            stockID = settings.stockID
            aperture = settings.aperture
        }
        .onChange(of: pickerItem) { _, item in
            Task { await load(item) }
        }
        .task(id: renderKey) {
            await renderPreview()
        }
    }

    // MARK: - Subviews

    @ViewBuilder
    private var imageArea: some View {
        ZStack {
            if let image = showOriginal ? photo?.original : (preview ?? photo?.original) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        GeometryReader { geo in
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture(coordinateSpace: .local) { location in
                                    setFocus(CGPoint(x: location.x / geo.size.width,
                                                     y: location.y / geo.size.height))
                                }
                                .onLongPressGesture(minimumDuration: 0.25, maximumDistance: 30) {
                                } onPressingChanged: { pressing in
                                    showOriginal = pressing
                                }
                        }
                    }
                VStack {
                    HStack {
                        if showOriginal {
                            tag("ต้นฉบับ")
                        } else if settings.depthEffect {
                            tag(photo?.fullDepth != nil ? "DEPTH · แตะเพื่อเลือกจุดชัด" : "ไม่มีข้อมูลความลึก")
                        }
                    }
                    Spacer()
                }
                .padding(8)
                .allowsHitTesting(false)
            } else if isLoading {
                ProgressView("กำลังโหลด…")
            } else {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    VStack(spacing: 12) {
                        Image(systemName: "photo.badge.plus").font(.system(size: 44))
                        Text("เลือกรูปจากคลังภาพ").font(.headline)
                        Text("รูปโหมด Portrait จะได้ระยะชัดจริงจากข้อมูลความลึก\nกดค้างที่รูปเพื่อเทียบต้นฉบับ")
                            .font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.caption2.bold())
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.black.opacity(0.6), in: Capsule())
    }

    private var controls: some View {
        VStack(spacing: 8) {
            Picker("", selection: $stripMode) {
                ForEach(StripMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 180)

            Group {
                if stripMode == .camera {
                    BodyStrip(selection: bodyID) { id in
                        let cam = CameraBody.byID(id)
                        bodyID = cam.id
                        aperture = cam.defaultAperture
                        stockID = cam.suggestedStock
                    }
                } else {
                    FilmStrip(selection: $stockID)
                }
            }
            .frame(height: 96)

            ApertureControl(stops: cameraBody.availableApertures, aperture: $aperture)
                .padding(.horizontal, 16)

            HStack(spacing: 12) {
                Text("ความแรง").font(.caption)
                Slider(value: $intensity, in: 0...1)
                Text("\(Int(intensity * 100))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 40, alignment: .trailing)
            }
            .padding(.horizontal, 20)

            HStack(spacing: 16) {
                Toggle(isOn: $settings.dateStamp) {
                    Label("พิมพ์วันที่", systemImage: "calendar")
                }
                .toggleStyle(.button)
                Toggle(isOn: $settings.depthEffect) {
                    Label("ระยะชัด", systemImage: "camera.aperture")
                }
                .toggleStyle(.button)
                Button {
                    seed = Int.random(in: 0..<100_000)
                } label: {
                    Label("สุ่มเกรน", systemImage: "dice")
                }
            }
            .font(.caption)
            .padding(.bottom, 8)
        }
        .foregroundStyle(.white)
    }

    // MARK: - Work

    private func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        isLoading = true
        defer { isLoading = false }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            showToast("โหลดรูปไม่สำเร็จ")
            return
        }
        let loaded = await Task.detached(priority: .userInitiated) { () -> LoadedPhoto? in
            guard let full = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
            let renderer = FilmRenderer.shared
            let proxy = renderer.downscale(full, maxSide: 1800)
            return LoadedPhoto(full: full, proxy: proxy,
                               fullDepth: renderer.disparity(from: data),
                               original: renderer.uiImage(proxy),
                               date: Self.captureDate(full.properties) ?? Date())
        }.value
        guard let loaded else {
            showToast("ไฟล์รูปนี้ไม่รองรับ")
            return
        }
        preview = nil
        photo = loaded
        focusPoint = CGPoint(x: 0.5, y: 0.5)
        focusDisparity = loaded.fullDepth.flatMap { FilmRenderer.shared.sample($0, at: focusPoint) }
    }

    /// `p` is a tap on the displayed print (normalized). Maps through the border/crop.
    private func setFocus(_ p: CGPoint) {
        guard let photo, let depth = photo.fullDepth, settings.depthEffect else { return }
        guard let source = cameraBody.sourcePoint(forOutput: p, sourceSize: photo.proxy.extent.size) else { return }
        focusPoint = source
        if let d = FilmRenderer.shared.sample(depth, at: source) {
            UISelectionFeedbackGenerator().selectionChanged()
            focusDisparity = d
        }
    }

    private func renderPreview() async {
        guard let photo else { return }
        try? await Task.sleep(for: .milliseconds(40))   // debounce slider drags
        guard !Task.isCancelled else { return }
        let stock = FilmStock.byID(stockID)
        let options = currentOptions(for: photo)
        let seed = self.seed
        let image = await Task.detached(priority: .userInitiated) {
            let renderer = FilmRenderer.shared
            return renderer.uiImage(renderer.render(photo.proxy, stock: stock, options: options,
                                                    depth: photo.fullDepth, seed: seed))
        }.value
        guard !Task.isCancelled else { return }
        preview = image
    }

    private func save() async {
        guard let photo else { return }
        isSaving = true
        defer { isSaving = false }
        let stock = FilmStock.byID(stockID)
        let options = currentOptions(for: photo)
        let seed = self.seed
        let data = await Task.detached(priority: .userInitiated) {
            let renderer = FilmRenderer.shared
            let rendered = renderer.render(photo.full, stock: stock, options: options,
                                           depth: photo.fullDepth, seed: seed)
            return renderer.exportData(rendered, sourceProperties: photo.full.properties)
        }.value
        guard let data else {
            showToast("แปลงไฟล์ไม่สำเร็จ")
            return
        }
        do {
            try await PhotoSaver.save(data)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast("บันทึกลงคลังภาพแล้ว ✓")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func currentOptions(for photo: LoadedPhoto) -> RenderOptions {
        let cam = cameraBody
        return RenderOptions(intensity: intensity, grainScale: settings.grainScale,
                             dateStamp: settings.dateStamp, date: photo.date,
                             body: cam, aperture: aperture, focalLength: cam.focalLength,
                             depthOfField: settings.depthEffect,
                             focusDisparity: photo.fullDepth == nil ? nil : focusDisparity,
                             leakSeed: seed, frameNumber: settings.frameNumber)
    }

    private func showToast(_ message: String) {
        withAnimation { toast = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            withAnimation { if toast == message { toast = nil } }
        }
    }

    nonisolated private static func captureDate(_ properties: [String: Any]) -> Date? {
        guard let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let raw = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String else { return nil }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: raw)
    }
}
