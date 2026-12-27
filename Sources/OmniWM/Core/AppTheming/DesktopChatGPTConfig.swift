// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

enum DesktopChatGPTConfig {
    struct Result: Sendable {
        let managedDigest: String
        let changed: Bool
        let savedAt: Date?
    }

    struct Ownership: Sendable {
        let expected: String?
        let pending: DesktopChatGPTReceipts.Pending?
        let receipts: DesktopChatGPTReceipts?
        let savedAt: Date?
    }

    enum Failure: LocalizedError {
        case conflict, unavailable, writeFailed, versionConflict

        var errorDescription: String? {
            switch self {
            case .conflict: String(
                    localized: "ChatGPT’s colors have changed. Choose Use OmniWM Colors to replace them."
                )
            case .unavailable: String(localized: "ChatGPT’s configuration service is unavailable.")
            case .writeFailed: String(localized: "ChatGPT could not save its appearance settings.")
            case .versionConflict: String(localized: "ChatGPT’s configuration changed during the update. Try again.")
            }
        }
    }

    struct Edit: Encodable {
        let keyPath: String
        let value: TOMLNode
        let mergeStrategy = "replace"
    }

    struct Plan {
        let edits: [Edit]
        let digest: String
    }

    static func plan(
        _ selection: DesktopThemeSelection, stored: ChatGPTDesktopTheme.Stored, expectedManagedDigest: String?,
        pending: DesktopChatGPTReceipts.Pending? = nil
    ) throws -> Plan {
        var desktop = stored.desktop ?? .init()
        let previous = ChatGPTDesktopTheme.managedDigest(stored)
        let mode = desktop.appearanceTheme ?? "system"
        let current = receipt(mode: mode, colors: previous)
        if let pending {
            guard current == pending.before || current == pending.after else { throw Failure.conflict }
        } else if let expectedManagedDigest, expectedManagedDigest != current,
                  !(mode == "system" && expectedManagedDigest == previous)
        {
            throw Failure.conflict
        }

        var edits: [Edit] = []
        if desktop.appearanceTheme != "system" {
            edits.append(Edit(keyPath: "desktop.appearanceTheme", value: .string("system")))
            desktop.appearanceTheme = "system"
        }
        for dark in [false, true] {
            try addVariant(selection, dark: dark, desktop: &desktop, edits: &edits)
        }
        let next = ChatGPTDesktopTheme.managedDigest(.init(desktop: desktop))
        return Plan(edits: edits, digest: receipt(mode: "system", colors: next))
    }

    private static func addVariant(
        _ selection: DesktopThemeSelection, dark: Bool, desktop: inout ChatGPTDesktopTheme.StoredDesktop,
        edits: inout [Edit]
    ) throws {
        let prefix = "desktop.appearance" + (dark ? "Dark" : "Light")
        let preset = ChatGPTDesktopTheme.preset(selection.name, dark: dark)
        let colors = preset?.colors ?? .palette(selection.palette.scheme(dark: dark), dark: dark)
        let originalCode = dark ? desktop.appearanceDarkCodeThemeId : desktop.appearanceLightCodeThemeId
        let code = preset?.id ?? originalCode ?? "codex"
        if originalCode != code { edits.append(Edit(keyPath: prefix + "CodeThemeId", value: .string(code))) }
        var chrome = (dark ? desktop.appearanceDarkChromeTheme : desktop.appearanceLightChromeTheme) ?? [:]
        let chromePath = prefix + "ChromeTheme."
        func set(_ key: String, _ value: TOMLNode) {
            guard chrome[key] != value else { return }
            chrome[key] = value
            edits.append(Edit(keyPath: chromePath + key, value: value))
        }
        set("accent", .string(colors.accent))
        set("accentSource", .string(colors.accentSource))
        set("surface", .string(colors.surface))
        set("ink", .string(colors.ink))
        if chrome["contrast"] == nil { set("contrast", .integer(dark ? 60 : 45)) }
        if chrome["opaqueWindows"] == nil { set("opaqueWindows", .boolean(false)) }
        // ChatGPT restores omitted nullable font names from the empty TOML table.
        if chrome["fonts"] == nil { set("fonts", .table([:])) }
        var semantic: [String: TOMLNode] = [:]
        if let original = chrome["semanticColors"] {
            guard case let .table(values) = original else { throw Failure.writeFailed }
            semantic = values
        }
        for (name, color) in [
            ("diffAdded", colors.diffAdded),
            ("diffRemoved", colors.diffRemoved),
            ("skill", colors.skill)
        ] {
            let value = TOMLNode.string(color)
            if semantic[name] != value {
                semantic[name] = value
                edits.append(Edit(keyPath: chromePath + "semanticColors." + name, value: value))
            }
        }
        chrome["semanticColors"] = .table(semantic)
        if dark {
            desktop.appearanceDarkCodeThemeId = code
            desktop.appearanceDarkChromeTheme = chrome
        } else {
            desktop.appearanceLightCodeThemeId = code
            desktop.appearanceLightChromeTheme = chrome
        }
    }

