// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class SettingsNavigationTests: XCTestCase {
    func testEveryPageBelongsToOneTopicAndHasOneIcon() {
        let pages = SettingsTopic.allCases.flatMap(\.pages)
        let icons = SettingsAllView.rows.flatMap(\.pages)
        XCTAssertEqual(Set(icons), Set(pages))
        XCTAssertEqual(icons.count, pages.count)
        XCTAssertEqual(Set(pages.map(\.section)), Set(SettingsSection.allCases))
        XCTAssertEqual(pages.count, Set(pages.map(\.route)).count)
        let routes = SettingsSection.allCases.map { SettingsRoute(section: $0) } + pages.map(\.route)
            + SettingsSearchIndex.entries.map(\.route)
        for route in routes {
            XCTAssertEqual(pages.count { $0.contains(route) }, 1, "\(route)")
        }
        for topic in SettingsTopic.allCases {
            for page in topic.pages { XCTAssertEqual(SettingsTopic.containing(page.route), topic) }
        }
    }

    func testSettingsOpenOnThePinsAndBackLeadsToTheTabItCameFrom() {
        let navigation = SettingsNavigationModel()
        XCTAssertEqual(navigation.destination, .tab(.pinned))
        for tab in SettingsTab.allCases {
            for topic in SettingsTopic.allCases {
                navigation.request(.tab(tab))
                XCTAssertEqual(navigation.destination, .tab(tab))
                navigation.request(topic.pages[0].route)
                XCTAssertEqual(navigation.destination, .page(topic.pages[0].route))
                XCTAssertEqual(navigation.title, topic.pages[0].title)
                XCTAssertEqual(navigation.tab, tab)
            }
        }
    }

    func testEditingPinsEndsWhenSomethingElseOpens() {
        let navigation = SettingsNavigationModel()
        let route = SettingsRoute(section: .layouts)
        let elsewhere: [(SettingsNavigationModel) -> Void] = [
            { $0.finishEditingPins() }, { $0.request(.tab(.pinned)) }, { $0.request(.tab(.all)) },
            { $0.request(route) },
            { $0.startOver() }
        ]
        for leave in elsewhere {
            navigation.request(route)
            navigation.editPins(.windows)
            XCTAssertTrue(navigation.isEditingPins)
            XCTAssertEqual(navigation.destination, .tab(.pinned))
            XCTAssertEqual(navigation.galleryTopic, .windows)
            leave(navigation)
            XCTAssertFalse(navigation.isEditingPins)
        }
    }

    func testAskingForTheSamePlaceAgainCountsAsAVisit() {
        let navigation = SettingsNavigationModel()
        let route = SettingsRoute(section: .layouts, tab: "niri", anchor: "Peripheral Vision")
        navigation.request(route)
        let visit = navigation.visit
        navigation.searchText = "peek"
        navigation.request(route)
        XCTAssertGreaterThan(navigation.visit, visit)
        XCTAssertEqual(navigation.searchText, "")
        XCTAssertEqual(navigation.route, route)
    }

    func testEveryControlIsFoundByItsTitleAndByItsOldNames() throws {
        for key in SettingsControlKey.allCases {
            let route = key.route()
            for query in [key.title, key.shortTitle] + key.info.anchors
                .filter({ !SettingsControlKey.edges.contains($0) })
            {
                XCTAssertTrue(
                    SettingsSearchIndex.results(for: query).contains { $0.route == route }, "\(key) by \(query)"
                )
            }
            XCTAssertEqual(SettingsSearchIndex.results(for: key.searchTitle).first?.title, key.searchTitle)
        }
    }

    func testSearchPutsTheExactTitleFirstAndMovesWithTheArrowKeys() throws {
        XCTAssertEqual(SettingsSearchIndex.results(for: "speed").first?.title, "Speed")
        for (query, key) in [
            ("Container Primary Span Presets", SettingsControlKey.widthPresets), (
                "Dwindle single window",
                .splitOneWindow
            ),
            ("Niri infinite", .loop)
        ] {
            XCTAssertEqual(SettingsSearchIndex.results(for: query).first?.title, key.title, query)
        }
        for (query, anchor) in [("Niri Undo", "Undo"), ("Niri Redo", "Redo"), ("Spacing Left", "Left")] {
            XCTAssertEqual(SettingsSearchIndex.results(for: query).first?.route.anchor, anchor, query)
        }
        let navigation = SettingsNavigationModel()
        navigation.searchText = "gap"
        let results = SettingsSearchIndex.results(for: navigation.searchText)
        XCTAssertGreaterThan(results.count, 1)
        navigation.moveSearchSelection(by: -1)
        XCTAssertEqual(navigation.searchSelection, 0)
        navigation.moveSearchSelection(by: 1)
        XCTAssertEqual(navigation.searchSelection, 1)
        navigation.moveSearchSelection(by: results.count)
        XCTAssertEqual(navigation.searchSelection, results.count - 1)
        navigation.openSearchResult()
        XCTAssertEqual(navigation.route, results.last?.route)
        XCTAssertEqual(navigation.searchText, "")
        XCTAssertEqual(navigation.searchSelection, 0)
        navigation.request(.tab(.all))
        navigation.searchText = "zqvnomatch"
        navigation.moveSearchSelection(by: 1)
        navigation.openSearchResult()
        XCTAssertFalse(navigation.showsPage)
    }

    func testSearchFindsShellTasksAndIndividualControls() throws {
        XCTAssertTrue(SettingsSearchIndex.results(for: "custom bar").contains { $0.route.section == .styles })
        XCTAssertTrue(SettingsSearchIndex.results(for: "dynamic island").contains { $0.route.section == .styles })
        let border = try XCTUnwrap(
            SettingsSearchIndex.results(for: "Border Width")
                .first { $0.title == SettingsControlKey.borderWidth.searchTitle }
        )
        XCTAssertEqual(border.route, SettingsRoute(section: .appearance, tab: "borders", anchor: "Border Width"))
        let spacing = try XCTUnwrap(SettingsSearchIndex.results(for: "Inner Gaps").first)
        XCTAssertEqual(spacing.route.section, .layouts)
        XCTAssertEqual(spacing.route.anchor, "Inner Gaps")
        for title in ["Niri Edge Navigation", "Edge navigation interval"] {
            let route = SettingsRoute(section: .mouseTrackpad, tab: "mouse", anchor: title)
            XCTAssertTrue(SettingsSearchIndex.results(for: title).contains { $0.route == route })
        }
        XCTAssertTrue(
            SettingsSearchIndex.results(for: "Show Results on Open").contains { $0.route.section == .commandPalette }
        )
        XCTAssertTrue(SettingsSearchIndex.results(for: "zqvnomatch").isEmpty)
        XCTAssertTrue(SettingsSearchIndex.results(for: "  ").isEmpty)
    }

    func testSearchFindsEveryShortcutByNameAndByItsKeys() throws {
        let bindings = SettingsStore.defaultExport.hotkeyBindings
        let commands = SettingsSearchIndex.commands(bindings)
        XCTAssertEqual(commands.map(\.route.itemID), bindings.filter { $0.command.sharedForm == nil }.map(\.id))
        let right = try XCTUnwrap(commands.first { $0.route.itemID == "focus.right" })
        for query in [right.title, right.keys.joined()] {
            let results = SettingsSearchIndex.results(for: query, commands: commands)
            XCTAssertTrue(results.contains { $0.route == right.route }, query)
        }
        XCTAssertFalse(SettingsSearchIndex.results(for: right.title).contains { $0.route == right.route })
        let fixture = SettingsControlFixture(prefix: "SettingsNavigation")
        defer { fixture.close() }
        fixture.settings.hotkeyBindings = bindings
        let navigation = SettingsNavigationModel()
        navigation.search(right.title, in: fixture.settings)
        XCTAssertEqual(navigation.searchResults.first?.route, right.route)
    }

    func testSearchPutsTheLayoutInUseFirst() {
        let fixture = SettingsControlFixture(prefix: "SettingsNavigation")
        defer { fixture.close() }
        let workspaces = fixture.settings.workspaces
        let navigation = SettingsNavigationModel()
        for (used, unused) in [(LayoutType.niri, LayoutType.dwindle), (.dwindle, .niri)] {
            workspaces.defaultLayoutType = used
            workspaces.configurations = [WorkspaceConfiguration(name: "1", layoutType: .defaultLayout)]
            XCTAssertEqual(workspaces.unusedLayout, unused)
            XCTAssertEqual(workspaces.usualLayout, used)
            navigation.search(SettingsControlKey.oneWindow.title, in: fixture.settings)
            XCTAssertEqual(navigation.searchResults.prefix(2).map(\.route.tab), [used.rawValue, unused.rawValue])
            navigation.search("", in: fixture.settings)
        }
        workspaces.configurations = [LayoutType.niri, .dwindle].enumerated().map { index, layout in
            WorkspaceConfiguration(name: "\(index + 1)", layoutType: layout)
        }
        XCTAssertNil(workspaces.unusedLayout)
    }

    func testMotionSearchFindsTheControlsAndEachFeel() {
        for title in [
            "Enable Animations", "Feel", "Speed", "Pictures While Sliding", "Slide Workspace Switches",
            "Slide Direction", "Tab Rails", "Window Corners"
        ] {
            let route = SettingsRoute(section: .appearance, tab: "app", anchor: title)
            XCTAssertTrue(SettingsSearchIndex.results(for: title).contains { $0.route == route }, title)
        }
        XCTAssertTrue(SettingsSearchIndex.results(for: "Motion").contains {
            $0.route == SettingsControlKey.animations.route()
        })
        for query in MotionFeel.allCases.map(\.rawValue) + [SettingsFieldID.generalAnimationFeel.rawValue] {
            XCTAssertTrue(SettingsSearchIndex.results(for: query).contains { $0.route.anchor == "Feel" }, query)
        }
        XCTAssertTrue(SettingsSearchIndex.results(for: "Tiling Animation Speed").contains {
            $0.route.anchor == "Speed"
        })
        XCTAssertTrue(SettingsSearchIndex.results(for: "Niri pictures").contains {
            $0.route.anchor == "Pictures While Sliding" && $0.context == SettingsTopic.movement.title
        })
    }

    func testNetworkPermissionsSearchFindsThePageAndItsServices() throws {
        XCTAssertTrue(SettingsSearchIndex.results(for: "permissions").contains {
            $0.route == SettingsRoute(section: .network)
        })
        let lyrics = try XCTUnwrap(
            SettingsSearchIndex.results(for: "Lyrics")
                .first { $0.title == "Lyrics" }
        )
        XCTAssertEqual(lyrics.route, SettingsControlKey.lyricsService.route())
    }

    func testIslandSearchLeadsToTheCardsOfItsPage() throws {
        for (query, title, anchor) in [
            ("Island Widgets", "Island widgets", "Island Widgets"),
            ("Component Regions", "Island widgets", "Island Widgets"),
            ("Island Appearance", "Island look", "Island Look"),
            ("Island Interaction", "Island clicks", "Island Clicks"),
            ("Island Motion", "Island movement", "Island Movement")
        ] {
            let result = try XCTUnwrap(SettingsSearchIndex.results(for: query).first { $0.title == title }, query)
            XCTAssertEqual(result.route, SettingsRoute(section: .styles, tab: "island", anchor: anchor))
        }
        XCTAssertEqual(SettingsSearchIndex.tabTitle("island"), "Dynamic Island")
    }

    func testTheOldNamesOfTheBarSettingsStillFindThem() {
        for name in [
            "Bar Widgets", "Position", "Notch Mode", "Bar Thickness", "Background Opacity", "Notification Badges",
            "Auto-Hide", "Excluded Apps", "Icon Overrides", "Style Profile", "Color Palette", "Wallpaper Colors",
            "Show Dynamic Island", "Enable Workspace Bar", "Window Hover Previews", "Deduplicate App Icons"
        ] {
            XCTAssertTrue(SettingsSearchIndex.results(for: name).contains { $0.route.section == .styles }, name)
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
            SettingsSearchIndex.results(for: "Drawer").first { $0.title == "Drawers" }?.route,
            SettingsRoute(section: .styles, tab: "drawers")
        )
    }
}

