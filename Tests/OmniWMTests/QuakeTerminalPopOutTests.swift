// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import GhosttyKit
@testable import OmniWM
import XCTest

@MainActor
final class QuakeTerminalPopOutTests: XCTestCase {
    func testTitleBarIsSolidByDefaultAndOnlyItsBackingToggles() throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        let popOut = QuakeTerminalPopOut(manager: fixture.manager)
        let panel = QuakeTerminalWindow()
        defer { panel.close() }
        let content = try XCTUnwrap(panel.contentView)
        XCTAssertTrue(popOut.present(from: panel, focusedView: nil))
        let tile = try XCTUnwrap(popOut.window)
        defer { tile.close() }
        let background = try XCTUnwrap(popOut.titleBarBackground)
        XCTAssertFalse(background.isHidden)
        XCTAssertEqual(background.fillColor.alphaComponent, 1)
        XCTAssertEqual(tile.backgroundColor.alphaComponent, 0)
        for size in [CGSize(width: 650, height: 430), CGSize(width: 900, height: 540)] {
            tile.setContentSize(size)
            tile.contentView?.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(background.frame.height, 0)
            XCTAssertEqual(background.frame.minY, content.frame.maxY)
            XCTAssertEqual(background.frame.maxY, tile.contentView?.bounds.maxY)
            XCTAssertEqual(content.frame, tile.contentLayoutRect)
        }
        let frame = content.frame
        popOut.setTransparentTitleBar(true)
        XCTAssertTrue(background.isHidden)
        XCTAssertEqual(content.frame, frame)
        popOut.setTransparentTitleBar(false)
        XCTAssertFalse(background.isHidden)
        tile.close()
        XCTAssertTrue(content.translatesAutoresizingMaskIntoConstraints)
        XCTAssertTrue(panel.contentView === content)
        fixture.controller.settings.quakeTerminal.transparentPopOutTitleBar = true
        XCTAssertTrue(popOut.present(from: panel, focusedView: nil))
        XCTAssertEqual(popOut.titleBarBackground?.isHidden, true)
        popOut.window?.close()
    }

    func testWindowParticipatesInTilingAndRetiresOnClose() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            let fixture = try HostedSettingsWindowFixture(layout: layout)
            defer { fixture.close() }
            let popOut = QuakeTerminalPopOut(manager: fixture.manager)
            let panel = QuakeTerminalWindow()
            defer { panel.close() }
            let frame = panel.frame
            let content = try XCTUnwrap(panel.contentView)
            XCTAssertTrue(popOut.present(from: panel, focusedView: nil))
            let tile = try XCTUnwrap(popOut.window)
            defer { tile.close() }
            let token = WindowToken(ownWindow: tile)
            let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: token))
            XCTAssertEqual(entry.mode, .tiling)
            XCTAssertEqual(entry.workspaceId, fixture.first)
            XCTAssertTrue(tile.delegate === fixture.manager)
            XCTAssertEqual(tile.level, .normal)
            XCTAssertFalse(tile.collectionBehavior.contains(.canJoinAllSpaces))
            XCTAssertFalse(popOut.present(from: panel, focusedView: nil))
            XCTAssertTrue(content.window === tile)
            await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
            XCTAssertTrue(tile.isVisible)
            XCTAssertNotEqual(tile.frame.size, frame.size)
            await fixture.activate(fixture.second)
            XCTAssertFalse(tile.isVisible)
            await fixture.activate(fixture.first)
            XCTAssertTrue(tile.isVisible)
            XCTAssertTrue(fixture.manager.close(token))
            XCTAssertNil(popOut.window)
            XCTAssertTrue(panel.contentView === content)
            XCTAssertNil(fixture.controller.workspaceManager.entry(for: token))
            XCTAssertNil(fixture.manager.windows[token])
        }
    }

    func testGhosttyActionMovesLiveTabsAndRestoresTheSameShell() async throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        let config = TestTemporaryDirectory.make()
        try "command = /bin/zsh -f\nshell-integration = none\n".write(to: config, atomically: true, encoding: .utf8)
        var operations = QuakeGhosttyConfigOperations.live
        operations.loadDefaultFiles = { ghosttyConfig in
            config.path.withCString { ghostty_config_load_file(ghosttyConfig, $0) }
        }
        let quake = QuakeTerminalController(
            settings: fixture.controller.settings, motionPolicy: MotionPolicy(animationsEnabled: false),
            windowManager: fixture.manager, ghosttyConfigBuilder: QuakeGhosttyConfigBuilder(operations: operations)
        )
        defer { quake.cleanup() }
        quake.setup()
        quake.toggle()
        let panel = try XCTUnwrap(quake.window)
        let first = try XCTUnwrap(panel.firstResponder as? GhosttySurfaceView)
        await perform("new_tab", on: try XCTUnwrap(first.ghosttySurface))
        let second = try XCTUnwrap(panel.firstResponder as? GhosttySurfaceView)
        XCTAssertFalse(first === second)
        let surface = try XCTUnwrap(second.ghosttySurface)
        let pid = try await shellPID(on: surface)
        let originalFrame = panel.frame
        let container = try XCTUnwrap(panel.contentView)
        XCTAssertEqual(ghostty_surface_foreground_pid(surface), pid)

        try await pressPopOutShortcut(in: second)
        let tile = try XCTUnwrap(quake.activeWindow)
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(container.window === tile)
        XCTAssertTrue(tile.firstResponder === second)
        XCTAssertTrue(second.window === tile)
        quake.applyGeometryToVisibleWindow()
        XCTAssertEqual(panel.frame, originalFrame)
        await perform("previous_tab", on: surface)
        XCTAssertTrue(tile.firstResponder === first)
        await perform("next_tab", on: try XCTUnwrap(first.ghosttySurface))
        XCTAssertTrue(tile.firstResponder === second)

        await perform("toggle_quick_terminal", on: surface)
        XCTAssertTrue(quake.activeWindow === panel)
        XCTAssertTrue(panel.contentView === container)
        XCTAssertTrue(panel.firstResponder === second)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.frame, originalFrame)
        XCTAssertEqual(try XCTUnwrap(second.ghosttySurface), surface)
        XCTAssertEqual(ghostty_surface_foreground_pid(surface), pid)
        XCTAssertFalse(ghostty_surface_process_exited(surface))
        XCTAssertTrue(fixture.manager.windows.isEmpty)

        quake.togglePopOut()
        quake.activeWindow?.performClose(nil)
        XCTAssertFalse(quake.visible)
        quake.toggle()
        XCTAssertTrue(panel.firstResponder === second)
        XCTAssertEqual(second.ghosttySurface, surface)
        XCTAssertNotNil(first.ghosttySurface)
    }

    // Ghostty initially reports its launcher as the foreground process. Wait for zsh itself.
    private func shellPID(on surface: ghostty_surface_t) async throws -> UInt64 {
        let marker = TestTemporaryDirectory.make()
        let path = marker.path.replacingOccurrences(of: "'", with: "'\\''")
        let command = "print -r -- $$ > '\(path)'"
        command.withCString { ghostty_surface_text(surface, $0, UInt(command.utf8.count)) }
        var enter = ghostty_input_key_s()
        enter.keycode = 36
        enter.action = GHOSTTY_ACTION_PRESS
        _ = ghostty_surface_key(surface, enter)
        enter.action = GHOSTTY_ACTION_RELEASE
        _ = ghostty_surface_key(surface, enter)
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if let output = try? String(contentsOf: marker, encoding: .utf8),
               let pid = UInt64(output.trimmingCharacters(in: .whitespacesAndNewlines))
            {
                return pid
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: marker.path])
    }

    private func pressPopOutShortcut(in view: GhosttySurfaceView) async throws {
        let window = try XCTUnwrap(view.window)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 1,
            windowNumber: window.windowNumber, context: nil, characters: "P",
            charactersIgnoringModifiers: "P", isARepeat: false, keyCode: 35
        ))
        view.keyDown(with: event)
        await drainMainQueue()
    }

    private func perform(_ action: String, on surface: ghostty_surface_t) async {
        XCTAssertTrue(ghostty_surface_binding_action(surface, action, UInt(action.utf8.count)), action)
        await drainMainQueue()
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
