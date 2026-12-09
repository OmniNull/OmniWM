// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import OmniWMIPC

struct FixtureWindow {
    let label: String
    let app: FixtureApp
    let number: Int
    var id = ""
}

extension IPCRect {
    var rect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

enum QueryFields {
    static let focus = ["is-focused"]
    static let scene = ["id", "column-index", "mode"]
    static let placement = ["is-visible", "workspace"]
    static let floats = ["window-id", "workspace", "app"]
}

struct SceneEventsUnavailable: Error, CustomStringConvertible {
    let description: String
}

final class Session {
    static let attemptChannels: [IPCSubscriptionChannel] = [.focus, .activeWorkspace]
    static let sceneChannels: [IPCSubscriptionChannel] = [.windowsChanged]

    let link: IPCLink
    let hub: EventHub
    let apps: [FixtureApp]
    let benchPID: pid_t
    private let socket: String
    private let events: IPCLink
    private var openWindows: [FixtureWindow] = []
    private var opened = 0

    init(socket: String, apps: [FixtureApp], benchPID: pid_t, hub: EventHub) throws {
        link = try IPCLink(socketPath: socket)
        events = try IPCLink(socketPath: socket)
        self.socket = socket
        self.apps = apps
        self.benchPID = benchPID
        self.hub = hub
        try subscribe(events, to: Self.attemptChannels)
    }

    func withSceneEvents<Value>(_ body: () throws -> Value) throws -> Value {
        let scene: IPCLink
        let reader: DispatchSemaphore
        do {
            scene = try IPCLink(socketPath: socket)
            reader = try subscribe(scene, to: Self.sceneChannels)
        } catch {
            throw SceneEventsUnavailable(description: "the windows-changed subscription failed: \(error)")
        }
        defer {
            shutdown(scene.fileDescriptor, SHUT_RDWR)
            reader.wait()
        }
        return try body()
    }

    @discardableResult
    private func subscribe(_ connection: IPCLink, to channels: [IPCSubscriptionChannel]) throws -> DispatchSemaphore {
        let subscribe = Requests.subscribe(channels)
        let mark = hub.mark
        _ = try connection.send(subscribe)
        let reader = hub.startIPCReader(fileDescriptor: connection.fileDescriptor)
        let subscribed = hub.first(after: mark, until: Deadline.after(Deadline.setupNs)) { stamped -> Bool? in
            if case let .response(id, ok) = stamped.observation, id == subscribe.id { return ok }
            return nil
        }
        guard subscribed == true else {
            shutdown(connection.fileDescriptor, SHUT_RDWR)
            reader.wait()
            throw DriverError("OmniWM refused or ignored the event subscription")
        }
        return reader
    }

    func perform(_ request: IPCRequest, _ action: String) throws {
        let response = try link.exchange(request).response
        guard response.ok else {
            throw DriverError("\(action) was refused: \(response.status.rawValue) \(response.code?.rawValue ?? "")")
        }
    }

    func windows(
        _ selectors: IPCQuerySelectors = IPCQuerySelectors(),
        fields: [String] = []
    ) throws -> [IPCWindowQuerySnapshot] {
        guard case let .windows(result) = try link.result(Requests.query(.windows, selectors, fields: fields)) else {
            throw DriverError("windows query returned another payload")
        }
        return result.windows
    }

    func workspaces() throws -> [IPCWorkspaceQuerySnapshot] {
        guard case let .workspaces(result) = try link.result(Requests.query(.workspaces)) else {
            throw DriverError("workspaces query returned another payload")
        }
        return result.workspaces
    }

    func emptyWorkspaces(count: Int) throws -> [IPCWorkspaceQuerySnapshot] {
        let main = try workspaces()
            .filter { $0.display?.isMain == true && $0.number != nil && $0.rawName != nil }
            .sorted { ($0.number ?? 0) < ($1.number ?? 0) }
        for start in main.indices where start + count <= main.count {
            let run = main[start ..< start + count]
            let consecutive = zip(run, run.dropFirst()).allSatisfy { ($0.number ?? 0) + 1 == $1.number }
            if consecutive, run.allSatisfy({ $0.counts?.total == 0 && $0.isVisible != true }) {
                return Array(run)
            }
        }
        throw DriverError("no \(count) consecutive empty, hidden workspaces on the main display")
    }

    func foreignFloats(_ fixtures: [FixtureWindow]) throws -> [String] {
        let ours = Set(fixtures.map(\.number))
        let visibleWorkspaces = try Set(workspaces().filter { $0.isVisible == true }.compactMap(\.id))
        return try windows(IPCQuerySelectors(floating: true), fields: QueryFields.floats)
            .filter { !ours.contains($0.windowId ?? 0) && visibleWorkspaces.contains($0.workspace?.id ?? "") }
            .map { "floating window of \($0.app?.name ?? "unknown app")" }
    }

