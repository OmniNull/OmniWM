// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum AppThemeEngineError: Error, Equatable, LocalizedError {
    struct RecoveryCopy: Equatable {
        let path: String
        let copy: String
    }

    case changedOutsideOmniWM([String])
    case recoveryCopies([RecoveryCopy])
    case unreadableTemplate(String)
    case notText(String)
    case sharedOutput(path: String, owner: String)
    case unreadable(String, String)
    case blockedGhosttySelection([String])

    static func preservedCopies(from error: any Error) -> [RecoveryCopy] {
        if let recovery = error as? AppThemeRecoveryError { return recovery.copies }
        guard let failure = error as? Self, case let .recoveryCopies(copies) = failure else { return [] }
        return copies
    }

    var errorDescription: String? {
        switch self {
        case let .changedOutsideOmniWM(paths):
            "\(paths.joined(separator: ", ")) has changes OmniWM didn’t make. Review and replace it to continue."
        case let .recoveryCopies(copies):
            copies.map {
                "\($0.path) changed during the theme update. OmniWM saved a copy of the displaced file at \($0.copy)."
            }.joined(separator: "\n")
        case let .unreadableTemplate(path):
            "The template \(path) can’t be read"
        case let .notText(path):
            "\(path) isn’t a UTF-8 text file"
        case let .sharedOutput(path, owner):
            "\(path) is already written by \(owner). Choose another output file."
        case let .unreadable(path, reason):
            "\(path) can’t be read: \(reason)"
        case let .blockedGhosttySelection(paths):
            "\(paths.joined(separator: ", ")) sets a theme but is outside the folders OmniWM writes. Comment that line out yourself."
        }
    }
}

struct AppThemeCancelled: Error {}

struct AppThemeRecoveryError: LocalizedError {
    let cause: any Error
    let copies: [AppThemeEngineError.RecoveryCopy]

    static func cause(of error: any Error) -> any Error {
        (error as? Self)?.cause ?? error
    }

    static func adding(_ copies: [AppThemeEngineError.RecoveryCopy], to error: any Error) -> any Error {
        guard !copies.isEmpty else { return error }
        return Self(cause: cause(of: error), copies: AppThemeEngineError.preservedCopies(from: error) + copies)
    }

    var errorDescription: String? {
        let paths = AppThemeEngineError.recoveryCopies(copies).localizedDescription
        if !AppThemeEngineError.preservedCopies(from: cause).isEmpty { return paths }
        return cause.localizedDescription + "\n" + paths
    }
}

struct AppThemeEngine: Sendable {
    var policy: AppThemeOutputPolicy
    let store: AppThemeStateStore
    let environment: AppThemeEnvironment
    var now: @Sendable () -> Date = { Date() }
    var willReplace: @Sendable (URL) -> Void = { _ in }
    var replacementCheckpoint: @Sendable (URL, AppThemeFileWriter.Checkpoint) -> Void = { _, _ in }
    var willLock: @Sendable () -> Void = {}

    static var live: AppThemeEngine {
        AppThemeEngine(
            policy: .live(),
            store: AppThemeStateStore(
                directory: OmniWMStoragePaths.live.stateDirectory.appendingPathComponent("app-theming")
            ),
            environment: .live
        )
    }

    struct Rendered: Equatable {
        let url: URL
        let display: String
        let before: Data?
        let after: Data
        let ownedBytes: Data
        let currentOwnedBytes: Data?
        let outputPath: String
        let referencedOutputs: Set<String>
    }

    func run(_ job: AppThemeJob) -> AppThemeRunReport {
        guard job.targets.contains(where: { job.enabled.contains($0) }) else { return AppThemeRunReport() }
        willLock()
        do {
            return try store.withLock { try runLocked(job) }
        } catch {
            var report = AppThemeRunReport()
            for target in job.targets {
                report.results[target.id] = AppThemeResult(
                    date: now(),
                    outcome: .failed,
                    message: error.localizedDescription
                )
            }
            return report
        }
    }

    private func runLocked(_ job: AppThemeJob) throws -> AppThemeRunReport {
        guard job.targets.contains(where: { job.enabled.contains($0) }) else { return AppThemeRunReport() }
        var state = try store.load()
        var report = AppThemeRunReport()
        report.stored = state.results
        commitSelection(of: job, into: &report)
        let roots = policy.resolvedRoots()
        var changed: [String: Bool] = [:]
        var claimed: [String: String] = [:]
        var created: Set<String> = []
        for target in job.targets where job.enabled.contains(target) {
            do {
                try claim(target, in: &claimed, roots: roots)
                let (names, newFiles) = try write(
                    target,
                    job: job,
                    roots: roots,
                    state: &state,
                    backups: &report.backups
                )
                changed[target.id] = !names.isEmpty
                if newFiles { created.insert(target.id) }
                report.results[target.id] = AppThemeResult(
                    date: now(),
                    outcome: names.isEmpty ? .unchanged : .updated,
                    message: names.isEmpty
                        ? "Already up to date"
                        : "Wrote \(names.joined(separator: ", "))"
                )
            } catch {
                recordFailure(error, target: target, job: job, roots: roots, report: &report)
            }
        }
        reload(job, changed: changed, created: created, state: &state, report: &report)
        state.results.merge(report.results) { $1 }
        try? store.save(state)
        return report
    }

