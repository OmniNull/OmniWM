// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

package struct SponsorList: Codable, Equatable, Sendable {
    package struct Sponsor: Codable, Equatable, Sendable {
        package var id: Int64?
        package var login: String?
        package var name: String?
        package var face: Face?
        package var placeIsUnsure: Bool?

        package var isPrivate: Bool {
            name == nil
        }

        package init(id: Int64? = nil, login: String? = nil, name: String? = nil, face: Face? = nil) {
            self.id = id
            self.login = login
            self.name = name
            self.face = face
        }
    }

    package struct Face: Codable, Equatable, Sendable {
        package let cell: Int
        package let source: String

        package init(cell: Int, source: String) {
            self.cell = cell
            self.source = source
        }
    }

    package enum Failure: LocalizedError {
        case invalid
        case otherPicture

        package var errorDescription: String? {
            switch self {
            case .invalid: "The sponsor list isn't valid"
            case .otherPicture: "The sponsor list belongs to another picture"
            }
        }
    }

    package static let listFile = "sponsors.json"
    package static let facesFile = "sponsors.jpg"
    package static let facePixels = 128
    package static let facesPerRow = 10
    package static let mostSponsors = 5000
    package static let listBytes = 2 << 20
    package static let facesBytes = 32 << 20
    private static let currentFormat = 1

    package let format: Int
    package var revision: Int
    package var faces: String
    package var hidden: Int
    package var sponsors: [Sponsor]

    package init(revision: Int = 1, faces: String, hidden: Int, sponsors: [Sponsor]) {
        format = Self.currentFormat
        self.revision = revision
        self.faces = faces
        self.hidden = hidden
        self.sponsors = sponsors
    }

    package static func decode(_ list: Data, faces: Data) throws -> Self {
        guard list.count <= listBytes, faces.count <= facesBytes else { throw Failure.invalid }
        let decoded = try JSONDecoder().decode(Self.self, from: list)
        let cells = decoded.sponsors.compactMap(\.face?.cell)
        guard decoded.format == currentFormat, 1 ... mostSponsors ~= decoded.sponsors.count,
              Set(cells).count == cells.count, cells.allSatisfy({ 0 ..< mostSponsors ~= $0 }),
              decoded.sponsors.compactMap(\.login).allSatisfy(isLogin)
        else { throw Failure.invalid }
        guard CatalogVerification.sha256(faces) == decoded.faces else { throw Failure.otherPicture }
        return decoded
    }

    package func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(self)
    }

    package static func isLogin(_ name: String) -> Bool {
        name.utf8.count <= 39 && name.wholeMatch(of: /[A-Za-z0-9]+(-[A-Za-z0-9]+)*/) != nil
    }
}
