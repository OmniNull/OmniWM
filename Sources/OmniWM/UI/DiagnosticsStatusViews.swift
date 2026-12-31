// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

enum DiagnosticsActionStatus: Equatable {
    case idle
    case success(String)
    case failure(String)
}

func diagnosticsRecordingStartStatus(for outcome: TraceCaptureOutcome) -> DiagnosticsActionStatus {
    switch outcome {
    case .started:
        .success("Recording started")
    case .noChange:
        .failure("A recording is already running")
    case .stopped:
        .failure("Unexpected recording state")
    case let .writeFailed(reason):
        .failure(reason)
    }
}

func privateAPIProbePresentationStatus(for report: PrivateAPIProbeReport) -> DiagnosticsActionStatus {
    let failures = report.selfTests.filter { $0.outcome == .failed }.count
    let checks = "\(report.selfTests.count) checks, \(failures) failures"
    guard let foreign = report.foreign else {
        return .failure(
            failures == 0
                ? "Inconclusive: \(checks) · no unmanaged foreign window probed"
                : "\(checks) · no unmanaged foreign window probed"
        )
    }
    let moved = foreign.skylightMoved ? "yes" : "no"
    let restored = foreign.restored ? "yes" : "no"
    let foreignResult = "foreign transaction move=\(moved), restored=\(restored)"
    guard failures == 0 else {
        return .failure("\(checks) · \(foreignResult)")
    }
    switch foreign.outcome {
    case .works where foreign.skylightMoved && foreign.restored:
        return .success("\(checks) · \(foreignResult)")
    case .inconclusive:
        return .failure("Inconclusive: \(checks) · \(foreignResult)")
    case .works,
         .failed:
        return .failure("\(checks) · \(foreignResult)")
    }
}

struct DiagnosticsIssueRow: View {
    let issue: DiagnosticsIssue
    let retryInputTaps: () -> Void

    var body: some View {
        let isCritical = issue.severity == .critical
        VStack(alignment: .leading, spacing: 6) {
            Label(
                issue.localizedTitle,
                systemImage: isCritical ? "xmark.octagon.fill" : "exclamationmark.triangle.fill"
            )
            .fontWeight(.semibold)
            .foregroundStyle(isCritical ? .red : .orange)
            Text(issue.localizedMessage).font(.callout)
            SettingsCaption(issue.localizedRemediation)
            HStack {
                if case .inputTapUnavailable = issue.kind { Button("Try Again", action: retryInputTaps) }
                if let url = issue.systemSettingsURLString.flatMap(URL.init(string:)) {
                    Button("Open System Settings") { NSWorkspace.shared.open(url) }
                }
                if issue.revealsConfigFolder { Button("Show Folder", action: revealConfigFolder) }
            }
        }
    }

    private func revealConfigFolder() {
        let directory = SettingsFilePersistence.defaultDirectoryURL
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(directory)
    }
}

struct SavedDiagnosticRow: View {
    let file: DiagnosticsFile
    let copyFile: (URL) -> Void

    var body: some View {
        let size = ByteCountFormatter.string(fromByteCount: file.sizeBytes, countStyle: .file)
        SettingsFactRow(
            title: title, detail: "\(file.modified.formatted(date: .abbreviated, time: .shortened)) · \(size)"
        ) {
            Menu("Copy File") {
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(file.url.path, forType: .string)
                }
            } primaryAction: {
                copyFile(file.url)
            }
            .fixedSize()
            Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
        }
        .help(file.name)
    }

    private var title: String {
        let name = file.name
        if name.hasPrefix("omniwm-trace-") {
            return name.hasSuffix(".partial.log") ? "Recording, not finished" : "Recording"
        }
        if name.hasPrefix("omniwm-performance-") { return "Performance" }
        if name.hasPrefix("omniwm-crash-") { return "Crash" }
        if name.hasPrefix("omniwm-diagnostics-") { return "Report" }
        return name
    }
}

struct DiagnosticsStatusLabel: View {
    let status: DiagnosticsActionStatus

    @ViewBuilder
    var body: some View {
        switch status {
        case .idle:
            EmptyView()
        case let .success(message):
            Label(message, systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case let .failure(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }
}

struct DiagnosticsRecordingProgress: View {
    let startedAt: Date?

    @ViewBuilder
    var body: some View {
        if let startedAt {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let elapsed = elapsed(since: startedAt, now: context.date)
                HStack(spacing: 8) {
                    Image(systemName: "record.circle")
                        .foregroundStyle(.red)
                    Text("Recording \(elapsed)")
                        .font(.callout.monospacedDigit())
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Recording in progress")
                .accessibilityValue(elapsed)
            }
        }
    }

    private func elapsed(since start: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
