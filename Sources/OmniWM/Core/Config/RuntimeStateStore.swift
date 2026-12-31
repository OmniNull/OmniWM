// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Darwin
import Foundation

struct RuntimeQuakeTerminalFrame: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(frame: CGRect) {
        x = frame.origin.x
        y = frame.origin.y
        width = frame.size.width
        height = frame.size.height
    }

    var frame: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

enum MonitorSetupStatus: String, Codable, Equatable, Sendable {
    case notPresented
    case dismissed
    case completed
}

struct LauncherLaunch: Codable, Equatable, Sendable {
    let date: Date
    let foldedQuery: String
}

struct LauncherShortcut: Codable, Equatable, Sendable {
    let targetID: String
    let displayName: String
    let lastUsed: Date
}

struct InactiveDimmingRecord: Codable, Equatable, Sendable {
    let windowId: UInt32
    let pid: Int32
    let start: UInt64
}

struct RuntimeCommunityUpdates: Codable, Equatable, Sendable {
    let source: String
    let count: Int
}

struct RuntimeState: Codable, Equatable, Sendable {
    var windowRestoreCatalog: PersistedWindowRestoreCatalog?
    var updaterLastCheckedAt: Date?
    var communityLastCheckedAt: Date?
    var communityUpdates: RuntimeCommunityUpdates?
    var updaterSkippedReleaseTag: String?
    var commandPaletteLastMode: String?
    var commandPaletteViewStyles: [String: LauncherViewStyle]?
    var launcherLaunches: [String: [LauncherLaunch]]?
    var launcherShortcuts: [String: LauncherShortcut]?
    var launcherHiddenSuggestions: [String]?
    var unifiedSearchPickHistory: UnifiedSearchPickHistory?
    var quakeTerminalUseCustomFrame: Bool?
    var quakeTerminalCustomFrame: RuntimeQuakeTerminalFrame?
    var welcomePresented: Bool?
    var welcomePlan: WelcomePlan?
    var screenRecordingPromptDeclined: Bool?
    var monitorSetupStatus: MonitorSetupStatus?
    var answeredDisplayArrangements: [String]?
    var launchOverlayPlayedVersion: String?
    var greetedYear: Int?
    var appVolumes: [String: AppVolumeSetting]?
    var menuBarHideHold: MenuBarHideHold?
    var statusItemDisplay: CGDirectDisplayID?
    var inactiveDimmingRecords: [InactiveDimmingRecord]?
    var settingsPins: SavedSettingsPins?
}

@MainActor
final class RuntimeStateStore {
    nonisolated static let defaultDirectoryURL = OmniWMStoragePaths.live.stateDirectory
    nonisolated static let fileName = "runtime-state.json"
    nonisolated static let defaultCommandPaletteLastMode = CommandPaletteMode.windows
    nonisolated static let defaultQuakeTerminalUseCustomFrame = false
    nonisolated static let defaultMonitorSetupStatus = MonitorSetupStatus.notPresented
    let directoryURL: URL
    let fileURL: URL

    private struct PendingSave: Sendable {
        let revision: UInt64
        let state: RuntimeState
    }

    private let deferSaves: Bool
    private let saveQueue = DispatchQueue(label: "OmniWM.RuntimeStateStore", qos: .utility)
    private let writeState: @Sendable (RuntimeState, URL) throws -> Void
    private var state: RuntimeState
    private var pendingSave: PendingSave?
    private var saveRevision: UInt64 = 0
    private(set) var persistedRevision: UInt64 = 0
    private var saveTask: Task<Void, Never>?

    init(
        directory: URL = RuntimeStateStore.defaultDirectoryURL,
        deferSaves: Bool = true,
        writeState: @escaping @Sendable (RuntimeState, URL) throws -> Void = RuntimeStateStore.writeState
    ) {
        directoryURL = directory
        fileURL = directory.appendingPathComponent(Self.fileName, isDirectory: false)
        self.deferSaves = deferSaves
        self.writeState = writeState
        state = Self.readState(from: directory.appendingPathComponent(Self.fileName, isDirectory: false))
    }

