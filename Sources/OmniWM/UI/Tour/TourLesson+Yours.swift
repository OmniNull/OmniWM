// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension TourCourse {
    private func desk() -> TourScene {
        var scene = opening(.init(0.5, .story), .init(0.5, .photo), focus: .story)
        scene.pointer = CGPoint(x: TourScene.size.width * 0.7, y: TourScene.size.height * 0.8)
        return scene
    }

    var menu: TourLesson {
        let dim = StatusMenuTile.control(.inactiveDimmingEnabled), awake = StatusMenuTile.control(.preventSleepEnabled)
        let bar = StatusMenuTile.control(.workspaceBarEnabled), borders = StatusMenuTile.control(.bordersEnabled)
        var content = TourMenu.Content(
            tiles: [
                bar, borders, dim, awake, .control(.focusFollowsMouse), .control(.moveMouseToFocusedWindow)
            ],
            on: [bar, borders], shelf: [.columnWidth]
        )
        var film = TourFilm(desk())
        film.move(to: TourMenu.icon)
        film.cut(hold: .milliseconds(900)) { $0.panel = .menu(content) }
        film.move(to: TourMenu.middle(of: dim, in: content))
        content.on.insert(dim)
        film.cut {
            $0.panel = .menu(content)
            $0.dimsOthers = true
            $0.caption = "Click a tile to turn it on or off"
        }
        film.move(to: TourMenu.edit(in: content))
        content.isEditing = true
        film.cut(hold: .milliseconds(700)) {
            $0.panel = .menu(content)
            $0.caption = nil
        }
        film.move(to: TourMenu.minus(of: awake, in: content))
        content.tiles.removeAll { $0 == awake }
        content.shelf = [awake, .columnWidth]
        film.cut(hold: .milliseconds(1_100)) {
            $0.panel = .menu(content)
            $0.caption = "Take away what you don’t need"
        }
        film.move(to: TourMenu.plus(of: .columnWidth, in: content))
        content.tiles.append(.columnWidth)
        content.shelf = [awake]
        film.cut(isPeak: true) {
            $0.panel = .menu(content)
            $0.caption = "Add what you do"
        }
        let (text, control): (String, TourLesson.Control) = if !settings.statusBar.enabled {
            (
                "This menu opens from OmniWM’s icon in the menu bar. The icon is turned off, turn it on here.",
                .settings(.statusItem)
            )
        } else if !settings.statusMenu.showControls {
            (
                "Click OmniWM’s icon in the menu bar. Its tiles are turned off. Turn them on to choose yours.",
                .settings(.menuControls)
            )
        } else {
            (
                "Click OmniWM’s icon in the menu bar. Edit Tiles adds tiles, takes them away and moves them. Or choose yours here.",
                .tiles
            )
        }
        return TourLesson(text: text, control: control, film: film)
    }

    var pins: TourLesson {
        let small: [SettingsBlock] = [
            .control(.space), .movement, .control(isColumns ? .visibleColumns : .splitRatio), .startAtLogin,
            .focusFollowsMouse, .shortcut("")
        ]
        let mini: [SettingsControlKey] = [.slideWorkspaces, .dimOn, .glowOn, .switcherOn, .quakeOn, .barOn]
        let margins = TourPins.Pin(block: .control(.margins), size: .wide)
        let border = TourPins.Pin(block: .border, size: SettingsBlock.border.bestSize)
        var content = TourPins.Content(
            pins: small.map { TourPins.Pin(block: $0, size: .small) } + [margins],
            shelf: [border] + mini.map { TourPins.Pin(block: .control($0), size: .mini) }
        )
        var start = desk()
        start.panel = .pins(content)
        var film = TourFilm(start)
        film.move(to: TourPins.edit(in: content))
        content.isEditing = true
        film.cut(hold: .milliseconds(800)) { $0.panel = .pins(content) }
        film.move(to: TourPins.minus(of: margins.block, in: content))
        content.pins.removeAll { $0 == margins }
        film.cut(hold: .milliseconds(1_000)) {
            $0.panel = .pins(content)
            $0.caption = "Minus takes one off"
        }
        film.move(to: TourPins.plus(of: .border, in: content))
        content.shelf.removeAll { $0 == border }
        content.pins.append(border)
        film.cut(hold: .milliseconds(1_200)) {
            $0.panel = .pins(content)
            $0.caption = "Plus pins what you use"
        }
        film.move(to: TourPins.done(in: content))
        content.isEditing = false
        film.cut(hold: .milliseconds(600)) {
            $0.panel = .pins(content)
            $0.caption = nil
        }
        film.move(to: TourPins.corner(of: .border, in: content))
        content.resize(.border, to: .large)
        film.cut(hold: .milliseconds(800)) {
            $0.pointer = TourPins.corner(of: .border, in: content)
            $0.panel = .pins(content)
            $0.caption = "Pull its corner"
        }
        content.isClose = true
        film.cut(hold: .milliseconds(1_800), isPeak: true) {
            $0.pointer = TourPins.corner(of: .border, in: content)
            $0.panel = .pins(content)
            $0.caption = "Now it shows all its options"
        }
        return TourLesson(
            text: "Settings opens with the controls you pinned. In Edit Pins, plus adds one and minus takes it off. Pull a corner to see more of it.",
            control: .open("Open Pinned Settings…", .settings(.tab(.pinned))), film: film
        )
    }

    var community: TourLesson {
        var content = TourStore.Content()
        var start = desk()
        start.panel = .store(content)
        var film = TourFilm(start)
        for item in [TourStore.Item.stocks, .nocturne] {
            film.move(to: TourStore.plus(of: item))
            content.picks.insert(item)
            film.cut {
                $0.panel = .store(content)
                $0.caption = "Plus shows it on a copy of your bar"
            }
        }
        film.move(to: TourStore.use)
        content = TourStore.Content(used: content.picks)
        film.cut(hold: .milliseconds(1_600), isPeak: true) {
            $0.panel = .store(content)
            $0.displays[0].additions = content.used
            $0.caption = "Now it’s on your bar"
        }
        return TourLesson(
            text: "Widgets, styles and recipes from other people. Click + on a widget or style to see it on a copy of your bar. Nothing changes until you click Use.",
            control: .open("Open Community…", .store), film: film
        )
    }

    var sponsors: TourLesson {
        var film = TourFilm(opening(.init(0.5, .story), .init(0.5, .photo), focus: .story))
        film.cut(isPeak: true) { $0.panel = .sponsors(nil) }
        for person in 0 ..< 3 { film.cut(hold: .milliseconds(900)) { $0.panel = .sponsors(person) } }
        film.cut { $0.panel = .sponsors(nil) }
        return TourLesson(
            text: "OmniWM is free for everyone because people sponsor it. They stand around the letter, and each of them gets their own.",
            control: .open("Open Sponsors…", .sponsors), film: film
        )
    }
}
