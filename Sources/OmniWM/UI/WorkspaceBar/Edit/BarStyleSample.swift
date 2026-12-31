// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

struct BarStyleSample {
    struct Placement: Equatable {
        let frame: CGRect
        let gap: CGFloat
        let room: CGRect
    }

    let image: CGImage
    let natural: CGRect
    let edge: PopupAttachment.Edge

    @MainActor
    static func render(
        config: ShellConfig, settings: WorkspaceBarSettings, monitor: Monitor, dark: Bool, generation: UInt64
    ) async throws -> Self {
        let display = ShellSettingsPreview.display(settings: settings, config: config, monitor: monitor)
        let style = ShellSettingsPreview.style(settings: settings, config: config, monitor: monitor)
        let empty = config.leading.isEmpty && config.center.isEmpty && config.trailing.isEmpty
        let useIsland = empty && config.island != nil
        let geometry = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: display.resolved, isVisible: true)
        let maximum = geometry.frame(
            fittingLength: max(monitor.frame.width, monitor.frame.height), monitor: monitor, resolved: display.resolved
        )
        let scale = useIsland ? monitor.backingScale : ShellSettingsPreviewResolution.scale(
            size: maximum.size, requested: monitor.backingScale
        )
        let request = ShellSettingsPreview.Request(
            config: config, surface: useIsland ? .island(expanded: false) : .bar, style: style,
            scale: scale, dark: dark, fullWidth: display.resolved.fullWidth, sourceGeneration: generation,
            display: display
        )
        if useIsland, let island = config.island {
            let image = try await ShellSettingsPreview.render(request)
            let surface = ShellIslandGeometry(monitor: monitor, size: island.size(on: monitor))
            if island.sizing == .display, let room = config.barOverride?.room {
                return try crop(image, surface: surface, room: room, monitor: monitor)
            }
            return Self(image: image, natural: surface.frame, edge: .below)
        }
        let image = try await ShellSettingsPreview.cachedImage(for: request, slot: .init(id: "bar-edit-strip"))
        let vertical = display.resolved.position.isVertical
        let length = CGFloat(vertical ? image.height : image.width) / scale
        let frame = geometry.frame(fittingLength: length, monitor: monitor, resolved: display.resolved)
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let origin = CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2)
        return Self(
            image: image,
            natural: CGRect(origin: origin, size: size),
            edge: display.resolved.position.popupEdge
        )
    }

    private static func crop(
        _ image: CGImage, surface: ShellIslandGeometry, room: WorkspaceBarRoom, monitor: Monitor
    ) throws -> Self {
        var thickest: CGFloat = 0
        var side = WorkspaceBarRoom.Edge.top
        for edge in WorkspaceBarRoom.Edge.allCases {
            guard let reservation = room.edges[edge] else { continue }
            let clearance: CGFloat = switch reservation.clear {
            case .menuBar: max(0, monitor.frame.maxY - monitor.visibleFrame.maxY)
            case .notch: surface.notch?.height ?? 0
            case .none: 0
            }
            let thickness = ceil(reservation.value + clearance)
            if thickness > thickest {
                side = edge
                thickest = thickness
            }
        }
        let (cut, edge): (CGRectEdge, PopupAttachment.Edge) = switch side {
        case .top: (.minYEdge, .below)
        case .bottom: (.maxYEdge, .above)
        case .left: (.minXEdge, .right)
        case .right: (.maxXEdge, .left)
        }
        let surfaceBounds = CGRect(origin: .zero, size: surface.frame.size)
        let slice = surfaceBounds.divided(atDistance: thickest, from: cut).slice
        let scaleX = CGFloat(image.width) / surface.frame.width
        let scaleY = CGFloat(image.height) / surface.frame.height
        let pixels = slice.applying(CGAffineTransform(scaleX: scaleX, y: scaleY)).integral
        guard !pixels.isEmpty, let part = image.cropping(to: pixels) else {
            throw ShellScriptFailure(kind: .runtime, message: "This style has no visible bar to preview.")
        }
        return Self(image: part, natural: surface.screenRect(slice), edge: edge)
    }

    func placed(beside attachment: PopupAttachment, on screen: CGRect, visible: CGRect) -> Placement {
        let band = BarEditTrack.band
        var frame = natural
        var room = visible
        let limit: CGRect = switch attachment.edge {
        case .below: screen.divided(atDistance: screen.maxY - attachment.anchor.y + band, from: .maxYEdge).remainder
        case .above: screen.divided(atDistance: attachment.anchor.y - screen.minY + band, from: .minYEdge).remainder
        case .left: screen.divided(atDistance: screen.maxX - attachment.anchor.x + band, from: .maxXEdge).remainder
        case .right: screen.divided(atDistance: attachment.anchor.x - screen.minX + band, from: .minXEdge).remainder
        }
        if attachment.edge == edge {
            switch edge {
            case .below: frame.origin.y = limit.maxY - frame.height
            case .above: frame.origin.y = limit.minY
            case .left: frame.origin.x = limit.maxX - frame.width
            case .right: frame.origin.x = limit.minX
            }
        }
        frame = FloatingFrameGeometry.clamped(frame, in: limit)
        frame.size.width = min(limit.width, frame.width)
        frame.size.height = min(limit.height, frame.height)
        if attachment.edge == edge {
            let thickness = edge == .above || edge == .below ? frame.height : frame.width
            return Placement(frame: frame, gap: thickness + PopupAttachment.gap * 2, room: room)
        }
        if frame.intersects(room) {
            switch edge {
            case .below: room = room.divided(atDistance: room.maxY - frame.minY, from: .maxYEdge).remainder
            case .above: room = room.divided(atDistance: frame.maxY - room.minY, from: .minYEdge).remainder
            case .left: room = room.divided(atDistance: room.maxX - frame.minX, from: .maxXEdge).remainder
            case .right: room = room.divided(atDistance: frame.maxX - room.minX, from: .minXEdge).remainder
            }
        }
        return Placement(frame: frame, gap: 0, room: room)
    }
}
