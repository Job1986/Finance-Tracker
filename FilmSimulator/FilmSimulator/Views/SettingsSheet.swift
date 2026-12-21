import SwiftUI

struct SettingsSheet: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("ลุคฟิล์ม") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("ความแรงของฟิล์ม")
                            Spacer()
                            Text("\(Int(settings.intensity * 100))%").foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $settings.intensity, in: 0...1)
                    }
                    VStack(alignment: .leading) {
                        HStack {
                            Text("ปริมาณเกรน")
                            Spacer()
                            Text(String(format: "%.1f×", settings.grainScale)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $settings.grainScale, in: 0...2, step: 0.1)
                    }
                    Toggle("พิมพ์วันที่แบบกล้องฟิล์ม", isOn: $settings.dateStamp)
                }

                Section {
                    Toggle("ระยะชัดตามเลนส์ (หลังเบลอ)", isOn: $settings.depthEffect)
                } header: {
                    Text("เลนส์")
                } footer: {
                    Text("ใช้ข้อมูลความลึกจากกล้องคู่ของ iPhone: เลนส์ยาวขึ้นและรูรับแสงกว้างขึ้น (f เลขน้อย) หลังยิ่งละลาย แตะจอเพื่อเลือกจุดชัด ถ้าไม่มีข้อมูลความลึกจะใช้การเบลอขอบภาพแทน")
                }

                Section {
                    Toggle("ความละเอียดสูงสุด (48MP)", isOn: $settings.highResolution)
                    Toggle("เส้นกริด", isOn: $settings.showGrid)
                } header: {
                    Text("กล้อง")
                } footer: {
                    Text("48MP ไฟล์ใหญ่และประมวลผลนานขึ้น และจะไม่ได้ข้อมูลความลึก (ระยะชัดจะใช้แบบเบลอขอบแทน) ค่าปกติคือ 12MP")
                }

                Section("กล้องทั้งหมด") {
                    ForEach(CameraBody.all) { cam in
                        Button {
                            settings.selectBody(cam.id)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: cam.icon)
                                    .frame(width: 26)
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(cam.name) · \(cam.format) · \(Int(cam.focalLength))mm \(fStop(cam.maxAperture))")
                                        .foregroundStyle(.primary)
                                    Text(cam.blurb).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if cam.id == settings.bodyID {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                }

                Section("ฟิล์มทั้งหมด") {
                    ForEach(FilmStock.all) { stock in
                        Button {
                            settings.stockID = stock.id
                        } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(stock.canisterColor)
                                    .frame(width: 26, height: 30)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(stock.name) · ISO \(stock.iso)").foregroundStyle(.primary)
                                    Text(stock.blurb).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if stock.id == settings.stockID {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("ตั้งค่า")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("เสร็จ") { dismiss() }.bold()
                }
            }
        }
    }
}
