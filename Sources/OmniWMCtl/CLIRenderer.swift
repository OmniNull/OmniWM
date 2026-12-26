// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMIPC

enum CLIOutputDestination: Equatable {
    case standardOutput
    case standardError

    var handle: FileHandle {
        switch self {
        case .standardOutput:
            FileHandle.standardOutput
        case .standardError:
            FileHandle.standardError
        }
    }
}

struct CLIRenderedOutput: Equatable {
    let data: Data
    let destination: CLIOutputDestination
}

enum CLILocalErrorCode: String, Codable, Equatable, Sendable {
    case invalidArguments = "invalid_arguments"
    case transportFailure = "transport_failure"
    case internalError = "internal_error"
}

struct CLILocalFailureEnvelope: Codable, Equatable, Sendable {
    let ok: Bool
    let source: String
    let status: IPCResponseStatus
    let code: CLILocalErrorCode
    let message: String
    let exitCode: Int32

    init(code: CLILocalErrorCode, message: String, exitCode: CLIExitCode) {
        ok = false
        source = "cli"
        status = .error
        self.code = code
        self.message = message
        self.exitCode = exitCode.rawValue
    }
}

enum CLIRenderer {
    static func exitCode(for response: IPCResponse) -> CLIExitCode {
        guard !response.ok else { return .success }

        switch response.code {
        case .internalError:
            return .internalError
        case .disabled,
             .overviewOpen,
             .layoutMismatch,
             .protocolMismatch,
             .unauthorized,
             .staleWindowId,
             .notFound,
             .noChange,
             .windowActionFailed,
             .attachedWindow,
             .windowExternallyClaimed,
             .workspaceAssignmentConflict,
             .workspaceStateConflict,
             .captureStateConflict,
             .staleMark,
             .unknownMark,
             .noFocusedWindow,
             .selfSummon,
             .hiddenWindow,
             .unsupportedLayout,
             .duplicateMark,
             .invalidMark,
             .ineligibleWindow,
             .doesNotFit,
             .staleRevision,
             .wrongWorkspace,
             .membershipMismatch,
             .focusConflict,
             .busy,
             .renderFailed,
             .invalidArguments,
             .invalidRequest,
             .none:
            return .rejected
        }
    }

    static func responseOutput(_ response: IPCResponse, format: CLIOutputFormat) throws -> CLIRenderedOutput {
        if format.prefersJSON {
            return CLIRenderedOutput(
                data: try IPCWire.encodeResponseLine(response, prettyPrinted: format.prettyPrintsJSON),
                destination: .standardOutput
            )
        }

        return CLIRenderedOutput(
            data: Data((formattedResponseText(response, format: format) + "\n").utf8),
            destination: .standardOutput
        )
    }

    static func eventOutput(_ event: IPCEventEnvelope, format: CLIOutputFormat) throws -> CLIRenderedOutput {
        CLIRenderedOutput(
            data: try IPCWire.encodeEventLine(event, prettyPrinted: format.prettyPrintsJSON),
            destination: .standardOutput
        )
    }

    static func parseErrorOutput(_ error: CLIParseError, format: CLIOutputFormat) throws -> CLIRenderedOutput {
        switch error {
        case let .usage(text):
            return try localFailureOutput(
                code: .invalidArguments,
                message: text,
                exitCode: .invalidArguments,
                format: format
            )
        }
    }

    static func transportErrorOutput(_ error: Error, format: CLIOutputFormat) throws -> CLIRenderedOutput {
        try localFailureOutput(
            code: .transportFailure,
            message: "omniwmctl: \(error)",
            exitCode: .transportFailure,
            format: format
        )
    }

    static func internalErrorOutput(_ error: Error, format: CLIOutputFormat) throws -> CLIRenderedOutput {
        try localFailureOutput(
            code: .internalError,
            message: "omniwmctl: \(error)",
            exitCode: .internalError,
            format: format
        )
    }

    static func write(_ output: CLIRenderedOutput) throws {
        try output.destination.handle.write(contentsOf: output.data)
    }