    private static func receipt(mode: String, colors: String) -> String {
        "v2:" + AppThemeFileWriter.digest(mode + "|" + colors)
    }

    @concurrent static func apply(
        _ selection: DesktopThemeSelection, home: URL, chatGPTBundle: URL, expectedManagedDigest: String?,
        receipts: DesktopChatGPTReceipts? = nil, replacingColors: Bool = false,
        session: DesktopChatGPTConfigSession = .shared
    ) async throws -> Result {
        try Task.checkCancellation()
        let saved = replacingColors ? try? receipts?.load() : try receipts?.load()
        let ownership = Ownership(
            expected: replacingColors ? nil : saved?.committed ?? expectedManagedDigest,
            pending: replacingColors ? nil : saved?.pending,
            receipts: receipts,
            savedAt: saved?.savedAt
        )
        if let stored = try? ChatGPTDesktopTheme.appearance(in: home),
           let matching = try? plan(
               selection, stored: stored, expectedManagedDigest: ownership.expected, pending: ownership.pending
           ),
           matching.edits.isEmpty
        {
            try Task.checkCancellation()
            return try finish(matching, changed: false, ownership: ownership)
        }
        let executable = chatGPTBundle
            .appendingPathComponent("Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex")
        try Task.checkCancellation()
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw Failure.unavailable }
        return try await session.apply(selection, home: home, executable: executable, ownership: ownership)
    }

    private static func finish(_ plan: Plan, changed: Bool, ownership: Ownership) throws -> Result {
        // A recovered write may have happened after the current window opened.
        let recovered = ownership.pending?.after == plan.digest
        let savedAt = changed || recovered ? Date() : ownership.savedAt
        try ownership.receipts?.commit(plan.digest, savedAt: savedAt)
        return Result(managedDigest: plan.digest, changed: changed, savedAt: savedAt)
    }

    static func update(
        _ selection: DesktopThemeSelection, home: URL, ownership: Ownership,
        initial: (server: ChatGPTConfigServer, snapshot: ChatGPTConfigServer.Read), deadline: ContinuousClock.Instant
    ) throws -> Result {
        let file = AppThemeOutputPolicy.resolve(home.appendingPathComponent("config.toml"))
        var expected = ownership.expected
        for attempt in 0 ..< 3 {
            let snapshot = attempt == 0 ? initial.snapshot : try initial.server.read(deadline: deadline)
            guard let user = snapshot.layers.first(where: { layer in
                layer.name.type == "user" && layer.name.profile == nil &&
                    layer.name.file
                    .map { AppThemeOutputPolicy.resolve(URL(fileURLWithPath: $0)).path == file.path } == true
            }) else { throw Failure.unavailable }
            let plan = try plan(
                selection, stored: user.config, expectedManagedDigest: expected,
                pending: attempt == 0 ? ownership.pending : nil
            )
            guard !plan.edits.isEmpty else {
                return try finish(plan, changed: false, ownership: ownership)
            }
            let before = receipt(
                mode: user.config.desktop?.appearanceTheme ?? "system",
                colors: ChatGPTDesktopTheme.managedDigest(user.config)
            )
            expected = before
            let edits = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plan.edits))
            try ownership.receipts?.save(.init(
                committed: ownership.expected,
                savedAt: ownership.savedAt,
                pending: .init(before: before, after: plan.digest)
            ))
            do {
                // Once dispatched, finish receiving the commit receipt even if a new theme is selected.
                let write: ChatGPTConfigServer.Write = try initial.server.request("config/batchWrite", params: [
                    "expectedVersion": user.version, "edits": edits, "reloadUserConfig": false
                ], deadline: deadline, waitForCommit: true)
                guard write.status == "ok" else { throw Failure.writeFailed }
                return try finish(plan, changed: true, ownership: ownership)
            } catch Failure.versionConflict { continue }
        }
        throw Failure.versionConflict
    }
}

