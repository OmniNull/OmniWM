// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import OmniWMIPC

struct Trial: Encodable {
    struct Endpoint: Encodable {
        let label: String
        let window: Int
        let pid: Int32

        init(_ window: FixtureWindow) {
            label = window.label
            self.window = window.number
            pid = window.app.pid
        }
    }

    var `case`: String
    var pass: String
    var block: Int
    var attempt: Int
    var direction: String?
    var source: Endpoint?
    var target: Endpoint?
    var requestId: String?
    var tSendNs: UInt64?
    var tReplyNs: UInt64?
    var replyStatus: String?
    var tFocusEventNs: UInt64?
    var tActiveWsEventNs: UInt64?
    var tFixtureKeyNs: UInt64?
    var tFixtureActiveNs: UInt64?
    var tFixtureVisibleNs: UInt64?
    var tFixturePlacedNs: UInt64?
    var tOrderVerifiedNs: UInt64?
    var tCompleteNs: UInt64?
    var tRearmStartNs: UInt64?
    var tRearmEndNs: UInt64?
    var outcome = "invalid"
    var reason: String?

    enum CodingKeys: String, CodingKey {
        case `case`, pass, block, attempt, direction, source, target, outcome, reason
        case requestId = "request_id"
        case tSendNs = "t_send_ns"
        case tReplyNs = "t_reply_ns"
        case replyStatus = "reply_status"
        case tFocusEventNs = "t_focus_event_ns"
        case tActiveWsEventNs = "t_active_ws_event_ns"
        case tFixtureKeyNs = "t_fixture_key_ns"
        case tFixtureActiveNs = "t_fixture_active_ns"
        case tFixtureVisibleNs = "t_fixture_visible_ns"
        case tFixturePlacedNs = "t_fixture_placed_ns"
        case tOrderVerifiedNs = "t_order_verified_ns"
        case tCompleteNs = "t_complete_ns"
        case tRearmStartNs = "t_rearm_start_ns"
        case tRearmEndNs = "t_rearm_end_ns"
    }

    mutating func fail(_ reason: String, at time: UInt64) {
        outcome = "failed"
        self.reason = reason
        tCompleteNs = time
    }

    mutating func record(_ witness: Witness, at time: UInt64) {
        switch witness {
        case .focusEvent: tFocusEventNs = time
        case .activeWorkspaceEvent: tActiveWsEventNs = time
        case .fixtureKey: tFixtureKeyNs = time
        case .fixtureActive: tFixtureActiveNs = time
        case .fixtureVisible: tFixtureVisibleNs = time
        case .fixturePlaced: tFixturePlacedNs = time
        }
    }
}

enum Witness: String, CaseIterable {
    case focusEvent = "focus-event"
    case activeWorkspaceEvent = "active-workspace-event"
    case fixtureKey = "fixture-key"
    case fixtureActive = "fixture-active"
    case fixtureVisible = "fixture-visible"
    case fixturePlaced = "fixture-placed"
}

struct Expectation {
    let target: FixtureWindow
    var workspaceId: String?
    var display: CGRect?

    func witness(_ observation: Observation) -> Witness? {
        switch observation {
        case let .focus(snapshot):
            return snapshot?.id == target.id ? .focusEvent : nil
        case let .activeWorkspace(result):
            return workspaceId != nil && result.workspace?.id == workspaceId ? .activeWorkspaceEvent : nil
        case .windowsChanged,
             .response:
            return nil
        case let .fixture(event):
            guard event.pid == target.app.pid else { return nil }
            if event.event == "active" { return .fixtureActive }
            guard event.window == target.number else { return nil }
            switch event.event {
            case "key":
                return .fixtureKey
            case "occlusion" where event.visible == true:
                return .fixtureVisible
            case "moved",
                 "resized":
                guard let display, let rect = event.rect else { return nil }
                return display.contains(rect) ? .fixturePlaced : nil
            default:
                return nil
            }
        }
    }
}

extension Session {
    func attempt(_ testCase: Case, scene: Scene, index: Int, into trial: inout Trial) throws {
        switch testCase {
        case let .focus(crossApp, _):
            try focusAttempt(scene, index: index, crossApp: crossApp, into: &trial)
        case .raiseAllFloating:
            try raiseAttempt(scene, into: &trial)
        case .workspaceSlide:
            try slideAttempt(scene, index: index, into: &trial)
        }
    }

