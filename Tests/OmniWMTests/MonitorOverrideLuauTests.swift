// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

#if OMNIWM_LIVE_CHECKS
    import AppKit
    import SwiftUI
    import Vision
#endif

final class MonitorOverrideLuauTests: XCTestCase {
    private let overrides = [
        "monitorBarOverrides": "enabled = false",
        "monitorOrientationOverrides": "orientation = \"vertical\"",
        "monitorNiriOverrides": "visibleContainerCount = 2",
        "monitorDwindleOverrides": "defaultSplitRatio = 0.6",
        "monitorGapOverrides": "outerGapTop = 4.0"
    ]

    func testGeneratedDefaultsHaveNoOverrideRows() throws {
        let data = try SettingsLuauDocument.initialSource(.defaults())
        let tree = try SettingsLuauFixture.fields(in: data)
        for key in overrides.keys {
            if let field = tree[key] { XCTAssertEqual(field, .record([:]), key) }
        }
        let result = try SettingsLuauDocument(data)
        XCTAssertEqual(result.export, .defaults())
    }

    func testDocumentedOverridesCanBeWrittenAndCleared() throws {
        for (key, value) in overrides {
            let id = key == "monitorOrientationOverrides" ? "" : "id = '\(UUID().uuidString)', "
            let added = Data("return { \(key) = { { \(id)monitorName = 'Example display', \(value) } } }".utf8)
            let export = try SettingsLuauFixture.decode(added)
            let saved = try SettingsLuauDocument.initialSource(export)
            guard case let .list(rows) = try SettingsLuauFixture.fields(in: saved)[key] else {
                return XCTFail("Missing saved override: \(key)")
            }
            XCTAssertEqual(rows.count, 1, key)
            XCTAssertEqual(try SettingsLuauFixture.decode(saved), export, key)
            XCTAssertNotEqual(export, .defaults(), key)
            let cleared = try SettingsLuauFixture.editing(saved, to: .defaults())
            XCTAssertEqual(try SettingsLuauFixture.decode(cleared), .defaults(), key)
        }
    }

    func testExplicitEmptyOverridesUseDefaults() throws {
        let fields = overrides.mapValues { _ in SettingsLuauValue.list([]) }
        XCTAssertEqual(try SettingsLuauFixture.decode(SettingsLuauFixture.source(fields)), .defaults())
    }

    func testUnknownOverrideKeysRejectTheFile() {
        for key in overrides.keys {
            let source = Data("return { \(key) = { { monitorName = 'Example display', futureOverride = true } } }".utf8)
            XCTAssertThrowsError(try SettingsLuauFixture.decode(source)) { error in
                XCTAssertTrue(
                    error.localizedDescription.contains("\(key)[0].futureOverride"),
                    error.localizedDescription
                )
            }
        }
    }

    func testMalformedOverridesRejectTheFile() {
        for key in overrides.keys {
            for value in ["false", "3", "'invalid'", "{ 3 }", "{ { monitorName = 3 } }", "{ invalid = true }"] {
                let malformed = Data("return { \(key) = \(value) }".utf8)
                XCTAssertThrowsError(try SettingsLuauFixture.decode(malformed), "\(key) = \(value)")
            }
        }
    }
}

