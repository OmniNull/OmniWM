// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class HotkeyRecordingLifecycleTests: XCTestCase {
    func testGoingBackToSearchStopsKeyCapture() async throws {
        let window = RecordingWindow()
        let view = KeyRecorderNSView()
        let search = NSSearchField()
        let focused = expectation(description: "Recording has keyboard focus")
        window.onRecorderFocused = { focused.fulfill() }
        let content = try XCTUnwrap(window.contentView)
        var cancelled = false
        view.onCancel = { cancelled = true }
        content.addSubview(view)
        content.addSubview(search)
        await fulfillment(of: [focused], timeout: failureBound)
        XCTAssertTrue(window.makeFirstResponder(search))
        XCTAssertTrue(cancelled)
    }

    func testScrollingRecordingRowOffscreenCancelsRecording() async throws {
        let bindings = HotkeyBindingRegistry.defaults()
        let binding = try XCTUnwrap(bindings.first)
        let fixture = SettingsControlFixture(prefix: "ShortcutRecording")
        defer { fixture.close() }
        let recorderState = SettingsShortcutRecorder(id: binding.id, context: fixture.context())
        recorderState.start()
        let focused = expectation(description: "Native recorder receives keyboard focus")
        let cancelled = expectation(description: "Offscreen recording is cancelled")
        let window = RecordingWindow(
            contentRect: CGRect(x: 0, y: 0, width: 680, height: 480),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        defer { window.orderOut(nil) }
        window.onRecorderFocused = { focused.fulfill() }
        let host = NSHostingView(rootView: RecordingFixture(
            recorder: recorderState,
            bindings: bindings,
            onCancel: { cancelled.fulfill() }
        ))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        await fulfillment(of: [focused], timeout: failureBound)

        let recorder = try XCTUnwrap(window.firstResponder as? KeyRecorderNSView)
        let scroll = try XCTUnwrap(recorder.enclosingScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertEqual(recorderState.target, .shortcut)
        XCTAssertEqual(recorderState.id, binding.id)
        scroll.contentView.scroll(to: CGPoint(
            x: 0,
            y: max(0, document.bounds.height - scroll.contentView.bounds.height)
        ))
        scroll.reflectScrolledClipView(scroll.contentView)
        host.layoutSubtreeIfNeeded()
        await fulfillment(of: [cancelled], timeout: failureBound)

        XCTAssertNil(recorderState.target)
        XCTAssertFalse(window.firstResponder === recorder)
    }
}

private struct RecordingFixture: View {
    let recorder: SettingsShortcutRecorder
    let bindings: [HotkeyBinding]
    let onCancel: () -> Void

    var body: some View {
        ScrollView {
            LazyVStack {
                ForEach(bindings) { binding in
                    if binding.id == recorder.id {
                        HotkeyEditRow(recorder: recorder, binding: binding)
                    } else {
                        Text(binding.command.displayName)
                    }
                }
            }
        }
        .onChange(of: recorder.isRecording) {
            if !recorder.isRecording { onCancel() }
        }
    }
}

private final class RecordingWindow: NSWindow {
    var onRecorderFocused: (() -> Void)?

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let accepted = super.makeFirstResponder(responder)
        if accepted, responder is KeyRecorderNSView {
            let callback = onRecorderFocused
            onRecorderFocused = nil
            callback?()
        }
        return accepted
    }
}
