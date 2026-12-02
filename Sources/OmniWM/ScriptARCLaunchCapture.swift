// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
import ScriptARCCounters

@MainActor
func measureCapturingLaunches(in directory: URL) async throws {
    let root = directory.appendingPathComponent("capture-launch")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let fixture = try ScriptARCFixture(directory: root)
    defer { fixture.script.stop() }
    print("capture-expect jobs=\(ConfigScriptLaunchJobs.limit)")
    let started = ContinuousClock.now
    for report in [false, true] {
        try await fixture.measureCapturingLaunch(in: root, capped: false, report: report)
        try await fixture.measureCapturingLaunch(in: root, capped: true, report: report)
        try await fixture.measureCapturingLaunchRefusal(in: root, report: report)
    }
    print("capture-audit duration=\(started.duration(to: .now))")
}

private final class LaunchAuditGate {
    let argv: [String]
    private let ready: String
    private let gate: String
    private let readyDescriptor: Int32
    private let gateDescriptor: Int32

    init(directory: URL, stdout: Int, stderr: Int) throws {
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent("LauncherCaptureFixture").path
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            throw ScriptARCError("The native output capture fixture must be built beside the audit")
        }
        let token = UUID().uuidString
        ready = directory.appendingPathComponent("ready-" + token).path
        gate = directory.appendingPathComponent("gate-" + token).path
        readyDescriptor = try Self.openFIFO(ready)
        do {
            gateDescriptor = try Self.openFIFO(gate)
        } catch {
            close(readyDescriptor)
            unlink(ready)
            throw error
        }
        argv = [executable, "hold", ready, gate, String(EXIT_SUCCESS), String(stdout), String(stderr)]
    }

    deinit {
        close(readyDescriptor)
        close(gateDescriptor)
        unlink(ready)
        unlink(gate)
    }

    var argvLiteral: String {
        "{ " + argv.map { String(reflecting: $0) }.joined(separator: ", ") + " }"
    }

    func release(_ jobs: Int = 1) throws {
        var byte: UInt8 = 1
        for _ in 0 ..< jobs {
            guard write(gateDescriptor, &byte, 1) == 1 else {
                throw ScriptARCError("The native capture fixture could not be released")
            }
        }
    }

    private static func openFIFO(_ path: String) throws -> Int32 {
        guard mkfifo(path, S_IRUSR | S_IWUSR) == 0 else { throw ScriptARCError("Cannot make capture fixture pipe") }
        let fd = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            unlink(path)
            throw ScriptARCError("Cannot open capture fixture pipe")
        }
        return fd
    }
}

@MainActor
extension ScriptARCFixture {
    private static let captureChord = "Control+Option+E"

    fileprivate func measureCapturingLaunch(in root: URL, capped: Bool, report: Bool) async throws {
        let stdout = capped ? LauncherProcess.captureStreamLimit + 1 : 24
        let stderr = 36
        let gate = try LaunchAuditGate(directory: root, stdout: stdout, stderr: stderr)
        let queue = try await acceptTitleScript("""
        omniwm.keymap.set("\(Self.captureChord)", function()
            omniwm.launch(\(gate.argvLiteral), function(result, ctx)
                assert(result.status == "exited" and result.code == 0)
                assert(#result.stdout == \(min(stdout, LauncherProcess.captureStreamLimit)))
                assert(#result.stderr == \(stderr) and not result.stderrTruncated)
                assert(result.stdoutTruncated == \(capped))
                assert(ctx.workspace == "1")
            end)
        end)
        """)
        await queue.waitForAuditPark()
        script_arc_capture_reset()
        try await function(
            binding(Self.captureChord), route: "run-capture/submit", busy: false, report: report && !capped
        )
        precondition(script.activeLaunchCount == 1 && queue.isParked)
        script.auditNextLaunchDelivery = true
        try gate.release()
        await script.waitUntilLaunchesIdle()
        await queue.waitForAuditPark()
        script_arc_finish()
        precondition(script.diagnostic == nil && queue.isParked)
        let route = capped ? "run-capture/cap" : "run-capture/complete"
        if report { script_arc_report(route, "run-capture/submit", 1) }
        if report { script_arc_capture_report(route) }
    }

    fileprivate func measureCapturingLaunchRefusal(in root: URL, report: Bool) async throws {
        let gate = try LaunchAuditGate(directory: root, stdout: 0, stderr: 0)
        let limit = ConfigScriptLaunchJobs.limit
        let queue = try await acceptTitleScript("""
        omniwm.keymap.set("\(Self.captureChord)", function()
            for _ = 1, \(limit) do
                omniwm.launch(\(gate.argvLiteral), function(result) assert(result.status == "exited") end)
            end
        end)
        """)
        await queue.waitForAuditPark()
        script_arc_capture_reset()
        try await function(binding(Self.captureChord), route: "launch/refill", busy: false, report: false)
        precondition(script.activeLaunchCount == limit && queue.isParked)
        let request = ConfigScriptLaunchCapture(argv: gate.argv, reference: 0, reads: [])
        let origin = ConfigScriptLaunchOrigin.chain(ConfigScriptLaunchChain())
        let target = controller.configScriptTarget()
        let refusal = measureCaptureLimit(request, origin: origin, queue: queue, target: target)
        precondition(refusal?.reason.contains("capture limit") == true && script.activeLaunchCount == limit)
        if report { script_arc_report("run-capture/refused", "native", 0) }
        try gate.release(limit)
        await script.waitUntilLaunchesIdle()
        await queue.waitForAuditPark()
        precondition(script.diagnostic == nil)
        if report { script_arc_capture_report("run-capture/refused") }
    }

    private func measureCaptureLimit(
        _ request: borrowing ConfigScriptLaunchCapture, origin: ConfigScriptLaunchOrigin,
        queue: ConfigScriptCallbackQueue, target: ConfigScriptTarget
    ) -> ConfigScriptDispatchRefusal? {
        script_arc_begin()
        defer { script_arc_end() }
        do {
            try script.startCapturingLaunch(
                request,
                origin: origin,
                from: queue,
                target: target,
                controller: controller
            )
            return nil
        } catch {
            return error
        }
    }
}
