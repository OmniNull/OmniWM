// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class BarEditorTests: XCTestCase {
    private func makeEditor(styles: [String] = []) async throws -> BarEditor {
        let directory = TestTemporaryDirectory.makeProcessScoped(prefix: "BarEditor")
        let shell = directory.appendingPathComponent("shell")
        for style in styles { _ = try ShellStyleFixture.install(style, into: shell) }
        let configuration = ShellConfigurationCoordinator(shellDirectory: shell)
        try await configuration.refresh()
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: directory.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: directory.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
        let editor = BarEditor(desktop: ShellDesktopEditor(
            configuration: configuration, settings: settings, controller: WMController(settings: settings)
        ))
        await editor.desktop.reload()
        return editor
    }

    private static func approveEveryQuestion(of confirmation: SettingsFormulaConfirmation) {
        withObservationTracking { _ = confirmation.question } onChange: { [weak confirmation] in
            Task { @MainActor in
                guard let confirmation else { return }
                approveEveryQuestion(of: confirmation)
                if let question = confirmation.question { confirmation.answer(question.id, replace: true) }
            }
        }
    }

    private func saved(_ editor: BarEditor) throws -> BarOrder {
        try BarOrder(ShellBarLayout.load(shellDirectory: editor.desktop.configuration.shellDirectory).get())
    }

    func testEditingTheBarStillSuppressesFocusBehindANonblockingLease() {
        let engine = FocusPolicyEngine()
        engine.screenshotSelectionActiveProvider = { false }
        let reason = "editing bar"
        engine.beginLease(owner: .workspaceBarEdit, reason: reason, duration: nil)
        XCTAssertEqual(engine.evaluate(.focusFollowsMouse).reason, reason)
        engine.beginLease(owner: .nativeMenu, reason: "menu", suppressesFocusFollowsMouse: false, duration: nil)
        XCTAssertEqual(engine.activeLease?.owner, .nativeMenu)
        XCTAssertEqual(engine.evaluate(.focusFollowsMouse).reason, reason)
        engine.endLease(owner: .workspaceBarEdit)
        XCTAssertTrue(engine.evaluate(.focusFollowsMouse).allowsFocusChange)
        engine.endLease(owner: .nativeMenu)
        XCTAssertTrue(engine.evaluate(.focusFollowsMouse).allowsFocusChange)
    }

    func testEveryChangeShowsAtOnceIsSavedAndIsOneStepBack() async throws {
        let editor = try await makeEditor()
        let first = editor.order
        let name = try XCTUnwrap(first[.trailing].first)
        let new = try XCTUnwrap(editor.desktop.layout?.addable.first?.name)
        let changes: [(BarEditor) -> Void] = [
            { $0.add(new, at: BarPlace(lane: .center, index: 0)) },
            { $0.move(name, to: BarPlace(lane: .leading, index: 0)) }, { $0.remove(name) }
        ]
        for change in changes {
            change(editor)
            let shown = editor.order
            XCTAssertNotEqual(shown, first)
            await editor.flush()
            XCTAssertEqual(editor.order, shown)
            XCTAssertEqual(try saved(editor), shown)
            XCTAssertNotNil(editor.undo.name)
            editor.undo.undo()
            XCTAssertEqual(editor.order, first)
            await editor.flush()
            XCTAssertEqual(try saved(editor), first)
            XCTAssertNil(editor.undo.name)
        }
    }

    func testQuickChangesAreAllSaved() async throws {
        let editor = try await makeEditor()
        for name in editor.order[.trailing] {
            editor.move(name, to: BarPlace(lane: .leading, index: 0))
        }
        let shown = editor.order
        XCTAssertTrue(shown[.trailing].isEmpty)
        await editor.flush()
        XCTAssertEqual(editor.order, shown)
        XCTAssertEqual(try saved(editor), shown)
    }

    func testAChangeFromOutsideIsKept() async throws {
        let editor = try await makeEditor()
        let names = editor.order[.trailing]
        let outside = try XCTUnwrap(names.last), mine = try XCTUnwrap(names.first)
        try ShellBarLayout.edit(shellDirectory: editor.desktop.configuration.shellDirectory) { $0.remove(outside) }
        let kept = try saved(editor)
        editor.move(mine, to: BarPlace(lane: .leading, index: 0))
        await editor.flush()
        XCTAssertEqual(try saved(editor), kept)
        XCTAssertEqual(editor.order, kept)
        XCTAssertNil(editor.undo.name)
    }

    func testNewWidgetsLineUpBehindEachOther() async throws {
        let editor = try await makeEditor()
        let new = try XCTUnwrap(editor.desktop.layout?.addable.map(\.name).prefix(2))
        XCTAssertEqual(new.count, 2)
        let start = BarPlace(lane: .trailing, index: 1)
        editor.place = start
        for name in new { editor.add(name) }
        XCTAssertEqual(Array(editor.order[.trailing][start.index ..< start.index + new.count]), Array(new))
    }

    func testAWidgetInTheAirLeavesItsPlace() async throws {
        let editor = try await makeEditor()
        let name = try XCTUnwrap(editor.order[.trailing].first)
        editor.lift = .init(name: name, size: .zero, isNew: false)
        XCTAssertNil(editor.arranged.place(of: name))
        XCTAssertNotNil(editor.order.place(of: name))
        editor.lift = nil
        XCTAssertEqual(editor.arranged, editor.order)
    }

    func testRemovingTheShownWidgetLeadsBackToTheGallery() async throws {
        let editor = try await makeEditor()
        let name = try XCTUnwrap(editor.order[.trailing].first)
        editor.show(.widget(name))
        editor.remove(name)
        XCTAssertEqual(editor.page, .widgets)
    }

    func testAMenuBarItemIsSavedWithTheIconItShows() async throws {
        let editor = try await makeEditor()
        let item = DiscoveredStatusItem(
            key: MenuBarItemKey(bundleID: "com.example.boat", ordinal: 1), appName: "Boat", identifier: "deck",
            title: "", detail: ""
        )
        let slot = editor.slot(for: item)
        XCTAssertNil(editor.order.place(of: slot))
        let place = BarPlace(lane: .center, index: 0)
        editor.add(slot, at: place)
        XCTAssertEqual(editor.undo.name, "Add Boat #2")
        await editor.flush()
        await editor.desktop.follow()
        XCTAssertEqual(try saved(editor).place(of: slot), place)
        XCTAssertEqual(editor.desktop.values(for: slot)["bundleID"], .string(item.key.bundleID))
        XCTAssertEqual(editor.desktop.values(for: slot)["ordinal"], .number(Double(item.key.ordinal)))
        XCTAssertEqual(editor.desktop.values(for: slot)["identifier"], .string(item.identifier))
    }

    func testAStyleIsOnlyTriedUntilItIsUsedAndUsingItIsOneStepBack() async throws {
        let editor = try await makeEditor(styles: ["nocturne"])
        let usual = editor.style
        editor.show(.styles)
        editor.preview("nocturne")
        XCTAssertEqual(editor.trial, "nocturne")
        XCTAssertEqual(editor.style, usual)
        XCTAssertEqual(editor.desktop.activeStyle, usual)
        editor.back()
        XCTAssertNil(editor.trial)
        XCTAssertEqual(editor.page, .styles)

        editor.preview("nocturne")
        editor.use("nocturne")
        XCTAssertNil(editor.trial)
        XCTAssertEqual(editor.style, "nocturne")
        XCTAssertTrue(editor.isSwitching)
        await editor.flush()
        XCTAssertFalse(editor.isSwitching)
        XCTAssertEqual(editor.desktop.activeStyle, "nocturne")
        editor.undo.undo()
        XCTAssertEqual(editor.style, usual)
        await editor.flush()
        XCTAssertEqual(editor.desktop.activeStyle, usual)
        XCTAssertNil(editor.undo.name)
    }

    func testPuttingTheStylesWidgetsBackIsOneStepBack() async throws {
        let editor = try await makeEditor()
        let first = editor.order
        let name = try XCTUnwrap(first[.trailing].first)
        editor.remove(name)
        let changed = editor.order
        editor.restoreStyleWidgets()
        await editor.flush()
        XCTAssertEqual(editor.order, first)
        XCTAssertEqual(try saved(editor), first)
        editor.undo.undo()
        await editor.flush()
        XCTAssertEqual(try saved(editor), changed)
    }

    func testGoingBackLeavesOneThingAtATime() async throws {
        let editor = try await makeEditor()
        let monitor = try XCTUnwrap(editor.desktop.controller.workspaceManager.monitors.first)
        var changes = 0
        editor.onSessionChange = { changes += 1 }
        editor.begin(on: monitor.id)
        XCTAssertTrue(editor.isEditing)
        XCTAssertEqual(changes, 1)
        let name = try XCTUnwrap(editor.order[.trailing].first)
        editor.show(.widget(name))
        editor.lift = .init(name: name, size: .zero, isNew: false)
        editor.back()
        XCTAssertNil(editor.lift)
        XCTAssertEqual(editor.page, .widget(name))
        editor.back()
        XCTAssertEqual(editor.page, .widgets)
        XCTAssertTrue(editor.isEditing)
        editor.back()
        XCTAssertFalse(editor.isEditing)
        XCTAssertEqual(changes, 2)
    }
}

