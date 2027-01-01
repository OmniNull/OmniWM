// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
struct TourLesson {
    struct Row: Equatable {
        let keys: String?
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
    private static let word = "mai"
    private static let search = "quake"

    let controller: WMController
    let monitor: Monitor?

    var settings: SettingsStore {
        controller.settings
    }

    private var isColumns: Bool {
        monitor.map { WelcomeDisplay($0, of: controller).isScrolling }
            ?? (settings.workspaces.defaultLayoutType != .dwindle)
    }

    private var runsAcross: Bool {
        !isColumns || monitor.map(settings.monitors.effectiveOrientation) != .vertical
    }

    private var line: String {
        runsAcross ? "column" : "row"
    }

    private func keys(_ command: HotkeyCommand) -> String? {
        guard settings.hotkeysEnabled else { return nil }
        return settings.hotkeyBindings.first { $0.command == command && !$0.binding.isUnassigned }?
            .binding.humanReadableString.replacing("Grave", with: "`")
    }

    private func keys(inPalette shortcut: PaletteShortcut) -> String? {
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
        case .community: community
        case .sponsors: sponsors
        }
    }

    private var find: TourLesson {
        let across = runsAcross, isColumns = isColumns
        var start = opening(.init(0.5, .story), .init(0.5, .photo), focus: .story)
        start.waitOutside(.mail, runsAcross: runsAcross)
        var film = TourFilm(start)
        film.cut(row: 0, hold: .milliseconds(900)) { $0.panel = .windows("") }
        film.type(Self.word, row: 1, hold: .milliseconds(900)) { $0.panel = .windows($1) }
        film.cut(row: 2, isPeak: true) { scene in
            scene.panel = nil
            scene.arrange(
                isColumns ? [.init(0.5, .story), .init(0.5, .mail), .init(0.5, .photo)]
                    : [.init(0.34, .story), .init(0.32, .mail), .init(0.34, .photo)],
                focus: .mail, runsAcross: across
            )
            scene.caption = "Mail came to you. You’re still on workspace 1."
        }
        let isOn = settings.commandPalette.isModeEnabled(.windows)
        return TourLesson(
            text: "One field finds every window, every app and everything OmniWM can do. A window from another workspace can come to you.",
            rows: [
                .init(keys: keys(.openCommandPalette), text: "Open it"),
                .init(
                    keys: Self.word.uppercased().map(String.init).joined(separator: "+"),
                    text: "In Windows, type a few letters"
                ),
                .init(keys: keys(inPalette: .alternate), text: "Bring it beside your window")
            ],
            control: isOn ? nil : .open("Turn On…", .settings(.page(SettingsRoute(section: .commandPalette)))),
            film: film
        )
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

    private var switcher: TourLesson {
        let look = settings.windowSwitcher.look, across = runsAcross
        var film = TourFilm(opening(
            .init(0.34, .story), .init(0.33, .photo), .init(0.33, .notes, .list), focus: .story
        ))
        film.cut(row: 0, hold: .milliseconds(900)) { $0.panel = .switcher(look, .notes) }
        film.cut(row: 0, hold: .milliseconds(1_100), isPeak: true) { $0.panel = .switcher(look, .list) }
        film.cut {
            $0.panel = nil
            $0.arrange(
                [.init(0.34, .story), .init(0.33, .photo), .init(0.33, .notes, .list)], focus: .list, runsAcross: across
            )
        }
        let shortcuts = settings.windowSwitcher.export().shortcuts
        let keys = shortcuts.optionTab != .disabled ? "Option+Tab" : shortcuts
            .commandTab != .disabled ? "Command+Tab" : nil
        return TourLesson(
            text: keys == nil ? "Choose a shortcut to switch between windows, even two from the same app."
                :
                "Hold the first key, press Tab until it’s the right window, then let go. It finds every window, also two of the same app.",
            rows: [.init(keys: keys, text: "Next window")],
            control: keys == nil ? .open(
                "Choose Its Keys…",
                .settings(.page(SettingsRoute(section: .windowSwitcher)))
            ) :
                .switcher,
            film: film
        )
    }

    private var terminal: TourLesson {
        let prompt = "~ ❯ "
        var film = TourFilm(opening(.init(0.5, .story), .init(0.5, .photo), focus: .story))
        film.cut(row: 0, hold: .milliseconds(900)) { $0.panel = .windows("") }
        film.cut(row: 1, hold: .milliseconds(700)) { $0.panel = .commands("") }
        film.type(Self.search, row: 1, hold: .milliseconds(900)) { $0.panel = .commands($1) }
        film.cut(hold: .milliseconds(500)) { $0.panel = .terminal(prompt) }
        film.type("ls", hold: .milliseconds(250)) { $0.panel = .terminal(prompt + $1) }
        film.cut(isPeak: true) {
            $0.panel = .terminal("\(prompt)ls\nDesktop   Documents   Downloads   Music   Pictures\n\(prompt)")
        }
        film.cut(row: 2) { $0.panel = nil }
        return TourLesson(
            text: "It drops down over your windows and keeps running when you send it away. Forgot the key? Search for it.",
            rows: [
                .init(keys: keys(.openCommandPalette), text: "Open the palette"),
                .init(keys: keys(inPalette: .mode(.commands)), text: "Commands. Type a few letters"),
                .init(keys: keys(.presentation(.quakeTerminal)), text: "Or use its own key, down and up")
            ],
            control: settings.quakeTerminal.enabled ? nil : .settings(.quakeOn), film: film
        )
    }
}