    func scheduleSave() {
        saveRevision &+= 1
        pendingSave = PendingSave(revision: saveRevision, state: state)
        if !deferSaves {
            flushNow()
            return
        }
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            guard let self else { return }
            defer { saveTask = nil }
            while let pendingSave {
                let write = writeState
                let url = fileURL
                let result: Result<Void, Error> = await withCheckedContinuation { continuation in
                    saveQueue.async {
                        continuation.resume(returning: Result { try write(pendingSave.state, url) })
                    }
                }
                if !completeSave(pendingSave, result: result), self.pendingSave?.revision == pendingSave.revision {
                    return
                }
            }
        }
    }

    func flushNow() {
        guard let pendingSave else { return }
        let write = writeState
        let url = fileURL
        let result = saveQueue.sync { Result { try write(pendingSave.state, url) } }
        _ = completeSave(pendingSave, result: result)
    }

    func waitForPendingSave() async {
        await saveTask?.value
    }

    private func completeSave(_ save: PendingSave, result: Result<Void, Error>) -> Bool {
        switch result {
        case .success:
            if pendingSave?.revision == save.revision {
                pendingSave = nil
            }
            persistedRevision = max(persistedRevision, save.revision)
            return true
        case let .failure(error):
            Log.config.error("Failed to save \(fileURL.path): \(error.localizedDescription)")
            return false
        }
    }

    var windowRestoreCatalog: PersistedWindowRestoreCatalog? {
        get { state.windowRestoreCatalog }
        set {
            guard state.windowRestoreCatalog != newValue else { return }
            state.windowRestoreCatalog = newValue
            scheduleSave()
        }
    }

    var updaterLastCheckedAt: Date? {
        get { state.updaterLastCheckedAt }
        set {
            guard state.updaterLastCheckedAt != newValue else { return }
            state.updaterLastCheckedAt = newValue
            scheduleSave()
        }
    }

    var communityLastCheckedAt: Date? {
        get { state.communityLastCheckedAt }
        set { update(\.communityLastCheckedAt, to: newValue) }
    }

    var communityUpdates: RuntimeCommunityUpdates? {
        get { state.communityUpdates }
        set { update(\.communityUpdates, to: newValue) }
    }

    var updaterSkippedReleaseTag: String? {
        get { state.updaterSkippedReleaseTag }
        set { update(\.updaterSkippedReleaseTag, to: newValue) }
    }

    var settingsPins: SavedSettingsPins? {
        get { state.settingsPins }
        set { update(\.settingsPins, to: newValue) }
    }

    private func update<Value: Equatable>(_ path: WritableKeyPath<RuntimeState, Value>, to value: Value) {
        guard state[keyPath: path] != value else { return }
        state[keyPath: path] = value
        scheduleSave()
    }

    var commandPaletteLastMode: CommandPaletteMode {
        get {
            state.commandPaletteLastMode.flatMap(CommandPaletteMode.init(rawValue:)) ?? Self
                .defaultCommandPaletteLastMode
        }
        set {
            guard commandPaletteLastMode != newValue else { return }
            state.commandPaletteLastMode = newValue.rawValue
            scheduleSave()
        }
    }

    func commandPaletteViewStyle(for mode: CommandPaletteMode) -> LauncherViewStyle {
        state.commandPaletteViewStyles?[mode.rawValue] ?? .grid
    }

    func setCommandPaletteViewStyle(_ style: LauncherViewStyle, for mode: CommandPaletteMode) {
        guard commandPaletteViewStyle(for: mode) != style else { return }
        state.commandPaletteViewStyles = state.commandPaletteViewStyles ?? [:]
        state.commandPaletteViewStyles?[mode.rawValue] = style
        scheduleSave()
    }

    func recordLauncherLaunch(targetID: String, displayName: String, query: String, date: Date = Date()) {
        let foldedQuery = query.localizedLowercase.trimmingCharacters(in: .whitespacesAndNewlines)
        var launches = state.launcherLaunches ?? [:]
        var targetLaunches = launches[targetID] ?? []
        targetLaunches.append(LauncherLaunch(date: date, foldedQuery: foldedQuery))
        launches[targetID] = Array(targetLaunches.suffix(32))
        if launches.values.reduce(0, { $0 + $1.count }) > 1_000 {
            let newest = launches.flatMap { target, values in values.map { (target, $0) } }
                .sorted { $0.1.date < $1.1.date }
                .suffix(1_000)
            launches = Dictionary(grouping: newest, by: { $0.0 }).mapValues { values in values.map { $0.1 } }
        }
        state.launcherLaunches = launches

        if !foldedQuery.isEmpty {
            var shortcuts = state.launcherShortcuts ?? [:]
            shortcuts[query.localizedLowercase] = LauncherShortcut(
                targetID: targetID,
                displayName: displayName,
                lastUsed: date
            )
            if shortcuts.count > 250 {
                let retained = shortcuts.sorted { $0.value.lastUsed > $1.value.lastUsed }.prefix(200)
                shortcuts = Dictionary(uniqueKeysWithValues: retained.map { ($0.key, $0.value) })
            }
            state.launcherShortcuts = shortcuts
        }
        scheduleSave()
    }

    func launcherShortcutTarget(for query: String) -> String? {
        state.launcherShortcuts?[query.localizedLowercase]?.targetID
    }

    func launcherLaunches(for targetID: String) -> [LauncherLaunch] {
        state.launcherLaunches?[targetID] ?? []
    }

    var launcherLaunchesSnapshot: [String: [LauncherLaunch]] {
        state.launcherLaunches ?? [:]
    }

    var launcherHiddenSuggestions: Set<String> {
        get { Set(state.launcherHiddenSuggestions ?? []) }
        set {
            let values = newValue.sorted()
            guard state.launcherHiddenSuggestions != values else { return }
            state.launcherHiddenSuggestions = values
            scheduleSave()
        }
    }

    var quakeTerminalUseCustomFrame: Bool {
        get { state.quakeTerminalUseCustomFrame ?? Self.defaultQuakeTerminalUseCustomFrame }
        set {
            guard quakeTerminalUseCustomFrame != newValue else { return }
            state.quakeTerminalUseCustomFrame = newValue
            if !newValue {
                state.quakeTerminalCustomFrame = nil
            }
            scheduleSave()
        }
    }

    var quakeTerminalCustomFrame: CGRect? {
        get { state.quakeTerminalCustomFrame?.frame }
        set {
            let frame = newValue.map(RuntimeQuakeTerminalFrame.init(frame:))
            guard state.quakeTerminalCustomFrame != frame else { return }
            state.quakeTerminalCustomFrame = frame
            if frame == nil {
                state.quakeTerminalUseCustomFrame = false
            }
            scheduleSave()
        }
    }

    var welcomePresented: Bool {
        get { state.welcomePresented ?? false }
        set { keep(newValue, in: \.welcomePresented) }
    }

    var welcomePlan: WelcomePlan? {
        get { state.welcomePlan }
        set { keep(newValue, in: \.welcomePlan) }
    }

    private func keep<Value: Equatable>(_ value: Value?, in path: WritableKeyPath<RuntimeState, Value?>) {
        guard state[keyPath: path] != value else { return }
        state[keyPath: path] = value
        scheduleSave()
    }

    var monitorSetupStatus: MonitorSetupStatus {
        get { state.monitorSetupStatus ?? Self.defaultMonitorSetupStatus }
        set { keep(newValue, in: \.monitorSetupStatus) }
    }

    var menuBarHideHold: MenuBarHideHold? {
        get { state.menuBarHideHold }
        set {
            guard menuBarHideHold != newValue else { return }
            state.menuBarHideHold = newValue
            scheduleSave()
        }
    }

    var launchOverlayPlayedVersion: String? {
        get { state.launchOverlayPlayedVersion }
        set { keep(newValue, in: \.launchOverlayPlayedVersion) }
    }

    var greetedYear: Int? {
        get { state.greetedYear }
        set { keep(newValue, in: \.greetedYear) }
    }

    var appVolumes: [String: AppVolumeSetting] {
        get { state.appVolumes ?? [:] }
        set {
            let stored = newValue.isEmpty ? nil : newValue
            guard state.appVolumes != stored else { return }
            state.appVolumes = stored
            scheduleSave()
        }
    }

    nonisolated static func writeState(_ state: RuntimeState, to fileURL: URL) throws {
        let directoryURL = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try applyPermissions(S_IRWXU, to: directoryURL)
        let data = try JSONEncoder().encode(state)
        try writePrivateData(data, to: fileURL)
    }

    private nonisolated static func writePrivateData(_ data: Data, to fileURL: URL) throws {
        let directoryURL = fileURL.deletingLastPathComponent()
        let tempURL = directoryURL.appendingPathComponent(".\(fileName).\(UUID().uuidString).tmp", isDirectory: false)

        do {
            try data.write(to: tempURL, options: .withoutOverwriting)
            try applyPermissions(S_IRUSR | S_IWUSR, to: tempURL)
            try replaceItem(at: fileURL, with: tempURL)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }

    private nonisolated static func applyPermissions(_ permissions: mode_t, to url: URL) throws {
        let result = url.withUnsafeFileSystemRepresentation { path -> CInt in
            guard let path else { return -1 }
            return Darwin.chmod(path, permissions)
        }

        guard result == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private nonisolated static func replaceItem(at destinationURL: URL, with sourceURL: URL) throws {
        let result = sourceURL.withUnsafeFileSystemRepresentation { sourcePath -> CInt in
            guard let sourcePath else { return -1 }
            return destinationURL.withUnsafeFileSystemRepresentation { destinationPath -> CInt in
                guard let destinationPath else { return -1 }
                return Darwin.rename(sourcePath, destinationPath)
            }
        }

        guard result == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private static func readState(from url: URL) -> RuntimeState {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return RuntimeState()
        }

        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(RuntimeState.self, from: data)
        } catch {
            Log.config.error("Failed to load \(url.path): \(error.localizedDescription)")
            return RuntimeState()
        }
    }
}

