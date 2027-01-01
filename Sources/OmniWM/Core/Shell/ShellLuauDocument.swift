// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ShellLuauConfirmation: LocalizedError, Sendable {
    let url: URL
    let message: String
    fileprivate let target: URL
    fileprivate let files: SettingsFileVersions
    fileprivate let changes: [([String], SettingsLuauValue?)]
    fileprivate let original: Data
    fileprivate let replacement: Data

    var errorDescription: String? {
        message
    }

    private static let conflict = SettingsLuauError(
        message: "The shell settings changed elsewhere. Your newer changes were kept."
    )

    static func restore(_ writes: [Self], in directory: URL) throws -> Bool {
        guard let last = writes.last else { return false }
        let url = directory.appendingPathComponent("shell.luau")
        guard writes.allSatisfy({ $0.url == url && $0.target == last.target }),
              try SettingsFileAccess.settingsTarget(for: url) == last.target else { throw conflict }
        let file = try ShellLuauDocument.load(at: url)
        var source = file.source, dependencies = file.files
        for write in writes.reversed() {
            if source == write.replacement {
                source = write.original
            } else {
                let current = try source == file.source ? file : ShellLuauDocument(source, at: url)
                if let inverse = try write.inverse(in: directory, basedOn: current) {
                    dependencies.merge(inverse.files) { first, _ in first }
                    source = inverse.replacement
                }
            }
        }
        guard source != file.source else { return false }
        guard dependencies.isCurrent,
              try SettingsFileAccess.settingsTarget(for: url) == last.target else { throw conflict }
        try SettingsFileAccess.writeAtomically(source, at: last.target)
        return true
    }

    private func inverse(in directory: URL, basedOn current: ShellLuauDocument) throws -> Self? {
        guard message.isEmpty else { throw Self.conflict }
        let prior = try ShellLuauDocument(original, at: url).value
        let edits = changes.flatMap { path, after in
            Self.edits(at: path, from: path.reduce(Optional(prior)) { $0?[$1] }, to: after)
        }
        let inverse = try edits.map { edit in
            let now = edit.path.reduce(Optional(current.value)) { $0?[$1] }
            guard now?.representsSameTable(as: edit.after) ?? (edit.after == nil) else { throw Self.conflict }
            return (edit.path, edit.before)
        }
        do {
            return try ShellLuauDocument.prepareWrite(inverse, in: directory, basedOn: current)
        } catch is ShellLuauConfirmation {
            throw Self.conflict
        }
    }

    private struct Edit {
        let path: [String]
        let before: SettingsLuauValue?
        let after: SettingsLuauValue?
    }

    private static func edits(
        at path: [String], from before: SettingsLuauValue?, to after: SettingsLuauValue?
    ) -> [Edit] {
        if before?.representsSameTable(as: after) ?? (after == nil) { return [] }
        guard case let .record(old)? = before, case let .record(new)? = after else {
            return [Edit(path: path, before: before, after: after)]
        }
        return Set(old.keys).union(new.keys).sorted().flatMap { edits(at: path + [$0], from: old[$0], to: new[$0]) }
    }

    func followed(by next: Self) -> Self? {
        guard url == next.url, target == next.target, replacement == next.original,
              changes.elementsEqual(next.changes, by: { $0.0 == $1.0 }) else { return nil }
        return Self(
            url: url, message: message.isEmpty ? next.message : message, target: target, files: next.files,
            changes: next.changes, original: original,
            replacement: next.replacement
        )
    }

    func checkCurrent() throws {
        guard files.isCurrent, try SettingsFileAccess.settingsTarget(for: url) == target else {
            throw SettingsLuauError(message: "The shell files changed. Try the edit again.")
        }
    }
}

struct ShellLuauDocument {
    struct LoadFailure: LocalizedError {
        let files: SettingsFileVersions
        let reason: any Error
        var errorDescription: String? {
            reason.localizedDescription
        }
    }

    @TaskLocal static var approved: ShellLuauConfirmation?
    @TaskLocal static var undoStep: ShellUndoStep?
    #if DEBUG
        @TaskLocal static var onEvaluate: (@Sendable (URL) -> Void)?
    #endif
    private let table: LuauTableDocument
    private let entry: URL?
    private let packageRoot: URL?
    var value: SettingsLuauValue {
        table.sourceValue
    }

    var source: Data {
        table.source
    }

    private(set) var files: SettingsFileVersions

    init(_ source: Data, at entry: URL? = nil, packageRoot: URL? = nil) throws {
        let root = try packageRoot.map(SettingsFileAccess.canonicalURL)
        #if DEBUG
            if let entry { Self.onEvaluate?(entry) }
        #endif
        let input = LuauTableDocument.read(
            source,
            at: entry,
            filename: entry?.lastPathComponent ?? "shell.luau",
            packageRoot: root,
            shellNumbers: true
        )
        do { table = try LuauTableDocument(input) }
        catch { throw LoadFailure(files: input.modules, reason: error) }
        guard case .record = table.sourceValue else {
            throw SettingsLuauError(
                message: "\(entry?.lastPathComponent ?? "shell.luau"): expected a table with named keys."
            )
        }
        self.entry = entry
        self.packageRoot = root
        files = input.modules
    }

    static func load(at url: URL, packageRoot: URL? = nil) throws -> Self {
        let target = try SettingsFileAccess.settingsTarget(for: url)
        let contents = try SettingsFileAccess.readContents(at: target, maximumBytes: ConfigScriptLoader.sourceLimit)
        var document = try Self(contents.data, at: url, packageRoot: packageRoot)
        document.files[url] = .target(contents.fingerprint)
        return document
    }

