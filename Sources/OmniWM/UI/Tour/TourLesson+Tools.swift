// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension TourCourse {
    private static let word = "mai"
    private static let search = "smaller"

    var find: TourLesson {
        let across = runsAcross, isColumns = isColumns, palette = settings.commandPalette
        let modes = palette.unifiedModes, searchesAll = modes != nil
        func finds(_ mode: CommandPaletteMode) -> Bool {
            modes?.contains(mode) ?? palette.isModeEnabled(mode)
        }
        var start = opening(.init(0.5, .story), .init(0.5, .photo), focus: .story)
        start.waitOutside(.mail, runsAcross: runsAcross)
        start.listsAll = palette.openExpanded
        start.searchesAll = searchesAll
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
        let findsCommands = finds(.commands)
        if findsCommands {
            film.cut(row: 0, hold: .milliseconds(700)) {
                $0.panel = .windows("")
                $0.caption = nil
            }
            if !searchesAll { film.cut(row: 3, hold: .milliseconds(600)) { $0.panel = .commands("") } }
            film.type(Self.search, row: 3, hold: .milliseconds(900)) { $0.panel = .commands($1) }
            film.cut {
                $0.panel = nil
                $0.arrange(
                    isColumns ? [.init(0.5, .story), .init(0.34, .mail), .init(0.5, .photo)]
                        : [.init(0.4, .story), .init(0.2, .mail), .init(0.4, .photo)],
                    focus: .mail, runsAcross: across
                )
                $0.caption = "Everything OmniWM can do is in there"
            }
        }
        return TourLesson(
            text: "One field finds every window, every app and everything OmniWM can do. A window from another workspace can come to you.",
            rows: [
                .init(keys: keys(.openCommandPalette), text: "Open it"),
                .init(
                    keys: Self.word.uppercased().map(String.init),
                    text: searchesAll ? "Type a few letters" : "In Windows, type a few letters"
                ),
                .init(keys: keys(inPalette: .alternate), text: "Bring it beside your window")
            ] + (findsCommands ? [
                searchesAll ? .init(icon: "command", text: "Or type what OmniWM should do")
                    : .init(keys: keys(inPalette: .mode(.commands)), text: "Or find a command the same way")
            ] : []),
            control: finds(.windows) ? nil : .open(
                "Turn On…",
                .settings(.page(SettingsRoute(section: .commandPalette)))
            ),
            film: film
        )
    }

    var switcher: TourLesson {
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
        let keys = shortcuts.optionTab != .disabled ? ["Option", "Tab"] : shortcuts
            .commandTab != .disabled ? ["Command", "Tab"] : nil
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

    var terminal: TourLesson {
        let across = runsAcross, isColumns = isColumns, prompt = "~ ❯ ", quake = settings.quakeTerminal
        let isOurs = quake.provider == .ghostty
        let stays = switch quake.provider {
        case .ghostty: !quake.autoHide
        case .kitty: quake.kitty.autoHide == false
        case .foot: quake.foot.autoHide == false
        }
        let here: [TourScene.Column] = isColumns
            ? [.init(0.5, .story), .init(0.5, .photo), .init(0.5, .mail), .init(0.5, .notes)]
            : [.init(0.5, .story), .init(0.5, .photo, .mail)]
        let there: [TourScene.Column] = [.init(0.5, .calendar), .init(0.5, .music)]
        func job(_ tenths: Int, staysOnTop: Bool = true) -> TourScene.Panel {
            let bar = String(repeating: "■", count: tenths) + String(repeating: "□", count: 10 - tenths)
            return .terminal("\(prompt)make\nBuilding  \(bar)  \(tenths)0%", staysOnTop: staysOnTop)
        }
        var start = TourScene()
        start.arrange(here, focus: isColumns ? .photo : .story, runsAcross: across)
        start.keepReady(there, runsAcross: across)
        start.terminal = switch quake.provider {
        case .ghostty: QuakePlacementOverride(
                position: quake.position, widthPercent: quake.widthPercent, heightPercent: quake.heightPercent
            )
        case .kitty: quake.kitty.placement ?? .defaultOverride
        case .foot: quake.foot.placement ?? .defaultOverride
        }
        var film = TourFilm(start)
        film.cut(row: 0, hold: .milliseconds(600)) { $0.panel = .terminal(prompt) }
        film.type("make", hold: .milliseconds(300)) { $0.panel = .terminal(prompt + $1) }
        film.cut(hold: .milliseconds(700)) { $0.panel = job(1, staysOnTop: false) }
        if stays {
            for (index, window) in (isColumns ? [TourScene.Window.mail, .notes] : [.photo]).enumerated() {
                film.cut(row: 1, hold: .milliseconds(1_100)) { scene in
                    scene.arrange(here, from: isColumns ? index + 1 : 0, focus: window, runsAcross: across)
                    scene.keepReady(there, runsAcross: across)
                    scene.panel = job(3 + 2 * index)
                    scene.caption = isColumns ? "Scroll your windows" : "Go to another window"
                }
            }
            film.cut(row: 2, hold: .milliseconds(1_500), isPeak: true) {
                $0.changeWorkspace(to: 1, focus: .calendar, runsAcross: across)
                $0.panel = job(8)
                $0.caption = "Or change workspace"
            }
        }
        film.cut(hold: .milliseconds(900), isPeak: !stays) { $0.panel = job(10, staysOnTop: stays) }
        film.cut(row: 0) {
            $0.panel = nil
            $0.caption = "The same key hides it"
        }
        let text = if !quake.enabled {
            "Turn on the terminal here to open it over your windows."
        } else if stays {
            "It opens over your windows and stays on top, even when you scroll or change workspace. What runs in it keeps running while it’s hidden."
        } else if isOurs {
            "It opens over your windows and hides when you go elsewhere. Turn that off, and it stays on top."
        } else {
            "It opens over your windows. Choose No, and it stays on top while you work elsewhere."
        }
        return TourLesson(
            text: text,
            rows: [
                .init(keys: keys(.presentation(.quakeTerminal)), text: "Show or hide it"),
                .init(
                    keys: keys(.focus(across ? .right : .up)),
                    text: isColumns ? "Go to the next \(line)" : "Go to the window beside it"
                ),
                .init(keys: keys(.workspace(.switchTo(1))), text: "Go to workspace 2")
            ],
            control: .settings(quake.enabled ? .quakeAutoHide : .quakeOn), film: film
        )
    }
}
