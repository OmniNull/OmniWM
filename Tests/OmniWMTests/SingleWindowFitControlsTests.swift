// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Observation
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class SingleWindowFitControlsTests: XCTestCase {
    @Observable
    final class Model {
        var fit = SingleWindowFit(mode: .custom, width: 1200, height: 900)
    }

    private struct Page: View {
        @Bindable var model: Model

        var body: some View {
            SingleWindowFitControls(
                label: "Single Window", field: .niriSingleWindowFit, fit: $model.fit, modes: SingleWindowFit.niriModes
            )
        }
    }

    func testAnotherChoiceSticksWhenANumberFieldGivesUpTheCursorAfterIt() throws {
        for mode in SingleWindowFit.niriModes where mode != .custom {
            let model = Model()
            let host = NSHostingView(rootView: Page(model: model))
            let window = NSWindow(
                contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: .borderless,
                backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            host.layoutSubtreeIfNeeded()
            let field = try XCTUnwrap(textFields(in: host).last)
            XCTAssertTrue(window.makeFirstResponder(field))
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            editor.selectAll(nil)
            editor.insertText("950", replacementRange: editor.selectedRange())

            model.fit.mode = mode
            XCTAssertTrue(window.makeFirstResponder(nil))
            host.layoutSubtreeIfNeeded()

            XCTAssertEqual(model.fit.mode, mode)
            XCTAssertEqual(textFields(in: host), [])
        }
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { child in
            ((child as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []) + textFields(in: child)
        }
    }
}