#if OMNIWM_LIVE_CHECKS
    @MainActor
    extension MonitorOverrideLuauTests {
        func testNativeDisplayPickersReadAndClearDisconnectedLuauOverrides() async throws {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let persistence = SettingsFilePersistence(directory: directory, startWatching: false, deferSaves: false)
            let uuid = UUID()
            try Data("""
            return {
                workspaceBar = { enabled = false },
                monitorGapOverrides = { { \(displayFields(uuid)), innerGap = 17 } },
                monitorNiriOverrides = { { \(displayFields(uuid)), visibleContainerCount = 4, fitToVisibleContainerCount = false } },
                monitorDwindleOverrides = { { \(displayFields(uuid)), defaultSplitRatio = 1.3 } },
                monitorBarOverrides = { { \(displayFields(uuid)), xOffset = 47 } },
            }
            """.utf8).write(to: persistence.fileURL)
            let settings = SettingsStore(
                persistence: persistence,
                runtimeState: RuntimeStateStore(directory: directory)
            )
            let controller = WMController(
                settings: settings, clipboardHistoryDirectory: directory.appendingPathComponent("clipboard"),
                diagnosticsDirectory: directory.appendingPathComponent("diagnostics"),
                ownedWindowRegistry: OwnedWindowRegistry()
            )
            let panel = OverridePickerPanel()
            defer { panel.close() }
            var expected = settings.toExport()
            let pages: [(String, AnyView, [String])] = [
                (
                    "spacing",
                    AnyView(SpacingSettingsPage(settings: settings, controller: controller)),
                    ["Override", "Inherited", "17", "pt"]
                ),
                (
                    "niri",
                    AnyView(NiriSettingsTab(settings: settings, controller: controller)),
                    ["Custom", "Saved Visible Container Count"]
                ),
                ("dwindle", AnyView(DwindleSettingsTab(settings: settings, controller: controller)), ["Custom", "1.3"])
            ]
            for (name, page, labels) in pages {
                await panel.present(page)
                try await panel.selectSavedDisplay(from: "All Displays")
                try panel.observe(["Offline Test Panel (Disconnected)"] + labels, snapshot: name)
                try panel.click(name == "spacing" ? "Reset Spacing Overrides" : "Reset Display Overrides")
                await panel.draw()
                switch name {
                case "spacing": expected.monitorGapSettings = []
                case "niri": expected.monitorNiriSettings = []
                default: expected.monitorDwindleSettings = []
                }
                XCTAssertEqual(try SettingsLuauFixture.decode(Data(contentsOf: persistence.fileURL)), expected)
                try panel.observe(["All Displays"], snapshot: "\(name)-reset")
            }

            let shell = directory.appendingPathComponent("shell")
            try ShellStyleFixture.installAll(into: shell)
            let profileFile = shell.appendingPathComponent("shell.luau")
            try Data("""
            return { profile = "default", profiles = {
                lake = { monitorBarOverrides = { { \(displayFields(uuid)), height = 63 } } }
            } }
            """.utf8).write(to: profileFile)
            let configuration = ShellConfigurationCoordinator(shellDirectory: shell)
            try await configuration.ensureLoaded()
            let editor = ShellDesktopEditor(configuration: configuration, settings: settings, controller: controller)
            _ = await editor.selectStyle("lake")
            let navigation = SettingsNavigationModel()
            navigation.proceed(to: SettingsRoute(section: .styles))
            let ready = expectation(description: "Bar editor loaded")
            await panel.present(
                ShellDesktopEditorPage(editor: editor)
                    .environment(navigation)
                    .environment(\.shellDesktopEditorReady, ShellDesktopEditorObserver { _ in ready.fulfill() })
            )
            await fulfillment(of: [ready], timeout: failureBound)
            await panel.draw()
            try panel.observe(["Display"], snapshot: "bar-initial")
            try await panel.selectSavedDisplay(from: "All Displays (sample preview)")
            try panel.click("Widget Lanes", disclosure: true)
            await panel.draw()
            try panel.click("Priority", disclosure: true)
            await panel.draw()
            try panel.observe(
                ["Offline Test Panel (Disconnected)", "Lake", "Bar Thickness", "63"],
                snapshot: "bar-style"
            )

            let sharedBeforeReset = try Data(contentsOf: persistence.fileURL)
            let saved = expectation(description: "Selected style reset is saved")
            configuration.onSave = { _ in saved.fulfill() }
            try panel.click("Reset Display Overrides")
            guard await XCTWaiter.fulfillment(of: [saved], timeout: failureBound) == .completed else {
                return XCTFail("Selected style reset was not saved. \(editor.problem ?? "")")
            }
            await editor.reload()
            await panel.draw()
            XCTAssertNil(try ShellLuauFixture.table(at: profileFile)["profiles"]?["lake"]?["monitorBarOverrides"])
            XCTAssertEqual(try Data(contentsOf: persistence.fileURL), sharedBeforeReset)
            let resetProfile = try Data(contentsOf: profileFile)

            try panel.observe(
                ["Offline Test Panel (Disconnected)", "All styles", "Offset", "47"],
                snapshot: "bar-shared"
            )
            try panel.click("Reset Display Overrides")
            await panel.draw()
            expected.monitorBarSettings = []
            XCTAssertEqual(try SettingsLuauFixture.decode(Data(contentsOf: persistence.fileURL)), expected)
            XCTAssertEqual(try Data(contentsOf: profileFile), resetProfile)
            XCTAssertEqual(configuration.config.profile, "default")
            try panel.observe(["All Displays (sample preview)"], snapshot: "bar-reset")
        }

        private func displayFields(_ uuid: UUID) -> String {
            "id = '\(UUID())', monitorName = 'Offline Test Panel', monitorDisplayUUID = '\(uuid)'"
        }
    }

    @MainActor
    private final class OverridePickerPanel: NSPanel {
        private static let savedDisplayLabel = "Offline Test Panel (Disconnected)"
        private static let size = NSSize(width: 1040, height: 760)
        private let originalPolicy = NSApplication.shared.activationPolicy()
        private var menuTitles: [String] = []

        override var canBecomeKey: Bool {
            true
        }

        init() {
            super.init(
                contentRect: NSRect(origin: .zero, size: Self.size),
                styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false
            )
            XCTAssertTrue(NSApp.setActivationPolicy(.accessory))
            animationBehavior = .none
            isReleasedWhenClosed = false
        }

        override func close() {
            contentViewController = nil
            super.close()
            _ = NSApp.setActivationPolicy(originalPolicy)
        }

        func present(_ view: some View) async {
            let host = NSHostingController(
                rootView: view.environment(\.locale, Locale(identifier: "en"))
                    .background(Color(nsColor: .windowBackgroundColor))
                    .transaction { $0.animation = nil }
            )
            host.sizingOptions = []
            contentViewController = host
            setContentSize(Self.size)
            center()
            orderFrontRegardless()
            await draw()
            XCTAssertTrue(isVisible)
        }

        func draw() async {
            await withCheckedContinuation { continuation in
                CATransaction.begin()
                CATransaction.setCompletionBlock { continuation.resume() }
                NSApp.updateWindows()
                contentView?.layoutSubtreeIfNeeded()
                display()
                CATransaction.commit()
                CATransaction.flush()
            }
        }

        func selectSavedDisplay(from current: String) async throws {
            menuTitles = []
            let name = NSMenu.didBeginTrackingNotification
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(selectSavedDisplay(_:)),
                name: name,
                object: nil
            )
            defer { NotificationCenter.default.removeObserver(self, name: name, object: nil) }
            try click("All Displays")
            await draw()
            XCTAssertEqual(menuTitles.first, current)
            XCTAssertEqual(menuTitles.last, Self.savedDisplayLabel)
        }

        @objc private func selectSavedDisplay(_ notification: Notification) {
            guard let menu = notification.object as? NSMenu else { return }
            menuTitles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
            CFRunLoopPerformBlock(CFRunLoopGetMain(), RunLoop.Mode.eventTracking.rawValue as CFString) {
                if let index = menu.items.firstIndex(where: { $0.title == Self.savedDisplayLabel }) {
                    menu.performActionForItem(at: index)
                }
                menu.cancelTracking()
            }
        }

        func click(_ title: String, disclosure: Bool = false) throws {
            let (view, _, observations) = try capture()
            let matches = try observations.compactMap { observation -> CGRect? in
                guard let text = observation.topCandidates(1).first, let range = text.string.range(of: title)
                else { return nil }
                return try text.boundingBox(for: range)?.boundingBox
            }
            let bounds = try XCTUnwrap(matches.first, "Missing \(title)")
            let y = view.isFlipped ? view.bounds.maxY - bounds.midY * view.bounds.height
                : view.bounds.minY + bounds.midY * view.bounds.height
            let x: CGFloat
            if disclosure {
                let titleEnd = view.bounds.minX + bounds.maxX * view.bounds.width
                let titleHeight = bounds.height * view.bounds.height
                let remainingWidth = view.bounds.maxX - titleEnd
                XCTAssertGreaterThan(remainingWidth, 0)
                x = titleEnd + min(titleHeight, remainingWidth / 2)
            } else {
                x = view.bounds.minX + bounds.midX * view.bounds.width
            }
            let point = view.convert(NSPoint(x: x, y: y), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                    pressure: type == .leftMouseUp ? 0 : 1
                )))
            }
        }

        func observe(_ required: [String], snapshot: String) throws {
            let (_, bitmap, observations) = try capture()
            let text = observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
            for label in required { XCTAssertTrue(text.contains(label), "\(snapshot): missing \(label) in \(text)") }
            if let path = ProcessInfo.processInfo.environment["OMNIWM_SETTINGS_SNAPSHOTS"] {
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: path).appendingPathComponent("1220-\(snapshot).png"))
            }
        }

        private func capture() throws -> (NSView, NSBitmapImageRep, [VNRecognizedTextObservation]) {
            let view = try XCTUnwrap(contentView)
            let bitmap = try XCTUnwrap(
                view.bitmapImageRepForCachingDisplay(in: view.bounds),
                "Panel bounds \(view.bounds)"
            )
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["en-US"]
            for (stage, devices) in try request.supportedComputeStageDevices {
                if let cpu = devices.first(where: { if case .cpu = $0 { true } else { false } }) {
                    request.setComputeDevice(cpu, for: stage)
                }
            }
            try VNImageRequestHandler(cgImage: XCTUnwrap(bitmap.cgImage)).perform([request])
            let observations = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            return (view, bitmap, observations)
        }
    }
