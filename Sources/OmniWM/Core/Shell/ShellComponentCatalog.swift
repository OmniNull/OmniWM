// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum ShellComponentValue: Equatable, Sendable {
    case bool(Bool)
    case number(Double)
    case string(String)
    case strings([String])

    init?(_ node: SettingsLuauValue) {
        switch node {
        case let .boolean(value): self = .bool(value)
        case let .integer(value): self = .number(Double(value))
        case let .number(value) where value.isFinite: self = .number(value)
        case let .string(value): self = .string(value)
        case .record,
             .list:
            guard let values = node.shellArray else { return nil }
            let strings = values.compactMap { value -> String? in
                guard case let .string(string) = value else { return nil }
                return string
            }
            guard strings.count == values.count else { return nil }
            self = .strings(strings)
        default: return nil
        }
    }

    func write(to writer: inout ShellValueWriter) {
        switch self {
        case let .bool(value): writer.bool(value)
        case let .number(value): writer.number(value)
        case let .string(value): writer.string(value)
        case let .strings(values):
            writer.array(values.count)
            for value in values { writer.string(value) }
        }
    }

    var node: SettingsLuauValue {
        switch self {
        case let .bool(value): .boolean(value)
        case let .number(value): .number(value)
        case let .string(value): .string(value)
        case let .strings(values): .list(values.map(SettingsLuauValue.string))
        }
    }
}

struct ShellComponentCapabilities: Equatable, Sendable {
    var commands: [String] = []
    var network: [String] = []
    var files = false
    var clipboard = false
    var provider = false
    var purpose: String?
}

struct ShellComponentInstance: Equatable, Sendable {
    let id: String
    let widget: String
    var enabled = true
    var options: [String: ShellComponentValue] = [:]
    var capabilities: ShellComponentCapabilities?
}

struct ShellComponentOption: Equatable, Sendable {
    static let listLimit = 256

    enum Kind: String, Sendable {
        case boolean
        case number
        case string
        case choice
        case strings
    }

    let kind: Kind
    var title: String
    var defaultValue: ShellComponentValue?
    var minimum: Double?
    var maximum: Double?
    var step: Double?
    var maxLength = 4096
    var choices: [String] = []

