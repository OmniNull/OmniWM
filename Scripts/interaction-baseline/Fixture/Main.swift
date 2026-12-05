// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Darwin
import Foundation

@main
@MainActor
final class Fixture: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var windows: [String: NSWindow] = [:]

    static func main() {
        let app = NSApplication.shared
        let fixture = Fixture()
        guard app.activationPolicy() == .regular || app.setActivationPolicy(.regular) else {
            fixture.emit("error", message: "Could not set a regular activation policy")
            exit(EXIT_FAILURE)
        }
        app.delegate = fixture
        withExtendedLifetime(fixture) {
            app.run()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.global().async {
            while let line = readLine() {
                DispatchQueue.main.async { self.handle(line) }
            }
            DispatchQueue.main.async { NSApplication.shared.terminate(nil) }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        emit("active")
    }

    func applicationDidResignActive(_ notification: Notification) {
        emit("inactive")
    }

    func windowDidBecomeKey(_ notification: Notification) {
        emit("key", notification: notification)
    }

    func windowDidResignKey(_ notification: Notification) {
        emit("resign-key", notification: notification)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        emit("occlusion", notification: notification)
    }

    func windowDidMove(_ notification: Notification) {
        emit("moved", notification: notification)
    }

    func windowDidResize(_ notification: Notification) {
        emit("resized", notification: notification)
    }

    func windowWillClose(_ notification: Notification) {
        let stamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        guard let window = notification.object as? NSWindow, let label = window.identifier?.rawValue else { return }
        emit("closed", label: label, window: window, stamp: stamp)
        windows.removeValue(forKey: label)
    }

    private func handle(_ line: String) {
        let words = line.split(whereSeparator: \.isWhitespace)
        if words == ["quit"] {
            NSApplication.shared.terminate(nil)
            return
        }
        guard words.count >= 2 else {
            emit("error", message: "Expected a fixture command and label, or quit")
            return
        }
        let label = String(words[1])
        let arguments = words.dropFirst(2)
        if words[0] == "open" {
            open(label, arguments: arguments)
            return
        }
        guard let window = windows[label] else {
            emit("error", label: label, message: "Unknown window label")
            return
        }
        switch words[0] {
        case "frame":
            guard let values = Self.numbers(arguments, count: 4), values[2] > 0, values[3] > 0 else {
                emit("error", label: label, window: window, message: "Expected frame <label> <x> <y> <w> <h>")
                return
            }
            window.setFrame(
                NSRect(x: values[0], y: values[1], width: values[2], height: values[3]),
                display: true
            )
            emit("framed", label: label, window: window, includeFrame: true)
        case "front" where arguments.isEmpty:
            window.orderFrontRegardless()
            emit("fronted", label: label, window: window)
        case "visibility" where arguments.isEmpty:
            emit("visibility", label: label, window: window, visible: window.occlusionState.contains(.visible))
        case "close" where arguments.isEmpty:
            window.close()
        default:
            emit("error", label: label, window: window, message: "Invalid fixture command")
        }
    }

    private func open(_ label: String, arguments: ArraySlice<Substring>) {
        guard windows[label] == nil else {
            emit("error", label: label, window: windows[label], message: "Window label is already open")
            return
        }
        let floats = arguments.last == "float"
        let words = floats ? arguments.dropLast() : arguments
        guard let values = Self.numbers(words, count: words.count == 7 ? 7 : 5),
              values.prefix(3).allSatisfy({ (0 ... 1).contains($0) }),
              values[3] > 0, values[4] > 0
        else {
            emit("error", label: label, message: "Expected open <label> <r> <g> <b> <w> <h> [<x> <y>] [float]")
            return
        }
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let placed = values.count == 7
        let frame = NSRect(
            x: placed ? values[5] : 0, y: placed ? values[6] : 0, width: values[3], height: values[4]
        )
        let window = NSWindow(
            contentRect: NSWindow.contentRect(forFrameRect: frame, styleMask: style),
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        window.title = "baseline \(label)"
        window.identifier = NSUserInterfaceItemIdentifier(label)
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(floats ? .fullScreenNone : .fullScreenPrimary)
        window.tabbingMode = .disallowed
        window.delegate = self
        window.contentView = content(for: label, red: values[0], green: values[1], blue: values[2])
        windows[label] = window
        if !placed { window.center() }
        window.orderFrontRegardless()
        emit("opened", label: label, window: window, includeFrame: true)
    }

    private func content(for label: String, red: CGFloat, green: CGFloat, blue: CGFloat) -> NSView {
        let content = NSView()
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(srgbRed: red, green: green, blue: blue, alpha: 1).cgColor
        let text = NSTextField(labelWithString: label)
        text.font = .systemFont(ofSize: 48, weight: .bold)
        text.textColor = (red + green + blue) / 3 >= 0.5 ? .black : .white
        text.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(text)
        NSLayoutConstraint.activate([
            text.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            text.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        return content
    }

    private static func numbers(_ arguments: ArraySlice<Substring>, count: Int) -> [CGFloat]? {
        guard arguments.count == count else { return nil }
        let values = arguments.compactMap { Double($0) }.map { CGFloat($0) }
        guard values.count == count, values.allSatisfy(\.isFinite) else { return nil }
        return values
    }

    private func emit(_ event: String, notification: Notification) {
        let stamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        guard let window = notification.object as? NSWindow, let label = window.identifier?.rawValue else { return }
        emit(
            event,
            label: label,
            window: window,
            stamp: stamp,
            includeFrame: event == "moved" || event == "resized",
            visible: event == "occlusion" ? window.occlusionState.contains(.visible) : nil
        )
    }

    private func emit(
        _ event: String,
        label: String? = nil,
        window: NSWindow? = nil,
        stamp: UInt64 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW),
        includeFrame: Bool = false,
        visible: Bool? = nil,
        message: String? = nil
    ) {
        var payload: [String: Any] = [
            "event": event,
            "label": label as Any? ?? NSNull(),
            "pid": getpid(),
            "window": window.map(\.windowNumber) as Any? ?? NSNull(),
            "t_ns": stamp
        ]
        if includeFrame, let frame = window?.frame {
            payload["frame"] = [frame.minX, frame.minY, frame.width, frame.height]
        }
        payload["visible"] = visible
        payload["message"] = message
        do {
            var line = try JSONSerialization.data(withJSONObject: payload)
            line.append(0x0A)
            try FileHandle.standardOutput.write(contentsOf: line)
        } catch {
            exit(EXIT_FAILURE)
        }
    }
}
