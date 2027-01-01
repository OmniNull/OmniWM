// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CryptoKit
import Foundation
import OmniWMIPC

struct RunOptions {
    var products: URL
    var fixtures: URL
    var output: URL
    var pass = "latency"
    var blocks = 3
    var attempts = 40
    var seed: UInt64 = 1
    var cadenceMs: Int?
    var bordersEnabled = true
    var cases = Case.all
    var quitRunningOmniWM = false
}

struct Cadence {
    private static let timers = DispatchQueue(label: "com.omniwm.interaction-baseline.cadence", qos: .userInteractive)

    let start: UInt64
    let interval: UInt64

    init(milliseconds: Int, attempts: Int, from start: UInt64) throws {
        let (interval, intervalOverflow) = UInt64(milliseconds)
            .multipliedReportingOverflow(by: Deadline.nanosecondsPerMillisecond)
        let (span, spanOverflow) = interval.multipliedReportingOverflow(by: UInt64(attempts))
        let (last, lastOverflow) = start.addingReportingOverflow(span)
        guard !intervalOverflow, !spanOverflow, !lastOverflow,
              DispatchTime(uptimeNanoseconds: last) != .distantFuture
        else { throw DriverError("\(attempts) attempts \(milliseconds) ms apart cannot be scheduled") }
        self.start = start
        self.interval = interval
    }

    func due(_ index: Int) -> UInt64 {
        start + UInt64(index + 1) * interval
    }

    static func release(at due: UInt64) -> Bool {
        guard uptimeNs() < due else { return false }
        let released = DispatchSemaphore(value: 0)
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: timers)
        timer.schedule(deadline: DispatchTime(uptimeNanoseconds: due), leeway: .nanoseconds(0))
        timer.setEventHandler { released.signal() }
        timer.activate()
        released.wait()
        timer.cancel()
        return true
    }
}

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}

final class Runner {
    private let options: RunOptions
    private let hub = EventHub()
    private var manifest: [String: Any] = [:]
    private let trials: FileHandle
    private let encoder = JSONEncoder()

    init(options: RunOptions) throws {
        self.options = options
        encoder.outputFormatting = [.sortedKeys]
        guard !FileManager.default.fileExists(atPath: options.output.path) else {
            throw DriverError("\(options.output.path) already exists; every run needs a fresh folder")
        }
        if let cadence = options.cadenceMs {
            _ = try Cadence(milliseconds: cadence, attempts: options.attempts, from: uptimeNs())
        }
        for folder in ["metrics", "traces", "logs"] {
            try FileManager.default.createDirectory(
                at: options.output.appending(path: folder), withIntermediateDirectories: true
            )
        }
        let trialsURL = options.output.appending(path: "trials.ndjson")
        FileManager.default.createFile(atPath: trialsURL.path, contents: nil)
        trials = try FileHandle(forWritingTo: trialsURL)
    }

    func run() throws {
        let running = OmniWMProcess.running()
        if !running.isEmpty {
            guard options.quitRunningOmniWM else {
                throw DriverError("OmniWM \(running) is running; quit it first or pass --quit-running-omniwm")
            }
            try running.forEach { try OmniWMProcess.quitGracefully($0) }
        }
        let paths = BenchPaths(run: options.output)
        _ = try UnixSocket.address(paths.socket)
        let bench = try BenchOmniWM(
            products: options.products,
            paths: paths,
            settings: BenchSeed.settings(bordersEnabled: options.bordersEnabled)
        )
        var apps: [FixtureApp] = []
        defer {
            apps.forEach { $0.quit() }
            writeEvents()
            report { try bench.quit() }
        }
        try bench.awaitSocket()
        for name in ["A", "B"] {
            apps.append(try FixtureApp(
                bundle: options.fixtures.appending(path: "BaselineFixture\(name).app"),
                name: name,
                log: options.output.appending(path: "logs/fixture-\(name).log"),
                hub: hub
            ))
        }
        let session = try Session(socket: paths.socket, apps: apps, benchPID: bench.pid, hub: hub)
        try recordManifest(session, bench: bench)
        var generator = SeededGenerator(state: options.seed)
        var orders: [[String]] = []
        for block in 1 ... options.blocks {
            let order = options.cases.shuffled(using: &generator)
            orders.append(order.map(\.name))
            manifest["case_order"] = orders
            for testCase in order {
                try runBlock(testCase, block: block, session: session)
            }
        }
        manifest["finished_ns"] = uptimeNs()
        try writeManifest()
    }

    private func runBlock(_ testCase: Case, block: Int, session: Session) throws {
        let outcome = Result { try runScene(testCase, block: block, session: session) }
        do {
            try session.withSceneEvents { try session.closeAll() }
        } catch let unavailable as SceneEventsUnavailable {
            if case let .failure(error) = outcome { report { throw error } }
            throw unavailable
        } catch {
            report { throw error }
        }
        try outcome.get()
    }