    func visibleOwnedUtilities() throws -> [String] {
        try perform(Requests.capture(.start(.trace)), "start the owned-window inventory capture")
        guard case let .capture(result) = try link.result(Requests.capture(.stop)), let artifact = result.lastArtifact
        else { throw DriverError("capture stop returned no artifact for the owned-window inventory") }
        let report = try String(contentsOfFile: artifact.path, encoding: .utf8)
        var section = ""
        var utilities: [String] = []
        for line in report.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("== "), line.hasSuffix(" ==") {
                section = String(line)
            } else if section == OwnedSurfaces.section, line.contains(OwnedSurfaces.utilityKind),
                      let id = line.split(separator: " ").first
            {
                utilities.append("OmniWM's own utility window \(id)")
            }
        }
        return Array(Set(utilities)).sorted()
    }

    func open(_ label: String, in app: FixtureApp, frame: CGRect, floating: Bool) throws -> FixtureWindow {
        try open(label, in: app, size: frame.size, origin: [frame.minX, frame.minY], floating: floating)
    }

    func open(
        _ label: String, in app: FixtureApp, size: CGSize, origin: [CGFloat] = [], floating: Bool = false
    ) throws -> FixtureWindow {
        let color = Palette.colors[opened % Palette.colors.count]
        opened += 1
        let position = origin.map { String(Int($0.rounded())) }
        let reply = try app.request(
            "open", label, color, String(Int(size.width)), String(Int(size.height)),
            position.first ?? "", position.last ?? "", floating ? "float" : "",
            expect: "opened"
        )
        guard let number = reply.window else { throw DriverError("fixture opened \(label) without a window number") }
        let window = FixtureWindow(label: label, app: app, number: number)
        openWindows.append(window)
        return window
    }

    func closeAll() throws {
        var closed: Set<Int> = []
        while let window = openWindows.popLast() {
            _ = try window.app.request("close", window.label, expect: "closed")
            closed.insert(window.number)
        }
        guard !closed.isEmpty else { return }
        try waitForWindows("closed windows released") { snapshots in
            !snapshots.contains { closed.contains($0.windowId ?? 0) }
        }
    }

    func admitted(_ windows: [FixtureWindow]) throws -> [FixtureWindow] {
        let wanted = Set(windows.map(\.number))
        let snapshots = try waitForWindows("windows admitted") { snapshots in
            let placed = snapshots.filter { snapshot in
                snapshot.id != nil && snapshot.workspace != nil
                    && (snapshot.mode == .floating || snapshot.columnIndex != nil)
            }
            return wanted.isSubset(of: Set(placed.compactMap(\.windowId)))
        }
        return windows.map { window in
            var admitted = window
            admitted.id = snapshots.first { $0.windowId == window.number }?.id ?? ""
            return admitted
        }
    }

    @discardableResult
    func waitForWindows(
        _ step: String,
        _ predicate: ([IPCWindowQuerySnapshot]) -> Bool
    ) throws -> [IPCWindowQuerySnapshot] {
        let deadline = Deadline.after(Deadline.setupNs)
        while true {
            let mark = hub.mark
            let snapshots = try windows()
            if predicate(snapshots) { return snapshots }
            let changed = hub.first(after: mark, until: deadline) { stamped -> Bool? in
                switch stamped.observation {
                case .windowsChanged:
                    return true
                case let .fixture(event) where FixtureEvent.geometryEvents.contains(event.event):
                    return true
                default:
                    return nil
                }
            }
            guard changed != nil else {
                let afterDeadline: String
                do {
                    afterDeadline = try describe(windows(), exact: true)
                } catch {
                    afterDeadline = "query failed: \(error)"
                }
                throw DriverError(
                    "\(step): not reached in time, scene setup stopped;"
                        + " last sample: \(describe(snapshots));"
                        + " sample after the deadline at \(uptimeNs()) ns: \(afterDeadline)"
                )
            }
        }
    }

    func describe(_ snapshots: [IPCWindowQuerySnapshot], exact: Bool = false) -> String {
        let format: (CGRect) -> String = exact
            ? { SceneGeometry.exact($0).description }
            : { SceneGeometry.rounded($0).description }
        return openWindows.map { window in
            let snapshot = snapshots.first { $0.windowId == window.number }
            let omniwm = snapshot?.frame.map { format($0.rect) } ?? "none"
            let reported = reportedFrame(of: window).map(format) ?? "none"
            let server = exact ? " ws=" + (Screen.windowServerFrame(window.number).map(format) ?? "none") : ""
            return "\(window.label) omniwm=\(omniwm) app=\(reported)\(server) mode=\(snapshot?.mode?.rawValue ?? "unadmitted")"
                + " column=\(snapshot?.columnIndex.map(String.init) ?? "none")"
                + " workspace=\(snapshot?.workspace?.rawName ?? "none") visible=\(snapshot?.isVisible == true)"
        }.joined(separator: "; ")
    }

