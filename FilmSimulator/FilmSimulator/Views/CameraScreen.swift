import SwiftUI

struct CameraScreen: View {
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var camera = CameraManager()
    @Environment(\.scenePhase) private var scenePhase

    enum Panel { case none, exposure, aperture }
    enum StripMode: String, CaseIterable { case camera = "กล้อง", film = "ฟิล์ม" }

    @State private var showSettings = false
    @State private var showEditor = false
    @State private var panel: Panel = .none
    @State private var stripMode: StripMode = .camera
    @State private var focusPoint: CGPoint?
    @State private var shutterFlash = false

    /// Portrait preview frames are 3:4.
    private let sourceShape = CGSize(width: 3000, height: 4000)

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                viewfinder
                    .frame(maxHeight: .infinity)
                caption
                stripPicker
                bottomBar
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .onAppear { camera.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !showEditor { camera.start() } else if phase == .background { camera.stop() }
        }
        .onChange(of: showEditor) { _, open in
            open ? camera.stop() : camera.start()
        }
        .onChange(of: camera.status) { _, status in
            if status == .running { camera.setFocalLength(settings.focalLength) }
        }
        .onChange(of: settings.focalLength) { _, mm in
            camera.setFocalLength(mm)
        }
        .onChange(of: camera.shutterCount) { _, _ in
            withAnimation(.linear(duration: 0.04)) { shutterFlash = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                withAnimation(.easeOut(duration: 0.25)) { shutterFlash = false }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheet()
                .environmentObject(settings)
                .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: $showEditor) {
            EditorScreen()
                .environmentObject(settings)
        }
        .alert("เกิดข้อผิดพลาด", isPresented: Binding(
            get: { camera.lastError != nil },
            set: { if !$0 { camera.lastError = nil } }
        )) {
            Button("ตกลง", role: .cancel) {}
        } message: {
            Text(camera.lastError ?? "")
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            if camera.flashSupported {
                CircleButton(systemName: camera.flashOn ? "bolt.fill" : "bolt.slash.fill",
                             tint: camera.flashOn ? .yellow : .white) {
                    camera.flashOn.toggle()
                }
            } else {
                Color.clear.frame(width: 40, height: 40)
            }

            Spacer()

            PillButton(text: String(format: "%+.1f", camera.exposureBias),
                       systemName: "plusminus.circle",
                       active: panel == .exposure,
                       highlighted: camera.exposureBias != 0) {
                withAnimation(.snappy) { panel = panel == .exposure ? .none : .exposure }
            }

            PillButton(text: fStop(settings.aperture),
                       systemName: "camera.aperture",
                       active: panel == .aperture,
                       highlighted: false) {
                withAnimation(.snappy) { panel = panel == .aperture ? .none : .aperture }
            }

            Spacer()

            CircleButton(systemName: "slider.horizontal.3") { showSettings = true }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    // MARK: - Viewfinder

    private var viewfinder: some View {
        let cam = settings.cameraBody
        return GeometryReader { geo in
            ZStack {
                switch camera.status {
                case .unauthorized:
                    permissionMessage
                case .failed:
                    Text("เปิดกล้องไม่ได้").foregroundStyle(.secondary)
                default:
                    FilmPreviewView(camera: camera, settings: settings)
                }

                if settings.showGrid { GridOverlay() }

                if let p = focusPoint {
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(.yellow, lineWidth: 1.5)
                        .frame(width: 70, height: 70)
                        .position(p)
                        .transition(.opacity)
                }

                Color.black.opacity(shutterFlash ? 0.85 : 0).allowsHitTesting(false)

                VStack(spacing: 8) {
                    switch panel {
                    case .exposure:
                        ExposureSlider(value: Binding(
                            get: { Double(camera.exposureBias) },
                            set: { camera.setExposureBias(Float($0)) }
                        ))
                        .transition(.move(edge: .top).combined(with: .opacity))
                    case .aperture:
                        ApertureControl(stops: cam.availableApertures, aperture: $settings.aperture)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    case .none:
                        EmptyView()
                    }

                    HStack {
                        if settings.depthEffect {
                            Badge(text: camera.depthAvailable ? "DEPTH" : "LENS",
                                  systemName: camera.depthAvailable ? "cube.transparent" : "circle.dashed")
                        }
                        Spacer()
                        if camera.processingCount > 0 {
                            HStack(spacing: 6) {
                                ProgressView().tint(.white).controlSize(.mini)
                                Text("กำลังล้างฟิล์ม…").font(.caption2)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.black.opacity(0.5), in: Capsule())
                        }
                    }
                    Spacer()
                    FocalChips(options: focalOptions, current: settings.focalLength,
                               bodyFocal: cam.focalLength) { mm in
                        settings.focalLength = mm
                    }
                }
                .padding(10)
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                handleTap(location, in: geo.size)
            }
        }
        .aspectRatio(cam.outputAspect(for: sourceShape), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .padding(.horizontal, 4)
        .animation(.snappy, value: settings.bodyID)
    }

    /// Native lenses plus the body's own focal length, limited to what the phone can reach.
    private var focalOptions: [Double] {
        let main = CameraManager.mainFocalLength
        let lo = camera.minZoom * main - 0.5
        let hi = camera.maxZoom * main + 0.5
        let candidates = [13, 24, 35, 50, 100, settings.cameraBody.focalLength]
        return Array(Set(candidates.filter { $0 >= lo && $0 <= hi })).sorted()
    }

    private func handleTap(_ location: CGPoint, in size: CGSize) {
        guard camera.status == .running, size.width > 0, size.height > 0 else { return }
        let normalized = CGPoint(x: location.x / size.width, y: location.y / size.height)
        guard let source = settings.cameraBody.sourcePoint(forOutput: normalized, sourceSize: sourceShape) else { return }
        camera.focus(at: source)
        withAnimation(.easeOut(duration: 0.15)) { focusPoint = location }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            withAnimation(.easeIn(duration: 0.3)) {
                if focusPoint == location { focusPoint = nil }
            }
        }
    }

    private var permissionMessage: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.fill").font(.largeTitle)
            Text("ต้องอนุญาตให้ใช้กล้อง").font(.headline)
            Button("เปิดการตั้งค่า") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .foregroundStyle(.white)
    }

    // MARK: - Bottom

    private var caption: some View {
        let cam = settings.cameraBody
        let stock = settings.stock
        return VStack(spacing: 2) {
            Text("\(cam.name) · \(Int(settings.focalLength))mm \(fStop(settings.aperture))  —  \(stock.name)")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Text(stripMode == .camera ? cam.blurb : stock.blurb)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var stripPicker: some View {
        VStack(spacing: 4) {
            Picker("", selection: $stripMode) {
                ForEach(StripMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 180)
            .padding(.top, 6)

            Group {
                if stripMode == .camera {
                    BodyStrip(selection: settings.bodyID) { id in
                        settings.selectBody(id)
                        panel = .none
                    }
                } else {
                    FilmStrip(selection: $settings.stockID)
                }
            }
            .frame(height: 96)
        }
    }

    private var bottomBar: some View {
        HStack {
            Button {
                if let url = URL(string: "photos-redirect://") { UIApplication.shared.open(url) }
            } label: {
                Group {
                    if let thumb = camera.lastThumbnail {
                        Image(uiImage: thumb).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo.on.rectangle").font(.title3).foregroundStyle(.white.opacity(0.7))
                    }
                }
                .frame(width: 52, height: 52)
                .background(.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(.white.opacity(0.3), lineWidth: 1))
            }

            Spacer()

            VStack(spacing: 4) {
                ShutterButton(enabled: camera.status == .running) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    let options = settings.renderOptions(focusDisparity: camera.focusDisparity)
                    camera.capture(stock: settings.stock, options: options,
                                   highResolution: settings.highResolution)
                    settings.advanceFrame()
                }
                Text("\(settings.frameNumber)/36")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
            }

            Spacer()

            Button { showEditor = true } label: {
                VStack(spacing: 3) {
                    Image(systemName: "photo.badge.plus").font(.title3)
                    Text("แต่งรูป").font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

// MARK: - Components

struct CircleButton: View {
    let systemName: String
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(.white.opacity(0.12), in: Circle())
        }
    }
}

struct PillButton: View {
    let text: String
    let systemName: String
    let active: Bool
    let highlighted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(text, systemImage: systemName)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.white.opacity(active ? 0.25 : 0.12), in: Capsule())
        }
        .foregroundStyle(highlighted ? Color.yellow : Color.white)
    }
}

struct Badge: View {
    let text: String
    let systemName: String

    var body: some View {
        Label(text, systemImage: systemName)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(.black.opacity(0.45), in: Capsule())
    }
}

struct ShutterButton: View {
    let enabled: Bool
    let action: () -> Void
    @State private var pressed = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().stroke(.white, lineWidth: 4).frame(width: 72, height: 72)
                Circle().fill(.white).frame(width: 58, height: 58)
                    .scaleEffect(pressed ? 0.88 : 1)
            }
        }
        .buttonStyle(PressStyle(pressed: $pressed))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel("ถ่ายรูป")
    }

    private struct PressStyle: ButtonStyle {
        @Binding var pressed: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .onChange(of: configuration.isPressed) { _, value in
                    withAnimation(.easeOut(duration: 0.1)) { pressed = value }
                }
        }
    }
}

struct ExposureSlider: View {
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.min").font(.caption)
            Slider(value: $value, in: -2...2, step: 0.1)
                .tint(.yellow)
            Image(systemName: "sun.max.fill").font(.caption)
            Button("0") { value = 0 }
                .font(.caption.bold())
                .frame(width: 26, height: 26)
                .background(.white.opacity(0.15), in: Circle())
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.black.opacity(0.45), in: Capsule())
    }
}

struct GridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            Path { p in
                for i in 1...2 {
                    let x = geo.size.width * CGFloat(i) / 3
                    let y = geo.size.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: geo.size.height))
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: geo.size.width, y: y))
                }
            }
            .stroke(.white.opacity(0.3), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}