    private func runScene(_ testCase: Case, block: Int, session: Session) throws {
        let label = "\(testCase.name)-b\(block)"
        var setup = Trial(case: testCase.name, pass: options.pass, block: block, attempt: 0)
        let scene: Scene
        do {
            scene = try session.withSceneEvents { try session.build(testCase) }
        } catch let skipped as SceneSkipped {
            setup.outcome = "skipped"
            setup.reason = "setup: \(skipped)"
            return try write(setup)
        } catch {
            setup.reason = "setup: \(error)"
            return try write(setup)
        }
        Screen.parkCursor()
        let tracing = options.pass == "attribution"
        if tracing {
            try session.perform(Requests.capture(.start(.trace)), "start the block trace capture")
        }
        var tracePending = tracing
        defer {
            if tracePending { report { try session.perform(Requests.capture(.stop), "stop the block trace capture") } }
        }
        try session.metricsLine().write(to: options.output.appending(path: "metrics/\(label)-before.json"))
        let cadence = try options.cadenceMs.map {
            try Cadence(milliseconds: $0, attempts: options.attempts, from: uptimeNs())
        }
        for index in 0 ..< options.attempts {
            var trial = Trial(case: testCase.name, pass: options.pass, block: block, attempt: index + 1)
            if let cadence {
                let due = cadence.due(index)
                trial.tSlotDueNs = due
                let released = Cadence.release(at: due)
                trial.tAttemptStartNs = uptimeNs()
                guard released else {
                    trial.reason = "block ended: the previous attempt ran past this attempt's slot"
                    try write(trial)
                    break
                }
            }
            do {
                try session.attempt(testCase, scene: scene, index: index, into: &trial)
            } catch {
                trial.reason = "block ended: \(error)"
                try write(trial)
                break
            }
            try write(trial)
        }
        try session.metricsLine().write(to: options.output.appending(path: "metrics/\(label)-after.json"))
        guard tracing else { return }
        tracePending = false
        guard case let .capture(result) = try session.link.result(Requests.capture(.stop)),
              let artifact = result.lastArtifact
        else { throw DriverError("capture stop returned no artifact for \(label)") }
        try FileManager.default.copyItem(
            at: URL(fileURLWithPath: artifact.path),
            to: options.output.appending(path: "traces/\(label).log")
        )
    }

    private func report(_ body: () throws -> Void) {
        do {
            try body()
        } catch {
            FileHandle.standardError.write(Data("interaction-baseline: \(error)\n".utf8))
        }
    }

    private func write(_ trial: Trial) throws {
        var line = try encoder.encode(trial)
        line.append(0x0A)
        try trials.write(contentsOf: line)
    }

    private func recordManifest(_ session: Session, bench: BenchOmniWM) throws {
        let buildInfo = options.fixtures.appending(path: "build-info.json")
        if let data = try? Data(contentsOf: buildInfo) {
            manifest["build"] = try JSONSerialization.jsonObject(with: data)
        }
        if case let .version(version) = try session.link.result(Requests.plain(.version)) {
            manifest["omniwm"] = [
                "protocol": version.protocolVersion,
                "app_version": version.appVersion ?? "",
                "git_hash": version.gitHash ?? "",
                "configuration": version.buildConfiguration ?? "",
                "executable_sha256": version.executableSHA256 ?? ""
            ]
        }
        let settings = try String(contentsOf: bench.paths.settings, encoding: .utf8)
        manifest["settings"] = settings
        manifest["settings_sha256"] = Self.sha256(Data(settings.utf8))
        if let fixture = Bundle(url: options.fixtures.appending(path: "BaselineFixtureA.app"))?.executableURL {
            manifest["fixture_sha256"] = Self.sha256(try Data(contentsOf: fixture))
        }
        manifest["pass"] = options.pass
        manifest["blocks"] = options.blocks
        manifest["attempts"] = options.attempts
        manifest["seed"] = options.seed
        if let cadence = options.cadenceMs {
            manifest["cadence_ms"] = cadence
        }
        manifest["os"] = ProcessInfo.processInfo.operatingSystemVersionString
        manifest["hardware"] = Self.sysctlString("hw.product")
        manifest["displays"] = Screen.displays()
        manifest["onscreen_normal_windows_at_start"] = Screen.windowsFrontToBack().filter { $0.layer == 0 }.count
        manifest["clock"] = "CLOCK_UPTIME_RAW nanoseconds"
        manifest["started_ns"] = uptimeNs()
        try writeManifest()
    }

    private func writeManifest() throws {
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            .write(to: options.output.appending(path: "manifest.json"))
    }

    private func writeEvents() {
        var lines = Data()
        for stamped in hub.snapshot() {
            var entry: [String: Any] = ["t_ns": stamped.time, "arrival_ns": stamped.arrival]
            switch stamped.observation {
            case let .focus(snapshot, eventId):
                entry["channel"] = "focus"
                entry["window"] = snapshot?.id ?? NSNull()
                entry["id"] = eventId
            case let .activeWorkspace(result):
                entry["channel"] = "active-workspace"
                entry["workspace"] = result.workspace?.id ?? NSNull()
            case .windowsChanged:
                entry["channel"] = "windows-changed"
            case let .response(id, ok):
                entry["channel"] = "response"
                entry["id"] = id
                entry["ok"] = ok
            case let .fixture(event):
                entry["channel"] = "fixture"
                entry["event"] = event.event
                entry["label"] = event.label ?? NSNull()
                entry["pid"] = event.pid
                entry["window"] = event.window ?? NSNull()
                entry["frame"] = event.frame ?? NSNull()
                entry["visible"] = event.visible ?? NSNull()
            }
            guard let data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys])
            else { continue }
            lines.append(data)
            lines.append(0x0A)
        }
        report { try lines.write(to: options.output.appending(path: "events.ndjson")) }
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func sysctlString(_ name: String) -> String {
        var size = 0
        sysctlbyname(name, nil, &size, nil, 0)
        var value = [UInt8](repeating: 0, count: size)
        sysctlbyname(name, &value, &size, nil, 0)
        return String(decoding: value.prefix { $0 != 0 }, as: UTF8.self)
    }
}
