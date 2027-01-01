// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct TroubleshootingSettingsPage: View {
    private static let health = SettingsGroup(
        title: "How it’s doing", icon: "heart.text.square", tint: .mint, otherAnchors: ["Health", "Copy File", "Reveal"]
    )
    private static let problem = SettingsGroup(
        title: "Record a problem", icon: "record.circle", tint: .pink,
        otherAnchors: ["Record a Problem", "Start Recording", "Stop & Save Recording"]
    )
    private static let performance = SettingsGroup(
        title: "Measure performance", icon: "gauge.with.dots.needle.67percent", tint: .orange,
        otherAnchors: ["Measure Performance", "Start Performance Capture", "Stop & Save Performance Capture"]
    )
    private static let files = SettingsGroup(
        title: "Saved files", icon: "doc.text", tint: .blue, otherAnchors: ["Saved Diagnostics"], isTrailing: true
    )
    private static let probe = SettingsGroup(
        title: "Test the macOS functions", icon: "checklist", tint: .purple,
        otherAnchors: ["Private-API Capability", "Run Private-API Probe"], isTrailing: true
    )

    static let groups = [health, problem, performance, files, probe]

    let settings: SettingsStore
    let controller: WMController
    let navigation: SettingsNavigationModel
    @State private var traceStatus: DiagnosticsActionStatus = .idle
    @State private var probeStatus: DiagnosticsActionStatus = .idle
    @State private var isProbing = false
    @State private var savedFiles: [DiagnosticsFile] = []
    @State private var reload = 0

    private var directory: URL {
        OmniWMStoragePaths.live.diagnosticsDirectory
    }

    var body: some View {
        SettingsGroupList(
            groups: Self.groups,
            context: SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo),
            navigation: navigation,
            extra: { group in
                switch group {
                case Self.health: health
                case Self.problem: recording(.problem)
                case Self.performance: recording(.performance)
                case Self.files: files
                default: probe
                }
            },
            after: { _ in EmptyView() }
        )
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .task(id: reload) {
            let directory = directory
            savedFiles = await Task.detached { DiagnosticsFileScanner.scan(directory) }.value
            controller.refreshDiagnosticsIssues()
        }
        .onChange(of: controller.traceCaptureStatus.lastArtifact) { _, artifact in
            guard let artifact else { return }
            NSWorkspace.shared.activateFileViewerSelecting([artifact.url])
            traceStatus = .success("Saved \(artifact.url.lastPathComponent)")
            reload += 1
        }
    }

    @ViewBuilder private var health: some View {
        if let crash = controller.pendingCrashReport {
            Label("OmniWM recovered from a crash", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(crash.reason).font(.callout)
            HStack {
                Button("Copy File") { copy(crash.url) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([crash.url]) }
            }
            Divider()
        }
        let issues = controller.diagnosticsIssues
        if issues.isEmpty {
            Label("All good", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        }
        ForEach(issues) { DiagnosticsIssueRow(issue: $0, retryInputTaps: controller.retryInputTaps) }
    }

    @ViewBuilder private func recording(_ profile: TraceCaptureProfile) -> some View {
        let status = controller.traceCaptureStatus
        let isProblem = profile == .problem
        let isThis = status.profile == profile
        SettingsCaption(
            isProblem
                ? "Start, let the problem happen once, then stop and attach the file to your report. It holds your settings and app names, but no window titles, and slows OmniWM a little."
                : "Counts what OmniWM does and the energy it uses, without details. For the energy macOS spends on windows, use Instruments."
        )
        switch status.phase {
        case .idle:
            Button(isProblem ? "Start Recording" : "Start Measuring") { toggle(.active, profile) }
        case .recording where isThis:
            HStack {
                DiagnosticsRecordingProgress(startedAt: status.startedAt)
                Spacer()
                Button("Stop and Save") { toggle(.inactive, profile) }
            }
        case .starting where isThis,
             .finalizing where isThis:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(status.phase == .starting ? "Starting…" : "Saving…")
            }
        default:
            Text(isProblem ? "Performance is being measured right now." : "A problem is being recorded right now.")
                .foregroundStyle(.secondary)
        }
        if isThis || isProblem { DiagnosticsStatusLabel(status: traceStatus) }
    }

    @ViewBuilder private var files: some View {
        if savedFiles.isEmpty { SettingsCaption("Nothing saved yet.") }
        ForEach(savedFiles.prefix(10)) { SavedDiagnosticRow(file: $0, copyFile: copy) }
        Button("Show Folder") {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            NSWorkspace.shared.open(directory)
        }
    }

    @ViewBuilder private var probe: some View {
        SettingsCaption(
            "Tries every private macOS function OmniWM uses on this Mac. One open window jumps a few pixels and back. The result goes into your next report."
        )
        HStack {
            Button("Run the Test", action: runProbe).disabled(isProbing)
            if isProbing { ProgressView().controlSize(.small) }
        }
        DiagnosticsStatusLabel(status: probeStatus)
    }

    private func toggle(_ state: TraceCaptureDesiredState, _ profile: TraceCaptureProfile) {
        Task {
            let outcome = await controller.toggleTraceCapture(desiredState: state, profile: profile)
            traceStatus = switch outcome {
            case _ where state == .active: diagnosticsRecordingStartStatus(for: outcome)
            case .stopped: .idle
            case let .writeFailed(reason): .failure("Couldn’t save it: \(reason)")
            case .noChange,
                 .started: .failure("Nothing was being recorded")
            }
        }
    }

    private func runProbe() {
        isProbing = true
        Task {
            defer { isProbing = false }
            probeStatus = await privateAPIProbePresentationStatus(for: controller.runPrivateAPIProbe())
        }
    }

    private func copy(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([url as NSURL])
    }
}
