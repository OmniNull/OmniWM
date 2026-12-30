// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsDisplayPicture: View, Equatable {
    enum Shape: Equatable {
        case device
        case screen(height: CGFloat, artwork: Artwork = .editor)
    }

    enum Artwork {
        case editor, reader, landscape
    }

    private static let thinnestBar: CGFloat = 6

    let scene: SettingsDisplayScene
    let width: CGFloat
    var shape: Shape = .device

    var body: some View {
        let ready = SettingsPictureLibrary.preparation == nil
        switch shape {
        case .device:
            device(ready: ready)
        case let .screen(height, first):
            Canvas { context, size in
                let screen = CGRect(origin: .zero, size: size)
                let backdrop: SettingsPictureBackdrop? = ready ? (first == .editor ? .dusk : .wallpaper) : nil
                context.drawBackdrop(backdrop, in: screen, radius: min(12, height / 6))
                let scale = size.width / max(1, scene.displaySize.width)
                guard scale > 0 else { return }
                context.scaleBy(x: scale, y: scale)
                let stretch = height / (max(1, scene.displaySize.height) * scale)
                drawWindows(in: context, first: first, stretch: stretch, ready: ready)
            }
            .frame(width: width, height: height)
            .accessibilityHidden(true)
        }
    }

    private func device(ready: Bool) -> some View {
        let bezel = width * 0.016
        let lidWidth = scene.isLaptop ? width * 0.86 : width
        let scale = (lidWidth - 2 * bezel) / max(1, scene.displaySize.width)
        let screen = CGRect(
            x: (width - lidWidth) / 2 + bezel, y: bezel,
            width: lidWidth - 2 * bezel, height: scale * scene.displaySize.height
        )
        let height = screen.height + 2 * bezel + width * (scene.isLaptop ? 0.04 : 0.075)
        let radius = bezel * 1.3
        return SettingsDeviceBackground(
            isLaptop: scene.isLaptop, screen: screen, radius: radius, menuBarHeight: scene.menuBarHeight * scale,
            ready: ready
        )
        .equatable()
        .overlay {
            Canvas { context, _ in
                guard scale > 0 else { return }
                context.clip(to: Path(roundedRect: screen, cornerRadius: radius))
                context.translateBy(x: screen.minX, y: screen.minY)
                context.scaleBy(x: scale, y: scale)
                drawWindows(in: context, first: .editor, stretch: 1, ready: ready)
                drawBar(in: context, scale: scale)
            }
        }
        .overlay(alignment: .top) {
            if scene.hasNotch {
                let notch = max(scene.menuBarHeight * scale, screen.width * 0.02)
                UnevenRoundedRectangle(bottomLeadingRadius: notch / 3, bottomTrailingRadius: notch / 3)
                    .fill(.black)
                    .frame(width: screen.width * 0.11, height: notch)
                    .padding(.top, bezel)
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }

    private func drawBar(in context: GraphicsContext, scale: CGFloat) {
        guard var bar = scene.bar else { return }
        let isLevel = bar.width > bar.height
        let thickness = max(isLevel ? bar.height : bar.width, Self.thinnestBar / scale)
        if isLevel {
            if bar.midY > scene.displaySize.height / 2 { bar.origin.y = bar.maxY - thickness }
            bar.size.height = thickness
        } else {
            if bar.midX > scene.displaySize.width / 2 { bar.origin.x = bar.maxX - thickness }
            bar.size.width = thickness
        }
        let length = isLevel ? bar.width : bar.height
        let isWhole = length > 0.98 * (isLevel ? scene.displaySize.width : scene.displaySize.height)
        context.fill(
            Path(roundedRect: bar, cornerRadius: isWhole ? 0 : thickness * 0.36), with: .color(.black.opacity(0.78))
        )
        let mark = thickness * 0.4
        for (share, isHere) in [(0.0, false), (0.06, true), (0.12, false), (0.5, false), (0.88, false), (1.0, false)] {
            let along = thickness * 0.7 + (length - thickness * 1.4) * share - mark / 2
            let across = (thickness - mark) / 2
            context.fill(
                Path(ellipseIn: CGRect(
                    x: bar.minX + (isLevel ? along : across), y: bar.minY + (isLevel ? across : along),
                    width: mark, height: mark
                )),
                with: .color(isHere ? .accentColor : .white.opacity(0.85))
            )
        }
    }

    private func drawWindows(in context: GraphicsContext, first: Artwork, stretch: CGFloat, ready: Bool) {
        var index = 0
        while var frame = scene.windowFrame(at: index) {
            frame.origin.y *= stretch
            frame.size.height *= stretch
            let radius = min(
                shape == .device ? 20 : scene.displaySize.width * 0.026,
                frame.width / 8,
                frame.height / 8
            )
            if index == 0 {
                context.drawBorder(scene.border, frame: frame, radius: radius)
            }
            let artwork: Artwork = switch index % 3 {
            case 1: .reader
            case 2: .landscape
            default: first
            }
            context.drawWindow(frame, radius: radius, artwork: artwork, ready: ready)
            index += 1
        }
    }
}

private struct SettingsDeviceBackground: View, Equatable {
    let isLaptop: Bool
    let screen: CGRect
    let radius: CGFloat
    let menuBarHeight: CGFloat
    let ready: Bool

    var body: some View {
        Canvas { context, size in
            let bezel = screen.minY
            let lid = screen.insetBy(dx: -bezel, dy: -bezel)
            drawDevice(in: context, lid: lid, size: size, bezel: bezel)
            context.drawBackdrop(ready ? .dusk : nil, in: screen, radius: radius)
            context.translateBy(x: screen.minX, y: screen.minY)
            drawMenu(in: context, width: screen.width, height: menuBarHeight)
        }
    }

    private func drawDevice(in context: GraphicsContext, lid: CGRect, size: CGSize, bezel: CGFloat) {
        let width = size.width
        let height = size.height
        let foot = isLaptop
            ? CGRect(x: 0, y: lid.maxY, width: width, height: height - lid.maxY)
            : CGRect(x: width * 0.365, y: height - bezel, width: width * 0.27, height: bezel)
        if !isLaptop {
            let stand = CGRect(x: width * 0.43, y: lid.maxY, width: width * 0.14, height: foot.minY - lid.maxY)
            context.fill(Path(stand), with: .linearGradient(
                Self.stand, startPoint: stand.origin, endPoint: CGPoint(x: stand.minX, y: foot.minY)
            ))
        }
        context.fill(Path(roundedRect: foot, cornerRadius: bezel / 2), with: .linearGradient(
            Self.base, startPoint: foot.origin, endPoint: CGPoint(x: foot.minX, y: foot.maxY)
        ))
        context.fill(Path(roundedRect: lid, cornerRadius: bezel * 2.2), with: .color(.black))
    }

    private func drawMenu(in context: GraphicsContext, width: CGFloat, height: CGFloat) {
        if height > 0 {
            let menu = CGRect(x: 0, y: 0, width: width, height: height)
            context.fill(Path(menu), with: .color(.black.opacity(0.3)))
            for index in 0 ..< 4 {
                let x = height * (0.5 + CGFloat(index) * 1.4)
                let item = CGRect(x: x, y: height * 0.37, width: height, height: height * 0.26)
                context.fill(Path(roundedRect: item, cornerRadius: height / 8), with: .color(.white.opacity(0.8)))
                context.fill(Path(ellipseIn: CGRect(
                    x: width - x - height / 2, y: height / 4, width: height / 2, height: height / 2
                )), with: .color(.white.opacity(0.8)))
            }
        }
    }

    private static let stand = Gradient(colors: [.init(white: 0.32), .init(white: 0.71)])
    private static let base = Gradient(colors: [.init(white: 0.84), .init(white: 0.5)])
}

extension SettingsDisplayScene {
    func windowFrame(at index: Int) -> CGRect? {
        guard !workingFrame.isEmpty else { return nil }
        let horizontal = orientation == .horizontal
        let length = horizontal ? workingFrame.width : workingFrame.height
        let space = max(0, gap)
        let niriSpan = length + 2 * space
        let start: CGFloat
        let end: CGFloat
        switch windows {
        case let .single(fit, span):
            guard index == 0 else { return nil }
            guard fit.mode == .containerPrimarySpan else { return fit.frame(in: workingFrame) }
            let size = min(length, ProportionalSize.proportion(span).rawPixels(availableSpan: niriSpan, gaps: space))
            start = (length - size) / 2
            end = start + size
        case let .columns(visible, span):
            let step: CGFloat
            if let visible {
                guard index < visible else { return nil }
                step = (length + space) / CGFloat(visible)
            } else {
                step = (length + space) * span
            }
            start = CGFloat(index) * step
            end = min(length, start + step - space)
        case let .splits(ratio):
            guard index < 3 else { return nil }
            let split = length * DwindleSettings().ratioToFraction(ratio)
            start = index == 0 ? 0 : split + space / 2
            end = index == 0 ? split - space / 2 : length
        }
        guard end - start >= 1 else { return nil }
        var rect = workingFrame
        if horizontal {
            rect.origin.x += start
            rect.size.width = end - start
        } else {
            rect.origin.y += start
            rect.size.height = end - start
        }
        if case .splits = windows, index > 0 {
            let secondary = horizontal ? rect.height : rect.width
            guard secondary > space else { return index == 1 ? rect : nil }
            rect = rect.divided(
                atDistance: (secondary - space) / 2,
                from: horizontal
                    ? (index == 1 ? .minYEdge : .maxYEdge)
                    : (index == 1 ? .minXEdge : .maxXEdge)
            ).slice
        }
        return rect
    }
}

extension GraphicsContext {
    func drawWindow(_ frame: CGRect, radius: CGFloat, artwork: SettingsDisplayPicture.Artwork, ready: Bool) {
        let dark = environment.colorScheme == .dark
        guard ready else {
            let fill = artwork == .editor && dark ? Color(white: 0.15) : .white
            self.fill(Path(roundedRect: frame, cornerRadius: radius), with: .color(fill))
            return
        }
        var layer = self
        layer.clip(to: Path(roundedRect: frame, cornerRadius: radius))
        switch artwork {
        case .editor where dark:
            SettingsPictureArtwork.nightEditor.draw(in: layer, frame: frame, anchor: .topLeading)
        case .editor:
            SettingsPictureArtwork.dayEditor.draw(in: layer, frame: frame, anchor: .topLeading)
        case .reader where frame.width < frame.height * 0.52 || frame.width > frame.height * 3:
            SettingsPictureArtwork.moonlight.draw(in: layer, frame: frame, anchor: .top)
        case .reader where frame.width >= frame.height * 2:
            SettingsPictureArtwork.wideReader.draw(in: layer, frame: frame, anchor: .top)
        case .reader:
            SettingsPictureArtwork.reader.draw(in: layer, frame: frame, anchor: .top)
        case .landscape:
            SettingsPictureArtwork.dusk.draw(in: layer, frame: frame)
        }
    }
}
