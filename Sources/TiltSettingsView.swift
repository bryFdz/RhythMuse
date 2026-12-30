import SwiftUI

// Every parallax value, adjustable with a live preview on top.
struct TiltSettingsView: View {
    @EnvironmentObject var player: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("playerStyle") private var style = 0
    @AppStorage("tilt") private var enabled = true
    @State private var group = TiltGroup.full
    @State private var revision = 0
    @State private var notice = ""

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                BackButton()
                Text(tr("Efecto 3D")).font(.inter(24, .heavy))
                Spacer()
            }
            preview.id(group)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    if reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled {
                        Text(tr("El efecto está detenido por Reducir movimiento o el modo de bajo consumo."))
                            .font(.inter(12, .semibold))
                            .foregroundStyle(.yellow)
                    }
                    Picker("", selection: $group) {
                        ForEach(TiltGroup.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    ForEach(TiltLayer.allCases, id: \.self) { layer in
                        LayerCard(layer: layer, group: group).id(layer.key(group, "card"))
                    }
                    Card {
                        VStack(spacing: 12) {
                            SettingSlider(title: tr("Sensibilidad"), setting: TiltSettings.sensitivity, range: 0.5...6)
                            SettingSlider(title: tr("Suavidad"), setting: TiltSettings.smoothness, range: 0...1)
                            SettingSlider(title: tr("Tiempo de recentrado (s)"), setting: TiltSettings.recenter, range: 0.5...10)
                            SettingSlider(title: tr("Umbral mínimo"), setting: TiltSettings.threshold, range: 0...2.5)
                            SettingSlider(title: tr("Inclinación 3D de la portada"), setting: TiltSettings.rotation, range: 0...10)
                            SettingSlider(title: tr("Reflejo de luz"), setting: TiltSettings.glint, range: 0...0.5)
                        }
                    }
                    Card {
                        VStack(alignment: .leading, spacing: 14) {
                            Button(tr("Restablecer valores")) {
                                TiltSettings.reset()
                                revision += 1
                            }
                            Button(tr("Copiar mis valores")) {
                                UIPasteboard.general.string = TiltSettings.summary
                                notice = tr("Valores copiados")
                            }
                            if !notice.isEmpty { Text(notice).foregroundStyle(Theme.dim) }
                        }
                        .font(.inter(15, .semibold))
                        .buttonStyle(TextPressStyle())
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .id(revision)       // rebuilds the sliders after a reset
                .padding(.bottom, 170)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .background(Theme.background)
        .onAppear { group = style == 1 || style == 2 ? .square : .full }
    }

    private var preview: some View {
        ZStack {
            LinearGradient(colors: [.indigo, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                .tilt(.background, enabled ? group : nil)
            VStack(spacing: 10) {
                cover
                    .frame(width: 110, height: 110)
                    .overlay(Glint(active: true))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .tilt(.cover, enabled ? group : nil)
                VStack(spacing: 6) {
                    Text(player.current?.title ?? "RhythMuse").font(.inter(14, .bold)).lineLimit(1)
                    HStack(spacing: 24) {
                        Image(systemName: "backward.fill")
                        Image(systemName: "play.fill")
                        Image(systemName: "forward.fill")
                    }
                }
                .tilt(.controls, enabled ? group : nil)
            }
            .padding(12)
        }
        .frame(height: 210)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    @ViewBuilder private var cover: some View {
        if let track = player.current {
            CoverImage(id: track.id, iconSize: 40)
        } else {
            ZStack {
                Theme.card
                Image(systemName: "music.note").font(.system(size: 40))
            }
        }
    }
}

private struct LayerCard: View {
    let layer: TiltLayer
    let group: TiltGroup
    @AppStorage private var on: Bool
    @AppStorage private var distance: Double
    @AppStorage private var follows: Bool

    init(layer: TiltLayer, group: TiltGroup) {
        self.layer = layer
        self.group = group
        _on = AppStorage(wrappedValue: true, layer.key(group, "on"))
        _distance = AppStorage(wrappedValue: layer.amount(group), layer.key(group, "amount"))
        _follows = AppStorage(wrappedValue: layer.follows(group), layer.key(group, "follows"))
    }

    var body: some View {
        Card {
            VStack(spacing: 10) {
                Toggle(isOn: $on) { Text(layer.title).font(.inter(15, .bold)) }
                if on {
                    LabeledSlider(title: tr("Cantidad"), value: "\(Int(distance))",
                                  binding: $distance, range: 0...30, step: 1)
                    Picker("", selection: $follows) {
                        Text(tr("Mismo sentido")).tag(true)
                        Text(tr("Sentido contrario")).tag(false)
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
    }
}

private struct SettingSlider: View {
    let title: String
    let range: ClosedRange<Double>
    @AppStorage private var value: Double

    init(title: String, setting: (key: String, value: Double), range: ClosedRange<Double>) {
        self.title = title
        self.range = range
        _value = AppStorage(wrappedValue: setting.value, setting.key)
    }

    var body: some View {
        LabeledSlider(title: title, value: String(format: "%.2f", value), binding: $value,
                      range: range, step: (range.upperBound - range.lowerBound) / 100)
    }
}
