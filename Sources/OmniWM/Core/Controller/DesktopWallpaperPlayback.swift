// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import AVFoundation
import ImageIO

@MainActor
final class DesktopWallpaperPlayback {
    private struct Source: Equatable {
        let wallpaper: URL
        let motion: DesktopThemeWallpapers.Motion
    }

    private var source: Source?
    private var image: CGImage?
    private var panels: [CGDirectDisplayID: WallpaperPanel] = [:]

    func show(wallpaper: URL, motion: DesktopThemeWallpapers.Motion, on screens: [NSScreen]) {
        let next = Source(wallpaper: wallpaper, motion: motion)
        if source != next {
            stop()
            guard FileManager.default.isReadableFile(atPath: motion.url.path),
                  let imageSource = CGImageSourceCreateWithURL(wallpaper as CFURL, nil),
                  let still = CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
            else { return }
            source = next
            image = still
        }
        guard let image else { return }
        let displays = Set(screens.compactMap(\.displayId))
        for id in panels.keys where !displays.contains(id) {
            panels.removeValue(forKey: id)?.stop()
        }
        for screen in screens {
            guard let id = screen.displayId else { continue }
            let panel = panels[id] ?? WallpaperPanel(frame: screen.frame, image: image, motion: motion)
            panels[id] = panel
            panel.place(on: screen)
        }
    }

    func stop() {
        for panel in panels.values { panel.stop() }
        panels.removeAll()
        image = nil
        source = nil
    }
}

@MainActor
private final class WallpaperPanel: NSPanel {
    private let player = AVQueuePlayer()
    private let video = AVPlayerLayer()
    private let horizontalFade = CAGradientLayer()
    private let verticalFade = CAGradientLayer()
    private let imageSize: CGSize
    private let motion: DesktopThemeWallpapers.Motion
    private var loop: AVPlayerLooper?

    init(frame: CGRect, image: CGImage, motion: DesktopThemeWallpapers.Motion) {
        self.motion = motion
        imageSize = CGSize(width: image.width, height: image.height)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .init(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 2)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        backgroundColor = .black
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        animationBehavior = .none

        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        let canvas = CALayer()
        canvas.contents = image
        canvas.contentsGravity = .resizeAspectFill
        canvas.masksToBounds = true
        canvas.addSublayer(video)
        view.layer = canvas
        view.wantsLayer = true
        contentView = view

        let fade = [CGColor(gray: 0, alpha: 0), CGColor(gray: 1, alpha: 1)]
        for gradient in [horizontalFade, verticalFade] {
            gradient.colors = [fade[0], fade[1], fade[1], fade[0]]
            gradient.locations = [0, 0.075, 0.925, 1]
        }
        horizontalFade.startPoint = CGPoint(x: 0, y: 0.5)
        horizontalFade.endPoint = CGPoint(x: 1, y: 0.5)
        verticalFade.startPoint = CGPoint(x: 0.5, y: 0)
        verticalFade.endPoint = CGPoint(x: 0.5, y: 1)
        horizontalFade.mask = verticalFade
        video.mask = horizontalFade

        player.isMuted = true
        video.videoGravity = .resize
        video.player = player
        loop = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: motion.url))
    }

    func place(on screen: NSScreen) {
        if frame != screen.frame { setFrame(screen.frame, display: true) }
        let size = screen.frame.size
        let scale = max(size.width / imageSize.width, size.height / imageSize.height)
        let image = CGRect(
            x: (size.width - imageSize.width * scale) / 2, y: (size.height - imageSize.height * scale) / 2,
            width: imageSize.width * scale, height: imageSize.height * scale
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.frame = motion.frame(in: image)
        horizontalFade.frame = video.bounds
        verticalFade.frame = horizontalFade.bounds
        CATransaction.commit()
        if !isVisible {
            orderFrontRegardless()
            player.play()
        }
    }

    func stop() {
        player.pause()
        loop?.disableLooping()
        loop = nil
        player.removeAllItems()
        close()
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }

    override func constrainFrameRect(_ frameRect: NSRect, to _: NSScreen?) -> NSRect {
        frameRect
    }
}
