// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import QuartzCore
import ScreenCaptureKit
import SwiftUI
import Vision
import XCTest

#if OMNIWM_LIVE_CHECKS

    @MainActor
    final class SettingsUIRenderTests: XCTestCase {
        static let windowTitle = "OmniWM Settings"

        struct WindowClass {
            let size: CGSize
            let dark: Bool
            var suffix: String {
                "\(Int(size.width))x\(Int(size.height))-\(dark ? "dark" : "light")"
            }
        }

        let windowClasses = [
            WindowClass(size: CGSize(width: 760, height: 560), dark: true),
            WindowClass(size: CGSize(width: 1040, height: 760), dark: false)
        ]

        @MainActor
        final class Fixture {
            let directory: URL
            let settings: SettingsStore
            let controller: WMController
            let corners: GlobalWindowCornerPreferences

            init() throws {
                directory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("SettingsUIRenderTests-\(UUID().uuidString)")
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
                settings.appRules = [
                    AppRule(bundleId: "com.example.Editor", layout: .tile, assignToWorkspace: "1"),
                    AppRule(bundleId: "com.example.Chat", layout: .float),
                    AppRule(bundleId: "com.example.Browser", titleSubstring: "Documentation", layout: .tile),
                    AppRule(bundleId: "com.example.Notes", layout: .float, scratchpad: 2)
                ]
                controller = WMController(
                    settings: settings,
                    clipboardHistoryDirectory: directory.appendingPathComponent("clipboard"),
                    diagnosticsDirectory: directory.appendingPathComponent("diagnostics"),
                    ownedWindowRegistry: OwnedWindowRegistry()
                )
                controller.workspaceBarManager.setup(controller: controller, settings: settings)
                corners = GlobalWindowCornerPreferences(operations: .init(
                    copyMultiple: { [:] }, setMultiple: { _, _ in }, synchronize: { true }, isForced: { _ in false }
                ))
            }

            func prepare() async throws {
                let configuration = controller.workspaceBarManager.shellConfiguration
                XCTAssertEqual(
                    configuration.shellDirectory.standardizedFileURL.path,
                    directory.appendingPathComponent("config/shell", isDirectory: true).standardizedFileURL.path
                )
                try ShellStyleFixture.installAll(into: configuration.shellDirectory)
                try await configuration.refresh()
                _ = try await configuration.selectProfile("lake")
                XCTAssertNil(controller.workspaceBarManager.shellHost)
            }

            func close() async {
                await controller.workspaceBarManager.shellConfiguration.flush()
                try? FileManager.default.removeItem(at: directory)
            }
        }

        func testLauncherSettingsAndSharedEntryEditorRenderNatively() async throws {
            try requireNativeRendering()
            let fixture = try Fixture()
            try await fixture.prepare()
            var entry = LauncherEntry()
            entry.name = "Build Project"
            entry.command = "swift build"
            fixture.settings.launcher.entries = [entry]
            do {
                let groups = LauncherSettingsPage.groups.filter { !$0.anchors.isEmpty }.map(\.title)
                for windowClass in windowClasses {
                    let navigation = SettingsNavigationModel()
                    navigation.section = .launcher
                    try await render(
                        SettingsView(
                            settings: fixture.settings,
                            controller: fixture.controller,
                            windowCornerPreferences: fixture.corners,
                            updateCoordinator: nil,
                            navigation: navigation
                        ),
                        fixture: fixture, windowClass: windowClass, section: .launcher,
                        name: "launcher-\(windowClass.suffix)",
                        requiredText: groups + [entry.name]
                    )
                }
                try await renderEntries(entry, fixture: fixture)
            } catch {
                await fixture.close()
                throw error
            }
            await fixture.close()
        }

        private func renderEntries(_ entry: LauncherEntry, fixture: Fixture) async throws {
            for kind in LauncherEntry.Kind.allCases {
                var draft = entry
                draft.kind = kind
                draft.path = kind == .application ? "/Applications/Ghostty.app" : "/usr/bin/printf"
                if kind == .script || kind == .executable { draft.arguments = ["%s", "hello world"] }
                if kind == .script { draft.interpreter = "/bin/sh" }
                for dark in [true, false] {
                    try await render(
                        LauncherEntryEditor(
                            entry: draft, runOnly: kind == .executable, configuration: fixture.settings.launcher,
                            save: { _, _ in }, run: { _ in }
                        ),
                        fixture: fixture, windowClass: WindowClass(
                            size: CGSize(width: 620, height: 600),
                            dark: dark
                        ),
                        section: .launcher, name: "launcher-entry-\(kind.rawValue)-\(dark ? "dark" : "light")",
                        requiredText: [
                            kind == .executable ? "Run CLI" : "Launcher Entry",
                            "Build Project",
                            "Advanced Options",
                            "Cancel",
                            kind == .executable ? "Save Entry" : "Save"
                        ]
                    )
                }
            }
        }

        func testEverySettingsDestinationRendersNativeContentAtBothWindowClasses() async throws {
            try requireNativeRendering()
            let fixture = try Fixture()
            try await fixture.prepare()
            do {
                let originalConfiguration = fixture.controller.workspaceBarManager.shellConfiguration.config
                for windowClass in windowClasses {
                    for section in SettingsSection.allCases {
                        let navigation = SettingsNavigationModel()
                        navigation.section = section
                        let root = SettingsView(
                            settings: fixture.settings, controller: fixture.controller,
                            windowCornerPreferences: fixture.corners, updateCoordinator: nil, navigation: navigation
                        )
                        try await render(
                            root, fixture: fixture, windowClass: windowClass,
                            section: section,
                            name: "settings-\(section.rawValue)-\(windowClass.suffix)",
                            requiredText: [contentLabel(section)].compactMap(\.self),
                            requiredObservations: paneLabels(section)
                        )
                        XCTAssertNil(fixture.controller.workspaceBarManager.shellHost, section.rawValue)
                        XCTAssertEqual(
                            fixture.controller.workspaceBarManager.shellConfiguration.config,
                            originalConfiguration, section.rawValue
                        )
                    }
                }
            } catch {
                await fixture.close()
                throw error
            }
            await fixture.close()
        }

        func testPinnedBlocksAndPageIconsRenderAtBothWindowClasses() async throws {
            try requireNativeRendering()
            let fixture = try Fixture()
            try await fixture.prepare()
            do {
                for windowClass in windowClasses {
                    let first = pinnedTitles(in: windowClass, settings: fixture.settings)
                    let rows = SettingsAllView.rows.prefix(Int(windowClass.size.height / SettingsIconRow.height))
                    let names = rows.flatMap(\.pages).map(\.title)
                    for (tab, text) in [(SettingsTab.pinned, first), (.all, names)] {
                        let navigation = SettingsNavigationModel()
                        navigation.request(.tab(tab))
                        let root = SettingsView(
                            settings: fixture.settings, controller: fixture.controller,
                            windowCornerPreferences: fixture.corners, updateCoordinator: nil, navigation: navigation
                        )
                        try await render(
                            root, fixture: fixture, windowClass: windowClass,
                            name: "settings-\(tab)-\(windowClass.suffix)", requiredText: text
                        )
                        XCTAssertEqual(navigation.destination, .tab(tab))
                    }
                }
            } catch {
                await fixture.close()
                throw error
            }
            await fixture.close()
        }

        private func pinnedTitles(in windowClass: WindowClass, settings: SettingsStore) -> [String] {
            let pins = SettingsBlock.first(layout: .niri).filter { $0.block.exists(in: settings) }
            let slots = SettingsGrid.slots(
                spans: pins.map(\.size.span), columns: SettingsGrid.columnCount(in: windowClass.size.width)
            )
            let rows = Int(windowClass.size.height / (SettingsPinnedView.rowHeight + SettingsGrid.spacing))
            return zip(pins, slots).filter { $1.rows.upperBound <= rows }
                .map { $0.0.block.title(in: settings, apps: SettingsApps()) }
        }

        func testNetworkPermissionsPageListsTheStyleWidgetsProgramsAndServices() async throws {
            try requireNativeRendering()
            let fixture = try Fixture()
            try await fixture.prepare()
            do {
                for windowClass in windowClasses {
                    let navigation = SettingsNavigationModel()
                    navigation.section = .network
                    let root = SettingsView(
                        settings: fixture.settings, controller: fixture.controller,
                        windowCornerPreferences: fixture.corners, updateCoordinator: nil, navigation: navigation
                    )
                    try await render(
                        root, fixture: fixture, windowClass: windowClass, section: .network,
                        name: "settings-network-permissions-\(windowClass.suffix)",
                        requiredText: ["What widgets can reach", "CI status", "api.github.com", "Ask first"]
                    )
                    XCTAssertNil(fixture.controller.workspaceBarManager.shellHost)
                }
            } catch {
                await fixture.close()
                throw error
            }
            await fixture.close()
        }
    }

    extension SettingsUIRenderTests {
        func testPopulatedAppRulesAndItsEditorRenderAtNarrowAndWideSizes() async throws {
            try requireNativeRendering()
            let fixture = try Fixture()
            try await fixture.prepare()
            do {
                for windowClass in windowClasses {
                    let editorState = AppRulesEditorState()
                    try await render(
                        AppRulesView(
                            settings: fixture.settings,
                            controller: fixture.controller,
                            editorState: editorState
                        ).environment(SettingsNavigationModel()),
                        fixture: fixture, windowClass: windowClass,
                        name: "app-rules-populated-\(windowClass.suffix)",
                        requiredText: ["Add Rule", windowClass.dark ? "Scratchpad 2" : "com.example.Chat"]
                    )
                    let editorClass = WindowClass(size: CGSize(
                        width: windowClass.dark ? 510 : 790, height: windowClass.size.height - 100
                    ), dark: windowClass.dark)
                    let rule = try XCTUnwrap(fixture.settings.appRules.first)
                    try await render(
                        AppRuleDetailView(
                            editor: AppRuleEdit(rule: rule),
                            context: SettingsControlContext(
                                settings: fixture.settings,
                                controller: fixture.controller,
                                undo: SettingsUndo()
                            ),
                            remove: { _ in XCTFail("Rendering must not delete a rule") }
                        ),
                        fixture: fixture, windowClass: editorClass,
                        name: "app-rule-editor-\(editorClass.suffix)",
                        requiredText: ["Which windows", "Window layout", "com.example.Editor"]
                    )
                    XCTAssertEqual(fixture.settings.appRules.first, rule)
                }
            } catch {
                await fixture.close()
                throw error
            }
            await fixture.close()
        }

        func testSettingsSearchRendersItsActualResultsWithoutChangingConfiguration() async throws {
            try requireNativeRendering()
            let fixture = try Fixture()
            try await fixture.prepare()
            do {
                let configuration = fixture.controller.workspaceBarManager.shellConfiguration
                let original = configuration.config
                for windowClass in windowClasses {
                    let navigation = SettingsNavigationModel()
                    navigation.searchText = "island"
                    let root = SettingsView(
                        settings: fixture.settings, controller: fixture.controller,
                        windowCornerPreferences: fixture.corners, updateCoordinator: nil, navigation: navigation
                    )
                    try await render(
                        root, fixture: fixture, windowClass: windowClass,
                        name: "settings-search-island-\(windowClass.suffix)",
                        requiredText: ["Island widgets", "Island look"]
                    )
                    XCTAssertEqual(configuration.config, original)
                    XCTAssertFalse(navigation.showsPage)
                }
            } catch {
                await fixture.close()
                throw error
            }
            await fixture.close()
        }

        func testUnappliedGestureProposalStaysCurrentWhileItsTabIsHidden() async throws {
            try requireNativeRendering()
            let fixture = try Fixture()
            try await fixture.prepare()
            do {
                let gestures = fixture.settings.gestures
                gestures.scrollEnabled = true
                gestures.fingerCount = .three
                gestures.workspaceSwipeEnabled = false
                gestures.overviewGestureEnabled = true
                gestures.overviewGestureFingerCount = .four
                gestures.windowMoveEnabled = false
                gestures.windowResizeEnabled = false
                let editor = GestureAssignmentEditor()
                editor.submit(
                    .init(action: .move, change: .enabled(true)),
                    settings: fixture.settings,
                    monitors: Monitor.current()
                )
                XCTAssertNotNil(editor.proposal)
                let navigation = SettingsNavigationModel()
                navigation.section = .mouseTrackpad
                let root = TrackpadSettingsPage(
                    settings: fixture.settings, controller: fixture.controller, navigation: navigation, editor: editor
                )
                try await render(
                    root, fixture: fixture, windowClass: windowClasses[1], name: "gesture-proposal-tab-round-trip",
                    requiredText: ["Something changed meanwhile"],
                    beforeCapture: { _ in
                        let window = try XCTUnwrap(
                            NSApp.windows
                                .first { $0.isVisible && $0.title == Self.windowTitle }
                        )
                        gestures.dwindleGroupDragAcrossDisplays = .window
                        await self.display(window, appearance: window.effectiveAppearance)
                    }
                )
                XCTAssertEqual(editor.proposal?.refreshed, true)
            } catch {
                await fixture.close()
                throw error
            }
            await fixture.close()
        }

        func testTabKeepsItsScrollPositionAcrossTabSwitches() async throws {
            try requireNativeRendering()
            let fixture = try Fixture()
            try await fixture.prepare()
            do {
                let navigation = SettingsNavigationModel()
                navigation.request(SettingsRoute(section: .mouseTrackpad, tab: "trackpad"))
                let root = SettingsView(
                    settings: fixture.settings, controller: fixture.controller,
                    windowCornerPreferences: fixture.corners, updateCoordinator: nil, navigation: navigation
                )
                try await render(
                    root, fixture: fixture, windowClass: windowClasses[1], name: "settings-tab-scroll-round-trip",
                    requiredText: [],
                    beforeCapture: { _ in
                        @MainActor func scrollViews(in view: NSView) -> [NSScrollView] {
                            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap { scrollViews(in: $0) }
                        }
                        let window = try XCTUnwrap(
                            NSApp.windows
                                .first { $0.isVisible && $0.title == navigation.title }
                        )
                        let content = try XCTUnwrap(window.contentView)
                        let scroll = try XCTUnwrap(scrollViews(in: content).first { view in
                            (view.documentView?.bounds.height ?? 0) > view.contentView.bounds.height + 300
                        })
                        let clip = scroll.contentView
                        let offset = try XCTUnwrap(scroll.documentView).isFlipped
                            ? 300 : try XCTUnwrap(scroll.documentView).bounds.height - clip.bounds.height - 300
                        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: offset))
                        scroll.reflectScrolledClipView(clip)
                        navigation.selectTab("trackpad")
                        await self.display(window, appearance: window.effectiveAppearance)
                        XCTAssertNotNil(scroll.window, "The Trackpad form was rebuilt")
                        XCTAssertEqual(clip.bounds.minY, offset)
                    }
                )
            } catch {
                await fixture.close()
                throw error
            }
            await fixture.close()
        }

        func testTabbedPagesOpenedInVisibleWindowKeepTabsLegible() async throws {
            try requireNativeRendering()
            let fixture = try Fixture()
            try await fixture.prepare()
            do {
                let searchResult = try XCTUnwrap(SettingsSearchIndex.results(for: "gap").first)
                let destinations = [("gap", searchResult.route)]
                    + SettingsTopic.allCases.filter { $0.pages.count > 1 }.map { ("", $0.pages[0].route) }
                for windowClass in windowClasses {
                    for (search, route) in destinations {
                        let navigation = SettingsNavigationModel()
                        navigation.searchText = search
                        let root = SettingsView(
                            settings: fixture.settings, controller: fixture.controller,
                            windowCornerPreferences: fixture.corners, updateCoordinator: nil, navigation: navigation
                        )
                        let name = "settings-open-\(route.section.rawValue)-\(windowClass.suffix)"
                        try await render(
                            root, fixture: fixture, windowClass: windowClass, name: name,
                            requiredText: [], requiredObservations: paneLabels(route.section),
                            beforeCapture: { _ in navigation.request(route) }
                        )
                        XCTAssertEqual(navigation.route, route, name)
                        XCTAssertEqual(navigation.searchText, "", name)
                    }
                }
            } catch {
                await fixture.close()
                throw error
            }
            await fixture.close()
        }

        private func paneLabels(_ section: SettingsSection) -> [String] {
            let pages = SettingsTopic.containing(SettingsRoute(section: section)).pages
            return pages.count > 1 ? pages.map(\.title) : []
        }

        private func contentLabel(_ section: SettingsSection) -> String? {
            let page = SettingsTopic.allCases.flatMap(\.pages).first { $0.contains(SettingsRoute(section: section)) }
            return SettingsPagesTests.pages.first { page?.contains($0.0) == true }?.1.first?.title
        }
    }
#endif
