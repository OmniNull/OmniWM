// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMIPC
import Synchronization
import XCTest

@MainActor
final class StatusBarLayoutTests: XCTestCase {
    private let layoutSymbols: [(layout: ActiveLayoutKind, symbol: String)] = [
        (.niri, "rectangle.split.3x1"),
        (.dwindle, "rectangle.split.2x2")
    ]

    func testAHiddenIconIsRepairedUnderEitherKeyMacOSReads() throws {
        let suite = "StatusBarLayoutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        for property in ["VisibleCC", "Visible"] {
            let key = "NSStatusItem \(property) \(StatusItemPersistence.OwnedItem.main.autosaveName)"
            defaults.set(false, forKey: key)
            XCTAssertTrue(StatusItemPersistence.clearInvalidOwnedVisibilityPreferences(defaults: defaults), key)
            XCTAssertNil(defaults.object(forKey: key), key)
        }
    }

    func testDisabledLayoutPreservesTheExistingImageAndTitle() {
        let icon = OmniWMBrandMark.statusItemImage(pointSize: StatusBarController.statusIconPointSize)
        XCTAssertTrue(StatusBarController.statusButtonImage(icon: icon, layout: nil) === icon)
        XCTAssertEqual(
            StatusBarController.statusButtonTitle(workspaceLabel: "Code", focusedAppName: "Xcode"),
            " Code \u{2013} Xcode"
        )
        XCTAssertEqual(
            StatusBarController.statusButtonTitle(workspaceLabel: nil, focusedAppName: nil, modeTitle: "Paused"),
            " Paused"
        )
    }

    func testLayoutsUseDistinctExpectedGlyphs() throws {
        var glyphSamples: [[UInt8]] = []
        for (layout, symbol) in layoutSymbols {
            let image = try XCTUnwrap(StatusBarController.statusButtonImage(icon: nil, layout: layout))
            let expected = try expectedGlyph(symbol)
            XCTAssertTrue(image.isTemplate)
            XCTAssertEqual(image.size, expected.size)
            let imageSamples = try samples(image)
            XCTAssertEqual(imageSamples, try samples(expected), "\(layout) should use \(symbol)")
            glyphSamples.append(imageSamples)
        }
        XCTAssertNotEqual(glyphSamples[0], glyphSamples[1])
    }

    func testWorkspacePillImageAdaptsToMenuBarAppearance() throws {
        let pills = [
            StatusBarWorkspacePill(label: "Code", isFocused: true, badges: [.after(2, vertical: false), .tabbed]),
            StatusBarWorkspacePill(label: "Chat", isFocused: false, badges: [.floating])
        ]
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let first = StatusBarWorkspacePill.image(pills: pills, leadingImage: nil)
        let second = StatusBarWorkspacePill.image(pills: pills, leadingImage: nil)
        XCTAssertFalse(first.isTemplate)
        XCTAssertEqual(first.size, second.size)

        func draw(_ image: NSImage, in appearance: NSAppearance) throws -> [UInt8] {
            var result: Result<[UInt8], Error>?
            appearance.performAsCurrentDrawingAppearance {
                result = Result { try self.samples(image, scale: 2) }
            }
            return try XCTUnwrap(result).get()
        }

        let firstLight = try draw(first, in: light)
        let firstDark = try draw(first, in: dark)
        let secondDark = try draw(second, in: dark)
        let secondLight = try draw(second, in: light)
        XCTAssertTrue(firstLight.contains { $0 != 0 })
        XCTAssertTrue(secondDark.contains { $0 != 0 })
        XCTAssertNotEqual(firstLight, secondDark)
        XCTAssertTrue(firstLight.elementsEqual(secondLight))
        XCTAssertTrue(firstDark.elementsEqual(secondDark))
    }

    func testWorkspacePillRendersOutwardFullscreenAndFlankingWings() throws {
        XCTAssertEqual(StatusBarWorkspacePill.Badge.fullscreen.symbol, "arrow.down.left.and.arrow.up.right")
        let appearance = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let plain = StatusBarWorkspacePill(label: "Code", isFocused: true, badges: [])
        let fullscreen = StatusBarWorkspacePill(label: "Code", isFocused: true, badges: [.fullscreen])
        let horizontalWings = StatusBarWorkspacePill(
            label: "Code",
            isFocused: true,
            badges: [.before(2, vertical: false), .fullscreen, .after(1, vertical: false)]
        )
        let verticalWings = StatusBarWorkspacePill(
            label: "Code",
            isFocused: false,
            badges: [.before(1, vertical: true), .after(2, vertical: true)]
        )

        func image(_ pill: StatusBarWorkspacePill) -> NSImage {
            StatusBarWorkspacePill.image(pills: [pill], leadingImage: nil)
        }
        let plainImage = image(plain)
        let fullscreenImage = image(fullscreen)
        let horizontal = image(horizontalWings)
        let vertical = image(verticalWings)
        XCTAssertGreaterThan(fullscreenImage.size.width, plainImage.size.width)
        XCTAssertGreaterThan(horizontal.size.width, fullscreenImage.size.width)
        XCTAssertGreaterThan(vertical.size.width, plainImage.size.width)

        let scale: CGFloat = 2
        let halfTip = StatusBarWorkspacePill.tipDepth / 2
        let outside = floor(halfTip * scale) / scale
        let inside = ceil(halfTip * scale) / scale
        var contours: Result<Void, Error>?
        appearance.performAsCurrentDrawingAppearance {
            contours = Result {
                let pointed = try self.renderBitmap(horizontal, scale: scale)
                let rounded = try self.renderBitmap(vertical, scale: scale)
                func alpha(_ bitmap: NSBitmapImageRep, x: CGFloat, y: CGFloat) throws -> CGFloat {
                    let column = Int(x * scale)
                    let row = Int(CGFloat(bitmap.pixelsHigh) - y * scale)
                    return try XCTUnwrap(bitmap.colorAt(x: column, y: row)).alphaComponent
                }
                for x in [outside, horizontal.size.width - outside] {
                    XCTAssertEqual(try alpha(pointed, x: x, y: inside), 0)
                    XCTAssertGreaterThan(try alpha(pointed, x: x, y: horizontal.size.height / 2), 0)
                }
                let pixel = 1 / scale
                XCTAssertEqual(try alpha(rounded, x: pixel, y: pixel), 0)
                for x in [inside, vertical.size.width - inside] {
                    XCTAssertGreaterThan(try alpha(rounded, x: x, y: inside), 0)
                }
            }
        }
        try XCTUnwrap(contours).get()

        let dynamicSamples = try [NSAppearance.Name.aqua, .darkAqua].map { name in
            let currentAppearance = try XCTUnwrap(NSAppearance(named: name))
            var rendered: Result<[UInt8], Error>?
            currentAppearance.performAsCurrentDrawingAppearance {
                rendered = Result { try self.samples(vertical, scale: scale) }
            }
            return try XCTUnwrap(rendered).get()
        }
        XCTAssertNotEqual(dynamicSamples[0], dynamicSamples[1])
    }

    func testCombinedImagesPreserveBothComponentsAndColors() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            var result: Result<Void, Error>?
            appearance.performAsCurrentDrawingAppearance {
                result = Result { try self.checkCombinedImages() }
            }
            try XCTUnwrap(result).get()
        }
    }

    private func checkCombinedImages() throws {
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            NSColor.systemRed.setFill()
            rect.fill()
            return true
        }
        for (layout, symbol) in layoutSymbols {
            let glyph = try expectedGlyph(symbol)
            for isTemplate in [false, true] {
                icon.isTemplate = isTemplate
                let combined = try XCTUnwrap(StatusBarController.statusButtonImage(icon: icon, layout: layout))
                XCTAssertEqual(combined.isTemplate, isTemplate)
                XCTAssertEqual(
                    combined.size.width, icon.size.width + StatusBarController.layoutIconSpacing + glyph.size.width
                )
                let height = max(icon.size.height, glyph.size.height)
                let drawnGlyph = isTemplate
                    ? glyph
                    : try XCTUnwrap(glyph.withSymbolConfiguration(.init(paletteColors: [.labelColor])))
                let expected = NSImage(size: combined.size, flipped: false) { _ in
                    icon.draw(in: NSRect(
                        x: 0, y: (height - icon.size.height) / 2, width: icon.size.width, height: icon.size.height
                    ))
                    drawnGlyph.draw(in: NSRect(
                        x: icon.size.width + StatusBarController.layoutIconSpacing,
                        y: (height - glyph.size.height) / 2,
                        width: glyph.size.width,
                        height: glyph.size.height
                    ))
                    return true
                }
                XCTAssertEqual(try samples(combined), try samples(expected), "\(layout), template=\(isTemplate)")
            }
        }
    }

    func testNativeStatusButtonKeepsTheLayoutImageWhenTheBrandIconIsHidden() throws {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try XCTUnwrap(item.button)
        button.image = StatusBarController.statusButtonImage(icon: nil, layout: .niri)
        button.imagePosition = StatusBarController.labeledImagePosition(
            showIcon: false, hasStateIcon: false, showLayout: true
        )
        let cell = try XCTUnwrap(button.cell)
        let imageRect = cell.imageRect(forBounds: NSRect(origin: .zero, size: cell.cellSize))
        XCTAssertFalse(imageRect.isEmpty)
        XCTAssertEqual(
            StatusBarController.labeledImagePosition(showIcon: false, hasStateIcon: false),
            .noImage
        )
    }

    func testLayoutAccessibilityRetainsExistingStateInformation() {
        for (layout, name) in [
            (ActiveLayoutKind.niri, LayoutType.niri.localizedDisplayName),
            (.dwindle, LayoutType.dwindle.localizedDisplayName)
        ] {
            XCTAssertEqual(
                StatusBarController.statusButtonAccessibilityValue(
                    workspaceLabel: nil, focusedAppName: nil,
                    isRecording: false, isSecureInputActive: false, layout: layout
                ),
                name
            )
            XCTAssertEqual(
                StatusBarController.statusButtonAccessibilityValue(
                    workspaceLabel: "Code", focusedAppName: "Xcode",
                    isRecording: true, isSecureInputActive: true, layout: layout
                ),
                "Recording diagnostics, Secure Input is on, Workspace Code, Focused app Xcode, " + name
            )
        }
    }

    func testLayoutOnlyRefreshesTheStatusItemWithoutProjectingWorkspaceBars() {
        let controller = WindowAdmissionTestSupport.controller(prefix: "StatusBarLayout")
        controller.settings.workspaceBar.enabled = false
        let statusBar = StatusBarController(
            settings: controller.settings, controller: controller, hiddenBarController: controller.hiddenBarController
        )
        controller.statusBarController = statusBar
        XCTAssertFalse(controller.statusBarRefreshIsEnabled)
        controller.settings.statusBar.showLayout = true
        XCTAssertTrue(controller.statusBarRefreshIsEnabled)
        XCTAssertFalse(controller.hasWorkspaceBarDataConsumers)
        XCTAssertTrue(WorldView(controller: controller).barSurfaces().isEmpty)
        controller.settings.statusBar.showLayout = false
        XCTAssertFalse(controller.statusBarRefreshIsEnabled)
    }

    func testNativeWorkspaceLabelReconcilesWithoutRewritingAnUnchangedButton() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "StatusBarLabel")
        let (statusBar, button) = try makeStatusBar(for: controller, showIcon: true)
        let name = try XCTUnwrap(controller.activeStatusBarWorkspaceSummary()?.workspaceRawName)
        controller.settings.statusBar.showLayout = false
        controller.settings.statusBar.showWorkspaceName = true
        statusBar.refreshWorkspaces()
        controller.hasStartedServices = true
        let reconciler = controller.surfaceReconciler
        defer {
            controller.hasStartedServices = false
            reconciler.cleanup()
        }

        controller.settings.workspaces.configurations = [WorkspaceConfiguration(name: name, displayName: "Code")]
        reconciler.noteWorldChanged()
        reconciler.reconcileNow()
        XCTAssertTrue(reconciler.appliedScene.bars.isEmpty)
        XCTAssertEqual(button.title, " Code")
        let image = try XCTUnwrap(button.image)
        reconciler.noteInvalidation(.bars)
        reconciler.reconcileNow()
        XCTAssertTrue(button.image === image)

        controller.settings.workspaces.configurations[0].displayName = "Review"
        reconciler.noteInvalidation(.bars)
        reconciler.reconcileNow()
        XCTAssertTrue(reconciler.appliedScene.bars.isEmpty)
        XCTAssertEqual(button.title, " Review")
        XCTAssertEqual(button.accessibilityValue() as? String, "Workspace Review")
    }

    func testBarAndWindowSubscriptionsStillProjectBarsWithOnlyTheStatusItemVisible() async throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "StatusBarIPC")
        _ = try makeStatusBar(for: controller, showIcon: true)
        let bridge = IPCApplicationBridge(
            controller: controller, appVersion: "0.0.0-test", sessionToken: "session", authorizationToken: "token"
        )
        controller.ipcApplicationBridge = bridge
        let world = WorldView(controller: controller)
        for channel in [IPCSubscriptionChannel.workspaceBar, .windowsChanged, .layoutChanged] {
            let registration = await bridge.registerStream(for: channel)
            XCTAssertFalse(world.barSurfaces().isEmpty, "\(channel)")
            await bridge.unregisterStream(registration)
            XCTAssertTrue(world.barSurfaces().isEmpty, "\(channel)")
        }
        await bridge.shutdown()
    }

    func testHidingTheMenuBarItemKeepsTheStatusMenu() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "StatusBarHidden")
        let statusBar = try makeStatusBarController(for: controller, showIcon: true, enabled: false)
        XCTAssertNil(statusBar.statusButton)
        XCTAssertNotNil(statusBar.settingsMenuModel)
        XCTAssertFalse(controller.statusBarRefreshIsEnabled)
        XCTAssertEqual(controller.workspaceBarManager.menuBarIsDark, WMController.effectiveAppearanceUsesDarkAqua)

        controller.settings.statusBar.enabled = true
        statusBar.applyStatusItemVisibility()
        XCTAssertTrue(try XCTUnwrap(statusBar.statusButton).target === statusBar)
        XCTAssertTrue(controller.statusBarRefreshIsEnabled)

        controller.settings.statusBar.enabled = false
        statusBar.applyStatusItemVisibility()
        XCTAssertNil(statusBar.statusButton)
        XCTAssertNotNil(statusBar.settingsMenuModel)
        XCTAssertFalse(controller.statusBarRefreshIsEnabled)
    }

    func testMissingWorkspaceShowsTheBrandWithoutLosingTheMenuButton() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "StatusBarMissingWorkspace")
        controller.workspaceManager.commitMonitorSessions([:])
        let (statusBar, button) = try makeStatusBar(for: controller, showIcon: false)
        let cell = try XCTUnwrap(button.cell)
        XCTAssertNil(controller.activeStatusBarWorkspaceSummary())
        XCTAssertTrue(button.isEnabled)
        XCTAssertTrue(button.target === statusBar)
        XCTAssertNotNil(button.action)
        XCTAssertEqual(
            button.accessibilityValue() as? String,
            StatusBarController.statusButtonAccessibilityValue(
                workspaceLabel: nil, focusedAppName: nil, isRecording: false, isSecureInputActive: false
            )
        )

        for showIcon in [false, true, false] {
            controller.settings.statusBar.showIcon = showIcon
            statusBar.refreshWorkspaces()
            XCTAssertNotNil(button.image)
            XCTAssertGreaterThan(cell.cellSize.width, 0)
            XCTAssertFalse(cell.imageRect(forBounds: NSRect(origin: .zero, size: cell.cellSize)).isEmpty)
            XCTAssertEqual(button.title, "")
            XCTAssertEqual(button.imagePosition, .imageOnly)
        }

        controller.keyboardModeKind = .paused
        statusBar.refreshWorkspaces()
        XCTAssertNotNil(button.image)
        XCTAssertEqual(button.title, " " + (try XCTUnwrap(StatusBarController.keyboardModeTitle(.paused))))
        XCTAssertEqual(button.imagePosition, .imageLeft)

        controller.keyboardModeKind = .normal
        controller.settings.statusBar.showLayout = false
        statusBar.refreshWorkspaces()
        XCTAssertNotNil(button.image)
        XCTAssertEqual(button.title, "")
        XCTAssertEqual(button.imagePosition, .imageOnly)
    }

    func testWorkspacePillsIgnoreRepeatedAppearanceNotificationsButRedrawForANewAppearance() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "StatusBarPillAppearance")
        controller.settings.statusBar.pillStyle = true
        let (statusBar, button) = try makeStatusBar(for: controller, showIcon: true)
        let initial = try XCTUnwrap(button.image)
        let writes = Mutex(0)
        let observation = button.observe(\.imagePosition) { _, _ in writes.withLock { $0 += 1 } }
        defer { observation.invalidate() }

        statusBar.updateMenuBarAppearance()
        statusBar.updateMenuBarAppearance()
        XCTAssertEqual(writes.withLock { $0 }, 0)
        XCTAssertTrue(button.image === initial)

        let next: NSAppearance.Name = button.effectiveAppearance.name == .darkAqua ? .aqua : .darkAqua
        button.appearance = try XCTUnwrap(NSAppearance(named: next))
        statusBar.updateMenuBarAppearance()
        let updated = try XCTUnwrap(button.image)
        XCTAssertFalse(updated === initial)
        statusBar.updateMenuBarAppearance()
        XCTAssertTrue(button.image === updated)
    }

    func testRefreshingAnUnchangedLayoutKeepsTheSameImage() throws {
        for showIcon in [false, true] {
            let controller = WindowAdmissionTestSupport.controller(prefix: "StatusBarSameImage")
            let (statusBar, button) = try makeStatusBar(for: controller, showIcon: showIcon)
            let layout = try XCTUnwrap(controller.activeStatusBarWorkspaceSummary()).layout
            let image = try XCTUnwrap(button.image)
            XCTAssertTrue(
                image === (showIcon
                    ? StatusBarController.brandedLayoutImage(layout)
                    : StatusBarController.layoutGlyph(layout))
            )
            statusBar.refreshWorkspaces()
            XCTAssertTrue(button.image === image, "showIcon=\(showIcon)")
        }
    }

    func testTheRecordingPulseStopsWithTheAnimations() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "StatusBarPulse")
        let (statusBar, button) = try makeStatusBar(for: controller, showIcon: true)
        button.wantsLayer = true
        statusBar.applyRecordingPulse(to: button, animationsEnabled: true)
        try assertRepeatsForever(button.layer?.animation(forKey: statusBar.recordingPulseKey))
        statusBar.applyRecordingPulse(to: button, animationsEnabled: false)
        XCTAssertNil(button.layer?.animation(forKey: statusBar.recordingPulseKey))
    }

    func testTheUpdateDotIsDrawnOnceAndTheButtonImageIsWrittenOnlyWhenItAppearsOrClears() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "StatusBarCommunityDot")
        let service = CommunityCatalogService()
        let (statusBar, button) = try makeStatusBar(for: controller, showIcon: true, communityService: service)
        let layout = try XCTUnwrap(controller.activeStatusBarWorkspaceSummary()).layout
        let base = try XCTUnwrap(StatusBarController.brandedLayoutImage(layout))
        XCTAssertTrue(button.image === base)
        let writes = Mutex(0)
        let observation = button.observe(\.image) { _, _ in writes.withLock { $0 += 1 } }
        defer { observation.invalidate() }

        service.publish(updates: 1, from: nil)
        let badged = try XCTUnwrap(button.image)
        XCTAssertFalse(badged === base)
        XCTAssertEqual(badged.size, base.size)

        statusBar.refreshWorkspaces()
        service.publish(updates: 2, from: nil)
        statusBar.refreshWorkspaces()
        XCTAssertTrue(button.image === badged)
        XCTAssertEqual(statusBar.communityBadge.renders, 1)
        XCTAssertEqual(writes.withLock { $0 }, 1)

        service.publish(updates: 0, from: nil)
        XCTAssertTrue(button.image === base)
        XCTAssertEqual(writes.withLock { $0 }, 2)
    }

    func testTheUpdateDotKeepsTextOnlyModeWithoutAnImage() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "StatusBarCommunityText")
        let service = CommunityCatalogService()
        let (_, button) = try makeStatusBar(for: controller, showIcon: false, communityService: service)
        controller.settings.statusBar.showLayout = false
        controller.settings.statusBar.showWorkspaceName = true

        service.publish(updates: 1, from: nil)

        XCTAssertEqual(button.imagePosition, .noImage)
        XCTAssertFalse(button.title.isEmpty)
    }

    func testTheUpdateDotTintsATemplateIconForEachAppearance() throws {
        let side = StatusBarController.statusIconPointSize
        let base = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            rect.fill()
            return true
        }
        base.isTemplate = true
        var cache = StatusBadgeCache<Bool>()
        let badged = try XCTUnwrap(cache.badged(key: true) { base })
        XCTAssertFalse(badged.isTemplate)
        let expected = NSImage(size: base.size, flipped: false) { rect in
            base.draw(in: rect)
            NSColor.labelColor.set()
            rect.fill(using: .sourceAtop)
            let diameter = (min(rect.width, rect.height) * StatusBadgeCache<Bool>.dotFraction).rounded(.down)
            NSColor.controlAccentColor.setFill()
            NSBezierPath(ovalIn: NSRect(
                x: rect.maxX - diameter, y: rect.maxY - diameter, width: diameter, height: diameter
            )).fill()
            return true
        }
        var drawn: [[UInt8]] = []
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            var result: Result<([UInt8], [UInt8]), Error>?
            appearance.performAsCurrentDrawingAppearance {
                result = Result { try (self.samples(badged), self.samples(expected)) }
            }
            let (actual, wanted) = try XCTUnwrap(result).get()
            XCTAssertEqual(actual, wanted, "\(name)")
            drawn.append(actual)
        }
        XCTAssertNotEqual(drawn.first, drawn.last)
        XCTAssertEqual(cache.renders, 1)
    }

    private func makeStatusBar(
        for controller: WMController,
        showIcon: Bool,
        communityService: CommunityCatalogService = CommunityCatalogService()
    ) throws -> (StatusBarController, NSStatusBarButton) {
        let statusBar = try makeStatusBarController(
            for: controller, showIcon: showIcon, communityService: communityService
        )
        return (statusBar, try XCTUnwrap(statusBar.statusButton))
    }

    private func makeStatusBarController(
        for controller: WMController,
        showIcon: Bool,
        enabled: Bool = true,
        communityService: CommunityCatalogService = CommunityCatalogService()
    ) throws -> StatusBarController {
        controller.hotkeysEnabled = false
        controller.settings.statusBar.enabled = enabled
        controller.settings.workspaceBar.enabled = false
        controller.settings.hiddenBar.enabled = false
        controller.settings.statusBar.showLayout = true
        controller.settings.statusBar.showWorkspaceName = false
        controller.settings.statusBar.showIcon = showIcon
        let suite = "StatusBarLayoutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let statusBar = StatusBarController(
            settings: controller.settings,
            controller: controller,
            hiddenBarController: controller.hiddenBarController,
            statusItemDefaults: defaults,
            communityService: communityService
        )
        controller.statusBarController = statusBar
        addTeardownBlock {
            statusBar.cleanup()
            defaults.removePersistentDomain(forName: suite)
        }
        statusBar.setup()
        return statusBar
    }

    private func expectedGlyph(_ symbol: String) throws -> NSImage {
        try XCTUnwrap(
            NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: StatusBarController.layoutSymbolPointSize, weight: .regular))
        )
    }

    private func samples(_ image: NSImage, scale: CGFloat = 1) throws -> [UInt8] {
        let bitmap = try renderBitmap(image, scale: scale)
        let data = try XCTUnwrap(bitmap.bitmapData)
        return Array(UnsafeBufferPointer(start: data, count: bitmap.bytesPerRow * bitmap.pixelsHigh))
    }

    private func renderBitmap(_ image: NSImage, scale: CGFloat) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int((image.size.width * scale).rounded(.up)),
            pixelsHigh: Int((image.size.height * scale).rounded(.up)),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh))
        context.cgContext.scaleBy(x: scale, y: scale)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        context.flushGraphics()
        return bitmap
    }
}