    private func focusAttempt(_ scene: Scene, index: Int, crossApp: Bool, into trial: inout Trial) throws {
        let source = scene.tiles[index % 2]
        let target = scene.tiles[(index + 1) % 2]
        trial.source = Trial.Endpoint(source)
        trial.target = Trial.Endpoint(target)
        guard try awaitFocusSettled(on: source, away: target, crossApp: crossApp) else {
            trial.reason = "scene: focus did not settle on \(source.label) away from \(target.label)"
            try focus(target)
            return
        }
        let snapshots = try windows(IPCQuerySelectors(workspace: scene.workspaces[0].rawName ?? ""))
        let from = snapshots.first { $0.id == source.id }
        let to = snapshots.first { $0.id == target.id }
        guard let fromColumn = from?.columnIndex, let toColumn = to?.columnIndex, fromColumn != toColumn else {
            trial.reason = "scene: \(source.label) and \(target.label) do not hold separate columns"
            try focus(target)
            return
        }
        if let reason = floatSceneProblem(scene, snapshots) {
            trial.reason = reason
            return
        }
        if scene.placement == .cover, let float = scene.float {
            trial.tRearmStartNs = uptimeNs()
            let covered = try hide(target, behind: float)
            trial.tRearmEndNs = uptimeNs()
            guard covered else {
                trial.reason = "scene: \(float.label) did not cover \(target.label)"
                return
            }
        }
        let direction = toColumn > fromColumn ? "right" : "left"
        trial.direction = direction
        let groups: [Set<Witness>] = [[.focusEvent], [.fixtureKey]] + (crossApp ? [[.fixtureActive]] : [])
        try send(Requests.command("focus", direction), expecting: groups, Expectation(target: target), into: &trial)
    }

    private func floatSceneProblem(_ scene: Scene, _ snapshots: [IPCWindowQuerySnapshot]) -> String? {
        guard let float = scene.float else { return nil }
        guard let floatSnapshot = snapshots.first(where: { $0.id == float.id }), floatSnapshot.mode == .floating,
              let floatFrame = floatSnapshot.frame?.rect
        else { return "scene: \(float.label) is no longer floating" }
        let tileFrames = scene.tiles.compactMap { tile in snapshots.first { $0.id == tile.id }?.frame?.rect }
        guard tileFrames.count == scene.tiles.count,
              SceneGeometry.holds(scene.placement, float: floatFrame, tiles: tileFrames)
        else { return "scene: \(float.label) no longer has the \(scene.placement.rawValue) overlap" }
        return nil
    }

    private func raiseAttempt(_ scene: Scene, into trial: inout Trial) throws {
        guard let float = scene.float, let tile = scene.tiles.first else { return }
        trial.source = Trial.Endpoint(tile)
        trial.target = Trial.Endpoint(float)
        trial.direction = "raise"
        let intruders = try foreignFloats(scene.windows)
        guard intruders.isEmpty else {
            trial.outcome = "skipped"
            trial.reason = "the command would also raise: " + intruders.joined(separator: ", ")
            return
        }
        let snapshots = try windows(IPCQuerySelectors(workspace: scene.workspaces[0].rawName ?? ""))
        guard let tileFrame = snapshots.first(where: { $0.id == tile.id })?.frame?.rect,
              let floatFrame = snapshots.first(where: { $0.id == float.id })?.frame?.rect,
              tileFrame.contains(floatFrame)
        else {
            trial.reason = "scene: \(float.label) is not within \(tile.label)"
            return
        }
        trial.tRearmStartNs = uptimeNs()
        let covered = try hide(float, behind: tile)
        trial.tRearmEndNs = uptimeNs()
        guard covered else {
            trial.reason = "scene: \(tile.label) did not cover \(float.label)"
            return
        }
        let mark = hub.mark
        let expectation = Expectation(target: float)
        guard try send(
            Requests.command("raise-all-floating-windows"), expecting: [[.fixtureVisible]], expectation, into: &trial
        ), trial.outcome == "verified", let sentAt = trial.tSendNs, let visibleAt = trial.tFixtureVisibleNs
        else { return }
        trial.tFixtureKeyNs = hub.first(after: mark, until: visibleAt) { stamped -> UInt64? in
            stamped.time >= sentAt && expectation.witness(stamped.observation) == .fixtureKey ? stamped.time : nil
        }
        let order = Screen.windowsFrontToBack()
        let observedAt = uptimeNs()
        let deadline = Deadline.after(Deadline.attemptNs, from: sentAt)
        guard observedAt <= deadline else {
            trial.fail("the window list after \(float.label) became visible was read after the deadline", at: deadline)
            return
        }
        guard Screen.isAbove(float.number, tile.number, in: order) else {
            trial.fail(
                "\(float.label) became visible, but the window list still has \(tile.label) above it", at: observedAt
            )
            return
        }
        trial.tOrderVerifiedNs = observedAt
        trial.tCompleteNs = observedAt
    }

