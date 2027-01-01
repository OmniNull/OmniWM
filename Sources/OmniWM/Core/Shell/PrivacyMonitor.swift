// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ShellPrivacy: Equatable, Sendable, ShellValueWritable {
    var microphone = false
    var camera = false
    var screenRecording: Bool?
    var systemAudio: Bool?
    var location: Bool?
    var apps: [PrivacyIndicator: [String]] = [:]
    var recent: [PrivacyIndicator: [String]] = [:]

    func write(into writer: inout ShellValueWriter) {
        writer.map(7)
        writer.key(PrivacyIndicator.microphone.rawValue)
        writer.bool(microphone)
        writer.key(PrivacyIndicator.camera.rawValue)
        writer.bool(camera)
        for (indicator, active) in [
            (PrivacyIndicator.screenRecording, screenRecording), (.systemAudio, systemAudio), (.location, location)
        ] {
            writer.key(indicator.rawValue)
            active.map { writer.bool($0) } ?? writer.null()
        }
        for (key, names) in [("apps", apps), ("recent", recent)] {
            writer.key(key)
            writer.map(names.count)
            for indicator in PrivacyIndicator.allCases {
                guard let names = names[indicator] else { continue }
                writer.key(indicator.rawValue)
                writer.array(names.count)
                for name in names { writer.string(name) }
            }
        }
    }
}

@MainActor
final class PrivacyMonitor: ShellDeviceSource {
    typealias Cancel = PrivacyIndicatorLog.Cancel

    struct System {
        var followDevices: @MainActor (@escaping @MainActor (PrivacyActivity) -> Void) -> Cancel
            = PrivacyMonitor.followDevices
        var appName: @MainActor (String) -> String = StatusItemBridgeController.appName
        var now: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        var wait: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Cancel = PrivacyIndicatorLog.wait
    }

    private struct Sighting {
        let since: TimeInterval
        let isListed: Bool
        var ended = false
    }

    static let shortestDisplay: TimeInterval = 2

    private(set) var value: ShellPrivacy?
    var onChange: ((ShellPrivacy?) -> Void)?
    private let system: System
    private let log: PrivacyIndicatorLog
    private var generation = 0
    private var stopDevices: Cancel?
    private var devices: PrivacyActivity?
    private var sightings: [PrivacyIndicator: [String: Sighting]] = [:]
    private var names: [String: String] = [:]
    private var cancelExpiry: Cancel?

    init(system: System = System(), log: PrivacyIndicatorLog = PrivacyIndicatorLog()) {
        self.system = system
        self.log = log
        log.onChange = { [weak self] in self?.publish() }
    }

    func setListening(_ listening: Bool) {
        guard listening != (stopDevices != nil) else { return }
        generation += 1
        guard listening else {
            stopDevices?()
            stopDevices = nil
            log.stop()
            cancelExpiry?()
            cancelExpiry = nil
            devices = nil
            sightings = [:]
            names = [:]
            value = nil
            return
        }
        let generation = generation
        stopDevices = system.followDevices { [weak self] activity in
            guard let self, generation == self.generation else { return }
            devices = activity
            publish()
        }
        log.start()
    }

    private func publish() {
        let now = system.now()
        let list = log.list
        let isComplete = list?.isComplete == true
        let recordsOnlySound = isComplete
            ? (list?.bundles[.systemAudio] ?? []).subtracting(list?.bundles[.microphone] ?? []) : []
        let misheard = devices?.microphone?.intersection(recordsOnlySound) ?? []
        var next = ShellPrivacy()
        var earliest: TimeInterval?
        var active: Set<PrivacyIndicator> = []
        for indicator in PrivacyIndicator.allCases {
            let using = appsUsing(indicator, except: misheard)
            let seen = follow(using, of: indicator, except: misheard, at: now)
            if !using.isEmpty {
                active.insert(indicator)
                let apps = names(of: using)
                if !apps.isEmpty { next.apps[indicator] = apps }
            } else if let start = seen.values.map(\.since).min() {
                next.recent[indicator] = names(of: seen.keys)
                earliest = min(earliest ?? .infinity, start + Self.shortestDisplay)
            }
        }
        cancelExpiry?()
        cancelExpiry = earliest.map { system.wait($0 - now) { [weak self] in self?.publish() } }
        let state = { (indicator: PrivacyIndicator) in active.contains(indicator) ? true : isComplete ? false : nil }
        next.microphone = active.contains(.microphone)
        next.camera = active.contains(.camera)
        next.screenRecording = state(.screenRecording)
        next.systemAudio = state(.systemAudio)
        next.location = state(.location)
        guard devices != nil || list != nil, next != value else { return }
        value = next
        onChange?(next)
    }

    private func appsUsing(_ indicator: PrivacyIndicator, except misheard: Set<String>) -> Set<String> {
        let listed = log.list?.bundles[indicator] ?? []
        return switch indicator {
        case .microphone: listed.union(devices?.microphone?.subtracting(misheard) ?? [])
        case .camera: devices?.camera == true ? listed.union([PrivacyActivity.unnamed]) : listed
        case .screenRecording,
             .systemAudio,
             .location: listed
        }
    }

    private func follow(
        _ using: Set<String>, of indicator: PrivacyIndicator, except misheard: Set<String>, at now: TimeInterval
    ) -> [String: Sighting] {
        let listed = log.list?.bundles[indicator] ?? []
        var seen = sightings[indicator] ?? [:]
        for (bundle, last) in seen where !using.contains(bundle) {
            let isShort = last.since + Self.shortestDisplay > now
            let isReal = last.isListed || indicator != .microphone || !misheard.contains(bundle)
            if isShort, isReal { seen[bundle]?.ended = true } else { seen[bundle] = nil }
        }
        for bundle in using {
            let current = seen[bundle].flatMap { $0.ended ? nil : $0 }
            seen[bundle] = Sighting(
                since: current?.since ?? now, isListed: listed.contains(bundle) || current?.isListed == true
            )
        }
        sightings[indicator] = seen
        return seen
    }

    private func names(of bundles: some Sequence<String>) -> [String] {
        Set(bundles.filter { $0 != PrivacyActivity.unnamed }.map(name)).sorted()
    }

    private func name(of bundle: String) -> String {
        if let name = names[bundle] { return name }
        let name = system.appName(bundle)
        names[bundle] = name
        return name
    }

    private static func followDevices(_ changed: @escaping @MainActor (PrivacyActivity) -> Void) -> Cancel {
        let watch = PrivacyDeviceWatch()
        watch.start { activity in
            DispatchQueue.main.async { changed(activity) }
        }
        return { watch.stop() }
    }
}