extension BarEditorTests {
    func testChangesFromThePanelInvalidateTheBarMarks() async throws {
        let editor = try await makeEditor()
        let name = try XCTUnwrap(editor.order[.trailing].first)
        let target = BarPlace(lane: .leading, index: 0)
        let changes: [(String, () -> Void)] = [
            ("place menu", { editor.place = target }),
            ("widget page", { editor.show(.widget(name)) }),
            ("back", { editor.back() }),
            ("order", { editor.move(name, to: target) }),
            ("undo", { editor.undo.undo() })
        ]
        for (label, change) in changes {
            let redraw = expectation(description: label)
            let before = BarEditMarks.read(editor) { redraw.fulfill() }
            change()
            await fulfillment(of: [redraw], timeout: failureBound)
            let after = BarEditMarks(page: editor.page, place: editor.place, order: editor.order)
            XCTAssertNotEqual(after, before, label)
            await editor.flush()
        }
    }

    func testAnImmediateUndoStillInvalidatesTheProvisionalPicture() async throws {
        let editor = try await makeEditor()
        let name = try XCTUnwrap(editor.desktop.layout?.addable.first?.name)
        let target = BarPlace(lane: .center, index: 0)
        let refreshed = expectation(description: "Reconcile the pending picture")
        let before = BarEditMarks.read(editor) { refreshed.fulfill() }
        var arrangement = BarEditArrangement(before.order)
        editor.add(name, at: target)
        arrangement.change(to: editor.order, editor: editor)
        XCTAssertEqual(arrangement.order.place(of: name), target)
        editor.undo.undo()
        await fulfillment(of: [refreshed], timeout: failureBound)
        XCTAssertEqual(editor.order, before.order)
        XCTAssertNotEqual(arrangement.order, editor.order)
        arrangement.change(to: editor.order, editor: editor)
        XCTAssertNil(arrangement.order.place(of: name))
        await editor.flush()
        XCTAssertEqual(try saved(editor), before.order)
    }