    private static func localFailureOutput(
        code: CLILocalErrorCode,
        message: String,
        exitCode: CLIExitCode,
        format: CLIOutputFormat
    ) throws -> CLIRenderedOutput {
        if format.prefersJSON {
            let envelope = CLILocalFailureEnvelope(code: code, message: message, exitCode: exitCode)
            return CLIRenderedOutput(
                data: try encodeLocalEnvelope(envelope, prettyPrinted: format.prettyPrintsJSON),
                destination: .standardOutput
            )
        }

        let text = message.hasSuffix("\n") ? message : message + "\n"
        return CLIRenderedOutput(data: Data(text.utf8), destination: .standardError)
    }

    private static func formattedResponseText(_ response: IPCResponse, format: CLIOutputFormat) -> String {
        guard response.ok else {
            let status = humanReadableStatus(for: response)
            switch response.result?.payload {
            case let .capture(capture)?:
                return "\(status)\n\(CLIDiagnosticsRenderer.formattedCapture(capture, format: format))"
            case let .windowGather(gather)?:
                return "\(status)\n\(formattedWindowGather(gather, format: format))"
            case let .shellRender(render)?:
                return "\(status)\n\(formattedShellRender(render))"
            default:
                return status
            }
        }
        guard let result = response.result else { return humanReadableStatus(for: response) }
        return formattedPayload(result.payload, format: format)
    }

    private static func formattedPayload(_ payload: IPCResult.Payload, format: CLIOutputFormat) -> String {
        switch payload {
        case let .pong(pong): pong.message
        case let .version(version): humanReadableVersion(version)
        case let .workspaceBar(payload): "workspace-bar monitors: \(payload.monitors.count)"
        case let .activeWorkspace(payload): CLIStateRenderer.formattedActiveWorkspace(payload, format: format)
        case let .focusedMonitor(payload): CLIStateRenderer.formattedFocusedMonitor(payload, format: format)
        case let .apps(payload): CLIStateRenderer.formatAppSummary(payload.apps, format: format)
        case let .focusedWindow(payload): CLIStateRenderer.formattedFocusedWindow(payload, format: format)
        case let .windows(payload): CLIStateRenderer.formattedWindows(payload, format: format)
        case let .workspaces(payload): CLIStateRenderer.formattedWorkspaces(payload, format: format)
        case let .displays(payload): CLIStateRenderer.formattedDisplays(payload, format: format)
        case let .rules(payload): CLIStateRenderer.formattedRules(payload, format: format)
        case let .ruleActions(payload): formattedRuleActions(payload, format: format)
        case let .queries(payload): formattedQueries(payload, format: format)
        case let .commands(payload): formattedCommands(payload, format: format)
        case let .subscriptions(payload): formattedSubscriptions(payload, format: format)
        case let .capabilities(payload): formattedCapabilities(payload, format: format)
        case let .capture(payload): CLIDiagnosticsRenderer.formattedCapture(payload, format: format)
        case let .subscribed(payload): "subscribed: \(payload.channels.map(\.rawValue).joined(separator: ", "))"
        case let .metrics(payload): CLIDiagnosticsRenderer.formattedMetrics(payload, format: format)
        case let .windowMarks(payload): formattedWindowMarks(payload, format: format)
        case let .windowGather(payload): formattedWindowGather(payload, format: format)
        case let .shellWidgets(payload): formattedShellWidgets(payload, format: format)
        case let .shellRender(payload): formattedShellRender(payload)
        case let .dwindleTree(payload): formattedDwindleTree(payload, format: format)
        case let .inactiveDimming(payload): CLIStateRenderer.formattedInactiveDimming(payload, format: format)
        case let .externalClaims(payload): CLIStateRenderer.formattedExternalClaims(payload, format: format)
        }
    }

    private static func humanReadableStatus(for response: IPCResponse) -> String {
        if response.ok {
            return response.status.rawValue
        }

        if response.code == .protocolMismatch,
           let result = response.result,
           case let .version(version) = result.payload
        {
            return "error: protocol_mismatch (server protocol \(version.protocolVersion), app \(version.appVersion ?? "unknown"))"
        }

        if let code = response.code {
            return "\(response.status.rawValue): \(code.rawValue)"
        }

        return response.status.rawValue
    }