    private func recordFailure(
        _ error: any Error, target: AppThemeTarget, job: AppThemeJob, roots: AppThemeOutputPolicy.Roots,
        report: inout AppThemeRunReport
    ) {
        if error is AppThemeCancelled { return }
        let cause = AppThemeRecoveryError.cause(of: error)
        if let failure = cause as? AppThemeEngineError, case let .changedOutsideOmniWM(paths) = failure {
            if wasApproved(target, job: job, roots: roots) { report.reviewAgain.append(target.id) }
            report.results[target.id] = AppThemeResult(
                date: now(), outcome: .conflict, message: error.localizedDescription, conflictPaths: paths
            )
        } else {
            report.results[target.id] = AppThemeResult(
                date: now(), outcome: .failed, message: error.localizedDescription
            )
        }
    }

    private func wasApproved(_ target: AppThemeTarget, job: AppThemeJob, roots: AppThemeOutputPolicy.Roots) -> Bool {
        target.outputs.contains { output in
            (try? policy.destination(for: output.path, roots: roots)).map { job.takeOver[$0.path] != nil } ?? false
        }
    }

    private func claim(
        _ target: AppThemeTarget,
        in claimed: inout [String: String],
        roots: AppThemeOutputPolicy.Roots
    ) throws {
        let paths = target.outputs.compactMap { try? policy.destination(for: $0.path, roots: roots).path }
        if let path = paths.first(where: { claimed[$0] != nil }), let owner = claimed[path] {
            throw AppThemeEngineError.sharedOutput(path: policy.display(URL(fileURLWithPath: path)), owner: owner)
        }
        if let path = paths.enumerated().first(where: { paths[..<$0.offset].contains($0.element) })?.element {
            throw AppThemeEngineError.sharedOutput(path: policy.display(URL(fileURLWithPath: path)), owner: target.name)
        }
        for path in paths {
            claimed[path] = target.name
        }
    }

    private func reload(
        _ job: AppThemeJob,
        changed: [String: Bool],
        created: Set<String>,
        state: inout AppThemeState,
        report: inout AppThemeRunReport
    ) {
        let ordered = job.targets.enumerated()
            .sorted { ($0.element.reload?.phase ?? 0, $0.offset) < ($1.element.reload?.phase ?? 0, $1.offset) }
            .map(\.element)
        let needed = ordered.filter { target in
            guard target.reload != nil, let wrote = changed[target.id], job.enabled.contains(target) else {
                return false
            }
            return wrote || state.reloadPending.contains(target.id) || job.forceReload.contains(target.id)
        }
        var outcomes: [AppThemeReloadAction: AppThemeReloadOutcome] = [:]
        for target in needed {
            guard let action = target.reload, job.enabled.contains(target) else { continue }
            state.reloadPending.insert(target.id)
            try? store.save(state)
            let reloader = AppThemeReloader(environment: environment)
            let outcome = outcomes[action] ?? reloader.reload(
                action,
                newFiles: needed.contains { $0.reload == action && created.contains($0.id) }
            )
            outcomes[action] = outcome
            if outcome.succeeded { state.reloadPending.remove(target.id) }
            report.results[target.id]?.reload = outcome.message
            report.results[target.id]?.reloadFailed = !outcome.succeeded
        }
        report.ghosttyThemesChanged = job.targets.contains { target in
            target.reload == .ghostty && job.enabled.contains(target)
                && (changed[target.id] == true || job.forceReload.contains(target.id))
        }
    }

    private static func isReviewed(_ item: Rendered, _ job: AppThemeJob) -> Bool {
        guard let before = item.before, let reviewed = job.takeOver[item.url.path] else { return false }
        guard AppThemeFileWriter.digest(before) == reviewed else { return false }
        if let after = job.reviewedOutputs[item.url.path] { return AppThemeFileWriter.digest(item.after) == after }
        return true
    }

    func render(
        _ output: AppThemeOutput,
        job: AppThemeJob,
        roots: AppThemeOutputPolicy.Roots? = nil
    ) throws -> Rendered {
        let dark = switch output.variant {
        case .current: job.dark
        case .light: false
        case .dark: true
        }
        let source = dark ? output.darkTemplate ?? output.template : output.template
        let text = try AppThemeTemplate.render(templateText(source), palette: job.palette, dark: dark)
        let url = try policy.destination(for: output.path, roots: roots)
        let display = policy.display(url)
        let before = try AppThemeFileWriter.read(url, display: display)
        let existingText = try before.map { data in
            guard let text = String(validating: data, as: UTF8.self) else {
                throw AppThemeEngineError.notText(display)
            }
            return text
        }
        if let format = output.jsonSettings {
            let patch = try AppThemeJSONSettings(existing: existingText, changes: text, path: display, format: format)
            return Rendered(
                url: url,
                display: display,
                before: before,
                after: Data(patch.text.utf8),
                ownedBytes: Data(patch.owned.utf8),
                currentOwnedBytes: patch.current.map { Data($0.utf8) },
                outputPath: output.path,
                referencedOutputs: output.referencedOutputs
            )
        }
        let after = Data(text.utf8)
        return Rendered(
            url: url, display: display, before: before, after: after,
            ownedBytes: after, currentOwnedBytes: before,
            outputPath: output.path, referencedOutputs: output.referencedOutputs
        )
    }