    func testBarKeepsTheNewOrderUntilItsSurfacesCatchUpOrTheSaveIsRejected() async throws {
        let editor = try await makeEditor()
        let original = editor.order
        let source = try XCTUnwrap(original[.trailing].first)
        let added = try XCTUnwrap(editor.desktop.layout?.addable.first?.name)
        let kept = try XCTUnwrap(original[.leading].first { !ShellConfig.showsIndicators($0) })
        let monitor = try XCTUnwrap(editor.desktop.controller.workspaceManager.monitors.first?.id)
        let thickness = CGFloat(editor.desktop.barSettings.height)
        let size = CGSize(width: thickness, height: thickness)
        let first = WorkspaceBarShellWidget(id: kept, size: size, lane: .leading)
        let last = WorkspaceBarShellWidget(id: source, size: size, lane: .trailing)
        let slots = [first, last]
        var view = BarEditArrangement(original)
        var changed = original
        changed.put(source, at: BarPlace(lane: .leading, index: 0))
        view.change(to: changed, editor: editor)
        let moved = WorkspaceBarShellWidget(id: source, size: size, lane: .leading)
        func projection(_ content: [WorkspaceBarShellWidget]) -> BarEditGap? {
            view.projection(slots: content, slice: .all, monitor: monitor, host: nil)
        }
        XCTAssertEqual(projection(slots)?.projected, [moved, first])
        XCTAssertNil(projection([moved, first]))
        changed.put(added, at: BarPlace(lane: .center, index: 0))
        view.change(to: changed, editor: editor)
        XCTAssertEqual(projection(slots)?.projected?.map(\.id), [source, kept, added])
        changed.remove(kept)
        view.change(to: changed, editor: editor)
        XCTAssertEqual(projection(slots)?.projected?.map(\.id), [source, added])
        view.change(to: original, editor: editor)
        XCTAssertNil(projection(slots))
        let indicator = try XCTUnwrap(original[.leading].first(where: ShellConfig.showsIndicators))
        var withoutIndicator = original
        withoutIndicator.remove(indicator)
        view.change(to: withoutIndicator, editor: editor)
        let protected = WorkspaceBarShellWidget(id: indicator, size: size, lane: .leading)
        XCTAssertNil(projection([protected, first, last]))
    }
}

