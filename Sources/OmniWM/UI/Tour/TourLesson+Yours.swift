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
            on: [bar, borders], shelf: [.columnWidth], hasBar: settings.workspaceBar.enabled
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

    var widgets: TourLesson {
        var content = TourWidgets.Content(BarOrder(leading: ["apple-menu", "workspaces"], trailing: [
            "weather", "notifications", "volume", "clock"
        ]))
        var start = TourScene()
        start.displays[0].bar = TourWidgets.bar.height
        start.arrange([.init(0.5, .story), .init(0.5, .photo)], focus: .story, runsAcross: runsAcross)
        start.pointer = CGPoint(x: TourScene.size.width / 2, y: TourScene.size.height * 0.7)
        start.panel = .widgets(content)
        var film = TourFilm(start)
        film.move(to: TourWidgets.empty)
        content.menu = .open
        film.cut(hold: .milliseconds(900)) {
            $0.panel = .widgets(content)
            $0.caption = "Right-click your bar"
        }
        content.menu = .onEditBar
        film.cut(hold: .milliseconds(700)) {
            $0.pointer = TourWidgets.editBar
            $0.panel = .widgets(content)
        }
        content.menu = nil
        content.isEditing = true
        film.cut(hold: .milliseconds(700)) {
            $0.panel = .widgets(content)
            $0.caption = nil
        }
        let home = TourWidgets.middle(of: "clock", in: content)
        let bell = TourWidgets.middle(of: "notifications", in: content)
        film.move(to: home)
        for (x, hold) in [(home.x, 450), (TourWidgets.middle(of: "volume", in: content).x, 450), (bell.x, 1_100)] {
            let point = CGPoint(x: x - 6, y: home.y)
            content.drag("clock", to: point)
            film.cut(row: 0, hold: .milliseconds(hold)) {
                $0.pointer = point
                $0.isHolding = true
                $0.panel = .widgets(content)
                $0.caption = "Drag a widget, the others make room"
            }
        }
        content.drop()
        film.cut(row: 0, hold: .milliseconds(1_500), isPeak: true) {
            $0.isHolding = false
            $0.pointer?.y += TourWidgets.bar.height
            $0.panel = .widgets(content)
            $0.caption = "Let go, and it stays there"
        }
        film.move(to: TourWidgetsPanel.plus(of: "media", in: content))
        content.add("media")
        film.cut(row: 1, hold: .milliseconds(1_500)) {
            $0.panel = .widgets(content)
            $0.caption = "Plus adds one"
        }
        film.cut {
            $0.pointer = nil
            $0.caption = "Your turn. Drag any widget here, your own bar stays as it is"
        }
        let isOn = settings.workspaceBar.enabled
        return TourLesson(
            text: isOn
                ? "The clock and the weather are widgets, and you decide which ones are there and where. Right-click the bar, or choose Edit Bar in OmniWM’s menu."
                :
                "The clock and the weather on OmniWM’s bar are widgets, and you decide which ones are there and where. Your bar is turned off, turn it on here.",
            rows: [
                .init(icon: "hand.draw", text: "Drag a widget to its new place"),
                .init(icon: "plus.circle.fill", text: "Add one from the panel"),
                .init(icon: "minus.circle.fill", text: "Take one off")
            ],
            control: isOn ? .open("Edit My Bar…", .bar) : .settings(.barOn), film: film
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
        var start = desk()
        start.panel = .sponsors(.init())
        var film = TourFilm(start)
        film.cut(hold: .milliseconds(1_200)) { _ in }
        film.move(to: TourSponsors.firstName)
        film.cut { $0.panel = .sponsors(.init(chosen: 0)) }
        film.cut(isPeak: true) {
            $0.panel = .sponsors(.init(chosen: 0, isClose: true))
            $0.pointer = nil
        }
        return TourLesson(
            text: "Our sponsors help keep OmniWM free for everyone. Choose a name to read our thank-you letter to them. In OmniWM’s menu, it’s under More.",
            control: .open("Open Omni Sponsors…", .sponsors), film: film
        )
    }
}
