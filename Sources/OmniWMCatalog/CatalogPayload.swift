// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

package struct CatalogPayload: Codable, Equatable, Sendable {
    package static let currentFormat = 1

    package let format: Int
    package let id: String
    package let kind: CatalogKind
    package let name: String
    package let version: String
    package let files: [CatalogPayloadFile]

    package init(id: String, kind: CatalogKind, name: String, version: String, files: [CatalogPayloadFile]) {
        format = Self.currentFormat
        self.id = id
        self.kind = kind
        self.name = name
        self.version = version
        self.files = files.sorted { $0.path < $1.path }
    }
}

package struct CatalogPayloadFile: Codable, Equatable, Sendable {
    package let path: String
    package let data: Data
    package let executable: Bool

    package init(path: String, data: Data, executable: Bool = false) {
        self.path = path
        self.data = data
        self.executable = executable
    }
}

package enum CatalogLimits {
    package static let filesPerPackage = 256
    package static let decodedPackageBytes = 32 << 20
    package static let encodedPackageBytes = 48 << 20
    package static let indexBytes = 4 << 20
    package static let luauSourceBytes = 1 << 20
}