    private func templateText(_ source: AppThemeTemplateSource) throws -> String {
        switch source {
        case let .text(text):
            return text
        case let .file(path):
            let url = URL(fileURLWithPath: policy.expand(path))
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            guard size <= AppThemeTemplate.maximumBytes else {
                throw AppThemeTemplateError.tooLarge(bytes: size)
            }
            guard let data = try AppThemeFileWriter.read(url, display: path) else {
                throw AppThemeEngineError.unreadableTemplate(path)
            }
            guard let text = String(data: data, encoding: .utf8) else { throw AppThemeEngineError.notText(path) }
            return text
        }
    }
}

extension AppThemeEngine {
    private struct Replaced {
        let item: Rendered
        let owned: String?
        let pending: String?
    }

    private struct Transaction {
        var replaced: [Replaced] = []
        var backups: [URL] = []
        var retainedOutputs: Set<String> = []
    }

    private func write(
        _ target: AppThemeTarget,
        job: AppThemeJob,
        roots: AppThemeOutputPolicy.Roots,
        state: inout AppThemeState,
        backups: inout [URL]
    ) throws -> (names: [String], newFiles: Bool) {
        let rendered = try target.outputs.map { try render($0, job: job, roots: roots) }
        let conflicts = rendered.filter { item in
            guard item.before != item.after, let current = item.currentOwnedBytes else { return false }
            let digest = AppThemeFileWriter.digest(current)
            let owned = state.owned[item.url.path] == digest || state.pending[item.url.path] == digest
            return !owned && !Self.isReviewed(item, job)
        }
        guard conflicts.isEmpty else { throw AppThemeEngineError.changedOutsideOmniWM(conflicts.map(\.display)) }
        var transaction = Transaction()
        defer { backups += transaction.backups }
        do {
            for item in rendered {
                try write(item, of: target, job: job, state: &state, transaction: &transaction)
            }
        } catch {
            let copies = rollback(transaction, state: &state)
            try? store.save(state)
            throw AppThemeRecoveryError.adding(copies, to: error)
        }
        return (transaction.replaced.map { $0.item.url.lastPathComponent }, rendered.contains { $0.before == nil })
    }

    private func write(
        _ item: Rendered,
        of target: AppThemeTarget,
        job: AppThemeJob,
        state: inout AppThemeState,
        transaction: inout Transaction
    ) throws {
        let digest = AppThemeFileWriter.digest(item.ownedBytes)
        let path = item.url.path
        if item.before == item.after {
            transaction.retainedOutputs.formUnion(item.referencedOutputs)
            if state.owned[path] != digest || state.pending[path] != nil {
                state.owned[path] = digest
                state.pending[path] = nil
                try store.save(state)
            }
            return
        }
        let previous = state.owned[path]
        let previousPending = state.pending[path]
        let backup = try item.before.flatMap { before in
            Self.isReviewed(item, job) ? try store.backup(before, of: item.url, date: now()) : nil
        }
        state.pending[path] = digest
        if target.reload != nil { state.reloadPending.insert(target.id) }
        try store.save(state)
        do {
            try replace(item.url, with: item.after, expecting: item.before, display: item.display) {
                job.enabled.contains(target)
            }
        } catch {
            if let backup { try? FileManager.default.removeItem(at: backup) }
            state.pending[path] = previousPending
            if !AppThemeEngineError.preservedCopies(from: error).isEmpty {
                transaction.retainedOutputs.formUnion(item.referencedOutputs)
            }
            try? store.save(state)
            throw error
        }
        if let backup { transaction.backups.append(backup) }
        transaction.replaced.append(Replaced(item: item, owned: previous, pending: previousPending))
        state.owned[path] = digest
        state.pending[path] = nil
        try store.save(state)
    }

    private func rollback(
        _ transaction: Transaction, state: inout AppThemeState
    ) -> [AppThemeEngineError.RecoveryCopy] {
        var copies: [AppThemeEngineError.RecoveryCopy] = []
        var retained = transaction.retainedOutputs
        for previous in transaction.replaced.reversed() {
            if retained.contains(previous.item.outputPath) {
                retained.formUnion(previous.item.referencedOutputs)
                continue
            }
            do { try restore(previous, state: &state) }
            catch {
                copies += AppThemeEngineError.preservedCopies(from: error)
                // A selection that could not be restored may still refer to the new palette file.
                retained.formUnion(previous.item.referencedOutputs)
            }
        }
        return copies
    }

    private func restore(_ previous: Replaced, state: inout AppThemeState) throws {
        let item = previous.item
        try restore(item.url, display: item.display, to: item.before, from: item.after)
        state.owned[item.url.path] = previous.owned
        state.pending[item.url.path] = previous.pending
    }
}
