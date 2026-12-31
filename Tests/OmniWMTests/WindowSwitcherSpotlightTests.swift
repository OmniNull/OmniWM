// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WindowSwitcherSpotlightTests: XCTestCase {
    private var shades: [WindowSwitcherShade] = []
    private let registry = OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator())
    private let monitors = (0 ..< 2).map { index in
        let frame = CGRect(x: 40000 + CGFloat(index) * 1200, y: 40000, width: 1200, height: 800)
        return Monitor(
            id: .init(displayId: CGDirectDisplayID(82_000 + index)), displayId: CGDirectDisplayID(82_000 + index),
            frame: frame, visibleFrame: frame, hasNotch: false, name: "Spotlight \(index)"
        )
    }

    private var strip: CGRect {
        CGRect(x: monitors[0].frame.midX - 200, y: monitors[0].frame.minY + 16, width: 400, height: 124)
    }

    private func open(fades: Bool = false) -> WindowSwitcherSpotlight {
        let spotlight = WindowSwitcherSpotlight { [weak self] frame in
            let shade = WindowSwitcherShade(display: frame)
            self?.shades.append(shade)
            return shade
        }
        spotlight.open(monitors: monitors, fades: fades, appearance: NSApp.effectiveAppearance, registry: registry)
        addTeardownBlock { @MainActor in spotlight.shutdown() }
        return spotlight
    }

    private func target(
        _ id: Int, place: CGRect? = nil, on display: Int = 0, radii: WindowCornerRadii = .systemDefault,
        isMinimized: Bool = false
    ) -> WindowSwitcherSpotlight.Target {
        let item = WindowSwitcherItem(
            handle: WindowHandle(id: WindowToken(pid: 1, windowId: id)), title: "Window \(id)", appName: "Zed",
            icon: nil,
            workspace: WindowSwitcherWorkspace(tag: "1", name: "Code"), isMinimized: isMinimized
        )
        return .init(
            item: item, name: WindowSwitcherName(text: item.title), place: place,
            display: monitors[display].displayId, radii: radii,
            size: CGSize(width: 900, height: 600)
        )
    }

    func testOnlyTheWindowStaysLitAndTheOtherDisplayGetsDarkToo() {
        let spotlight = open()
        let place = CGRect(x: monitors[1].frame.minX + 100, y: monitors[1].frame.minY + 200, width: 500, height: 400)
        spotlight.show(target(1, place: place, on: 1), strip: strip)
        XCTAssertEqual(shades.count, monitors.count)
        let here = shades[1], there = shades[0]
        let local = place.offsetBy(dx: -monitors[1].frame.minX, dy: -monitors[1].frame.minY)
        XCTAssertEqual(here.hole.frame, local)
        XCTAssertEqual(here.ring.frame, local)
        XCTAssertFalse(here.hole.isHidden)
        XCTAssertNil(here.darkness.backgroundColor)
        XCTAssertGreaterThanOrEqual(here.hole.rimWidth, hypot(here.frame.width, here.frame.height))
        XCTAssertTrue(here.card.isHidden)
        XCTAssertTrue(there.hole.isHidden)
        XCTAssertTrue(there.ring.isHidden)
        XCTAssertNotNil(there.darkness.backgroundColor)
        XCTAssertTrue(shades.allSatisfy(\.ignoresMouseEvents))
        XCTAssertFalse(spotlight.showsPicture(at: place.center))
    }

    func testAWindowCutOffAtTheSeamLightsUpOnItsOwnDisplay() {
        let spotlight = open()
        let seam = monitors[0].frame.maxX
        let place = CGRect(x: seam - 200, y: monitors[0].frame.minY + 200, width: 700, height: 400)
        XCTAssertTrue(monitors[1].frame.contains(place.center))
        spotlight.show(target(1, place: place), strip: strip)
        XCTAssertEqual(shades.map(\.hole.isHidden), [false, true])
        XCTAssertEqual(shades.map(\.ring.isHidden), [false, true])
        XCTAssertTrue(monitors[0].frame.contains(spotlight.stage?.tag ?? .null))
    }

    func testTheHoleTakesEachCornerOfTheWindow() {
        let spotlight = open()
        let radii = WindowCornerRadii(topLeft: 26, topRight: 26, bottomLeft: 0, bottomRight: 0)
        let place = CGRect(x: monitors[0].frame.minX + 100, y: monitors[0].frame.minY + 200, width: 500, height: 400)
        spotlight.show(target(1, place: place, radii: radii), strip: strip)
        for edge in [shades[0].hole, shades[0].ring] {
            XCTAssertEqual(edge.cornerRadii.topLeft.width, radii.topLeft)
            XCTAssertEqual(edge.cornerRadii.topRight.width, radii.topRight)
            XCTAssertEqual(edge.cornerRadii.bottomLeft.width, radii.bottomLeft)
            XCTAssertEqual(edge.cornerRadii.bottomRight.width, radii.bottomRight)
        }
    }

    func testAPictureInTheMiddleTakesTheClickAndOnlyItsOwnImage() throws {
        let spotlight = open()
        let chosen = target(1)
        spotlight.show(chosen, strip: strip)
        let shade = shades[0]
        XCTAssertFalse(shade.card.isHidden)
        XCTAssertTrue(shade.hole.isHidden)
        XCTAssertNotNil(shade.darkness.backgroundColor)
        XCTAssertEqual(shades.map(\.ignoresMouseEvents), [false, true])
        let middle = try XCTUnwrap(spotlight.stage).lit.center
        XCTAssertTrue(spotlight.showsPicture(at: middle))
        XCTAssertFalse(spotlight.showsPicture(at: monitors[0].frame.origin))

        XCTAssertFalse(shade.showsPicture)
        spotlight.fill(try makeOverviewPreviewFrame(), for: target(2).item.handle)
        XCTAssertFalse(shade.showsPicture)
        spotlight.fill(try makeOverviewPreviewFrame(), for: chosen.item.handle)
        XCTAssertTrue(shade.showsPicture)
        weak var last: OverviewPreviewFrame?
        try autoreleasepool {
            let frame = try makeOverviewPreviewFrame()
            last = frame
            let third = target(3)
            spotlight.show(third, strip: strip)
            spotlight.fill(frame, for: third.item.handle)
        }
        XCTAssertNotNil(last)
        spotlight.show(target(4), strip: strip)
        XCTAssertFalse(shade.showsPicture)
    }

    func testAClickChoosesOnlyTheWindowItStartedOn() throws {
        let spotlight = open()
        spotlight.show(target(1), strip: strip)
        let shade = shades[0], middle = try XCTUnwrap(spotlight.stage).lit.center
        var clicks = 0
        spotlight.onPictureClick = { clicks += 1 }
        shade.onRelease(middle)
        XCTAssertEqual(clicks, 0)
        shade.onPress()
        shade.onRelease(monitors[0].frame.origin)
        XCTAssertEqual(clicks, 0)
        shade.onPress()
        spotlight.show(target(2), strip: strip)
        shade.onRelease(middle)
        XCTAssertEqual(clicks, 0)
        shade.onPress()
        shade.onRelease(middle)
        XCTAssertEqual(clicks, 1)
    }

    func testAMinimizedWindowShowsItsIconInsteadOfAnOldPicture() throws {
        let spotlight = open()
        let minimized = target(1, isMinimized: true)
        spotlight.show(minimized, strip: strip)
        spotlight.fill(try makeOverviewPreviewFrame(), for: minimized.item.handle)
        XCTAssertFalse(shades[0].card.isHidden)
        XCTAssertFalse(shades[0].showsPicture)
    }

    func testEverythingArrivesSoftlyGoesAtOnceAndTheWindowsAreReused() {
        let spotlight = open(fades: true)
        spotlight.show(target(1), strip: strip)
        XCTAssertTrue(shades.allSatisfy(\.isVisible))
        XCTAssertTrue(shades.allSatisfy { $0.contentView?.layer?.animationKeys()?.isEmpty == false })
        spotlight.close()
        XCTAssertFalse(shades.contains(where: \.isVisible))
        XCTAssertTrue(shades.allSatisfy { $0.contentView?.layer?.animationKeys() == nil })
        XCTAssertNil(spotlight.stage)
        spotlight.open(monitors: monitors, fades: false, appearance: NSApp.effectiveAppearance, registry: registry)
        XCTAssertEqual(shades.count, monitors.count)
        XCTAssertTrue(shades.allSatisfy(\.isVisible))
        XCTAssertTrue(shades.allSatisfy { $0.contentView?.layer?.animationKeys() == nil })
    }

    func testTheDarknessStaysBelowTheMenuBarAndTheSwitcher() {
        _ = open()
        for shade in shades {
            XCTAssertLessThan(shade.level.rawValue, NSWindow.Level.mainMenu.rawValue)
            XCTAssertGreaterThan(shade.level.rawValue, NSWindow.Level.modalPanel.rawValue)
            XCTAssertFalse(shade.canBecomeKey)
        }
    }
}
