// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMScriptHost

private struct ShellWidgetFlexCommandStage {
    let package: Unmanaged<ShellWidgetPackage>
    var command: ShellWidgetFlexCommand?

    static let stage: @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<UInt8>?, Int
    ) -> omni_flex_command_staging_result = { context, bytes, count in
        guard let context, let bytes else { return OMNI_FLEX_COMMAND_FULL }
        let stage = context.assumingMemoryBound(to: Self.self)
        guard stage.pointee.command == nil else { return OMNI_FLEX_COMMAND_DUPLICATE }
        let package = stage.pointee.package.takeUnretainedValue()
        guard package.outbox.canStageFlexCommand(name: package.name, generation: package.generation) else {
            return OMNI_FLEX_COMMAND_FULL
        }
        stage.pointee.command = ShellWidgetFlexCommand(
            name: String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)
        )
        return OMNI_FLEX_COMMAND_STAGED
    }
}

extension ShellWidgetPackage {
    func invokeFlexClick(
        _ action: UInt32,
        instance: OpaquePointer,
        key: ShellTreeKey,
        event: borrowing ShellEvent,
        bytes: UnsafeBufferPointer<UInt8>
    ) -> omni_status {
        var stage = ShellWidgetFlexCommandStage(package: .passUnretained(self))
        let status = withUnsafeMutablePointer(to: &stage) { stage in
            var sink = omni_flex_command_sink(context: stage, stage: ShellWidgetFlexCommandStage.stage)
            return omni_instance_invoke_click(
                instance, key.view.wire, action, event.sourceID, bytes.baseAddress, bytes.count, Self.handlerBudget,
                &errorBuffer, errorBuffer.count, &sink, event.mouseClick
            )
        }
        if status == OMNI_OK, let command = stage.command.take() {
            let source = ShellWidgetCommandSource(instance: key.instance, view: key.view, surfaceID: event.sourceID)
            outbox.stageFlexCommand(command, source: source, name: name, generation: generation)
        }
        return status
    }
}
