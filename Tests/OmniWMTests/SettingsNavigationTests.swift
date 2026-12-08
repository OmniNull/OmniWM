// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class SettingsNavigationTests: XCTestCase {
    func testCancelingGuardedNavigationClearsLauncherDraft() {
        let navigation = SettingsNavigationModel()
        navigation.section = .styles
        navigation.leaveGuard = { _ in true }
        navigation.presentLauncherEntry(.init(entry: LauncherEntry()))
        XCTAssertEqual(navigation.section, .styles)
        navigation.cancelNavigation()
        XCTAssertNil(navigation.launcherEditorRequest)
        navigation.leaveGuard = nil
        navigation.section = .launcher
        XCTAssertNil(navigation.launcherEditorRequest)
    }

    func testEveryDestinationAppearsInExactlyOneSidebarGroup() {
        let destinations = SettingsSectionGroup.allCases.flatMap(\.sections)
        XCTAssertEqual(Set(destinations), Set(SettingsSection.allCases.map(\.sidebarSection)))
        XCTAssertEqual(destinations.count, 15)
        XCTAssertEqual(destinations.count, Set(destinations).count)
        XCTAssertEqual(SettingsSectionGroup.desktop.sections, [.styles, .menuBar])
        XCTAssertEqual(SettingsSectionGroup.utilities.sections, [.commandPalette, .network, .diagnostics, .advanced])
    }

    func testSearchFindsShellTasksAndIndividualControls() throws {
        XCTAssertTrue(SettingsSearchIndex.results(for: "custom bar").contains { $0.route.section == .styles })
        XCTAssertTrue(SettingsSearchIndex.results(for: "dynamic island").contains { $0.route.section == .styles })
        let border = try XCTUnwrap(
            SettingsSearchIndex.results(for: "Border Width")
                .first { $0.title == "Border Width" }
        )
        XCTAssertEqual(border.route, SettingsRoute(section: .appearance, tab: "borders", anchor: "Border Width"))
        let spacing = try XCTUnwrap(SettingsSearchIndex.results(for: "Inner Gaps").first { $0.route.tab == "spacing" })
        XCTAssertEqual(spacing.route.section, .layouts)
        XCTAssertEqual(spacing.route.anchor, "Inner Gaps")
        let scratchpad = "Hide Scratchpad When I Focus Another Window"
        let scratchpadRoute = SettingsRoute(section: .workspaces, anchor: scratchpad)
        XCTAssertTrue(SettingsSearchIndex.results(for: scratchpad).contains { $0.route == scratchpadRoute })
        for title in [
            "Niri Edge Navigation", "Edge navigation interval", "Left-Drag Move Modifier", "Right-Drag Resize Modifier"
        ] {
            let route = SettingsRoute(section: .mouseTrackpad, tab: "mouse", anchor: title)
            XCTAssertTrue(SettingsSearchIndex.results(for: title).contains { $0.route == route })
        }
        for title in ["Draw Border Above Windows", "Dim Inactive Windows", "Dim Toward", "Strength"] {
            let route = SettingsRoute(section: .appearance, tab: "borders", anchor: title)
            XCTAssertTrue(SettingsSearchIndex.results(for: title).contains { $0.route == route })
        }
        let tabRails = SettingsRoute(section: .appearance, tab: "app", anchor: "Tab Rails")
        XCTAssertTrue(SettingsSearchIndex.results(for: "Tab Rails").contains { $0.route == tabRails })
        let sharedEdgePreviews = SettingsRoute(
            section: .layouts,
            tab: "niri",
            anchor: "Show Previews at Shared Display Edges"
        )
        XCTAssertTrue(
            SettingsSearchIndex.results(for: "shared display edges").contains { $0.route == sharedEdgePreviews }
        )
        XCTAssertTrue(SettingsSearchIndex.results(for: "App Language").isEmpty)
        XCTAssertTrue(
            SettingsSearchIndex.results(for: "Show Results on Open").contains { $0.route.section == .commandPalette }
        )
        XCTAssertTrue(SettingsSearchIndex.results(for: "zqvnomatch").isEmpty)
        XCTAssertTrue(SettingsSearchIndex.results(for: "  ").isEmpty)
    }

    func testSearchRoutesAndRanksFullscreenTermsAndConfigKeys() throws {
        let results = SettingsSearchIndex.results(for: "full screen")
        let result = try XCTUnwrap(results.first)
        XCTAssertEqual(
            result.route,
            SettingsRoute(section: .layouts, tab: "spacing", anchor: "Keep Outer Margins in Full Screen")
        )
        XCTAssertEqual(SettingsSearchIndex.results(for: "gaps.fullscreenUsesOuterGaps").first?.route, result.route)
        XCTAssertTrue(results.contains { $0.route == SettingsRoute(
            section: .layouts,
            tab: "niri",
            anchor: "niriSingleWindowFit"
        ) })
        XCTAssertTrue(results.contains { $0.route == SettingsRoute(
            section: .layouts,
            tab: "dwindle",
            anchor: "dwindleSingleWindowFit"
        ) })
    }

    func testSearchReturnKeepsTheSelectedResultAndOriginalRoute() throws {
        let navigation = SettingsNavigationModel()
        let original = SettingsRoute(section: .layouts, tab: "dwindle")
        navigation.request(original)
        navigation.searchText = "full screen"
        let results = SettingsSearchIndex.results(for: navigation.searchText)
        let second = try XCTUnwrap(results.dropFirst().first)
        navigation.moveSearchSelection(by: 1)
        XCTAssertEqual(navigation.selectedSearchResultID, second.id)
        navigation.openSelectedSearchResult()
        XCTAssertEqual(navigation.route, second.route)
        XCTAssertEqual(navigation.searchText, "")
        XCTAssertEqual(navigation.searchAnchor, second.route.anchor)
        XCTAssertTrue(navigation.canReturnToSearch)
        navigation.returnToSearch()
        XCTAssertEqual(navigation.route, original)
        XCTAssertEqual(navigation.searchText, "full screen")
        XCTAssertEqual(navigation.selectedSearchResultID, second.id)
        XCTAssertNil(navigation.searchAnchor)
    }

    func testSearchFieldOpensTheHighlightedResultAndKeepsAnUnmatchedQuery() throws {
        let navigation = SettingsNavigationModel()
        let coordinator = SettingsSearchField.Coordinator(navigation: navigation)
        let field = NSSearchField()
        let editor = NSTextView()
        func press(_ command: Selector) {
            XCTAssertTrue(coordinator.control(field, textView: editor, doCommandBy: command))
        }
        let results = SettingsSearchIndex.results(for: "bar")
        navigation.searchText = "bar"
        XCTAssertGreaterThan(results.count, 1)
        for _ in 0 ..< results.count { press(#selector(NSResponder.moveDown(_:))) }
        let last = try XCTUnwrap(results.last)
        XCTAssertEqual(navigation.selectedSearchResultID, last.id)
        press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(navigation.route, last.route)
        XCTAssertTrue(navigation.searchText.isEmpty)

        navigation.searchText = "no-matching-setting-123"
        press(#selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(navigation.route, last.route)
        XCTAssertEqual(navigation.searchText, "no-matching-setting-123")
    }

    func testSearchResultRespectsTheDirtyRuleGuard() throws {
        let navigation = SettingsNavigationModel()
        navigation.section = .appRules
        navigation.ruleEditorState.isDirty = true
        navigation.searchText = "full screen"
        let result = try XCTUnwrap(SettingsSearchIndex.results(for: navigation.searchText).first)
        navigation.openSearchResult(result)
        XCTAssertEqual(navigation.pendingRoute, result.route)
        navigation.cancelNavigation()
        XCTAssertEqual(navigation.searchText, "full screen")
        XCTAssertTrue(navigation.ruleEditorState.isDirty)

        navigation.openSearchResult(result)
        navigation.discardAndNavigate()
        XCTAssertEqual(navigation.route, result.route)
        XCTAssertTrue(navigation.canReturnToSearch)
        XCTAssertEqual(navigation.searchAnchor, result.route.anchor)
    }

    func testOpeningTheCurrentSearchResultAgainRequestsAnotherReveal() throws {
        let navigation = SettingsNavigationModel()
        let query = "gaps.fullscreenUsesOuterGaps"
        let result = try XCTUnwrap(SettingsSearchIndex.results(for: query).first)

        navigation.searchText = query
        navigation.openSearchResult(result)
        let first = try XCTUnwrap(navigation.searchReveal)

        navigation.searchText = query
        navigation.openSearchResult(result)
        let second = try XCTUnwrap(navigation.searchReveal)

        XCTAssertEqual(first.route, result.route)
        XCTAssertEqual(second.route, result.route)
        XCTAssertNotEqual(first, second)
    }

    func testOnlyTheLatestDeferredSearchNavigationCanCompleteOrCancel() throws {
        let navigation = SettingsNavigationModel()
        let original = SettingsRoute(section: .styles)
        navigation.request(original)
        navigation.leaveGuard = { _ in true }
        let layouts = try XCTUnwrap(SettingsSearchIndex.results(for: "gaps.fullscreenUsesOuterGaps").first)
        let menu = try XCTUnwrap(SettingsSearchIndex.results(for: "Hidden Bar").first { $0.route.section == .menuBar })

        navigation.searchText = "Hidden Bar"
        navigation.openSearchResult(menu)
        let first = try XCTUnwrap(navigation.pendingRequestID)
        navigation.searchText = "gaps.fullscreenUsesOuterGaps"
        navigation.openSearchResult(layouts)
        let second = try XCTUnwrap(navigation.pendingRequestID)
        XCTAssertNotEqual(first, second)

        navigation.proceed(to: menu.route, requestID: first)
        navigation.cancelNavigation(requestID: first)
        XCTAssertEqual(navigation.route, original)
        XCTAssertEqual(navigation.searchText, "gaps.fullscreenUsesOuterGaps")

        navigation.proceed(to: layouts.route, requestID: second)
        navigation.proceed(to: menu.route, requestID: first)
        XCTAssertEqual(navigation.route, layouts.route)
        XCTAssertEqual(navigation.searchAnchor, layouts.route.anchor)
        XCTAssertTrue(navigation.canReturnToSearch)
        navigation.leaveGuard = nil
        navigation.returnToSearch()
        XCTAssertEqual(navigation.route, SettingsRoute(section: .styles, tab: "bar"))
        XCTAssertEqual(navigation.searchText, "gaps.fullscreenUsesOuterGaps")
        XCTAssertEqual(navigation.selectedSearchResultID, layouts.id)
    }

    func testNetworkPermissionsSearchFindsThePageAndItsServices() throws {
        XCTAssertTrue(SettingsSearchIndex.results(for: "permissions").contains {
            $0.route == SettingsRoute(section: .network)
        })
        let lyrics = try XCTUnwrap(
            SettingsSearchIndex.results(for: "Lyrics")
                .first { $0.title == "Lyrics" }
        )
        XCTAssertEqual(lyrics.route, SettingsRoute(section: .network, anchor: NetworkPermissionsPage.servicesAnchor))
    }

    func testIslandSearchTargetsTheEditorSurfaceAndPreservesItsGroups() throws {
        for (title, anchor) in [
            ("Show Dynamic Island", "placement"), ("Island Widgets", nil), ("Component Regions", nil),
            ("Island Appearance", "appearance"), ("Island Interaction", "interaction"),
            ("Island Motion", "interaction")
        ] as [(String, String?)] {
            let result = try XCTUnwrap(SettingsSearchIndex.results(for: title).first { $0.title == title })
            XCTAssertEqual(result.route, SettingsRoute(section: .styles, tab: "island", anchor: anchor))
        }
        XCTAssertEqual(SettingsSearchIndex.tabTitle("island"), "Dynamic Island")
        for tab in ["lanes", "placement", "appearance", "behavior", "apps"] {
            XCTAssertTrue(SettingsSearchIndex.entries.contains { $0.route.section == .styles && $0.route.tab == tab })
        }
    }

    func testWidgetSearchCarriesItsConfiguredItemTarget() throws {
        for (query, item) in [
            ("Clock", "clock"),
            ("World Clock", "world-clock"),
            ("Weather", "weather"),
            ("Volume", "volume")
        ] {
            let result = try XCTUnwrap(
                SettingsSearchIndex.results(for: query)
                    .first { $0.route.section == .styles && $0.route.itemID == item }
            )
            XCTAssertEqual(result.route.itemID, item)
        }
        XCTAssertEqual(Set(SettingsSearchIndex.entries.map(\.id)).count, SettingsSearchIndex.entries.count)
        XCTAssertFalse(SettingsSearchIndex.results(for: "Clock").contains { $0.route.itemID == "weather" })
        XCTAssertEqual(
            SettingsSearchIndex.results(for: "Drawer").first { $0.title == "Drawer" }?.route,
            SettingsRoute(section: .styles, tab: "drawers")
        )
    }

    func testDirtyRuleBlocksNavigationAndCancelKeepsTheDraft() {
        let navigation = SettingsNavigationModel()
        navigation.section = .appRules
        navigation.ruleEditorState.isDirty = true
        navigation.searchText = "widgets"
        let requested = SettingsRoute(section: .styles, itemID: "clock")
        navigation.request(requested)
        XCTAssertEqual(navigation.section, .appRules)
        XCTAssertEqual(navigation.pendingRoute, requested)
        XCTAssertTrue(navigation.ruleEditorState.isDirty)
        navigation.cancelNavigation()
        XCTAssertNil(navigation.pendingRoute)
        XCTAssertTrue(navigation.ruleEditorState.isDirty)
        XCTAssertEqual(navigation.searchText, "widgets")
    }

    func testDiscardNavigatesToTheExactRequestedControl() {
        let navigation = SettingsNavigationModel()
        navigation.section = .appRules
        navigation.ruleEditorState.isDirty = true
        let requested = SettingsRoute(section: .layouts, tab: "niri", anchor: "Resize Increment")
        navigation.request(requested)
        navigation.discardAndNavigate()
        XCTAssertEqual(navigation.route, requested)
        XCTAssertFalse(navigation.ruleEditorState.isDirty)
        XCTAssertNil(navigation.pendingRoute)
    }

    func testRuleCreationWaitsForDiscardApproval() {
        let navigation = SettingsNavigationModel()
        navigation.section = .appRules
        navigation.ruleEditorState.isDirty = true
        let draft = AppRuleDraft()
        navigation.presentRuleDraft(draft)
        XCTAssertNil(navigation.ruleEditorState.requestedDraft)
        navigation.cancelNavigation()
        XCTAssertNil(navigation.ruleEditorState.requestedDraft)
        XCTAssertTrue(navigation.ruleEditorState.isDirty)
        navigation.presentRuleDraft(draft)
        navigation.discardAndNavigate()
        XCTAssertEqual(navigation.ruleEditorState.requestedDraft?.id, draft.id)
        XCTAssertFalse(navigation.ruleEditorState.isDirty)
    }

    func testCanceledMonitorSetupDoesNotAppearOnALaterDisplayVisit() {
        let navigation = SettingsNavigationModel()
        navigation.section = .appRules
        navigation.ruleEditorState.isDirty = true
        navigation.requestMonitorSetupPresentation()
        XCTAssertFalse(navigation.consumeMonitorSetupPresentationRequest())
        navigation.cancelNavigation()
        navigation.ruleEditorState.isDirty = false
        navigation.section = .monitors
        XCTAssertFalse(navigation.consumeMonitorSetupPresentationRequest())
    }

    func testEditorLeaveGuardInterceptsAnotherSectionAndAllowsLocalRoutes() {
        let navigation = SettingsNavigationModel()
        navigation.proceed(to: SettingsRoute(section: .styles))
        var intercepted: [SettingsRoute?] = []
        navigation.leaveGuard = { route in
            intercepted.append(route)
            return true
        }
        let local = SettingsRoute(section: .styles, itemID: "clock")
        navigation.request(local)
        XCTAssertEqual(navigation.route, local)
        XCTAssertTrue(intercepted.isEmpty)
        navigation.searchText = "weather"
        let destination = SettingsRoute(section: .menuBar)
        navigation.request(destination)
        XCTAssertEqual(intercepted, [destination])
        XCTAssertEqual(navigation.route, local)
        XCTAssertEqual(navigation.searchText, "weather")
        navigation.proceed(to: destination)
        XCTAssertEqual(navigation.route, destination)
        XCTAssertEqual(intercepted, [destination])
        XCTAssertTrue(navigation.searchText.isEmpty)
    }

    func testProceedWithoutARouteClosesTheEditorWindow() {
        let navigation = SettingsNavigationModel()
        let initial = SettingsRoute(section: .styles, itemID: "clock")
        navigation.proceed(to: initial)
        var closed = 0
        navigation.closeWindow = { closed += 1 }
        navigation.proceed(to: nil)
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(navigation.route, initial)
    }

    func testDismissingTheRuleDiscardPromptAfterMonitorNavigationKeepsSetupArmed() {
        let navigation = SettingsNavigationModel()
        navigation.section = .appRules
        navigation.ruleEditorState.isDirty = true
        navigation.requestMonitorSetupPresentation()
        XCTAssertEqual(navigation.pendingRoute, SettingsRoute(section: .monitors))
        navigation.discardAndNavigate()
        XCTAssertEqual(navigation.section, .monitors)
        XCTAssertTrue(navigation.hasPendingMonitorSetupPresentation)
        navigation.cancelNavigation()
        XCTAssertTrue(navigation.hasPendingMonitorSetupPresentation)
        XCTAssertTrue(navigation.consumeMonitorSetupPresentationRequest())
        XCTAssertFalse(navigation.consumeMonitorSetupPresentationRequest())
    }

    func testReflectingTheEditorsSelectionKeepsSearchAndDoesNotInvokeTheLeaveGuard() {
        let navigation = SettingsNavigationModel()
        navigation.proceed(to: SettingsRoute(section: .styles))
        navigation.searchText = "Clock"
        var guarded = false
        navigation.leaveGuard = { _ in
            guarded = true
            return true
        }
        let selected = SettingsRoute(section: .styles, itemID: "clock")
        navigation.reflect(selected)
        XCTAssertEqual(navigation.route, selected)
        XCTAssertEqual(navigation.searchText, "Clock")
        XCTAssertFalse(guarded)
    }

    func testReopeningUsesLastDestinationAndTab() {
        let navigation = SettingsNavigationModel()
        navigation.section = .layouts
        navigation.selectTab("dwindle")
        XCTAssertEqual(navigation.route, SettingsRoute(section: .layouts, tab: "dwindle"))
    }
}
