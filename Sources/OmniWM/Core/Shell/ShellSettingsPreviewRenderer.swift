// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost

actor ShellSettingsPreviewRenderer {
    struct Tree: Sendable {
        let name: String
        let wire: [UInt8]
        let strings: [UInt8]
        let stringCount: Int
        let directories: [URL]
        let packages: [String: URL]
        let problems: [String]
    }

    enum Panel: Equatable, Sendable {
        case available
        case missing
        case failed(String)
    }

    static let shared = ShellSettingsPreviewRenderer()
    private let queue = DispatchSerialQueue(label: "com.barut.OmniWM.settings.preview", qos: .userInitiated)

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    func render(
        inputs: [ShellWidgetSourceLoader.Input],
        values: [String: [UInt8]],
        settings: [String: [UInt8]],
        expanded: Bool?,
        popout: Bool = false,
        renderBudget: UInt64 = ShellWidgetPackage.renderBudget
    ) throws -> [Tree] {
        let view = popout ? OMNI_VIEW_POPOUT : OMNI_VIEW_BAR
        var fontSets: [[URL]: ShellFontSet] = [:]
        return try inputs.compactMap { input in
            try Task.checkCancellation()
            if popout, input.isBarComponent { return nil }
            let source = try ShellWidgetSourceLoader.build(input)
            let fonts = fontSets[source.fontFolders] ?? ShellFontLibrary.shared.fonts(in: source.fontFolders)
            fontSets[source.fontFolders] = fonts
            guard let vm = ShellVM.make(
                memoryLimit: ShellWidgetPackage.memoryLimit, fonts: fonts
            ) else {
                throw ShellScriptFailure(kind: .memory, message: "The preview could not create a script VM.")
            }
            defer { _ = omni_vm_destroy(vm) }
            var error = [CChar](repeating: 0, count: 512)
            func check(_ status: omni_status) throws {
                try Self.check(status, error: error)
            }
            try load(source, into: vm, expanded: expanded, error: &error)
            if popout, omni_vm_global_function(vm, "popout") != OMNI_OK { return nil }
            guard let instance = omni_instance_create(vm) else {
                throw ShellScriptFailure(kind: .memory, message: "The preview could not create a widget instance.")
            }
            defer { omni_instance_destroy(instance) }
            for key in ShellDataKey.allCases where key != .components {
                let bytes = values[key.rawValue] ?? [UInt8(OMNI_VALUE_NIL.rawValue)]
                try check(bytes.withUnsafeBufferPointer {
                    omni_instance_set_value(instance, key.rawValue, $0.baseAddress, $0.count)
                })
            }
            let bytes = settings[input.name] ?? [UInt8(OMNI_VALUE_NIL.rawValue)]
            try check(bytes.withUnsafeBufferPointer {
                omni_instance_set_value(instance, "settings", $0.baseAddress, $0.count)
            })
            let startProblems = Self.announceReload(to: instance, in: vm)
            var stats = omni_render_stats()
            try check(omni_instance_render(instance, view, renderBudget, &stats, &error, error.count))
            try Task.checkCancellation()
            return try tree(
                from: instance, input: input, source: source, view: view,
                problems: startProblems + ShellVM.problems(in: vm) + Self.messages(of: instance)
                    + [Self.text(error)].filter { !$0.isEmpty }
            )
        }
    }

    func panels(_ inputs: [ShellWidgetSourceLoader.Input]) throws -> [String: Panel] {
        var panels: [String: Panel] = [:]
        for input in inputs {
            try Task.checkCancellation()
            do {
                let source = try ShellWidgetSourceLoader.build(input)
                guard let vm = ShellVM.make(memoryLimit: ShellWidgetPackage.memoryLimit) else {
                    throw ShellScriptFailure(kind: .memory, message: "The preview could not create a script VM.")
                }
                defer { _ = omni_vm_destroy(vm) }
                var error = [CChar](repeating: 0, count: 512)
                try load(source, into: vm, expanded: nil, error: &error)
                panels[input.name] = omni_vm_global_function(vm, "popout") == OMNI_OK ? .available : .missing
            } catch let error as CancellationError {
                throw error
            } catch {
                panels[input.name] = .failed((error as? ShellScriptFailure)?.message ?? error.localizedDescription)
            }
        }
        return panels
    }

    private static func announceReload(to instance: OpaquePointer, in vm: OpaquePointer) -> [String] {
        guard omni_vm_global_function(vm, "trigger") == OMNI_OK else { return [] }
        var error = [CChar](repeating: 0, count: 512)
        let event = ShellVM.triggerEvent("reloaded", value: nil, source: "host")
        let status = event.withUnsafeBufferPointer {
            omni_instance_trigger(
                instance, $0.baseAddress, $0.count, ShellWidgetPackage.handlerBudget, &error, error.count
            )
        }
        return status == OMNI_OK ? [] : [text(error)]
    }

    private static func check(_ status: omni_status, error: [CChar]) throws {
        guard status == OMNI_OK else {
            throw ShellScriptFailure(status: status, message: text(error))
        }
    }

    private static func text(_ error: [CChar]) -> String {
        String(decoding: error.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func messages(of instance: OpaquePointer) -> [String] {
        (0 ..< omni_instance_message_count(instance, OMNI_MESSAGE_LOG)).map { index in
            var length = 0
            let text = omni_instance_message(instance, OMNI_MESSAGE_LOG, index, &length)
            return String(decoding: UnsafeRawBufferPointer(start: text, count: length), as: UTF8.self)
        }
    }

    private static let componentErrorLog = """

    local componentRender = render
    if componentRender then
        function render(ctx)
            for _, component in ctx.data.components do
                if component.error then omniwm.log(component.error) end
            end
            return componentRender(ctx)
        end
    end

    """

    private func load(
        _ source: ShellWidgetSource, into vm: OpaquePointer, expanded: Bool?, error: inout [CChar]
    ) throws {
        func check(_ status: omni_status) throws {
            try Self.check(status, error: error)
        }
        try check(omni_vm_set_module_limit(vm, source.moduleLimit))
        for module in source.modules {
            try check(omni_vm_add_module(
                vm, module.path, module.path.utf8.count, module.source, module.source.utf8.count
            ))
        }
        var main = source.main
        var additions = source.components.isEmpty ? "" : Self.componentErrorLog
        if let expanded {
            additions += "\nlocal previewRender = render\nfunction render(ctx)\nctx.state.expanded = \(expanded)\nreturn previewRender(ctx)\nend\n"
        }
        if !additions.isEmpty { main = "local function main(...) \(main)\nend\nmain(...)\n\(additions)" }
        try check(omni_vm_load(
            vm, source.chunk, main, main.utf8.count, ShellWidgetPackage.loadBudget, &error, error.count
        ))
        guard omni_vm_global_function(vm, "render") == OMNI_OK else {
            throw ShellScriptFailure(kind: .compile, message: "the widget does not define a render function")
        }
        if source.isIslandRoot || !source.components.isEmpty {
            let bytes = ShellComponentCatalog.configurationBytes(
                instances: source.components, descriptors: source.componentDescriptors
            )
            try check(bytes.withUnsafeBufferPointer {
                omni_vm_configure_components(
                    vm,
                    $0.baseAddress,
                    $0.count,
                    ShellWidgetPackage.loadBudget,
                    &error,
                    error.count
                )
            })
        }
    }

    private func tree(
        from instance: OpaquePointer, input: ShellWidgetSourceLoader.Input, source: ShellWidgetSource,
        view: omni_view, problems: [String]
    ) throws -> Tree? {
        var count = 0
        guard let wire = omni_instance_output(instance, view, &count), count > 0 else {
            if view == OMNI_VIEW_POPOUT { return nil }
            throw ShellScriptFailure(kind: .runtime, message: "\(input.name) did not produce a preview.")
        }
        let output = UnsafeRawBufferPointer(start: wire, count: count)
        guard count >= MemoryLayout<omni_wire_header>.stride else {
            throw ShellScriptFailure(kind: .runtime, message: "\(input.name) produced an invalid preview.")
        }
        let header = output.loadUnaligned(as: omni_wire_header.self)
        let nodeBytes = MemoryLayout<omni_wire_header>.stride
            + Int(header.node_count) * MemoryLayout<omni_wire_node>.stride
        guard header.magic == OMNI_WIRE_MAGIC, nodeBytes <= count else {
            throw ShellScriptFailure(kind: .runtime, message: "\(input.name) produced an invalid preview.")
        }
        return Tree(
            name: input.name, wire: Array(output[0 ..< nodeBytes]),
            strings: Array(output[nodeBytes...]), stringCount: Int(header.string_count),
            directories: [input.sourceURL.deletingLastPathComponent()] + input.directories,
            packages: source.assetPackages, problems: problems
        )
    }
}