extension RuntimeStateStore {
    var latestRevision: UInt64 {
        saveRevision
    }

    func hasPersisted(through revision: UInt64) -> Bool {
        persistedRevision >= revision
    }

    var statusItemDisplay: CGDirectDisplayID? {
        get { state.statusItemDisplay }
        set {
            guard state.statusItemDisplay != newValue else { return }
            state.statusItemDisplay = newValue
            scheduleSave()
        }
    }

    var inactiveDimmingRecords: [InactiveDimmingRecord] {
        get { state.inactiveDimmingRecords ?? [] }
        set {
            let stored = newValue.isEmpty ? nil : newValue
            guard state.inactiveDimmingRecords != stored else { return }
            state.inactiveDimmingRecords = stored
            scheduleSave()
        }
    }

    var screenRecordingPromptDeclined: Bool {
        get { state.screenRecordingPromptDeclined ?? false }
        set {
            guard screenRecordingPromptDeclined != newValue else { return }
            state.screenRecordingPromptDeclined = newValue
            scheduleSave()
        }
    }

    func recordUnifiedSearchPick(query: String, key: UnifiedSearchPickKey, date: Date = Date()) {
        var history = state.unifiedSearchPickHistory ?? UnifiedSearchPickHistory()
        history.record(query: query, key: key, date: date)
        guard history != state.unifiedSearchPickHistory else { return }
        state.unifiedSearchPickHistory = history
        scheduleSave()
    }

    func unifiedSearchLearnedPicks(for query: String) -> [UnifiedSearchPickKey] {
        (state.unifiedSearchPickHistory ?? UnifiedSearchPickHistory())
            .learnedPicksStrongestFirst(for: query, launcherLaunches: state.launcherLaunches ?? [:])
    }

    func clearUnifiedSearchPickHistory() {
        guard state.unifiedSearchPickHistory != nil else { return }
        state.unifiedSearchPickHistory = nil
        scheduleSave()
    }
}

extension RuntimeStateStore {
    nonisolated static let answeredDisplayArrangementLimit = 50

    func hasAnsweredDisplayArrangement(_ desk: String) -> Bool {
        state.answeredDisplayArrangements?.contains(desk) == true
    }

    func answerDisplayArrangement(_ desk: String) {
        guard !hasAnsweredDisplayArrangement(desk) else { return }
        let answered = (state.answeredDisplayArrangements ?? []) + [desk]
        state.answeredDisplayArrangements = answered.suffix(Self.answeredDisplayArrangementLimit)
        scheduleSave()
    }
}
