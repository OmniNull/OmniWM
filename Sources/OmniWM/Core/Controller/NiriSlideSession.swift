// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

struct NiriSlideScene {
    struct Tile: Equatable {
        let token: WindowToken
        let size: CGSize
        let isVisible: Bool
        let isTabbed: Bool
    }

    let workspaceId: WorkspaceDescriptor.ID
    let monitor: Monitor
    let area: CGRect
    let scale: CGFloat
    let tiles: [Tile]
    let floating: [WindowToken]

    func holds(_ token: WindowToken) -> Bool {
        floating.contains(token) || tiles.contains { $0.token == token }
    }
}

@MainActor
final class NiriSlideSession {
    enum Phase { case ready, native, sliding, landing }

    enum RealWindows { case following, waiting, due, atRest }

    enum Obstacle: String {
        case otherWindow = "another window is in the way"
        case wallpaper = "no wallpaper picture"
        case picture = "no picture of a window"
        case floatingPicture = "no picture of a floating window"
        case fullscreenOrOverview = "full screen or Overview"
    }

    let workspaceId: WorkspaceDescriptor.ID
    let monitor: Monitor
    let panel: NiriSlidePanel
    var strip: NiriSlideStrip
    var phase = Phase.ready
    var motion = NiriSlideMotion.live
    var realWindows = RealWindows.following
    var survey: Task<Void, Never>?
    var surveys: DispatchSourceTimer?
    var deadline: Task<Void, Never>?
    var readback: Task<Void, Never>?

    init(scene: NiriSlideScene) {
        workspaceId = scene.workspaceId
        monitor = scene.monitor
        panel = NiriSlidePanel(area: scene.area, monitorFrame: scene.monitor.frame)
        strip = NiriSlideStrip(area: scene.area, scale: scene.scale, content: panel.content)
    }

    func matches(_ scene: NiriSlideScene) -> Bool {
        workspaceId == scene.workspaceId && monitor == scene.monitor && strip.area == scene.area
            && strip.scale == scene.scale
    }

    func adopt(_ scene: NiriSlideScene) {
        let isSliding = phase == .sliding || phase == .landing
        withoutActions { strip.adopt(scene, keepingSlide: isSliding) }
    }

    func obstacle(to changes: borrowing [LayoutFrameChange]) -> Obstacle? {
        if strip.isObstructed { return .otherWindow }
        if !panel.hasWallpaper { return .wallpaper }
        if !strip.canShow(changes) { return .picture }
        return strip.canShowFloating ? nil : .floatingPicture
    }

    func withoutActions<Result>(_ body: () -> Result) -> Result {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        return body()
    }

    func stopLanding() {
        deadline?.cancel()
        readback?.cancel()
    }

    func close() {
        survey?.cancel()
        surveys?.cancel()
        stopLanding()
        strip.removeAll()
        panel.discardWallpaper()
    }
}
