import SwiftUI

// MARK: - Film

/// Horizontal row of film canisters to pick a stock.
struct FilmStrip: View {
    @Binding var selection: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(FilmStock.all) { stock in
                        FilmCanister(stock: stock, selected: stock.id == selection)
                            .id(stock.id)
                            .onTapGesture {
                                guard stock.id != selection else { return }
                                UISelectionFeedbackGenerator().selectionChanged()
                                withAnimation(.snappy(duration: 0.25)) {
                                    selection = stock.id
                                    proxy.scrollTo(stock.id, anchor: .center)
                                }
                            }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
            .onAppear { proxy.scrollTo(selection, anchor: .center) }
            .onChange(of: selection) { _, id in
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }
}

struct FilmCanister: View {
    let stock: FilmStock
    let selected: Bool

    var body: some View {
        let label: Color = stock.canisterIsLight ? .black : .white
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(stock.canisterColor.gradient)
                VStack(spacing: 2) {
                    Text("\(stock.iso)")
                        .font(.system(size: 17, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                    Text(stock.kind == .mono ? "B&W" : stock.kind == .cine ? "CINE" : "ISO")
                        .font(.system(size: 8, weight: .bold))
                        .opacity(0.8)
                }
                .foregroundStyle(label)
                VStack {
                    Rectangle().fill(label.opacity(0.25)).frame(height: 3)
                    Spacer()
                    Rectangle().fill(label.opacity(0.25)).frame(height: 3)
                }
                .padding(.vertical, 6)
            }
            .frame(width: 58, height: 64)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(selected ? Color.accentColor : Color.white.opacity(0.12), lineWidth: selected ? 2.5 : 1)
            )
            .scaleEffect(selected ? 1.06 : 1)

            Text(stock.name)
                .font(.system(size: 10, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.6))
                .lineLimit(1)
                .frame(width: 70)
        }
        .contentShape(Rectangle())
        .accessibilityLabel("\(stock.name), ISO \(stock.iso)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Camera bodies

struct BodyStrip: View {
    let selection: String
    let onSelect: (String) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(CameraBody.all) { cam in
                        BodyCard(camera: cam, selected: cam.id == selection)
                            .id(cam.id)
                            .onTapGesture {
                                guard cam.id != selection else { return }
                                UISelectionFeedbackGenerator().selectionChanged()
                                withAnimation(.snappy(duration: 0.25)) {
                                    onSelect(cam.id)
                                    proxy.scrollTo(cam.id, anchor: .center)
                                }
                            }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
            .onAppear { proxy.scrollTo(selection, anchor: .center) }
        }
    }
}

struct BodyCard: View {
    let camera: CameraBody
    let selected: Bool

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.1)],
                                         startPoint: .top, endPoint: .bottom))
                VStack(spacing: 4) {
                    Image(systemName: camera.icon)
                        .font(.system(size: 20, weight: .medium))
                    Text(camera.format)
                        .font(.system(size: 8, weight: .bold))
                        .opacity(0.75)
                }
                .foregroundStyle(selected ? Color.accentColor : Color.white)
            }
            .frame(width: 58, height: 64)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(selected ? Color.accentColor : Color.white.opacity(0.12), lineWidth: selected ? 2.5 : 1)
            )
            .scaleEffect(selected ? 1.06 : 1)

            Text(camera.name)
                .font(.system(size: 10, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.6))
                .lineLimit(1)
                .frame(width: 72)
        }
        .contentShape(Rectangle())
        .accessibilityLabel("\(camera.name), \(Int(camera.focalLength))mm")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Lens controls

/// f-stop selector limited to what the body's lens can open to.
struct ApertureControl: View {
    let stops: [Double]
    @Binding var aperture: Double

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "camera.aperture").font(.caption)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(stops, id: \.self) { stop in
                        let selected = abs(stop - aperture) < 0.01
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            aperture = stop
                        } label: {
                            Text(fStop(stop))
                                .font(.system(size: 12, weight: selected ? .bold : .medium).monospacedDigit())
                                .foregroundStyle(selected ? Color.yellow : Color.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(selected ? 0.18 : 0), in: Capsule())
                        }
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.black.opacity(0.45), in: Capsule())
    }
}

func fStop(_ value: Double) -> String {
    value == value.rounded() ? String(format: "f/%.0f", value) : String(format: "f/%.1f", value)
}

/// Focal-length chips in 35mm-equivalent millimetres.
struct FocalChips: View {
    let options: [Double]
    let current: Double
    let bodyFocal: Double
    let onSelect: (Double) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.self) { mm in
                let selected = abs(current - mm) < 0.5
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onSelect(mm)
                } label: {
                    VStack(spacing: 0) {
                        Text("\(Int(mm))")
                            .font(.system(size: selected ? 12 : 11, weight: .bold).monospacedDigit())
                        if abs(mm - bodyFocal) < 0.5 {
                            Circle().frame(width: 3, height: 3)
                        }
                    }
                    .foregroundStyle(selected ? Color.yellow : Color.white)
                    .frame(width: 36, height: 36)
                    .background(.black.opacity(selected ? 0.6 : 0.35), in: Circle())
                }
            }
        }
        .padding(4)
        .background(.black.opacity(0.25), in: Capsule())
    }
}