    private static func humanReadableVersion(_ version: IPCVersionResult) -> String {
        let detail = [
            "protocol \(version.protocolVersion)",
            version.gitHash.map { "build \($0)" },
            version.buildConfiguration,
            version.executableSHA256.map { "sha256 \($0.prefix(12))" }
        ].compactMap(\.self).joined(separator: ", ")
        if let appVersion = version.appVersion {
            return "\(appVersion) (\(detail))"
        }
        return detail
    }
}

extension CLIRenderer {
    private static func formattedQueries(_ payload: IPCQueriesQueryResult, format: CLIOutputFormat) -> String {
        let rows = payload.queries.map { query in
            [
                query.name.rawValue,
                query.summary,
                dashIfEmpty(query.selectors.map(\.name.flag).joined(separator: ", ")),
                dashIfEmpty(query.fields.joined(separator: ", "))
            ]
        }

        return CLITableRenderer.formatRows(
            headers: ["NAME", "SUMMARY", "SELECTORS", "FIELDS"],
            rows: rows,
            format: format
        )
    }

    private static func formattedRuleActions(
        _ payload: IPCRuleActionsQueryResult,
        format: CLIOutputFormat
    ) -> String {
        let rows = payload.ruleActions.map { descriptor in
            [
                descriptor.path,
                descriptor.summary,
                dashIfEmpty(descriptor.arguments.joined(separator: ", ")),
                dashIfEmpty(
                    descriptor.options.map { option in
                        if let valuePlaceholder = option.valuePlaceholder {
                            return "\(option.flag) \(valuePlaceholder)"
                        }
                        return option.flag
                    }
                    .joined(separator: ", ")
                )
            ]
        }

        return CLITableRenderer.formatRows(
            headers: ["PATH", "SUMMARY", "ARGUMENTS", "OPTIONS"],
            rows: rows,
            format: format
        )
    }

    private static func formattedCommands(_ payload: IPCCommandsQueryResult, format: CLIOutputFormat) -> String {
        let commandRows = payload.commands.map {
            [$0.path, $0.summary, $0.layoutCompatibility.rawValue]
        }
        let workspaceRows = payload.workspaceActions.map { [$0.path, $0.summary, "workspace"] }
        let windowRows = payload.windowActions.map { [$0.path, $0.summary, "window"] }
        let windowMarkRows = payload.windowMarkActions.map { [$0.path, $0.summary, "window-mark"] }
        let windowGatherRows = payload.windowGatherActions.map { [$0.path, $0.summary, "window-gather"] }
        let dwindleRows = payload.dwindleActions.map { [$0.path, $0.summary, "dwindle"] }
        let shellRows = payload.shellActions.map { [$0.path, $0.summary, "shell"] }

        return CLITableRenderer.formatRows(
            headers: ["PATH", "SUMMARY", "SURFACE"],
            rows: commandRows + workspaceRows + windowRows + windowMarkRows + windowGatherRows + dwindleRows +
                shellRows,
            format: format
        )
    }

    private static func formattedSubscriptions(
        _ payload: IPCSubscriptionsQueryResult,
        format: CLIOutputFormat
    ) -> String {
        let rows = payload.subscriptions.map { subscription in
            [subscription.channel.rawValue, subscription.resultKind.rawValue, subscription.summary]
        }
        return CLITableRenderer.formatRows(headers: ["CHANNEL", "RESULT", "SUMMARY"], rows: rows, format: format)
    }

    private static func formattedCapabilities(
        _ payload: IPCCapabilitiesQueryResult,
        format: CLIOutputFormat
    ) -> String {
        let rows = [
            ["protocol-version", String(payload.protocolVersion)],
            ["app-version", payload.appVersion ?? "-"],
            ["authorization-required", payload.authorizationRequired ? "true" : "false"],
            ["window-id-scope", payload.windowIdScope],
            ["queries", String(payload.queries.count)],
            ["commands", String(payload.commands.count)],
            ["rule-actions", String(payload.ruleActions.count)],
            ["capture-actions", String(payload.captureActions.count)],
            ["workspace-actions", String(payload.workspaceActions.count)],
            ["window-actions", String(payload.windowActions.count)],
            ["window-mark-actions", String(payload.windowMarkActions.count)],
            ["window-gather-actions", String(payload.windowGatherActions.count)],
            ["dwindle-actions", String(payload.dwindleActions.count)],
            ["shell-actions", String(payload.shellActions.count)],
            ["subscriptions", String(payload.subscriptions.count)]
        ]

        return CLITableRenderer.formatRows(headers: ["CAPABILITY", "VALUE"], rows: rows, format: format)
    }

