// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourPinBlock: View {
    private static let border = BorderConfig(
        enabled: true, width: 5, color: SettingsColor(red: 0.25, green: 0.88, blue: 1, alpha: 1)
    )
    private static let colors: [Color] = [.tourAccent, .blue, .purple, .pink, .orange, .yellow]

    let pin: TourPins.Pin

    private var title: String {
        switch pin.block {
        case let .control(key): key.info.short ?? key.info.title
        case .border: "Focus border"
        case .movement: "Movement"
        case .focusFollowsMouse: "Focus follows\nthe mouse"
        case .startAtLogin: "Starts at login"
        case .shortcut: "Focus Right"
        case .appRule: ""
        }
    }

    var body: some View {
        content
            .font(.system(size: 15))
            .padding(pin.size == .mini ? SettingsPinTile.smallPadding : SettingsPanel.padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(red: 0.16, green: 0.16, blue: 0.19), in: .rect(cornerRadius: SettingsPanel.cornerRadius))
            .settingsPanel(tint: pin.block.tint)
    }

    @ViewBuilder private var content: some View {
        switch pin.block {
        case .border: border
        case .movement:
            titled(isOn: true) {
                SettingsMovementPicture(feel: .balanced, isEnabled: true)
            }
        case .focusFollowsMouse,
             .startAtLogin: toggle
        case .shortcut:
            titled {
                Text("Option+Right Arrow").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 14)
                    .frame(height: 42).background(.white.opacity(0.13), in: .rect(cornerRadius: 9))
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        case .control(.space): gap
        case .control(.visibleColumns):
            titled {
                picture(.columns(visible: 2, span: 1), .editor)
                chips(["Off", "1", "2", "3", "4"], chosen: "2")
            }
        case .control(.splitRatio):
            titled {
                picture(.splits(ratio: 0.5), .editor)
                TourSlider(share: 0.5, tint: pin.block.tint.color)
            }
        case .control(.margins): margins
        default: mini
        }
    }

    private func titled(isOn: Bool? = nil, @ViewBuilder _ rest: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: pin.block.icon).font(.system(size: 17, weight: .medium))
                    .foregroundStyle(pin.block.tint.color).frame(width: 22)
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if let isOn { TourSwitch(isOn: isOn) }
            }
            .frame(height: 24)
            rest()
        }
    }

    private var mini: some View {
        let isOn = pin.block == .control(.quakeOn) || pin.block == .control(.barOn)
        return titled {
            HStack {
                Text(isOn ? "On" : "Off").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                TourSwitch(isOn: isOn)
            }
        }
    }

    private var toggle: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsBlockEmblem(block: pin.block)
            Spacer(minLength: 0)
            Text(title).font(.system(size: 19, weight: .semibold)).lineLimit(2)
            HStack {
                Text("Off").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                TourSwitch(isOn: false)
            }
        }
    }

    private var gap: some View {
        titled {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("16").font(.system(size: 40, weight: .semibold, design: .rounded))
                Text("px").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                HStack(spacing: 18) {
                    Image(systemName: "minus")
                    Image(systemName: "plus")
                }
                .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 13).frame(height: 30)
                .background(.white.opacity(0.09), in: .capsule)
            }
            TourSlider(share: 0.5, tint: pin.block.tint.color)
            Label("All displays", systemImage: "display").foregroundStyle(.secondary)
        }
    }

    private var margins: some View {
        titled {
            HStack(spacing: 24) {
                picture(.single(.fullScreen, columnSpan: 1), .landscape).frame(width: 232)
                ForEach(["Top", "Left", "Right", "Bottom"], id: \.self) { edge in
                    VStack(spacing: 6) {
                        Text(edge).font(.system(size: 12)).foregroundStyle(.secondary)
                        Text("0 px").fontWeight(.semibold)
                    }
                    .fixedSize()
                }
            }
        }
    }

    private func picture(
        _ windows: SettingsDisplayScene.Windows, _ artwork: SettingsDisplayPicture.Artwork
    ) -> some View {
        GeometryReader { area in
            SettingsDisplayPicture(
                scene: SettingsDisplayScene(
                    displaySize: CGSize(width: 1_600, height: 600),
                    workingFrame: CGRect(x: 50, y: 50, width: 1_500, height: 500), menuBarHeight: 0, isLaptop: false,
                    hasNotch: false, orientation: .horizontal, windows: windows, gap: 32,
                    border: BorderConfig(enabled: true, width: 10, color: Self.border.color)
                ),
                width: area.size.width, shape: .screen(height: area.size.height, artwork: artwork)
            )
        }
    }

    private func chips(_ labels: [String], chosen: String?) -> some View {
        HStack(spacing: 6) {
            ForEach(labels, id: \.self) { label in
                Text(label).font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 28)
                    .background(label == chosen ? Color.blue : .white.opacity(0.1), in: .rect(cornerRadius: 7))
            }
        }
    }

    private var border: some View {
        let isLarge = pin.size == .large
        return titled(isOn: true) {
            ZStack(alignment: .topLeading) {
                GeometryReader { area in
                    SettingsBorderPicture(border: Self.border).clipShape(.rect(cornerRadius: 12))
                        .frame(height: isLarge ? 104 : area.size.height - 38)
                }
                if isLarge {
                    options.padding(.top, 118).transition(.opacity)
                } else {
                    dots.frame(maxHeight: .infinity, alignment: .bottom).transition(.opacity)
                }
            }
        }
    }

    private var dots: some View {
        HStack(spacing: 12) {
            ForEach(Self.colors, id: \.self) { color in
                Circle().fill(color).frame(width: 24, height: 24)
                    .overlay { Circle().inset(by: -4).stroke(.white, lineWidth: color == .tourAccent ? 2 : 0) }
            }
        }
        .padding(.leading, 5)
    }

    private var options: some View {
        VStack(spacing: 0) {
            option("Width") {
                TourSlider(share: 0.38, tint: .blue).frame(width: 170)
                Text("5 px").frame(width: 50, alignment: .trailing)
            }
            option("Style") { chips(["One color", "Gradient"], chosen: "One color").frame(width: 190) }
            option("Color") { dots }
            option("Draw it above the windows") { TourSwitch(isOn: false) }
            option("Glow") { TourSwitch(isOn: false) }
            option("Dim the other windows") { TourSwitch(isOn: false) }
        }
    }

    private func option(_ title: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(title).lineLimit(1)
            Spacer(minLength: 0)
            control()
        }
        .frame(maxHeight: .infinity)
    }
}

private struct TourSwitch: View {
    let isOn: Bool

    var body: some View {
        Capsule().fill(isOn ? Color.blue : .white.opacity(0.2)).frame(width: 46, height: 24)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(.white).frame(width: 27).padding(2)
            }
    }
}

private struct TourSlider: View {
    let share: CGFloat
    let tint: Color

    var body: some View {
        GeometryReader { area in
            let knob = area.size.width * share
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                Capsule().fill(tint).frame(width: knob)
            }
            .frame(height: 6)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .leading) {
                Capsule().fill(.white).frame(width: 22, height: 16).offset(x: knob - 11)
            }
        }
        .frame(height: 18)
    }
}
