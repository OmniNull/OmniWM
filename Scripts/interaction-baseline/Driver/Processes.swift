// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Darwin
import Foundation
import OmniWMIPC

enum Deadline {
    static let launchNs: UInt64 = 60_000_000_000
    static let quitNs: UInt64 = 30_000_000_000
    static let setupNs: UInt64 = 10_000_000_000
    static let attemptNs: UInt64 = 5_000_000_000
    static let nanosecondsPerMillisecond: UInt64 = 1_000_000

    static func after(_ span: UInt64, from start: UInt64 = uptimeNs()) -> UInt64 {
        start + span
    }

    static func milliseconds(until deadline: UInt64, from now: UInt64) -> Int32 {
        Int32(clamping: (deadline - now + nanosecondsPerMillisecond - 1) / nanosecondsPerMillisecond)
    }

    static func wait(_ semaphore: DispatchSemaphore, until deadline: UInt64) -> Bool {
        let now = uptimeNs()
        guard now < deadline else { return false }
        return semaphore.wait(timeout: .now() + .nanoseconds(Int(deadline - now))) == .success
    }
}

enum OmniWMProcess {
    static let executableName = "OmniWM"

    static func running() -> [pid_t] {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(capacity))
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        var name = [UInt8](repeating: 0, count: Int(MAXCOMLEN) + 1)
        return pids.prefix(Int(max(count, 0))).filter { pid in
            pid > 0 && proc_name(pid, &name, UInt32(name.count)) > 0
                && String(decoding: name.prefix { $0 != 0 }, as: UTF8.self) == executableName
        }
    }

    static func waitForExit(_ pid: pid_t, until deadline: UInt64) -> Bool {
        let exited = DispatchSemaphore(value: 0)
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
        source.setEventHandler { exited.signal() }
        source.resume()
        defer { source.cancel() }
        if kill(pid, 0) != 0, errno == ESRCH { return true }
        return Deadline.wait(exited, until: deadline)
    }

    static func quitGracefully(_ pid: pid_t, _ known: NSRunningApplication? = nil) throws {
        guard let application = known ?? NSRunningApplication(processIdentifier: pid) else {
            throw DriverError("OmniWM \(pid) is not a running application; quit it from its menu")
        }
        guard application.terminate() else {
            throw DriverError("OmniWM \(pid) refused the quit request; quit it from its menu")
        }
        guard waitForExit(pid, until: Deadline.after(Deadline.quitNs)) else {
            throw DriverError("OmniWM \(pid) did not exit after the quit request; check it by hand")
        }
    }
}

enum BenchSeed {
    static func settings(bordersEnabled: Bool) -> String {
        let borders = bordersEnabled ? "" : "\n    borders = { enabled = false },"
        return """
        return {
            general = { ipcEnabled = true, slideWorkspaceSwitches = true },
            workspaceBar = { showFloatingWindows = true },\(borders)
        }

        """
    }

    static let unbundledVersion = "unknown"

    static func runtimeState() -> [String: Any] {
        [
            "welcomePresented": true,
            "monitorSetupStatus": "dismissed",
            "launchOverlayPlayedVersion": unbundledVersion,
            "screenRecordingPromptDeclined": true,
            "updaterLastCheckedAt": Date().timeIntervalSinceReferenceDate
        ]
    }
}

struct BenchPaths {
    let run: URL

    var socket: String {
        run.appending(path: "ipc.sock").path
    }

    var configDirectory: URL {
        run.appending(path: "xdg/config/omniwm", directoryHint: .isDirectory)
    }

    var stateDirectory: URL {
        run.appending(path: "xdg/state/omniwm", directoryHint: .isDirectory)
    }

    var settings: URL {
        configDirectory.appending(path: "settings.luau")
    }

    var log: URL {
        run.appending(path: "logs/omniwm.log")
    }
}

final class BenchOmniWM {
    let process = Process()
    let paths: BenchPaths
    private var application: NSRunningApplication?