#endif

extension MonitorOverrideLuauTests {
    @MainActor
    func testOfflineEditsRoundTripByRowAndKeepUnrelatedFormulas() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let persistence = SettingsFilePersistence(
            directory: directory,
            startWatching: false,
            deferSaves: false,
            monitorProvider: { [] }
        )
        let uuid = UUID(), gap = UUID(), niri = UUID(), dwindle = UUID(), bar = UUID(), sibling = UUID()
        let source = """
        local function gap() return 9 end
        return {
          monitorGapOverrides = {
            { id = '\(gap)', monitorName = 'Panel', monitorDisplayUUID = '\(uuid)', innerGap = gap(), outerGapTop = 6 },
            { id = '\(sibling)', monitorName = 'Panel', outerGapTop = gap() }, -- other display
          },
          monitorNiriOverrides = {{ id = '\(niri)', monitorName = 'Panel', visibleContainerCount = 4 }},
          monitorDwindleOverrides = {{ id = '\(dwindle)', monitorName = 'Panel', smartSplit = false, innerGap = 11 }},
          monitorBarOverrides = {{ id = '\(bar)', monitorName = 'Panel', yOffset = 7 }},
        }
        """
        try Data(source.utf8).write(to: persistence.fileURL)
        let settings = SettingsStore(persistence: persistence, runtimeState: RuntimeStateStore(directory: directory))
        let initial = settings.toExport()
        let target = try XCTUnwrap(
            MonitorOverrideTarget.choices(monitors: [], layers: [settings.gaps.monitorOverrides])
                .first
        )
        var row = try XCTUnwrap(target.settings(in: settings.gaps.monitorOverrides))
        XCTAssertEqual(row.innerGap, 9)
        row.outerGapTop = nil
        target.store(row, in: &settings.gaps.monitorOverrides)
        var expected = initial
        expected.monitorGapSettings[0].outerGapTop = nil
        XCTAssertEqual(try SettingsLuauFixture.decode(Data(contentsOf: persistence.fileURL)), expected)
        XCTAssertTrue(try String(contentsOf: persistence.fileURL, encoding: .utf8).contains("innerGap = gap()"))

