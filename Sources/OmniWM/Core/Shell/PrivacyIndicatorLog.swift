// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMIndicatorSPI
import OSLog

enum PrivacyIndicator: String, CaseIterable, Sendable {
    case camera
    case microphone
    case screenRecording
    case systemAudio
    case location

    init?(listed prefix: some StringProtocol) {
        switch prefix {
        case "cam": self = .camera
        case "mic": self = .microphone
        case "scr": self = .screenRecording
        case "aud": self = .systemAudio
        case "loc": self = .location
        default: return nil
        }
    }
}

@MainActor
final class PrivacyIndicatorLog {
    typealias Bundles = [PrivacyIndicator: Set<String>]

    typealias Cancel = @MainActor () -> Void

    struct List: Equatable {
        var bundles: Bundles
        var isComplete: Bool
    }

    struct Line: Sendable {
        let list: List?
        let process: pid_t

        init(text: String, process: pid_t) {
            self.process = process
            guard text.hasPrefix(opening + "[") else {
                list = nil
                return
            }
            var bundles: Bundles = [:]
            for entry in text.matches(of: /"((?:[^"\\]|\\.)*)"/) {
                let parts = entry.1.replacing(/\\(.)/) { $0.1 }.split(separator: ":", maxSplits: 1)
                guard parts.count == 2, let indicator = PrivacyIndicator(listed: parts[0]) else { continue }
                bundles[indicator, default: []].insert(String(parts[1]))
            }
            list = List(bundles: bundles, isComplete: text.hasSuffix("]"))
        }
    }

    struct System {
        var follow: @MainActor (
            _ ready: @escaping @MainActor () -> Void, _ line: @escaping @MainActor (Line?) -> Void
        ) -> Cancel = PrivacyIndicatorLog.follow

        var findLastLine: @MainActor (@escaping @MainActor (Line?) -> Void) -> Void = PrivacyIndicatorLog.findLastLine
        var watch: @MainActor (pid_t, _ ended: @escaping @MainActor () -> Void) -> Cancel = PrivacyIndicatorLog.watch
        var wait: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Cancel = PrivacyIndicatorLog.wait
    }

    static let retryDelays: [TimeInterval] = [2, 4, 8]
    private nonisolated static let controlCenter = "com.apple.controlcenter"
    private nonisolated static let opening = "Active activity attributions changed to "

    private(set) var list: List?
    var onChange: (() -> Void)?
    private let system: System
    private var generation = 0
    private var failures = 0
    private var close: Cancel?
    private var cancelRetry: Cancel?
    private var reporter: (process: pid_t, unwatch: Cancel)?

    init(system: System = System()) {
        self.system = system
    }

    func start() {
        failures = 0
        connect()
    }

    func stop() {
        disconnect()
        cancelRetry?()
        cancelRetry = nil
        list = nil
    }

    private func connect() {
        generation += 1
        let generation = generation
        close = system.follow({ [weak self] in
            self?.system.findLastLine { self?.seed($0, generation: generation) }
        }, { [weak self] line in
            self?.receive(line, generation: generation)
        })
    }

    private func disconnect() {
        generation += 1
        close?()
        close = nil
        reporter?.unwatch()
        reporter = nil
    }

    private func receive(_ line: Line?, generation: Int) {
        guard generation == self.generation else { return }
        guard let line else { return reconnect() }
        failures = 0
        adopt(line)
    }

    private func seed(_ line: Line?, generation: Int) {
        guard generation == self.generation, reporter == nil else { return }
        if let line { adopt(line) } else { replaceList(with: nil) }
    }

    private func reconnect() {
        disconnect()
        guard failures < Self.retryDelays.count else { return replaceList(with: nil) }
        replaceList(with: list.map { List(bundles: $0.bundles, isComplete: false) })
        cancelRetry = system.wait(Self.retryDelays[failures]) { [weak self] in self?.connect() }
        failures += 1
    }

    private func adopt(_ line: Line) {
        if reporter?.process != line.process {
            reporter?.unwatch()
            reporter = (line.process, system.watch(line.process) { [weak self] in self?.reporterEnded() })
        }
        var next = line.list
        if let list, next?.isComplete == false { next?.bundles.merge(list.bundles) { $0.union($1) } }
        replaceList(with: next)
    }

    private func reporterEnded() {
        failures = 0
        reconnect()
    }

    private func replaceList(with next: List?) {
        guard next != list else { return }
        list = next
        onChange?()
    }

    private nonisolated static var predicate: NSPredicate {
        NSPredicate(
            format: "processImagePath == %@ AND subsystem == %@ AND category == %@ AND composedMessage BEGINSWITH %@",
            "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter",
            controlCenter, "sensor-indicators", opening
        )
    }

    private static func follow(
        ready: @escaping @MainActor () -> Void, line: @escaping @MainActor (Line?) -> Void
    ) -> Cancel {
        let stream = OmniWMLogStream(predicate: predicate) {
            DispatchQueue.main.async(execute: ready)
        } handler: { text, process in
            let next = text.map { Line(text: $0, process: process) }
            DispatchQueue.main.async { line(next) }
        }
        return { stream.invalidate() }
    }

    private static func findLastLine(_ found: @escaping @MainActor (Line?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let line = try? lastLine()
            DispatchQueue.main.async { found(line) }
        }
    }

    private nonisolated static func lastLine() throws -> Line? {
        guard let process = NSRunningApplication.runningApplications(withBundleIdentifier: controlCenter).first?
            .processIdentifier
        else { return nil }
        let start = Date(timeIntervalSince1970: TimeInterval(liveProcessStart(process)) / TimeInterval(USEC_PER_SEC))
        let store = try OSLogStore.local()
        let entries = try store.getEntries(
            with: .reverse, at: store.position(timeIntervalSinceEnd: 0), matching: predicate
        )
        for case let entry as OSLogEntryLog in entries {
            if entry.date < start { return nil }
            if entry.processIdentifier == process { return Line(text: entry.composedMessage, process: process) }
        }
        return nil
    }

    private static func watch(_ process: pid_t, ended: @escaping @MainActor () -> Void) -> Cancel {
        let source = DispatchSource.makeProcessSource(identifier: process, eventMask: .exit, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated(ended) }
        source.activate()
        return { source.cancel() }
    }

    static func wait(_ delay: TimeInterval, then act: @escaping @MainActor () -> Void) -> Cancel {
        let item = DispatchWorkItem { MainActor.assumeIsolated(act) }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }
}
