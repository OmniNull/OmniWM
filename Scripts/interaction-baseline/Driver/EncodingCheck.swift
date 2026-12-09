// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
import OmniWMIPC

enum EncodingCheck {
    typealias Form = (words: [String], request: @Sendable (String) throws -> IPCRequest)

    static let token = "interaction-baseline-encoding-check"
    static let window = "encoding-check-window"
    static let workspace = "7"
    static let connectTimeoutMs: Int32 = 10000

    static let forms: [Form] = [
        (["version"], { Requests.plain(.version, id: $0) }),
        (["query", "windows"], { Requests.query(.windows, id: $0) }),
        (["query", "windows", "--workspace", workspace], {
            Requests.query(.windows, IPCQuerySelectors(workspace: workspace), id: $0)
        }),
        (["query", "windows", "--window", window], {
            Requests.query(.windows, IPCQuerySelectors(window: window), id: $0)
        }),
        (["query", "windows", "--visible", "--floating"], {
            Requests.query(.windows, IPCQuerySelectors(visible: true, floating: true), id: $0)
        }),
        (["query", "windows", "--window", window, "--fields", QueryFields.focus.joined(separator: ",")], {
            Requests.query(.windows, IPCQuerySelectors(window: window), fields: QueryFields.focus, id: $0)
        }),
        (["query", "windows", "--window", window, "--fields", QueryFields.placement.joined(separator: ",")], {
            Requests.query(.windows, IPCQuerySelectors(window: window), fields: QueryFields.placement, id: $0)
        }),
        (["query", "windows", "--workspace", workspace, "--fields", QueryFields.scene.joined(separator: ",")], {
            Requests.query(.windows, IPCQuerySelectors(workspace: workspace), fields: QueryFields.scene, id: $0)
        }),
        (["query", "windows", "--floating", "--fields", QueryFields.floats.joined(separator: ",")], {
            Requests.query(.windows, IPCQuerySelectors(floating: true), fields: QueryFields.floats, id: $0)
        }),
        (["query", "workspaces"], { Requests.query(.workspaces, id: $0) }),
        (["query", "metrics"], { Requests.query(.metrics, id: $0) }),
        (["command", "focus", "left"], { try Requests.command("focus", "left", id: $0) }),
        (["command", "focus", "right"], { try Requests.command("focus", "right", id: $0) }),
        (["command", "raise-all-floating-windows"], { try Requests.command("raise-all-floating-windows", id: $0) }),
        (["command", "switch-workspace", "next"], { try Requests.command("switch-workspace", "next", id: $0) }),
        (["command", "switch-workspace", "prev"], { try Requests.command("switch-workspace", "prev", id: $0) }),
        (["window", "focus", window], { try Requests.window("focus", window, id: $0) }),
        (["window", "move-to-workspace", window, workspace], {
            try Requests.window("move-to-workspace", window, workspace, id: $0)
        }),
        (["window", "set-container-primary-span", window, SceneGeometry.focusColumnSpan], {
            try Requests.window("set-container-primary-span", window, SceneGeometry.focusColumnSpan, id: $0)
        }),
        (["workspace", "focus-name", workspace], { Requests.focusWorkspace(workspace, id: $0) }),
        (["capture", "start", "trace"], { Requests.capture(.start(.trace), id: $0) }),
        (["capture", "stop"], { Requests.capture(.stop, id: $0) }),
        (["subscribe", Session.attemptChannels.map(\.rawValue).joined(separator: ","), "--no-send-initial"], {
            Requests.subscribe(Session.attemptChannels, id: $0)
        }),
        (["subscribe", Session.sceneChannels.map(\.rawValue).joined(separator: ","), "--no-send-initial"], {
            Requests.subscribe(Session.sceneChannels, id: $0)
        })
    ]

    static func run(ctl: URL) throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "ib-\(getpid())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let socketPath = directory.appending(path: "s").path
        try Data(token.utf8).write(to: URL(fileURLWithPath: IPCSocketPath.secretPath(forSocketPath: socketPath)))
        let listener = try listen(at: socketPath)
        defer { close(listener) }
        var differing: [String] = []
        for form in forms {
            let label = form.words.joined(separator: " ")
            let line = try requestLine(ctl: ctl, words: form.words, socketPath: socketPath, listener: listener)
            let ours = try IPCWire.encodeRequestLine(
                form.request(IPCWire.decodeRequest(from: line).id)
                    .authorizing(with: token)
            )
            if ours.dropLast() == line {
                print("match   \(label)")
            } else {
                differing.append(label)
                print("DIFFERS \(label)\n  omniwmctl: \(String(decoding: line, as: UTF8.self))")
                print("  driver:    \(String(decoding: ours, as: UTF8.self))")
            }
        }
        guard differing.isEmpty else { throw DriverError("\(differing.count) request forms differ from omniwmctl") }
        print("all \(forms.count) request forms match omniwmctl byte for byte")
    }

    private static func listen(at path: String) throws -> Int32 {
        var address = try UnixSocket.address(path)
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0,
              UnixSocket.withSockaddr(&address, { bind(listener, $0, $1) }) == 0,
              Darwin.listen(listener, 1) == 0
        else {
            let code = errno
            close(listener)
            throw DriverError("cannot listen at \(path): errno \(code)")
        }
        return listener
    }

    private static func requestLine(ctl: URL, words: [String], socketPath: String, listener: Int32) throws -> Data {
        let process = Process()
        process.executableURL = ctl
        process.arguments = words
        process.environment = ProcessInfo.processInfo.environment
            .merging([IPCSocketPath.environmentKey: socketPath]) { $1 }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { process.waitUntilExit() }
        var ready = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
        guard poll(&ready, 1, connectTimeoutMs) == 1 else {
            process.terminate()
            throw DriverError("omniwmctl \(words.joined(separator: " ")) did not connect")
        }
        let connection = accept(listener, nil, nil)
        guard connection >= 0 else { throw DriverError("accept failed: errno \(errno)") }
        defer { close(connection) }
        var reader = LineReader(fileDescriptor: connection)
        guard let line = try reader.next(until: Deadline.after(Deadline.setupNs)) else {
            throw DriverError("omniwmctl \(words.joined(separator: " ")) sent nothing")
        }
        return line
    }
}