final class ChatGPTConfigServer {
    struct Empty: Decodable {}
    struct LayerName: Decodable {
        let type: String
        let file: String?
        let profile: String?
    }

    struct Layer: Decodable {
        let name: LayerName
        let version: String
        let config: ChatGPTDesktopTheme.Stored
    }

    struct Read: Decodable {
        let layers: [Layer]
    }

    struct Write: Decodable {
        let status: String
    }

    private struct ErrorDetails: Decodable {
        let config_write_error_code: String?
    }

    private struct ErrorBody: Decodable {
        let data: ErrorDetails?
    }

    private struct Response<T: Decodable>: Decodable {
        let id: Int?
        let result: T?
        let error: ErrorBody?
    }

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffer = Data()
    private var nextID = 0
    var isRunning: Bool {
        process.isRunning
    }

    init(executable: URL, home: URL) throws {
        process.executableURL = executable
        process.arguments = ["app-server", "--listen", "stdio://"]
        var env = ProcessInfo.processInfo.environment
        env["CODEX_HOME"] = home.path
        process.environment = env
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw DesktopChatGPTConfig.Failure.unavailable
        }
        do { try process.run() } catch { throw DesktopChatGPTConfig.Failure.unavailable }
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }

    func initialize(deadline: ContinuousClock.Instant) throws {
        let _: Empty = try request("initialize", params: [
            "clientInfo": ["name": "omniwm", "version": "1"], "capabilities": [:] as [String: String]
        ], deadline: deadline)
        try Task.checkCancellation()
        try send(["method": "initialized"])
    }

    func read(deadline: ContinuousClock.Instant) throws -> Read {
        try request("config/read", params: ["includeLayers": true], deadline: deadline)
    }

    private func send(_ message: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(0x0A)
        do { try input.fileHandleForWriting.write(contentsOf: data) }
        catch { throw DesktopChatGPTConfig.Failure.unavailable }
    }

    func request<T: Decodable>(
        _ method: String, params: [String: Any], deadline: ContinuousClock.Instant, waitForCommit: Bool = false
    ) throws -> T {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw DesktopChatGPTConfig.Failure.unavailable }
        nextID += 1
        try send(["id": nextID, "method": method, "params": params])
        while ContinuousClock.now < deadline {
            if !waitForCommit { try Task.checkCancellation() }
            if let end = buffer.firstIndex(of: 0x0A) {
                let line = buffer[..<end]
                buffer.removeSubrange(...end)
                guard let reply = try? JSONDecoder().decode(Response<T>.self, from: line) else {
                    throw DesktopChatGPTConfig.Failure.writeFailed
                }
                guard reply.id == nextID else { continue }
                if reply.error?.data?.config_write_error_code == "configVersionConflict" {
                    throw DesktopChatGPTConfig.Failure.versionConflict
                }
                guard let result = reply.result else { throw DesktopChatGPTConfig.Failure.writeFailed }
                return result
            }
            try readChunk()
        }
        throw DesktopChatGPTConfig.Failure.unavailable
    }

    private func readChunk() throws {
        var descriptor = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        let ready = poll(&descriptor, 1, 200)
        if ready < 0, errno == EINTR { return }
        guard ready >= 0 else { throw DesktopChatGPTConfig.Failure.unavailable }
        if ready == 0 { return }
        var chunk = [UInt8](repeating: 0, count: 32 * 1024)
        let count = Darwin.read(descriptor.fd, &chunk, chunk.count)
        if count < 0, errno == EINTR { return }
        guard count > 0, buffer.count + count <= 32 * 1024 * 1024 else {
            throw DesktopChatGPTConfig.Failure.unavailable
        }
        buffer.append(contentsOf: chunk[..<count])
    }
}
