// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension WindowSwitcherLook {
    var label: String {
        switch self {
        case .picture: "By picture"
        case .name: "By name"
        case .place: "By place"
        }
    }

    var caption: String {
        switch self {
        case .picture: "Pictures of all windows. If the one you choose is already on screen, a ring shows where."
        case .name: "A list of names. The quickest to read, and it covers the least."
        case .place:
            "The window lights up where it is. One you can’t see appears in the middle. S changes which windows are shown, W closes one."
        }
    }
}

struct SettingsSwitcherLooks: View {
    let field: SettingsField<Int>
    let context: SettingsControlContext

    var body: some View {
        SettingsControlRow(
            title: SettingsControlKey.switcherLook.title,
            field: field,
            context: context,
            stacked: true
        ) {
            SettingsPictureChoicesControl(
                field: field, context: context,
                choices: WindowSwitcherLook.allCases.enumerated().map {
                    SettingsChoice(value: $0.offset, label: $0.element.label)
                }
            ) { index, _ in
                SettingsSwitcherPicture(look: WindowSwitcherLook.allCases[index])
                    .frame(height: 78)
                    .clipShape(.rect(cornerRadius: 9))
                    .padding(.horizontal, 3)
            }
        }
    }
}

struct SettingsSwitcherPicture: View {
    struct Details {
        let showsFooter: Bool
    }

    private static let drawnSize = CGSize(width: 190, height: 85)
    private static let apps: [Color] = [.blue, .green, .blue, .orange, .purple, .teal]
    private static let nameLengths: [CGFloat] = [0.62, 0.3, 0.7, 0.48, 0.56, 0.4]
    private static let chosen = 2

    let look: WindowSwitcherLook
    var details: Details?

    var body: some View {
        let ready = SettingsPictureLibrary.preparation == nil
        Canvas { context, size in
            let unit = min(size.width / Self.drawnSize.width, size.height / Self.drawnSize.height)
            context.drawBackdrop(ready ? .dusk : nil, in: CGRect(origin: .zero, size: size), radius: 0)
            let gap = 6 * unit, width = (size.width - 3 * gap) / 2
            let windows = (0 ..< 2).map {
                CGRect(x: gap + CGFloat($0) * (width + gap), y: gap, width: width, height: size.height - 2 * gap)
            }
            for (window, artwork) in zip(windows, [SettingsDisplayPicture.Artwork.editor, .reader]) {
                context.drawWindow(window, radius: 5 * unit, artwork: artwork, ready: ready)
            }
            let screen = CGRect(origin: .zero, size: size)
            switch look {
            case .picture:
                context.outline(windows[1], radius: 5 * unit, width: 2.5 * unit)
                let area = panel(in: screen, share: CGSize(width: 0.72, height: 0.74), unit: unit, context: context)
                drawCards(in: area, unit: unit, context: context, ready: ready)
            case .name:
                let area = panel(in: screen, share: CGSize(width: 0.62, height: 0.84), unit: unit, context: context)
                drawNames(in: area, unit: unit, context: context)
            case .place:
                var darkness = Path(screen)
                darkness.addRoundedRect(in: windows[1], cornerSize: CGSize(width: 5 * unit, height: 5 * unit))
                context.fill(darkness, with: .color(.black.opacity(0.62)), style: FillStyle(eoFill: true))
                context.outline(windows[1], radius: 5 * unit, width: 2.5 * unit)
                drawStrip(in: screen, unit: unit, context: context)
            }
        }
        .accessibilityHidden(true)
    }

    private func panel(in screen: CGRect, share: CGSize, unit: CGFloat, context: GraphicsContext) -> CGRect {
        let size = CGSize(width: screen.width * share.width, height: screen.height * share.height)
        let frame = CGRect(
            x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height
        )
        context.fill(Path(roundedRect: frame, cornerRadius: 9 * unit), with: .color(Color(white: 0.13)))
        var area = frame.insetBy(dx: 6 * unit, dy: 6 * unit)
        guard let details else { return area }
        if look == .picture {
            let row = area.divided(atDistance: 13 * unit, from: .minYEdge)
            context.drawApp(
                Self.apps[Self.chosen], in: CGRect(x: area.minX, y: area.minY, width: 8 * unit, height: 8 * unit)
            )
            context.drawLine(
                at: CGPoint(x: area.minX + 12 * unit, y: area.minY + 4 * unit), length: 52 * unit, width: 3.5 * unit
            )
            area = row.remainder
        }
        guard details.showsFooter else { return area }
        let row = area.divided(atDistance: 10 * unit, from: .maxYEdge)
        for (offset, length) in [(0, 18), (24, 18), (area.width / unit - 12, 12)] as [(CGFloat, CGFloat)] {
            context.drawLine(
                at: CGPoint(x: area.minX + offset * unit, y: row.slice.maxY - 2 * unit), length: length * unit,
                width: 2.5 * unit, opacity: 0.45
            )
        }
        return row.remainder
    }

