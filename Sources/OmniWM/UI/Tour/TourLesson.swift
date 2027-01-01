// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
struct TourLesson {
    struct Row: Equatable {
        var icon: String?
        var keys: String?
        let text: String
    }

    enum Control: Equatable {
        case settings(SettingsControlKey)
        case workspace, switcher, tiles
        case open(String, TourTarget)
    }

    let text: String
    var rows: [Row] = []
    var control: Control?
    let film: TourFilm
}

@MainActor
struct TourCourse {
    let controller: WMController
    let monitor: Monitor?

    var settings: SettingsStore {
        controller.settings
    }

    var isColumns: Bool {
        monitor.map { WelcomeDisplay($0, of: controller).isScrolling }
            ?? (settings.workspaces.defaultLayoutType != .dwindle)
    }

    var runsAcross: Bool {
        !isColumns || monitor.map(settings.monitors.effectiveOrientation) != .vertical
    }

    var line: String {
        runsAcross ? "column" : "row"
    }

    func keys(_ command: HotkeyCommand) -> String? {
        guard settings.hotkeysEnabled else { return nil }
        return settings.hotkeyBindings.first { $0.command == command && !$0.binding.isUnassigned }?
            .binding.humanReadableString.replacing("Grave", with: "`")
    }

    func keys(inPalette shortcut: PaletteShortcut) -> String? {
        controller.presentationShortcuts().chords(for: .paletteShortcut(shortcut)).first?.humanReadableString
    }

    func opening(_ columns: TourScene.Column..., focus: TourScene.Window) -> TourScene {
        var scene = TourScene()
        scene.arrange(columns, focus: focus, runsAcross: runsAcross)
        return scene
    }

    func title(_ part: TourPart) -> String {
        switch part {
        case .find: "Find anything"
        case .together: "Put windows together"
        case .columns: isColumns ? "See more or less" : "Make more room"
        case .workspaces: "Set up workspaces"
        case .switcher: "Switch windows"
        case .terminal: "A terminal one key away"
        case .menu: "Your menu"
        case .pins: "Your favorite settings"
        case .widgets: "Widgets on your bar"
        case .community: "Add what others made"
        case .sponsors: "Meet our sponsors"
        }
    }

    func lesson(_ part: TourPart) -> TourLesson {
        switch part {
        case .find: find
        case .together: isColumns ? stack : tabs
        case .columns: isColumns ? columns : shares
        case .workspaces: workspaces
        case .switcher: switcher
        case .terminal: terminal
        case .menu: menu
        case .pins: pins
        case .widgets: widgets
        case .community: community
        case .sponsors: sponsors
        }
    }

    private var stack: TourLesson {
        let across = runsAcross, stacks = settings.niri.moveWindowStacksIntoColumn
        let apart: [TourScene.Column] = [.init(0.5, .story), .init(0.25, .notes), .init(0.25, .calendar)]
        var start = TourScene()
        start.arrange(apart, focus: .calendar, runsAcross: across)
        var film = TourFilm(start)
        film.cut(row: 0) {
            $0.arrange([.init(0.5, .story), .init(0.5, .notes, .calendar)], focus: .calendar, runsAcross: across)
        }
        film.cut(row: 1, hold: .milliseconds(1_600), isPeak: true) {
            $0.arrange(
                [.init(0.5, .story), .init(0.5, .notes, .calendar, tab: .calendar)], focus: .calendar,
                runsAcross: across
            )
            $0.caption = "Two windows, one place"
        }
        film.cut(row: 2) {
            $0.arrange(apart, focus: .calendar, runsAcross: across)
            $0.caption = nil
        }
        return TourLesson(
            text: "Windows can share a \(line), as a stack or as tabs. The same keys take one out again.",
            rows: [
                .init(
                    keys: stacks ? keys(.move(across ? .left : .down)) : nil,
                    text: "Into the \(line) beside it"
                ),
                .init(keys: keys(.column(.toggleTabbed)), text: "Show both as tabs"),
                .init(
                    keys: keys(.move(across ? .right : .up)),
                    text: "Out again"
                )
            ],
            control: stacks ? nil : .settings(.stackMoved), film: film
        )
    }

    private var tabs: TourLesson {
        let apart: [TourScene.Column] = [.init(0.5, .story), .init(0.5, .notes, .calendar)]
        var start = TourScene()
        start.arrange(apart, focus: .calendar)
        var film = TourFilm(start)
        film.cut(row: 0, hold: .milliseconds(1_800), isPeak: true) {
            $0.arrange([.init(0.5, .story), .init(0.5, .notes, .calendar, tab: .calendar)], focus: .calendar)
            $0.caption = "Two windows, one place"
        }
        film.cut(row: 1) {
            $0.arrange(apart, focus: .calendar)
            $0.caption = nil
        }
        return TourLesson(
            text: "Move a window onto another one and they share the place as tabs. The one you use gets all the room.",
            rows: [
                .init(keys: keys(.move(.up)), text: "Onto the window above"),
                .init(keys: keys(.move(.down)), text: "Out again, below it")
            ],
            film: film
        )
    }