    private func slideAttempt(_ scene: Scene, index: Int, into trial: inout Trial) throws {
        let forward = index % 2 == 0
        let source = scene.windows[forward ? 0 : 1]
        let target = scene.windows[forward ? 1 : 0]
        let origin = scene.workspaces[forward ? 0 : 1]
        let destination = scene.workspaces[forward ? 1 : 0]
        trial.source = Trial.Endpoint(source)
        trial.target = Trial.Endpoint(target)
        let current = try windows(IPCQuerySelectors(window: source.id)).first
        guard current?.isVisible == true, current?.workspace?.id == origin.id else {
            trial.reason = "scene: \(source.label)'s workspace is not the visible one"
            try focusWorkspace(destination.rawName ?? "")
            return
        }
        let display = Screen.mainBounds()
        guard awaitReportedFrame(of: target, { !display.contains($0) }) else {
            trial.reason = "scene: \(target.label) did not leave the display"
            return
        }
        guard try awaitFocusSettled(on: source, away: target, crossApp: source.app.pid != target.app.pid) else {
            trial.reason = "scene: focus did not settle on \(source.label) away from \(target.label)"
            return
        }
        trial.direction = forward ? "next" : "prev"
        let expectation = Expectation(target: target, workspaceId: destination.id, display: display)
        try send(
            Requests.command("switch-workspace", forward ? "next" : "prev"),
            expecting: [[.activeWorkspaceEvent], [.fixturePlaced, .fixtureVisible]],
            expectation,
            into: &trial
        )
    }

    @discardableResult
    private func send(
        _ request: IPCRequest,
        expecting groups: [Set<Witness>],
        _ expectation: Expectation,
        into trial: inout Trial
    ) throws -> Bool {
        trial.requestId = request.id
        let mark = hub.mark
        let sentAt = try link.send(request)
        let deadline = Deadline.after(Deadline.attemptNs, from: sentAt)
        trial.tSendNs = sentAt
        guard try acceptReply(to: request, sentAt: sentAt, deadline: deadline, into: &trial) else { return false }
        guard !groups.isEmpty else { return true }
        var seen: [Witness: UInt64] = [:]
        let satisfied = { groups.allSatisfy { !$0.isDisjoint(with: seen.keys) } }
        _ = hub.first(after: mark, until: deadline) { stamped -> Bool? in
            guard (sentAt ... deadline).contains(stamped.time), stamped.arrival <= deadline,
                  let witness = expectation.witness(stamped.observation), seen[witness] == nil
            else { return nil }
            seen[witness] = stamped.time
            return satisfied() ? true : nil
        }
        for (witness, time) in seen {
            trial.record(witness, at: time)
        }
        guard satisfied() else {
            let missing = groups.filter { $0.isDisjoint(with: seen.keys) }
                .map { $0.map(\.rawValue).sorted().joined(separator: " or ") }
            trial.fail("unobserved before the deadline: " + missing.joined(separator: ", "), at: deadline)
            return true
        }
        trial.tCompleteNs = groups.compactMap { group in group.compactMap { seen[$0] }.min() }.max()
        trial.outcome = "verified"
        return true
    }

    private func acceptReply(
        to request: IPCRequest,
        sentAt: UInt64,
        deadline: UInt64,
        into trial: inout Trial
    ) throws -> Bool {
        let reply: Reply
        do {
            reply = try link.reply(to: request, sentAt: sentAt, until: deadline)
        } catch let timeout as ReadTimeout {
            trial.fail(timeout.description, at: deadline)
            return false
        }
        trial.tReplyNs = reply.receivedAt
        trial.replyStatus = reply.response.status.rawValue
        guard reply.receivedAt <= deadline else {
            trial.fail(ReadTimeout().description, at: deadline)
            return false
        }
        guard reply.response.ok else {
            let code = reply.response.code?.rawValue ?? ""
            trial.fail("reply \(reply.response.status.rawValue) \(code)", at: reply.receivedAt)
            return false
        }
        return true
    }
}
