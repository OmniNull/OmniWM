// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class SettingsControlFixture {
    let controller: WMController
    let undo = SettingsUndo()
    let monitors: [Monitor]

    var settings: SettingsStore {
        controller.settings
    }

    init(prefix: String, displays: [String] = ["Desk"]) {
        controller = WindowAdmissionTestSupport.controller(
            temporaryRoot: TestTemporaryDirectory.makeProcessScoped(prefix: prefix),
            ownedWindowRegistry: OwnedWindowRegistry()
        )
        let size = CGSize(width: 1600, height: 1000)
        monitors = displays.enumerated().map { index, name in
            let display = CGDirectDisplayID(114_100 + index)
            let frame = CGRect(origin: CGPoint(x: CGFloat(index) * size.width, y: 0), size: size)
            return Monitor(
                id: .init(displayId: display), displayId: display, frame: frame, visibleFrame: frame,
                hasNotch: false, name: name, displayUUID: UUID().uuidString, isMain: index == 0
            )
        }
        controller.workspaceManager.applyMonitorConfigurationChange(monitors)
    }

    func close() {
        controller.layoutRefreshController.resetState()
    }

    func context(_ target: MonitorOverrideTarget? = nil) -> SettingsControlContext {
        SettingsControlContext(
            settings: settings, controller: controller, undo: undo, target: target,
            undoName: SettingsControlKey.space.info.undo
        )
    }

    func space(_ target: MonitorOverrideTarget? = nil) -> SettingsField<Double> {
        let context = context(target)
        return context.gaps(
            \.size, \.innerGap, field: .init(.gapsSize),
            field: .init(.monitorGapOverrides, row: context.row(settings.gaps.monitorOverrides), leaf: "innerGap")
        ) { [controller] in controller.setGapSize(controller.settings.gaps.size) }
    }

    func loop(_ target: MonitorOverrideTarget? = nil) -> SettingsField<Bool> {
        let context = context(target)
        return context.niri(
            \.infiniteLoop, \.infiniteLoop, field: .init(.niriInfiniteLoop),
            field: .init(.monitorNiriOverrides, row: context.row(settings.niri.monitorOverrides), leaf: "infiniteLoop")
        ) {}
    }

    func setSpace(_ value: Double, on target: MonitorOverrideTarget? = nil) {
        let field = space(target)
        context(target).change(field) { field.write(value) }
    }
}

@MainActor
final class SettingsControlHost<Content: View> {
    let window: NSWindow
    let view: NSHostingView<AnyView>

    init(_ content: Content, size: CGSize = CGSize(width: 600, height: 400)) {
        view = NSHostingView(rootView: AnyView(content.frame(width: size.width, height: size.height)))
        window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
    }

    func close() {
        window.close()
    }

    var numberFields: [NSTextField] {
        func fields(in view: NSView) -> [NSTextField] {
            view.subviews.flatMap { child in
                ((child as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []) + fields(in: child)
            }
        }
        return fields(in: view)
    }

    func type(_ text: String, into field: NSTextField) throws {
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    func finishTyping() {
        XCTAssertTrue(window.makeFirstResponder(nil))
        view.layoutSubtreeIfNeeded()
    }
}
