// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsOverviewPicture: View {
    let settings: SettingsStore
    @Environment(\.colorScheme) private var colorScheme

    private struct Room {
        let line: Int
        let start: CGFloat
        let length: CGFloat
        let columns: [Int]
    }

    private static let chosen = CGPoint(x: 0.42, y: 0.29)
    private static let lineCount: CGFloat = 2
    private static let rooms = [
        Room(line: 0, start: 0, length: 1, columns: [1, 2, 1, 1, 2]),
        Room(line: 1, start: 0, length: 0.34, columns: [1, 1]), Room(
            line: 1,
            start: 0.36,
            length: 0.5,
            columns: [1, 2, 1]
        ),
        Room(line: 1, start: 0.88, length: 0.12, columns: [])
    ]

    var body: some View {
        let overview = settings.overview
        let isDark = colorScheme == .dark
        let ready = SettingsPictureLibrary.preparation == nil
        let chosen = overview.matchFocusBorder
            ? BorderConfig.from(settings: settings, isDark: isDark).color : overview.selectedBorderColor
        return Canvas { context, size in
            let whole = Path(CGRect(origin: .zero, size: size))
            context.fill(whole, with: .color(Color(cgColor: OverviewRenderStyle.matching(isDark: isDark).scrim)))
            context.fill(whole, with: .color(overview.backdropColor.swiftUIColor))
            let anchor = CGPoint(x: Self.chosen.x * size.width, y: Self.chosen.y * size.height)
            context.translateBy(x: anchor.x, y: anchor.y)
            context.scaleBy(x: overview.zoom, y: overview.zoom)
            context.translateBy(x: -anchor.x, y: -anchor.y)
            let area = CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.04, dy: size.height * 0.08)
            var index = 0
            for (tint, room) in Self.rooms.enumerated() {
                let height = area.height / Self.lineCount
                let frame = CGRect(
                    x: area.minX + room.start * area.width, y: area.minY + CGFloat(room.line) * height,
                    width: room.length * area.width, height: height * 0.94
                )
                draw(room, tint: tint, in: frame, context: context)
                for window in windows(of: room, in: frame) {
                    context.drawWindow(
                        window, radius: 3, artwork: [.editor, .reader, .landscape][index % 3], ready: ready
                    )
                    let color = index == 3 ? chosen : index == 4
                        ? overview.hoveredBorderColor : overview.normalBorderColor
                    context.stroke(
                        Path(roundedRect: window.insetBy(dx: -0.5, dy: -0.5), cornerRadius: 3.5),
                        with: .color(color.swiftUIColor), lineWidth: index == 3 ? 2 : 1
                    )
                    index += 1
                }
            }
        }
    }

    private func draw(_ room: Room, tint: Int, in frame: CGRect, context: GraphicsContext) {
        let style = OverviewRenderStyle.matching(isDark: colorScheme == .dark)
        let path = Path(roundedRect: frame, cornerRadius: 7)
        let block = style.block(tint: tint)
        if room.columns.isEmpty {
            context.fill(path, with: .color(Color(cgColor: style.emptyFill)))
        } else {
            context.fill(path, with: .linearGradient(
                Gradient(stops: zip(block.fill, OverviewRenderStyle.fillStops).map {
                    Gradient.Stop(color: Color(cgColor: $0), location: CGFloat($1.doubleValue))
                }),
                startPoint: frame.origin, endPoint: CGPoint(x: frame.maxX, y: frame.maxY)
            ))
        }
        let badge = CGRect(x: frame.minX + 5, y: frame.minY + 4, width: 11, height: 11)
        context.fill(
            Path(roundedRect: badge, cornerRadius: 3),
            with: .color(Color(cgColor: block.badge))
        )
        context.draw(
            Text("\(tint + 1)").font(.system(size: 8, weight: .heavy, design: .rounded))
                .foregroundStyle(Color(cgColor: style.badgeText)),
            at: CGPoint(x: badge.midX, y: badge.midY)
        )
    }

    private func windows(of room: Room, in frame: CGRect) -> [CGRect] {
        let content = CGRect(x: frame.minX + 4, y: frame.minY + 19, width: frame.width - 8, height: frame.height - 23)
        let gap: CGFloat = 3
        let width = (content.width - gap * CGFloat(max(0, room.columns.count - 1))) / CGFloat(max(
            1,
            room.columns.count
        ))
        return room.columns.enumerated().flatMap { column, rows in
            let height = (content.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
            return (0 ..< rows).map { row in
                CGRect(
                    x: content.minX + CGFloat(column) * (width + gap), y: content.minY + CGFloat(row) * (height + gap),
                    width: width, height: height
                )
            }
        }
    }
}