    private static func formattedWindowMarks(
        _ payload: IPCWindowMarksResult,
        format: CLIOutputFormat
    ) -> String {
        let rows = payload.marks.map { mark in
            [
                mark.name,
                dashIfEmpty(mark.id),
                mark.workspace.displayName,
                mark.app.name,
                dashIfEmpty(mark.title ?? "")
            ]
        }
        return CLITableRenderer.formatRows(
            headers: ["MARK", "ID", "WORKSPACE", "APP", "TITLE"],
            rows: rows,
            format: format
        )
    }

    private static func formattedWindowGather(
        _ payload: IPCWindowGatherResult,
        format: CLIOutputFormat
    ) -> String {
        let table = CLITableRenderer.formatRows(
            headers: ["ID", "STATUS", "REASON"],
            rows: payload.windows.map { [$0.windowId, $0.status.rawValue, $0.reason?.rawValue ?? "-"] },
            format: format
        )
        guard format == .table || format == .text else { return table }
        let destination = payload.workspace.map { " on \($0.displayName)" } ?? ""
        let reason = payload.reason.map { ": \($0.rawValue)" } ?? ""
        return "\(payload.outcome.rawValue)\(destination)\(reason)\n\(table)"
    }

    private static func formattedShellWidgets(
        _ payload: IPCShellWidgetsQueryResult,
        format: CLIOutputFormat
    ) -> String {
        let table = CLITableRenderer.formatRows(
            headers: ["WIDGET", "STATE", "PLACEMENTS", "SOURCE", "ERROR"],
            rows: payload.widgets.map { widget in
                [
                    widget.name,
                    widget.state,
                    dashIfEmpty(widget.placements.joined(separator: ", ")),
                    widget.source,
                    dashIfEmpty(widget.error ?? "")
                ]
            },
            format: format
        )
        let problems = payload.problems + payload.widgets.flatMap { widget in
            widget.problems.map { "\(widget.name): \($0)" }
        }
        guard format == .table || format == .text, !problems.isEmpty else { return table }
        return ([table, "", "Problems:"] + problems.map { "  \($0)" }).joined(separator: "\n")
    }

    private static func formattedShellRender(_ payload: IPCShellRenderResult) -> String {
        let size = payload.pixels.map { "\(CLIStateRenderer.sizeDescription($0)) pixels" }
        return ([payload.error, size].compactMap(\.self) + payload.problems)
            .map(CLITableRenderer.sanitizedCell)
            .joined(separator: "\n")
    }

    private static func formattedDwindleTree(
        _ payload: IPCDwindleTreeQueryResult,
        format: CLIOutputFormat
    ) -> String {
        guard let tree = payload.tree else {
            return payload.tooLarge ? "dwindle tree too large" : "no dwindle tree"
        }
        let table = CLITableRenderer.formatRows(
            headers: ["KIND", "ORIENTATION", "RATIO", "ACTIVE", "MEMBERS"],
            rows: tree.nodes.map { node in
                [
                    node.kind.rawValue,
                    node.orientation?.rawValue ?? "-",
                    node.ratio.map { String(format: "%.2f", $0) } ?? "-",
                    node.active.map(String.init) ?? "-",
                    dashIfEmpty(node.members?.joined(separator: ", ") ?? "")
                ]
            },
            format: format
        )
        guard format == .table || format == .text else { return table }
        let preselect = tree.preselect.map { ", preselect \($0.rawValue)" } ?? ""
        let workspace = payload.workspace?.displayName ?? tree.workspaceId
        return "\(workspace): revision \(tree.revision)\(preselect)\n\(table)"
    }

    private static func dashIfEmpty(_ value: String) -> String {
        value.isEmpty ? "-" : value
    }

    private static func encodeLocalEnvelope(_ envelope: CLILocalFailureEnvelope, prettyPrinted: Bool) throws -> Data {
        var data = try IPCWire.makeEncoder(prettyPrinted: prettyPrinted).encode(envelope)
        data.append(0x0A)
        return data
    }
}
