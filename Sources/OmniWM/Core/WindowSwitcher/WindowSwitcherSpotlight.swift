// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class WindowSwitcherSpotlight {
    struct Target: Equatable {
        let item: WindowSwitcherItem
        let name: WindowSwitcherName
        let place: CGRect?
        let display: CGDirectDisplayID?
        let radii: WindowCornerRadii
        let size: CGSize?
    }

    private struct Opening {
        let style: WindowSwitcherStyle
        let tag: WindowSwitcherNameTag
        let monitors: [Monitor]
        let registry: OwnedWindowRegistry
    }

    private let makeShade: (CGRect) -> WindowSwitcherShade?
    private var shades: [CGDirectDisplayID: WindowSwitcherShade] = [:]
    private var opening: Opening?
    private var tagWidth: CGFloat = 0
    private weak var pressed: WindowHandle?
    private var strip = CGRect.null
    private(set) var target: Target?
    private(set) var stage: WindowSwitcherStage?
    var onPictureClick: () -> Void = {}

    init(makeShade: @escaping (CGRect) -> WindowSwitcherShade? = { WindowSwitcherShade(display: $0) }) {
        self.makeShade = makeShade
    }

    var panels: [NSPanel] {
        Array(shades.values)
    }

    func showsPicture(at point: CGPoint) -> Bool {
        stage.map { $0.isPicture && $0.lit.contains(point) } ?? false
    }

    func open(monitors: [Monitor], fades: Bool, appearance: NSAppearance, registry: OwnedWindowRegistry) {
        guard opening == nil else { return }
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        let style = WindowSwitcherStyle(appearance: appearance, scale: scale)
        opening = Opening(
            style: style,
            tag: WindowSwitcherNameTag(style: style),
            monitors: monitors,
            registry: registry
        )
        for id in shades.keys where !monitors.contains(where: { $0.displayId == id }) {
            shades.removeValue(forKey: id)?.close()
        }
        for monitor in monitors {
            guard let shade = shades[monitor.displayId] ?? makeShade(monitor.frame) else { continue }
            shades[monitor.displayId] = shade
            shade.setFrame(monitor.frame, display: false)
            shade.onPress = { [weak self] in self?.pressed = self?.target?.item.handle }
            shade.onRelease = { [weak self] in self?.release(at: $0) }
            shade.arrive(fades: fades, style: style)
            registry.register(
                shade, surfaceId: Self.surfaceId(monitor.displayId),
                policy: SurfacePolicy(
                    kind: .utility, hitTestPolicy: .interactive, capturePolicy: .excluded,
                    suppressesManagedFocusRecovery: true
                ),
                visibilityProvider: { [weak shade] in shade?.isVisible == true && shade?.ignoresMouseEvents == false }
            )
        }
    }

    func show(_ target: Target?, strip: CGRect) {
        guard let opening, target != self.target || strip != self.strip else { return }
        let previous = self.target
        self.target = target
        self.strip = strip
        guard let target, let home = home(of: target) else {
            stage = nil
            for shade in shades.values { shade.show(nil, tag: opening.tag.layer, style: opening.style) }
            return
        }
        if previous?.item != target.item || previous?.name != target.name {
            tagWidth = opening.tag.show(target.item, name: target.name, style: opening.style)
        }
        let stage = WindowSwitcherStage(
            place: target.place, radii: target.radii, window: target.size, tagWidth: tagWidth,
            area: WindowSwitcherStage.area(of: home.visibleFrame, above: strip)
        )
        self.stage = stage
        opening.tag.stand(in: stage.tag.offsetBy(dx: -home.frame.minX, dy: -home.frame.minY))
        for (id, shade) in shades {
            shade.show(id == home.displayId ? stage : nil, tag: opening.tag.layer, style: opening.style)
        }
        if previous?.item != target.item || previous?.place != nil { forgetPicture() }
    }

    func fill(_ picture: OverviewPreviewFrame, for handle: WindowHandle) {
        guard let target, target.item.handle === handle, target.place == nil, !target.item.isMinimized,
              let home = home(of: target)
        else { return }
        shades[home.displayId]?.fill(picture, icon: target.item.icon)
    }

    func forgetPicture() {
        guard let target, target.place == nil, let home = home(of: target) else { return }
        shades[home.displayId]?.fill(nil, icon: target.item.icon)
    }

    private func release(at point: CGPoint) {
        defer { pressed = nil }
        guard let pressed, pressed === target?.item.handle, showsPicture(at: point) else { return }
        onPictureClick()
    }

    func pictureSize(for window: CGSize?) -> CGSize? {
        monitor(of: strip).map {
            WindowSwitcherStage.pictureSize(
                for: window, in: WindowSwitcherStage.area(of: $0.visibleFrame, above: strip)
            )
        }
    }

    func close() {
        guard let opening else { return }
        opening.tag.layer.removeFromSuperlayer()
        self.opening = nil
        pressed = nil
        target = nil
        stage = nil
        strip = .null
        for (id, shade) in shades {
            opening.registry.unregister(surfaceId: Self.surfaceId(id))
            shade.leave()
        }
    }

    func shutdown() {
        close()
        for shade in shades.values { shade.close() }
        shades.removeAll()
    }

    private static func surfaceId(_ display: CGDirectDisplayID) -> String {
        "window-switcher-shade-\(display)"
    }

    private func home(of target: Target) -> Monitor? {
        guard target.place != nil else { return monitor(of: strip) }
        return opening?.monitors.first { $0.displayId == target.display } ?? monitor(of: strip)
    }

    private func monitor(of frame: CGRect) -> Monitor? {
        let monitors = opening?.monitors ?? []
        return monitors.first { $0.frame.contains(frame.center) } ?? monitors.first { $0.frame.intersects(frame) }
    }
}