    func hide(_ covered: FixtureWindow, behind upper: FixtureWindow) throws -> Bool {
        let mark = hub.mark
        if try covered.app.request("visibility", covered.label, expect: "visibility").visible == true {
            _ = try upper.app.request("front", upper.label, expect: "fronted")
            let hidden = hub.first(after: mark, until: Deadline.after(Deadline.setupNs)) { stamped -> Bool? in
                guard case let .fixture(event) = stamped.observation, event.pid == covered.app.pid,
                      event.window == covered.number, event.event == "occlusion", event.visible == false
                else { return nil }
                return true
            }
            guard hidden != nil else { return false }
        }
        return Screen.isAbove(upper.number, covered.number, in: Screen.windowsFrontToBack())
    }

    func awaitReportedFrame(of window: FixtureWindow, _ predicate: (CGRect) -> Bool) -> Bool {
        let deadline = Deadline.after(Deadline.setupNs)
        while true {
            let mark = hub.mark
            if let frame = reportedFrame(of: window), predicate(frame) { return true }
            let moved = hub.first(after: mark, until: deadline) { stamped -> Bool? in
                guard case let .fixture(event) = stamped.observation, event.pid == window.app.pid,
                      event.window == window.number, FixtureEvent.geometryEvents.contains(event.event)
                else { return nil }
                return true
            }
            guard moved != nil else { return false }
        }
    }

    func latest(_ events: Set<String>, pid: Int32, window: Int? = nil) -> String? {
        hub.snapshot().reversed().lazy.compactMap { stamped -> String? in
            guard case let .fixture(event) = stamped.observation, event.pid == pid, events.contains(event.event),
                  window == nil || event.window == window
            else { return nil }
            return event.event
        }.first
    }

    func awaitFocusSettled(on source: FixtureWindow, away target: FixtureWindow, crossApp: Bool) throws -> Bool {
        let deadline = Deadline.after(Deadline.setupNs)
        while true {
            let mark = hub.mark
            let focused = try windows(IPCQuerySelectors(window: source.id), fields: QueryFields.focus).first?
                .isFocused == true
            let targetKey = latest(["key", "resign-key"], pid: target.app.pid, window: target.number) == "key"
            let targetActive = crossApp && latest(["active", "inactive"], pid: target.app.pid) == "active"
            if focused, !targetKey, !targetActive { return true }
            let changed = hub.first(after: mark, until: deadline) { stamped -> Bool? in
                switch stamped.observation {
                case .focus: true
                case let .fixture(event) where ["key", "resign-key", "active", "inactive"].contains(event.event): true
                default: nil
                }
            }
            guard changed != nil else { return false }
        }
    }

    func focusWorkspace(_ name: String) throws {
        let response = try link.exchange(Requests.focusWorkspace(name)).response
        guard response.ok || response.code == .noChange else {
            throw DriverError(
                "focus workspace \(name) was refused: \(response.status.rawValue) \(response.code?.rawValue ?? "")"
            )
        }
    }

    func reportedFrame(of window: FixtureWindow) -> CGRect? {
        hub.snapshot().reversed().lazy.compactMap { stamped -> CGRect? in
            guard case let .fixture(event) = stamped.observation, event.pid == window.app.pid,
                  event.window == window.number, FixtureEvent.geometryEvents.contains(event.event)
            else { return nil }
            return event.rect
        }.first
    }

    func focus(_ window: FixtureWindow) throws {
        try perform(Requests.window("focus", window.id), "focus \(window.label)")
        let deadline = Deadline.after(Deadline.setupNs)
        while true {
            let mark = hub.mark
            if try windows(IPCQuerySelectors(window: window.id), fields: QueryFields.focus).first?.isFocused == true {
                return
            }
            let changed = hub.first(after: mark, until: deadline) { stamped -> Bool? in
                if case .focus = stamped.observation { return true }
                return nil
            }
            guard changed != nil else { throw DriverError("OmniWM did not confirm focus on \(window.label) in time") }
        }
    }

    func metricsLine() throws -> Data {
        let request = Requests.query(.metrics)
        let reply = try link.exchange(request)
        guard reply.response.ok else { throw IPCLink.failure(request, reply.response) }
        return reply.line
    }
}

enum OwnedSurfaces {
    static let section = "== Owned Windows / Surface =="
    static let utilityKind = " kind=utility "
}

enum Palette {
    static let colors = ["0.85 0.25 0.20", "0.20 0.55 0.85", "0.25 0.70 0.35", "0.90 0.70 0.15"]
}
