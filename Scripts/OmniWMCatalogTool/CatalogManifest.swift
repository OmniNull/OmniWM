// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
import OmniWMMetadata

struct CatalogManifest: Decodable {
    static let styleFile = "style.luau"
    static let widgetFile = "component.manifest.luau"
    static let widgetCode = "component.luau"

    struct StringList: Decodable {
        let values: [String]

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let empty = try? value.decode([String: String].self), empty.isEmpty {
                values = []
            } else {
                values = try value.decode([String].self)
            }
        }
    }

    struct Capabilities: Decodable {
        let network: StringList?
        let files: Bool?
        let clipboard: Bool?
    }

    private enum MarkerKey: CodingKey {
        case provider, window
    }

    struct Markers: Decodable {
        let provider: Bool
        let window: Bool

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: MarkerKey.self)
            provider = fields.contains(.provider)
            window = fields.contains(.window)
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
    let license: String?
    let api: Int?
    let minOmniWM: String?
    let previews: StringList?
    let views: StringList?
    let capabilities: Capabilities?

    static func literal(_ file: CatalogSourceFile, data: Data) throws -> Data {
        try LuauLiteralMetadata.json(data, filename: file.path)
    }

    static func decode(_ data: Data, path: String) throws -> Self {
        do {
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
        case .widget:
            guard name == nil || name == installName else {
                throw CatalogToolFailure("Widget name must match its folder")
            }
            guard let names = views?.values, !names.isEmpty, names.allSatisfy(Self.isName),
                  Set(names).count == names.count
            else { throw CatalogToolFailure("A widget requires unique view names") }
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

    private static func isVersion(_ value: String) -> Bool {
        value.range(of: #"\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\z"#, options: .regularExpression) != nil
    }
}

struct ValidatedManifest {
    let version: String
    let license: String
    let category: CatalogCategory
    let api: Int
}