    init(products: URL, paths: BenchPaths, settings: String) throws {
        self.paths = paths
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: paths.configDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.stateDirectory, withIntermediateDirectories: true)
        try Data(settings.utf8).write(to: paths.settings)
        try JSONSerialization.data(withJSONObject: BenchSeed.runtimeState(), options: [.sortedKeys])
            .write(to: paths.stateDirectory.appending(path: "runtime-state.json"))
        fileManager.createFile(atPath: paths.log.path, contents: nil)
        let log = try FileHandle(forWritingTo: paths.log)
        var environment = ProcessInfo.processInfo.environment
        environment["XDG_CONFIG_HOME"] = paths.configDirectory.deletingLastPathComponent().path
        environment["XDG_STATE_HOME"] = paths.stateDirectory.deletingLastPathComponent().path
        environment[IPCSocketPath.environmentKey] = paths.socket
        process.executableURL = products.appending(path: OmniWMProcess.executableName)
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = log
        process.standardError = log
        try process.run()
    }

    func awaitSocket() throws {
        let secret = IPCSocketPath.secretPath(forSocketPath: paths.socket)
        let directory = open(paths.run.path, O_EVTONLY)
        guard directory >= 0 else { throw DriverError("cannot watch \(paths.run.path)") }
        let changed = DispatchSemaphore(value: 0)
        let watcher = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: directory, eventMask: [.write, .rename, .link], queue: .global()
        )
        watcher.setEventHandler { changed.signal() }
        watcher.setCancelHandler { close(directory) }
        watcher.resume()
        defer { watcher.cancel() }
        let deadline = Deadline.after(Deadline.launchNs)
        while !FileManager.default.fileExists(atPath: secret) {
            guard process.isRunning else {
                throw DriverError("bench OmniWM exited during launch; see \(paths.log.path)")
            }
            guard Deadline.wait(changed, until: deadline) else {
                throw DriverError("bench OmniWM did not open its IPC socket; see \(paths.log.path)")
            }
        }
        application = NSRunningApplication(processIdentifier: pid)
    }

    var pid: pid_t {
        process.processIdentifier
    }

    func quit() throws {
        guard process.isRunning else { return }
        try OmniWMProcess.quitGracefully(pid, application)
    }
}

final class FixtureApp {
    let name: String
    let process = Process()
    private let input: FileHandle
    private let hub: EventHub

    init(bundle: URL, name: String, log: URL, hub: EventHub) throws {
        self.name = name
        self.hub = hub
        guard let executable = Bundle(url: bundle)?.executableURL else {
            throw DriverError("no fixture executable in \(bundle.path); run build.sh")
        }
        let stdin = Pipe()
        let stdout = Pipe()
        FileManager.default.createFile(atPath: log.path, contents: nil)
        process.executableURL = executable
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = try FileHandle(forWritingTo: log)
        input = stdin.fileHandleForWriting
        hub.startFixtureReader(fileDescriptor: stdout.fileHandleForReading.fileDescriptor)
        try process.run()
    }

    var pid: pid_t {
        process.processIdentifier
    }

    func send(_ words: [String]) throws {
        try input.write(contentsOf: Data((words.filter { !$0.isEmpty }.joined(separator: " ") + "\n").utf8))
    }

    func request(_ words: String..., expect event: String) throws -> FixtureEvent {
        let label = words[1]
        let mark = hub.mark
        try send(words)
        let reply = hub.first(after: mark, until: Deadline.after(Deadline.setupNs)) { stamped -> FixtureEvent? in
            guard case let .fixture(fixture) = stamped.observation, fixture.pid == pid, fixture.label == label,
                  fixture.event == event || fixture.event == "error"
            else { return nil }
            return fixture
        }
        guard let reply, reply.event == event else {
            throw DriverError(
                "fixture \(name) did not answer '\(words.joined(separator: " "))': \(reply?.message ?? "no reply")"
            )
        }
        return reply
    }

    func quit() {
        try? send(["quit"])
        _ = OmniWMProcess.waitForExit(pid, until: Deadline.after(Deadline.quitNs))
    }
}