    private var columns: TourLesson {
        let across = runsAcross
        func equal(_ count: CGFloat) -> [TourScene.Column] {
            [.init(1 / count, .story), .init(1 / count, .photo), .init(1 / count, .mail), .init(1 / count, .notes)]
        }
        var start = TourScene()
        start.arrange(equal(2), focus: .story, runsAcross: across)
        var film = TourFilm(start)
        for (count, caption) in [(CGFloat(3), "Three at once"), (1, "One at a time"), (2, "Or two")] {
            film.cut(isPeak: count == 3) {
                $0.arrange(equal(count), focus: .story, runsAcross: across)
                $0.caption = caption
            }
        }
        film.cut(row: 0) {
            $0.arrange(
                [.init(0.66, .story), .init(0.5, .photo), .init(0.5, .mail), .init(0.5, .notes)], focus: .story,
                runsAcross: across
            )
            $0.caption = nil
        }
        film.cut(row: 1) { $0.arrange(equal(2), focus: .story, runsAcross: across) }
        return TourLesson(
            text: "Choose how many \(line)s fit on the display at once.",
            rows: [
                .init(
                    keys: keys(.sizing(.resizeContainerPrimarySpan(grow: true))),
                    text: "Make one \(line) \(across ? "wider" : "taller")"
                ),
                .init(
                    keys: keys(.sizing(.resizeContainerPrimarySpan(grow: false))),
                    text: "Make it \(across ? "narrower" : "shorter")"
                )
            ],
            control: .settings(.visibleColumns), film: film
        )
    }

    private var shares: TourLesson {
        func shared(_ share: CGFloat) -> [TourScene.Column] {
            [.init(share, .story), .init(1 - share, .photo, .mail)]
        }
        var start = TourScene()
        start.arrange(shared(0.5), focus: .story)
        var film = TourFilm(start)
        film.cut(row: 0, isPeak: true) { $0.arrange(shared(0.64), focus: .story) }
        film.cut(row: 1) { $0.arrange(shared(0.5), focus: .story) }
        film.cut(row: 1) { $0.arrange(shared(0.36), focus: .story) }
        return TourLesson(
            text: "The window you’re in takes a bigger or smaller share. The others make room.",
            rows: [
                .init(keys: keys(.sizing(.resizeContainerPrimarySpan(grow: true))), text: "Make it larger"),
                .init(keys: keys(.sizing(.resizeContainerPrimarySpan(grow: false))), text: "Make it smaller")
            ],
            film: film
        )
    }

    private var workspaces: TourLesson {
        let isColumns = isColumns, isOneOfSeveral = settings.monitors
            .managedDisplays(in: controller.workspaceManager.monitors).count > 1
        let across: [TourScene.Column] = [.init(0.5, .music), .init(0.5, .notes), .init(0.5, .calendar)]
        let split: [TourScene.Column] = [.init(0.5, .music), .init(0.5, .notes, .calendar)]
        var start = TourScene()
        start.displays[0].workspaces = ["Web", "Mail", "3"]
        start.displays[0].current = 2
        start.arrange(isColumns ? across : split, focus: .music)
        var film = TourFilm(start)
        film.type("Music") { scene, name in
            scene.displays[0].workspaces[2] = name
            scene.caption = "Give it a name"
        }
        film.cut(isPeak: !isOneOfSeveral) {
            $0.arrange(isColumns ? split : across, focus: .music)
            $0.caption = "Choose how its windows stand"
        }
        if isOneOfSeveral {
            film.cut(isPeak: true) { scene in
                scene.displays = [
                    .init(frame: CGRect(x: 17, y: 66, width: 424, height: 268), workspaces: ["Web", "Mail"]),
                    .init(frame: CGRect(x: 462, y: 98, width: 273, height: 205), workspaces: ["Music"])
                ]
                scene.arrange([.init(0.5, .story), .init(0.5, .photo)])
                scene.arrange(isColumns ? split : across, focus: .music, on: 1, clears: false)
                scene.caption = "And its home display"
            }
        }
        return TourLesson(
            text: "Each one can have a name, its own layout\(isOneOfSeveral ? " and a home display" : ""). Here’s the one you’re in, if you like to start with it.",
            control: .workspace, film: film
        )
    }
}
