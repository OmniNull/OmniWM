// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
import OmniWMMetadata

struct CatalogManifest: Decodable {
    static let styleFile = "style.luau"
    static let styleSettingsFile = "shell.luau"
    static let widgetFile = "component.manifest.luau"
    static let widgetCode = "component.luau"
    static let appCode = "init.luau"
    static let rootWidgetSettingsFile = "settings.luau"
    static let paletteManifest = "package.luau"
    static let flexEntry = "init.luau"

    private static let paletteKeys: Set<String> = [
        "format", "name", "version", "title", "summary", "description", "author", "license",
        "category", "tags", "previews", "minOmniWM", "api"
    ]
    private static let styleKeys: Set<String> = [
        "format", "name", "version", "api", "minOmniWM", "author", "license", "tags", "category", "title", "summary",
        "description", "previews", "barEffect"
    ]

    typealias StringList = LiteralList<String>

    struct LiteralList<Element: Decodable>: Decodable {
        let values: [Element]

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let empty = try? value.decode([String: String].self), empty.isEmpty {
                values = []
            } else {
                values = try value.decode([Element].self)
            }
        }
    }

    struct Capabilities: Decodable {
        let network: StringList?
        let files: Bool?
        let clipboard: Bool?
    }

    struct NetworkCapabilities: Decodable {
        let network: StringList?
    }

    struct NetworkDeclaration: Decodable {
        let network: StringList?
        let capabilities: NetworkCapabilities?

        var hosts: [String] {
            (network?.values ?? []) + (capabilities?.network?.values ?? [])
        }
    }

    struct StyleIsland: Decodable {
        let components: LiteralList<NetworkDeclaration>?
    }

    struct StyleSettings: Decodable {
        let island: StyleIsland?

        var instanceHosts: [String] {
            island?.components?.values.flatMap(\.hosts) ?? []
        }
    }

    private enum MarkerKey: CodingKey {
        case window
    }

    struct Markers: Decodable {
        let window: Bool

        init(from decoder: Decoder) throws {
            window = try decoder.container(keyedBy: MarkerKey.self).contains(.window)
        }
    }

    struct ProviderField: Decodable {
        struct Provider: Decodable {
            let command: StringList?

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: FieldKey.self)
                if let unknown = fields.allKeys.first(where: { $0.stringValue != FieldKey.command.stringValue }) {
                    throw CatalogToolFailure("provider has an unknown key \(unknown.stringValue)")
                }
                command = try fields.decodeIfPresent(StringList.self, forKey: .command)
            }
        }

        let provider: Provider?
    }

    private struct FieldKey: CodingKey {
        static let command = FieldKey(stringValue: "command")

        let stringValue: String

        init(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue _: Int) {
            nil
        }

        var intValue: Int? {
            nil
        }
    }

    let format: Int?
    let name: String?
    let version: String?
    let title: String?
    let summary: String?
    let description: String?
    let category: String?
    let tags: StringList?
    let author: String?
    let icon: String?
    let license: String?
    let api: Int?
    let minOmniWM: String?
    let previews: StringList?
    let views: StringList?
    let capabilities: Capabilities?

    static func literal(_ file: CatalogSourceFile, data: Data) throws -> Data {
        try LuauLiteralMetadata.json(data, filename: file.path)
    }

    static func decode(_ data: Data, path: String, kind: CatalogKind) throws -> Self {
        do {
            let known: Set<String>? = switch kind {
            case .palette: paletteKeys
            case .flex: paletteKeys.union(["kind"])
            case .style: styleKeys
            case .widget,
                 .app: nil
            }
            if let known, let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let unknown = fields.keys.sorted().first(where: { !known.contains($0) })
            {
                throw CatalogToolFailure("Unknown \(kind.rawValue) manifest key \(unknown)")
            }
            if kind == .flex, let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let marker = fields["kind"], (marker as? String) != kind.rawValue
            {
                throw CatalogToolFailure("An OmniFlex recipe's kind must be \"\(kind.rawValue)\"")
            }
            return try JSONDecoder().decode(Self.self, from: data)
        } catch {
            throw CatalogToolFailure("\(path): \(error)")
        }
    }

    func validate(kind: CatalogKind, name installName: String) throws -> ValidatedManifest {
        guard let version, Self.isVersion(version) else {
            throw CatalogToolFailure("version must look like 1.2.3")
        }
        guard let license, !license.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CatalogToolFailure("license is required")
        }
        if let minOmniWM, !Self.isVersion(minOmniWM) {
            throw CatalogToolFailure("minOmniWM must look like 1.2.3")
        }
        let category = try validatedCategory(for: kind)
        let api = try validatedAPI(for: kind, name: installName)
        return ValidatedManifest(version: version, license: license, category: category, api: api)
    }

    private func validatedCategory(for kind: CatalogKind) throws -> CatalogCategory {
        guard let category else { return .other }
        guard let value = CatalogCategory(rawValue: category), value.supports(kind) else {
            throw CatalogToolFailure("Invalid \(kind.rawValue) category \(category)")
        }
        return value
    }

    private func validatedAPI(for kind: CatalogKind, name installName: String) throws -> Int {
        switch kind {
        case .style:
            guard format == 1, api == CatalogPackage.defaultAPI else {
                throw CatalogToolFailure("Unsupported style format or API")
            }
            guard name == installName else { throw CatalogToolFailure("Style name must match its folder") }
            guard let title, !title.isEmpty, let summary, !summary.isEmpty else {
                throw CatalogToolFailure("A style requires a title and summary")
            }
        case .widget,
             .app:
            guard name == nil || name == installName else {
                throw CatalogToolFailure("\(kind == .app ? "App" : "Widget") name must match its folder")
            }
            guard let names = views?.values, !names.isEmpty, names.allSatisfy(Self.isName),
                  Set(names).count == names.count
            else { throw CatalogToolFailure("A \(kind.rawValue) requires unique view names") }
        case .palette,
             .flex:
            let label = kind == .palette ? "palette" : "OmniFlex recipe"
            guard format == 1, api != nil else {
                throw CatalogToolFailure("A \(label) requires format 1 and an explicit API")
            }
            guard name == installName else { throw CatalogToolFailure("The \(label) name must match its folder") }
        }
        let api = api ?? CatalogPackage.defaultAPI
        guard api > 0 else { throw CatalogToolFailure("api must be a positive integer") }
        return api
    }

    static func isName(_ value: String) -> Bool {
        CatalogVerification.isRelativePath(value) && !value.contains("/") && !value.hasPrefix(".")
            && !value.contains(":") && value.utf8.count <= 128
            && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    static func isStyleName(_ value: String) -> Bool {
        isName(value) && !["widgets", "themes", "shaders", "lib", "fonts", "strings", "default"]
            .contains(value.lowercased())
    }

    static func versionOrder(_ lhs: String, _ rhs: String) -> ComparisonResult {
        for (left, right) in zip(
            lhs.split(separator: ".").compactMap { Int($0) },
            rhs.split(separator: ".").compactMap { Int($0) }
        )
            where left != right
        {
            return left < right ? .orderedAscending : .orderedDescending
        }
        return .orderedSame
    }

    static func isVersion(_ value: String) -> Bool {
        CatalogVerification.isPackageVersion(value)
    }

    static func provider(in data: Data, path: String) throws -> [String]? {
        let document = try LuauLiteralMetadata.json(data, filename: path)
        return try JSONDecoder().decode(ProviderField.self, from: document).provider.map { $0.command?.values ?? [] }
    }
}

struct ValidatedManifest {
    let version: String
    let license: String
    let category: CatalogCategory
    let api: Int
}