extension BarEditorTests {
    func testThePendingImageMovesAcrossTheNotchUntilTheSecondSurfaceArrives() async throws {
        let editor = try await makeEditor()
        let order = editor.order
        let name = try XCTUnwrap(order[.leading].first { !ShellConfig.showsIndicators($0) })
        let monitor = try XCTUnwrap(editor.desktop.controller.workspaceManager.monitors.first?.id)
        let size = CGSize(width: editor.desktop.barSettings.height, height: editor.desktop.barSettings.height)
        let picture = NSImage(size: size)
        var view = BarEditArrangement(order)
        var moved = order
        moved.put(name, at: BarPlace(lane: .trailing, index: 0))
        view.change(to: moved, editor: editor, split: true, lifted: name, picture: picture)
        let source = WorkspaceBarShellWidget(id: name, size: size, lane: .leading, island: .active)
        let target = WorkspaceBarShellWidget(id: name, size: size, lane: .trailing, island: .secondary)
        let joined = view.projection(slots: [source], slice: .active, monitor: monitor, host: nil, joinsTrailing: true)
        XCTAssertEqual(joined?.projected?.first?.lane, .trailing)
        let left = view.projection(slots: [source], slice: .active, monitor: monitor, host: nil)
        let right = view.projection(slots: [source], slice: .secondary, monitor: monitor, host: nil)
        XCTAssertEqual(left?.projected, [])
        XCTAssertTrue(right?.pictures[name]?.image === picture)
        XCTAssertEqual(right?.projected?.first?.size, size)
        XCTAssertNil(view.projection(slots: [target], slice: .secondary, monitor: monitor, host: nil))
    }

    func testTryingAStyleDrawsItsBarOnTheChosenDisplayAndLeavesTheRunningStyleAlone() async throws {
        let top = "wayline", left = "celestial", island = "vitreus"
        let editor = try await makeEditor(styles: [top, left, island])
        let configuration = editor.desktop.configuration
        let before = configuration.config
        let screen = CGRect(x: -1920, y: 180, width: 1920, height: 1080)
        let bar = screen.divided(atDistance: WorkspaceBarGeometry.hiddenMenuBarHeight, from: .maxYEdge)
        let visible = bar.remainder
        let display: CGDirectDisplayID = 42
        let monitor = Monitor(
            id: .init(displayId: display), displayId: display, frame: screen, visibleFrame: visible,
            hasNotch: false, name: "Left", isMain: false
        )
        let real = PopupAttachment(sourceFrame: bar.slice, edge: .below)
        for style in [top, left, island] {
            let config = try await configuration.previewConfig(profile: style)
            let sample = try await BarStyleSample.render(
                config: config, settings: editor.desktop.settings.workspaceBar,
                monitor: monitor, dark: true, generation: configuration.sourceGeneration
            )
            let shown = sample.placed(beside: real, on: screen, visible: visible)
            XCTAssertTrue(screen.contains(shown.frame), style)
            XCTAssertEqual(sample.image.width, Int(sample.natural.width * monitor.backingScale), style)
            XCTAssertEqual(sample.image.height, Int(sample.natural.height * monitor.backingScale), style)
            XCTAssertEqual(configuration.config, before, style)
            let pixels = NSBitmapImageRep(cgImage: sample.image)
            let midY = pixels.pixelsHigh / 2
            XCTAssertTrue((0 ..< pixels.pixelsWide).contains {
                (pixels.colorAt(x: $0, y: midY)?.alphaComponent ?? 0) > 0
            }, style)
            if style == left {
                XCTAssertEqual(sample.edge, .right)
                XCTAssertEqual(sample.natural.height, visible.height)
                XCTAssertEqual(shown.frame.minX, visible.minX)
                XCTAssertFalse(shown.room.intersects(shown.frame))
            } else {
                XCTAssertEqual(sample.edge, .below)
                XCTAssertEqual(sample.natural.width, screen.width)
                XCTAssertEqual(shown.frame.maxY, real.anchor.y - BarEditTrack.band)
                XCTAssertGreaterThanOrEqual(shown.gap, shown.frame.height)
            }
            if style == island {
                let room = try XCTUnwrap(config.barOverride?.room?.edges[.top])
                XCTAssertEqual(sample.natural.height, ceil(room.value))
            }
        }
    }