    private func drawCards(in area: CGRect, unit: CGFloat, context: GraphicsContext, ready: Bool) {
        let columns = 3, rows = 2, gap = 5 * unit
        let width = (area.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let height = (area.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
        for index in 0 ..< columns * rows {
            let card = CGRect(
                x: area.minX + CGFloat(index % columns) * (width + gap),
                y: area.minY + CGFloat(index / columns) * (height + gap), width: width, height: height
            )
            context.drawWindow(
                card, radius: 3 * unit, artwork: [.editor, .landscape, .reader][index % 3], ready: ready
            )
            context.drawApp(Self.apps[index], in: CGRect(
                x: card.minX + 2 * unit, y: card.maxY - 9 * unit, width: 7 * unit, height: 7 * unit
            ))
            if index == Self.chosen { context.outline(card, radius: 3 * unit, width: 2.5 * unit) }
        }
    }

    private func drawStrip(in screen: CGRect, unit: CGFloat, context: GraphicsContext) {
        let cell = 17 * unit, count = Self.apps.count, width = cell * CGFloat(count) + 6 * unit
        let strip = CGRect(
            x: screen.midX - width / 2, y: screen.maxY - cell - 12 * unit, width: width, height: cell + 6 * unit
        )
        context.fill(Path(roundedRect: strip, cornerRadius: 7 * unit), with: .color(Color(white: 0.13)))
        for index in 0 ..< count {
            let frame = CGRect(
                x: strip.minX + 3 * unit + CGFloat(index) * cell, y: strip.minY + 3 * unit, width: cell, height: cell
            )
            if index == Self.chosen {
                context.fill(Path(roundedRect: frame, cornerRadius: 5 * unit), with: .color(.accentColor))
            }
            context.drawApp(Self.apps[index], in: frame.insetBy(dx: 4 * unit, dy: 4 * unit))
        }
    }

    private func drawNames(in area: CGRect, unit: CGFloat, context: GraphicsContext) {
        let rows = details == nil ? 4 : Self.apps.count
        let height = area.height / CGFloat(rows)
        for index in 0 ..< rows {
            let row = CGRect(x: area.minX, y: area.minY + CGFloat(index) * height, width: area.width, height: height)
            if index == Self.chosen {
                context.fill(Path(roundedRect: row, cornerRadius: 4 * unit), with: .color(.accentColor))
            }
            context.drawApp(Self.apps[index], in: CGRect(
                x: row.minX + 5 * unit, y: row.midY - 4 * unit, width: 8 * unit, height: 8 * unit
            ))
            context.drawLine(
                at: CGPoint(x: row.minX + 18 * unit, y: row.midY),
                length: (row.width - 24 * unit) * Self.nameLengths[index],
                width: 3.5 * unit, opacity: index == Self.chosen ? 1 : 0.75
            )
        }
    }
}

extension GraphicsContext {
    fileprivate func outline(_ frame: CGRect, radius: CGFloat, width: CGFloat) {
        stroke(
            Path(roundedRect: frame.insetBy(dx: -width / 2, dy: -width / 2), cornerRadius: radius + width / 2),
            with: .color(.accentColor), lineWidth: width
        )
    }

    fileprivate func drawApp(_ color: Color, in frame: CGRect) {
        fill(Path(roundedRect: frame, cornerRadius: frame.width * 0.28), with: .color(color))
        stroke(
            Path(roundedRect: frame, cornerRadius: frame.width * 0.28),
            with: .color(.white.opacity(0.5)),
            lineWidth: 0.5
        )
    }

    fileprivate func drawLine(at start: CGPoint, length: CGFloat, width: CGFloat, opacity: CGFloat = 0.9) {
        fill(
            Path(
                roundedRect: CGRect(x: start.x, y: start.y - width / 2, width: length, height: width),
                cornerRadius: width / 2
            ),
            with: .color(.white.opacity(opacity))
        )
    }
}
