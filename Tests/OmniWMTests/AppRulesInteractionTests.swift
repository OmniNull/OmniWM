// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import QuartzCore
import SwiftUI
import Vision
import XCTest

@MainActor
final class AppRulesSidebarRowsTests: XCTestCase {
    func testBadgeCountsActionsAndKeepsTheConditionVisible() {
        let title = "Report"
        let workspace = "Office"
        var rule = AppRule(
            bundleId: "com.apple.TextEdit", titleSubstring: title, layout: .tile,
            assignToWorkspace: workspace, borderPlacement: .above
        )
        let summary = AppRuleRowSummary(rule)
        let additional = ["Workspace \(workspace)", "Border above window"]
        XCTAssertEqual(summary.badge, "Tile +\(additional.count)")
        XCTAssertEqual(summary.effects, (["Tile"] + additional).joined(separator: "\n"))
        XCTAssertEqual(summary.detail, "Title contains “\(title)”")
        rule.layout = nil
        rule.assignToWorkspace = nil
        XCTAssertEqual(AppRuleRowSummary(rule).badge, "Border")
        rule.borderPlacement = nil
        XCTAssertNil(AppRuleRowSummary(rule).badge)
        rule.layout = .ignore
        rule.assignToWorkspace = "3"
        XCTAssertEqual(AppRuleRowSummary(rule).badge, WindowRuleLayoutAction.ignore.displayName)
    }

    func testSourceSearchKeepsScriptRowsSeparateFromEditableRules() {
        let base = AppRule(bundleId: "com.apple.TextEdit", layout: .tile)
        let script = ConfigScriptRule(
            rule: AppRule(id: base.id, bundleId: "com.apple.calculator", layout: .float),
            source: "profiles/work.luau", line: 12
        )
        let second = ConfigScriptRule(
            rule: AppRule(bundleId: "com.apple.finder", layout: .tile), source: "init.luau", line: 5
        )
        let scripts = [script, second]
        let index = AppRuleListIndex(rules: [base], scriptRules: scripts) { _ in nil }
        let all = index.matching("")
        XCTAssertEqual(all.rules.map { index.rules[$0.index] }, [base])
        XCTAssertEqual(all.scriptRules.map { index.scripts[$0.index] }, scripts)
        XCTAssertEqual(index.configuredIDs, [base.id])

        let location = "\(script.source):\(script.line)"
        for query in [location, "WORK.LUAU", script.rule.displayLabel, "float"] {
            let found = index.matching(query)
            XCTAssertTrue(found.rules.isEmpty)
            XCTAssertEqual(found.scriptRules.map { index.scripts[$0.index] }, [script])
            XCTAssertEqual(found.scriptRules.first.map { index.scripts[$0.index].sourceLocation }, location)
            XCTAssertTrue(index.configuredIDs.contains(script.rule.id))
        }
        let scriptIndex = AppRuleListIndex(rules: [], scriptRules: scripts) { _ in nil }
        let scriptOnly = scriptIndex.matching(second.source)
        XCTAssertTrue(scriptOnly.rules.isEmpty)
        XCTAssertEqual(scriptOnly.scriptRules.map { scriptIndex.scripts[$0.index] }, [second])
        XCTAssertTrue(scriptIndex.configuredIDs.isEmpty)
    }
}