    func testRoomForTheStripOnAllFourEdges() async throws {
        let editor = try await makeEditor()
        let monitor = ShellSettingsPreviewSamples.monitor()
        let frame = monitor.frame
        let configuration = editor.desktop.configuration
        let sample = try await BarStyleSample.render(
            config: configuration.config, settings: editor.desktop.settings.workspaceBar,
            monitor: monitor, dark: false, generation: configuration.sourceGeneration
        )
        let thickness = sample.natural.height
        for edge in [PopupAttachment.Edge.above, .below, .left, .right] {
            let anchor = PopupAttachment(anchor: frame.center, edge: edge)
            let vertical = edge == .left || edge == .right
            let size = vertical ? CGSize(width: thickness, height: frame.height) : sample.natural.size
            let strip = BarStyleSample(image: sample.image, natural: CGRect(origin: .zero, size: size), edge: edge)
            let placed = strip.placed(beside: anchor, on: frame, visible: frame)
            let panel = anchor.frame(size: size, visibleFrame: frame, gap: BarEditView.gap + placed.gap)
            XCTAssertFalse(placed.frame.intersects(panel), "\(edge)")
            XCTAssertTrue(frame.contains(placed.frame), "\(edge)")
            switch edge {
            case .above: XCTAssertEqual(placed.frame.minY, frame.midY + BarEditTrack.band)
            case .below: XCTAssertEqual(placed.frame.maxY, frame.midY - BarEditTrack.band)
            case .left: XCTAssertEqual(placed.frame.maxX, frame.midX - BarEditTrack.band)
            case .right: XCTAssertEqual(placed.frame.minX, frame.midX + BarEditTrack.band)
            }
        }
    }

    func testUndoPutsTheShellFileBackAsItWas() async throws {
        let editor = try await makeEditor()
        let file = editor.desktop.configuration.shellDirectory.appendingPathComponent("shell.luau")
        let first = editor.order
        let trailing = first[.trailing].map { "\"\($0)\"" }.joined(separator: ", ")
        let source = Data("""
        -- my bar
        local right = { \(trailing) }

        return { profiles = { ["\(editor.style)"] = { trailing = right, priority = { "\(first[.trailing][0])" } } } }

        """.utf8)
        try source.write(to: file)
        try await editor.desktop.configuration.refresh()
        await editor.desktop.follow()
        XCTAssertEqual(editor.order, first)
        editor.confirmation.canPresent = { true }
        editor.desktop.configuration.formulaConfirmation = editor.confirmation
        Self.approveEveryQuestion(of: editor.confirmation)

        let name = try XCTUnwrap(first[.trailing].last)
        let changes: [(BarEditor) -> Void] = [
            { $0.remove(name) }, { $0.restoreStyleWidgets() }, { $0.resetOptions(of: name) }
        ]
        try await editor.desktop.configuration.setWidgetValue(.bool(false), widget: "clock", key: "date")
        await editor.desktop.follow()
        let edited = try Data(contentsOf: file)
        XCTAssertNotEqual(edited, source)
        for change in changes {
            change(editor)
            await editor.flush()
            XCTAssertNotEqual(try Data(contentsOf: file), edited)
            editor.undo.undo()
            await editor.flush()
            XCTAssertEqual(try Data(contentsOf: file), edited)
            XCTAssertEqual(editor.order, first)
        }
    }

    func testAnItemAndItsOptionsAreSavedTogetherOrNotAtAll() async throws {
        let editor = try await makeEditor()
        let configuration = editor.desktop.configuration
        let item = DiscoveredStatusItem(
            key: MenuBarItemKey(bundleID: "com.example.boat", ordinal: 0), appName: "Boat", identifier: "",
            title: "", detail: ""
        )
        let slot = editor.slot(for: item)
        let outside = try XCTUnwrap(editor.order[.trailing].last)
        let file = configuration.shellDirectory.appendingPathComponent("shell.luau")
        editor.add(slot, at: BarPlace(lane: .leading, index: 0))
        _ = try ShellBarLayout.edit(shellDirectory: configuration.shellDirectory) { $0.remove(outside) }
        let kept = try Data(contentsOf: file)
        await editor.flush()
        XCTAssertEqual(try Data(contentsOf: file), kept)
        XCTAssertNil(try saved(editor).place(of: slot))
    }
}