extension SettingsNavigationTests {
    func testStartingOverForgetsWhatWasAskedFor() {
        let navigation = SettingsNavigationModel()
        navigation.presentLauncherEntry(.init(entry: LauncherEntry()))
        XCTAssertEqual(navigation.section, .launcher)
        XCTAssertNotNil(navigation.launcherEditorRequest)
        navigation.requestMonitorSetupPresentation()
        XCTAssertTrue(navigation.hasPendingMonitorSetupPresentation)
        navigation.startOver()
        XCTAssertNil(navigation.launcherEditorRequest)
        navigation.section = .monitors
        XCTAssertFalse(navigation.consumeMonitorSetupPresentationRequest())
    }

    func testARequestedMonitorSetupAndRuleArriveOnTheirPages() {
        let navigation = SettingsNavigationModel()
        navigation.requestMonitorSetupPresentation()
        XCTAssertEqual(navigation.section, .monitors)
        XCTAssertTrue(navigation.consumeMonitorSetupPresentationRequest())
        XCTAssertFalse(navigation.consumeMonitorSetupPresentationRequest())
        let draft = AppRuleDraft()
        navigation.presentRuleDraft(draft)
        XCTAssertEqual(navigation.section, .appRules)
        XCTAssertEqual(navigation.ruleEditorState.requestedDraft?.id, draft.id)
    }

    func testStartingOverShowsThePinsAndClearsTheSearch() {
        let navigation = SettingsNavigationModel()
        navigation.request(SettingsRoute(section: .layouts, tab: "dwindle"))
        navigation.searchText = "gap"
        navigation.startOver()
        XCTAssertFalse(navigation.showsPage)
        XCTAssertEqual(navigation.searchText, "")
        XCTAssertTrue(navigation.searchResults.isEmpty)
    }

    func testReopeningUsesLastDestinationAndTab() {
        let navigation = SettingsNavigationModel()
        navigation.section = .layouts
        navigation.selectTab("dwindle")
        XCTAssertEqual(navigation.route, SettingsRoute(section: .layouts, tab: "dwindle"))
    }
}