    static func title(for key: String) -> String {
        var words = [""]
        var wasLowercase = false
        for letter in key {
            let isGap = letter == "-" || letter == "_"
            if isGap || letter.isUppercase && wasLowercase { words.append("") }
            if !isGap { words[words.count - 1].append(letter) }
            wasLowercase = letter.isLowercase
        }
        let text = words.map { $0.count > 1 && $0 == $0.uppercased() ? $0 : $0.lowercased() }.joined(separator: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    func accepts(_ value: ShellComponentValue) -> Bool {
        switch (kind, value) {
        case (.boolean, .bool): true
        case let (.number, .number(number)):
            number.isFinite && minimum.map { number >= $0 } != false
                && maximum.map { number <= $0 } != false
                && step.map { step in
                    let count = (number - (minimum ?? 0)) / step
                    return abs(count - count.rounded()) <= max(1, abs(count)) * 1e-9
                } != false
        case let (.string, .string(string)): string.count <= maxLength
        case let (.choice, .string(string)): choices.contains(string)
        case let (.strings, .strings(strings)):
            strings.count <= Self.listLimit && strings.allSatisfy { $0.count <= maxLength }
        default: false
        }
    }
}

struct ShellComponentDescriptor: Equatable, Sendable {
    let widget: String
    let title: String
    let icon: String
    let views: [String]
    let uses: [String]
    let options: [String: ShellComponentOption]
    let capabilities: ShellComponentCapabilities
    let providerCommand: [String]?
    let folder: URL
    let principal: ShellWidgetPrincipal
    var consent: ShellConsentIdentity?
    var networkSubject: ShellNetworkSubject?
    var providerApprovalKey: ShellProviderApproval.Key?
    var providerLaunchGeneration: ShellProviderLaunchGate.Generation?
    var window: ShellAppWindowDeclaration?

    var effectiveNetworkSubject: ShellNetworkSubject {
        networkSubject ?? .saved(principal)
    }

    init(
        widget: String, title: String, icon: String, views: [String], uses: [String],
        options: [String: ShellComponentOption], capabilities: ShellComponentCapabilities,
        providerCommand: [String]?, folder: URL, window: ShellAppWindowDeclaration? = nil
    ) {
        self.widget = widget
        self.title = title
        self.icon = icon
        self.views = views
        self.uses = uses
        self.options = options
        self.capabilities = capabilities
        self.providerCommand = providerCommand
        self.folder = folder
        self.window = window
        let principal = ShellWidgetPrincipal(role: .component, name: widget, folder: folder)
        self.principal = principal
        providerApprovalKey = providerCommand.map { .init(principal: principal, command: $0) }
    }

    mutating func bindProviderApproval(
        subject: ShellNetworkSubject, receipt: ShellStyleInstaller.Receipt?, package: URL?
    ) {
        guard let providerCommand else { return }
        providerApprovalKey = .init(
            subject: subject, command: providerCommand, version: receipt?.version, payload: receipt?.payload
        )
        providerLaunchGeneration = package.map { ShellProviderLaunchGate.generation(for: $0) }
    }

    func validate(_ instance: ShellComponentInstance) throws -> ShellComponentInstance {
        var result = instance
        for (key, value) in instance.options {
            guard let option = options[key], option.accepts(value) else {
                throw ShellComponentCatalog.Failure("\(instance.id): invalid option \(key) for \(widget)")
            }
        }
        for (key, option) in options where result.options[key] == nil {
            result.options[key] = option.defaultValue
        }
        return result
    }
}

enum ShellComponentCatalog {
    static let manifestName = "component.manifest.luau"
    static let sourceName = "component.luau"
    static let rootModuleLimit = 512
    static let instanceLimit = 64
    static let purposeLimit = 300
    static let reservedOptions: Set<String> = [
        "id", "widget", "enabled", "capabilities", "commands", "network", "files", "clipboard"
    ]

    struct Failure: Error, LocalizedError {
        let message: String
        init(_ message: String) {
            self.message = message
        }

        var errorDescription: String? {
            message
        }
    }

    struct Resolution {
        let instances: [ShellComponentInstance]
        let descriptors: [ShellComponentDescriptor]
    }

    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 128 && !name.hasPrefix(".")
            && !name.contains("/") && !name.contains("\\") && !name.contains(":")
            && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    static func instances(in node: SettingsLuauValue?) throws -> [ShellComponentInstance] {
        guard let node else { return [] }
        guard let values = node.shellArray, values.count <= instanceLimit else {
            throw Failure("island.components must be a list of at most \(instanceLimit) instances")
        }
        var seen: Set<String> = []
        return try values.enumerated().map { index, value in
            guard case let .record(table) = value,
                  case let .string(id)? = table["id"], validName(id), seen.insert(id).inserted,
                  case let .string(widget)? = table["widget"], validName(widget)
            else { throw Failure("island.components[\(index + 1)] needs a unique id and a widget name") }
            var instance = ShellComponentInstance(id: id, widget: widget)
            for key in ["enabled"] where table[key] != nil {
                guard case let .boolean(flag)? = table[key] else {
                    throw Failure("island.components[\(index + 1)].\(key) must be boolean")
                }
                instance.enabled = flag
            }
            if let capabilities = table["capabilities"] {
                instance.capabilities = try parseCapabilities(capabilities, place: id)
            }
            for (key, node) in table where !["id", "widget", "enabled", "capabilities"].contains(key) {
                guard !reservedOptions.contains(key), let value = ShellComponentValue(node) else {
                    let path = SettingsLuauValue.fieldPath(key, in: "island.components[\(index + 1)]")
                    throw Failure("\(path) is an invalid option for \(id)")
                }
                instance.options[key] = value
            }
            return instance
        }
    }

    static func load(_ widget: String, directories: [URL]) throws -> ShellComponentDescriptor {
        guard validName(widget), let folder = directories.lazy.map({
            $0.appendingPathComponent("widgets/\(widget)", isDirectory: true)
        }).first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent(manifestName).path) })
        else { throw Failure("No component named \(widget) is installed") }
        return try load(widget, folder: folder)
    }

    static func resolve(_ instances: [ShellComponentInstance], directories: [URL]) throws -> Resolution {
        var descriptors: [String: ShellComponentDescriptor] = [:]
        var ordered: [ShellComponentDescriptor] = []
        var visiting: Set<String> = []
        func visit(_ widget: String) throws {
            guard descriptors[widget] == nil else { return }
            guard descriptors.count + visiting.count < rootModuleLimit else {
                throw Failure("Component dependencies exceed the \(rootModuleLimit)-module limit")
            }
            guard visiting.insert(widget).inserted else { throw Failure("Component dependency cycle at \(widget)") }
            let descriptor = try load(widget, directories: directories)
            for dependency in descriptor.uses { try visit(dependency) }
            visiting.remove(widget)
            descriptors[widget] = descriptor
            ordered.append(descriptor)
        }
        for instance in instances { try visit(instance.widget) }
        let validated = try instances.map { instance in
            guard let descriptor = descriptors[instance.widget]
            else { throw Failure("Missing component \(instance.widget)") }
            return try descriptor.validate(instance)
        }
        return Resolution(instances: validated, descriptors: ordered)
    }

    static func configurationBytes(
        instances: [ShellComponentInstance],
        descriptors: [ShellComponentDescriptor],
        permissions: ShellNetworkPermissions = ShellNetworkPermissions()
    ) -> [UInt8] {
        let descriptors = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.widget, $0) })
        var writer = ShellValueWriter()
        writer.array(instances.count)
        for instance in instances {
            writer.map(7)
            writer.key("id")
            writer.string(instance.id)
            writer.key("widget")
            writer.string(instance.widget)
            writer.key("title")
            writer.string(descriptors[instance.widget]?.title ?? instance.widget)
            writer.key("enabled")
            writer.bool(instance.enabled)
            let descriptor = descriptors[instance.widget]
            let declared = descriptor?.authorizesProvider(instance) == true
            writer.key("providerDeclared")
            writer.bool(declared)
            writer.key("provider")
            writer.bool(declared && descriptor?.providerApprovalKey.flatMap {
                permissions.approvedDigest(for: $0)
            } != nil)
            writer.key("options")
            writer.map(instance.options.count)
            for key in instance.options.keys.sorted() {
                writer.key(key)
                instance.options[key]?.write(to: &writer)
            }
        }
        return writer.bytes
    }

    static func parseOptions(
        _ node: SettingsLuauValue?, place: String, reservedNames: Set<String> = reservedOptions
    ) throws -> [String: ShellComponentOption] {
        guard let node else { return [:] }
        guard case let .record(entries) = node else { throw Failure("\(place) options must be a table") }
        var options: [String: ShellComponentOption] = [:]
        for (key, node) in entries {
            guard validName(key), !reservedNames.contains(key) else {
                throw Failure("\(place): reserved or invalid option name \(key)")
            }
            options[key] = try option(node, key: key, place: "\(place) option \(key)")
        }
        return options
    }

    static func option(_ node: SettingsLuauValue, key: String, place: String) throws -> ShellComponentOption {
        guard case let .record(table) = node, case let .string(type)? = table["type"],
              let kind = ShellComponentOption.Kind(rawValue: type)
        else { throw Failure("\(place) needs a valid type") }
        try checkKeys(
            table,
            allowed: ["type", "title", "default", "min", "max", "step", "maxLength", "choices"],
            place: place
        )
        var option = ShellComponentOption(
            kind: kind,
            title: try string(table["title"], fallback: ShellComponentOption.title(for: key), place: place)
        )
        try applyNumberConstraints(table, to: &option, place: place)
        if let node = table["maxLength"] {
            guard kind == .string || kind == .strings, case let .integer(count) = node, (0 ... 65536).contains(count)
            else { throw Failure("\(place): invalid maxLength") }
            option.maxLength = Int(count)
        }
        option.choices = try strings(table["choices"], fallback: [], place: place)
        guard kind != .choice || !option.choices.isEmpty else { throw Failure("\(place) needs choices") }
        if let node = table["default"] {
            guard let value = ShellComponentValue(node), option.accepts(value) else {
                throw Failure("\(place): invalid default")
            }
            option.defaultValue = value
        }
        return option
    }

    private static func applyNumberConstraints(
        _ table: [String: SettingsLuauValue], to option: inout ShellComponentOption, place: String
    ) throws {
        for key in ["min", "max", "step"] where table[key] != nil {
            guard option.kind == .number, let number = ShellConfig.number(table[key]), number.isFinite,
                  key != "step" || number > 0
            else { throw Failure("\(place): invalid \(key)") }
            if key == "min" { option.minimum = number }
            else if key == "max" { option.maximum = number }
            else { option.step = number }
        }
        if let minimum = option.minimum, let maximum = option.maximum, minimum > maximum {
            throw Failure("\(place): min is greater than max")
        }
    }

    static func parseCapabilities(
        _ node: SettingsLuauValue?, place: String, describesPurpose: Bool = false
    ) throws -> ShellComponentCapabilities {
        guard let node else { return ShellComponentCapabilities() }
        guard case let .record(table) = node else { throw Failure("\(place) capabilities must be a table") }
        let keys: Set<String> = ["commands", "network", "files", "clipboard"]
        try checkKeys(table, allowed: describesPurpose ? keys.union(["provider", "purpose"]) : keys, place: place)
        var result = ShellComponentCapabilities()
        result.purpose = try purpose(table["purpose"], place: place)
        result.commands = try strings(table["commands"], fallback: [], place: "\(place) commands")
        result.network = try strings(table["network"], fallback: [], place: "\(place) network")
        for key in ["provider", "files", "clipboard"] where table[key] != nil {
            guard case let .boolean(value)? = table[key] else { throw Failure("\(place) \(key) must be boolean") }
            if key == "provider" { result.provider = value }
            else if key == "files" { result.files = value }
            else { result.clipboard = value }
        }
        return result
    }

    static func rootCapabilities(_ node: SettingsLuauValue?, place: String) throws -> ShellComponentCapabilities {
        guard let node else { return ShellComponentCapabilities() }
        guard case let .record(table) = node else { throw Failure("\(place) capabilities must be a table") }
        try checkKeys(table, allowed: ["network", "purpose"], place: place)
        var result = ShellComponentCapabilities()
        result.network = try strings(table["network"], fallback: [], place: "\(place) network")
        result.purpose = try purpose(table["purpose"], place: place)
        return result
    }

    private static func purpose(_ node: SettingsLuauValue?, place: String) throws -> String? {
        guard let node else { return nil }
        guard case let .string(value) = node, value.count <= purposeLimit else {
            throw Failure("\(place) purpose must be a string of at most \(purposeLimit) characters")
        }
        return value
    }

    static func checkKeys(_ table: [String: SettingsLuauValue], allowed: Set<String>, place: String) throws {
        if let key = table.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw Failure("\(place): unknown key \(key)")
        }
    }

    static func string(_ node: SettingsLuauValue?, fallback: String, place: String) throws -> String {
        guard let node else { return fallback }
        guard case let .string(value) = node else { throw Failure("\(place) must be a string") }
        return value
    }

    static func strings(_ node: SettingsLuauValue?, fallback: [String], place: String) throws -> [String] {
        guard let node else { return fallback }
        guard let values = node.shellArray else { throw Failure("\(place) must be a string array") }
        return try values.map { value in
            guard case let .string(string) = value else { throw Failure("\(place) must contain strings") }
            return string
        }
    }
}