#if OMNIWM_LIVE_CHECKS

    @MainActor
    final class AppRulesInteractionTests: XCTestCase {
        private static let wideSize = NSSize(width: 1040, height: 680)
        private static let narrowSize = NSSize(width: 700, height: 680)

        func testDraggingTheDividerResizesTheRuleListUpToTheEditorReserve() async throws {
            let fixture = try Fixture(layoutDirection: .leftToRight)
            defer { fixture.close() }
            try await fixture.present()

            let change: CGFloat = 80
            try await fixture.dragDivider(by: change)
            XCTAssertEqual(fixture.editorState.sidebarWidth, AppRulesSidebarSizing.standard + change)

            try await fixture.dragDivider(by: Self.wideSize.width)
            let available = Self.wideSize.width - 2 * AppRulesSidebarSizing.inset
            let maximum = available - AppRulesSidebarSizing.minimumEditorWidth - AppRulesSidebarSizing.handleWidth
            XCTAssertEqual(fixture.editorState.sidebarWidth, maximum)
        }

        func testDraggingTheDividerTowardTheEditorWidensTheRuleListRightToLeft() async throws {
            let fixture = try Fixture(layoutDirection: .rightToLeft)
            defer { fixture.close() }
            try await fixture.present()

            let growth: CGFloat = 30
            try await fixture.dragDivider(by: -growth)
            XCTAssertEqual(fixture.editorState.sidebarWidth, AppRulesSidebarSizing.standard + growth)
        }

        func testDragInterruptedByTheNarrowLayoutDoesNotLeakItsStartingWidth() async throws {
            let fixture = try Fixture(layoutDirection: .leftToRight)
            defer { fixture.close() }
            try await fixture.present()

            let initialDrag: CGFloat = 70
            let nextDrag: CGFloat = 10
            let start = fixture.dividerPoint()
            try fixture.send(.leftMouseDown, at: start)
            try fixture.send(.leftMouseDragged, at: NSPoint(x: start.x + initialDrag, y: start.y))
            await fixture.display()
            XCTAssertEqual(fixture.editorState.sidebarWidth, AppRulesSidebarSizing.standard + initialDrag)
            await fixture.resize(to: Self.narrowSize)
            try fixture.send(.leftMouseUp, at: NSPoint(x: start.x + initialDrag, y: start.y))
            await fixture.resize(to: Self.wideSize)

            try await fixture.dragDivider(by: nextDrag)
            XCTAssertEqual(fixture.editorState.sidebarWidth, AppRulesSidebarSizing.standard + initialDrag + nextDrag)
        }

        func testCrossingTheWideBreakpointKeepsTheAppliedRuleAndUndo() async throws {
            let fixture = try Fixture(layoutDirection: .leftToRight)
            defer { fixture.close() }
            try await fixture.present()

            let original = fixture.settings.appRules
            var edited = original
            let first = try XCTUnwrap(edited.indices.first)
            edited[first].layout = .float
            try await fixture.click("Float")
            for size in [Self.wideSize, Self.narrowSize, Self.wideSize] {
                await fixture.resize(to: size)
                XCTAssertEqual(fixture.settings.appRules, edited)
                XCTAssertNoThrow(try fixture.renderedBounds(for: "Window layout"))
            }
            fixture.navigation.undo.undo()
            XCTAssertEqual(fixture.settings.appRules, original)
        }

        func testArrowKeysMoveTheFocusedDivider() async throws {
            let fixture = try Fixture(layoutDirection: .leftToRight)
            defer { fixture.close() }
            try await fixture.present()

            let point = fixture.dividerPoint()
            try fixture.send(.leftMouseDown, at: point)
            try fixture.send(.leftMouseUp, at: point)
            await fixture.display()
            try fixture.pressArrow(NSRightArrowFunctionKey, keyCode: 124)
            await fixture.display()
            XCTAssertEqual(
                fixture.editorState.sidebarWidth,
                AppRulesSidebarSizing.standard + AppRulesSidebarSizing.keyboardStep
            )
            try fixture.pressArrow(NSLeftArrowFunctionKey, keyCode: 123)
            await fixture.display()
            XCTAssertEqual(fixture.editorState.sidebarWidth, AppRulesSidebarSizing.standard)
        }

        @MainActor
        private final class Fixture {
            let window: NSWindow
            let navigation = SettingsNavigationModel()
            let editorState = AppRulesEditorState()
            let settings: SettingsStore
            private let directory: URL
            private let layoutDirection: LayoutDirection
            private let originalActivationPolicy: NSApplication.ActivationPolicy

            init(layoutDirection: LayoutDirection) throws {
                self.layoutDirection = layoutDirection
                originalActivationPolicy = NSApplication.shared.activationPolicy()
                XCTAssertTrue(NSApp.setActivationPolicy(.accessory))
                directory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("AppRulesInteractionTests-\(UUID().uuidString)")
                settings = SettingsStore(
                    persistence: SettingsFilePersistence(
                        directory: directory.appendingPathComponent("config"), startWatching: false, deferSaves: false
                    ),
                    runtimeState: RuntimeStateStore(
                        directory: directory.appendingPathComponent("state"),
                        deferSaves: false
                    ),
                    autosaveEnabled: false
                )
                settings.workspaceBar.enabled = false
                settings.island.enabled = false
                settings.animationsEnabled = false
                settings.hotkeyBindings = []
                settings.appRules = [AppRule(bundleId: "com.example.Editor", layout: .tile)]
                let controller = WMController(
                    settings: settings,
                    clipboardHistoryDirectory: directory.appendingPathComponent("clipboard"),
                    diagnosticsDirectory: directory.appendingPathComponent("diagnostics"),
                    ownedWindowRegistry: OwnedWindowRegistry()
                )
                window = KeyPanel(
                    contentRect: NSRect(origin: .zero, size: AppRulesInteractionTests.wideSize),
                    styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false
                )
                window.animationBehavior = .none
                window.hasShadow = false
                window.isReleasedWhenClosed = false
                let host = NSHostingController(
                    rootView: AppRulesView(
                        settings: settings, controller: controller, editorState: editorState
                    )
                    .environment(navigation)
                    .environment(\.locale, Locale(identifier: "en"))
                    .environment(\.layoutDirection, layoutDirection)
                    .transaction { $0.animation = nil }
                )
                host.sizingOptions = []
                window.contentViewController = host
                window.setContentSize(AppRulesInteractionTests.wideSize)
            }

            func present() async throws {
                window.center()
                window.makeKeyAndOrderFront(nil)
                await display()
                _ = try XCTUnwrap(
                    window.isKeyWindow ? window : nil,
                    "The test window must become key; run App Rules interaction checks in an unlocked session"
                )
            }

            func display() async {
                await withCheckedContinuation { continuation in
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    CATransaction.setCompletionBlock { continuation.resume() }
                    NSApp.updateWindows()
                    window.contentView?.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                    CATransaction.commit()
                    CATransaction.flush()
                }
            }

            func resize(to size: NSSize) async {
                window.setContentSize(size)
                await display()
            }

            func dividerPoint() -> NSPoint {
                let bounds = window.contentView?.bounds ?? .zero
                let inset = AppRulesSidebarSizing.inset + editorState.sidebarWidth + AppRulesSidebarSizing
                    .handleWidth / 2
                let x = layoutDirection == .rightToLeft ? bounds.maxX - inset : bounds.minX + inset
                return window.contentView?.convert(NSPoint(x: x, y: bounds.midY), to: nil) ?? .zero
            }

            func dragDivider(by offset: CGFloat) async throws {
                let start = dividerPoint()
                try send(.leftMouseDown, at: start)
                for step in 1 ... 4 {
                    try send(.leftMouseDragged, at: NSPoint(x: start.x + offset * CGFloat(step) / 4, y: start.y))
                }
                try send(.leftMouseUp, at: NSPoint(x: start.x + offset, y: start.y))
                await display()
            }

            func send(_ type: NSEvent.EventType, at point: NSPoint) throws {
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                    pressure: type == .leftMouseUp ? 0 : 1
                ))
                window.sendEvent(event)
            }

            func pressArrow(_ functionKey: Int, keyCode: UInt16) throws {
                let characters = try String(XCTUnwrap(UnicodeScalar(functionKey)))
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    let event = try XCTUnwrap(NSEvent.keyEvent(
                        with: type, location: .zero, modifierFlags: [.function, .numericPad],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil,
                        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
                        keyCode: keyCode
                    ))
                    window.sendEvent(event)
                }
            }

            func click(_ title: String) async throws {
                await display()
                let bounds = try renderedBounds(for: title)
                let view = try XCTUnwrap(window.contentView)
                let y = view.isFlipped ? view.bounds.maxY - bounds.midY * view.bounds.height
                    : view.bounds.minY + bounds.midY * view.bounds.height
                let point = view.convert(NSPoint(x: view.bounds.minX + bounds.midX * view.bounds.width, y: y), to: nil)
                try send(.leftMouseDown, at: point)
                try send(.leftMouseUp, at: point)
                await display()
            }

            func renderedBounds(for title: String) throws -> CGRect {
                let view = try XCTUnwrap(window.contentView)
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["en-US"]
                request.customWords = [title]
                try VNImageRequestHandler(cgImage: XCTUnwrap(bitmap.cgImage)).perform([request])
                return try XCTUnwrap((request.results ?? []).compactMap { observation -> CGRect? in
                    guard let text = observation.topCandidates(1).first,
                          let range = text.string.range(of: title, options: [.caseInsensitive]) else { return nil }
                    return try text.boundingBox(for: range)?.boundingBox
                }.max { $0.midY < $1.midY }, "Missing rendered text: \(title)")
            }

            func close() {
                window.contentViewController = nil
                window.close()
                _ = NSApp.setActivationPolicy(originalActivationPolicy)
                try? FileManager.default.removeItem(at: directory)
            }
        }

        private final class KeyPanel: NSPanel {
            override var canBecomeKey: Bool {
                true
            }
        }
    }
#endif