    func editing(_ changes: [([String], SettingsLuauValue?)]) throws -> (source: Data, question: String?) {
        let patch = try prepare(changes)
        return (patch.source, patch.question)
    }

    private struct Patch {
        let source: Data
        let question: String?
        let dependencies: SettingsFileVersions
    }

    private func prepare(_ changes: [([String], SettingsLuauValue?)]) throws -> Patch {
        var desired = value
        for (path, value) in changes {
            try desired.putShellValue(value, at: path[...])
        }
        guard !desired.representsSameTable(as: value) else { return Patch(
            source: source,
            question: nil,
            dependencies: files
        ) }
        let patch = try table.edit(from: value, to: desired)
        let candidate = try Self(patch.source, at: entry, packageRoot: packageRoot)
        guard candidate.files.isCurrent,
              files.isCurrent
        else { throw SettingsLuauError(message: "A shell helper changed during the edit. Try again.") }
        let dependencies = files.merging(candidate.files) { original, _ in original }
        guard let question = patch.question else { return Patch(
            source: patch.source,
            question: nil,
            dependencies: dependencies
        ) }

        for (path, expected) in changes {
            let actual = path.reduce(Optional(candidate.value)) { $0?[$1] }
            guard actual?.representsSameTable(as: expected) ?? (expected == nil) else {
                throw SettingsLuauError(
                    message: "The replacement does not produce the requested value for \(path.joined(separator: ".")). Edit shell.luau directly."
                )
            }
        }
        let additional = SettingsValueChange.between(patch.expected ?? desired, candidate.value, rows: .positions)
            .filter { change in
                guard let old = change.old, let new = change.value else { return true }
                return !old.representsSameTable(as: new)
            }
        guard !additional.isEmpty else { return Patch(
            source: patch.source,
            question: question,
            dependencies: dependencies
        ) }
        return Patch(
            source: patch.source,
            question: question + "\n\nOther settings calculated by this code will also change:\n" + additional
                .map(\.summary)
                .joined(separator: "\n"),
            dependencies: dependencies
        )
    }

    @discardableResult
    static func write(
        _ changes: [([String], SettingsLuauValue?)],
        in shellDirectory: URL,
        basedOn original: Self? = nil,
        writeFile: (@Sendable (Data, URL) throws -> Void)? = nil
    ) throws -> Bool {
        guard let request = try prepareWrite(changes, in: shellDirectory, basedOn: original) else { return false }
        try commit(request, writeFile: writeFile)
        return true
    }

    static func prepareWrite(
        _ changes: [([String], SettingsLuauValue?)], in shellDirectory: URL, basedOn original: Self? = nil
    ) throws -> ShellLuauConfirmation? {
        let url = shellDirectory.appendingPathComponent("shell.luau")
        if let approved {
            guard approved.url == url, approved.changes.elementsEqual(changes, by: ==) else {
                throw SettingsLuauError(message: "The shell edit changed. Review the new values before saving.")
            }
            return approved
        }
        let target = try SettingsFileAccess.settingsTarget(for: url)
        let version = ConfigScriptFileVersion(at: url)
        var document: Self
        if let original {
            document = original
        } else if case .unresolved(nil, Int(ENOENT)) = version {
            document = try Self(Data("return {}\n".utf8), at: url)
            document.files[url] = version
        } else {
            document = try load(at: url)
        }
        let patch = try document.prepare(changes)
        guard patch.source != document.source else { return nil }
        let request = ShellLuauConfirmation(
            url: url,
            message: patch.question ?? "",
            target: target,
            files: patch.dependencies,
            changes: changes,
            original: document.source,
            replacement: patch.source
        )
        if patch.question != nil { throw request }
        return request
    }

    static func commit(
        _ request: ShellLuauConfirmation,
        writeFile: (@Sendable (Data, URL) throws -> Void)? = nil
    ) throws {
        try request.checkCurrent()
        try SettingsFileAccess.ensureDirectoryExists(at: request.url.deletingLastPathComponent())
        if let writeFile { try writeFile(request.replacement, request.target) }
        else if request.files[request.url]?.targetFingerprint == nil { try SettingsFileAccess.createAtomically(
            request.replacement,
            at: request.target
        ) } else { try SettingsFileAccess.writeAtomically(request.replacement, at: request.target) }
        undoStep?.record(request)
    }
}

extension SettingsLuauValue {
    fileprivate mutating func putShellValue(_ value: Self?, at path: ArraySlice<String>) throws {
        guard let key = path.first, case var .record(fields) = self else {
            throw SettingsLuauError(message: "The shell setting at \(path.joined(separator: ".")) could not be edited.")
        }
        if path.count == 1 { fields[key] = value }
        else if fields[key] != nil || value != nil {
            var child = fields[key] ?? .record([:])
            try child.putShellValue(value, at: path.dropFirst())
            fields[key] = value == nil && child == .record([:]) ? nil : child
        }
        self = .record(fields)
    }

    fileprivate func representsSameTable(as other: Self?) -> Bool {
        guard let other else { return false }
        switch (self, other) {
        case let (.record(fields), .list(rows)),
             let (.list(rows), .record(fields)):
            return fields.isEmpty && rows.isEmpty
        case let (.record(lhs), .record(rhs)):
            return lhs.count == rhs.count && lhs.allSatisfy { key, value in value.representsSameTable(as: rhs[key]) }
        case let (.list(lhs), .list(rhs)):
            return lhs.elementsEqual(rhs) { $0.representsSameTable(as: $1) }
        case let (.integer(whole), .number(number)),
             let (.number(number), .integer(whole)):
            return Double(whole) == number
        default: return self == other
        }
    }
}