        persistence.confirmation.canPresent = { true }
        target.store(nil, in: &settings.gaps.monitorOverrides)
        let question = try XCTUnwrap(persistence.confirmation.question)
        persistence.confirmation.answer(question.id, replace: false)
        XCTAssertEqual(try SettingsLuauFixture.decode(Data(contentsOf: persistence.fileURL)), expected)
        target.store(nil, in: &settings.gaps.monitorOverrides)
        persistence.confirmation.answer(try XCTUnwrap(persistence.confirmation.question).id, replace: true)
        expected.monitorGapSettings.removeFirst()
        let niriTarget = try XCTUnwrap(MonitorOverrideTarget.choices(
            monitors: [],
            layers: [settings.niri.monitorOverrides]
        ).first)
        XCTAssertEqual(niriTarget.settings(in: settings.niri.monitorOverrides)?.visibleContainerCount, 4)
        niriTarget.store(nil, in: &settings.niri.monitorOverrides)
        expected.monitorNiriSettings = []
        let dwindleTarget = try XCTUnwrap(MonitorOverrideTarget.choices(
            monitors: [],
            layers: [settings.dwindle.monitorOverrides]
        ).first)
        var dwindleRow = try XCTUnwrap(dwindleTarget.settings(in: settings.dwindle.monitorOverrides))
        dwindleRow.smartSplit = nil
        dwindleTarget.store(dwindleRow, in: &settings.dwindle.monitorOverrides)
        expected.monitorDwindleSettings[0].smartSplit = nil
        let saved = try Data(contentsOf: persistence.fileURL)
        XCTAssertEqual(try SettingsLuauFixture.decode(saved), expected)
        XCTAssertTrue(String(decoding: saved, as: UTF8.self).contains("outerGapTop = gap() }, -- other display"))
    }
}
