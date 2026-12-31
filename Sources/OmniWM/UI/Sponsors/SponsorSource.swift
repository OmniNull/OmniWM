// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import ImageIO
import OmniWMCatalog

struct SponsorSource: Sendable {
    struct Wall: Sendable {
        let list: SponsorList
        let faces: CGImage

        init(list: Data, faces: Data) throws {
            self.list = try SponsorList.decode(list, faces: faces)
            guard let source = CGImageSourceCreateWithData(faces as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { throw SponsorList.Failure.otherPicture }
            self.faces = image
        }

        init(folder: URL) throws {
            try self.init(
                list: Data(contentsOf: folder.appending(path: SponsorList.listFile)),
                faces: Data(contentsOf: folder.appending(path: SponsorList.facesFile))
            )
        }

        func face(_ sponsor: SponsorList.Sponsor) -> CGImage? {
            guard let cell = sponsor.face?.cell else { return nil }
            let (row, column) = cell.quotientAndRemainder(dividingBy: SponsorList.facesPerRow)
            let side = SponsorList.facePixels
            return faces.cropping(to: CGRect(x: column * side, y: row * side, width: side, height: side))
        }
    }

    static let live = Self(
        published: URL(string: "https://raw.githubusercontent.com/\(CommunityCatalogSource.repository)/index/")!,
        shipped: Bundle.module.resourceURL,
        saved: OmniWMStoragePaths.live.stateDirectory.appending(path: "sponsors", directoryHint: .isDirectory)
    )

    let published: URL
    let shipped: URL?
    let saved: URL
    var session: URLSession = .shared

    func known() -> Wall? {
        let shipped = shipped.flatMap { try? Wall(folder: $0) }
        guard let saved = try? Wall(folder: saved) else { return shipped }
        return saved.list.revision >= shipped?.list.revision ?? 0 ? saved : shipped
    }

    func newer(than known: SponsorList?) async throws -> Wall? {
        async let list = download(SponsorList.listFile, limit: SponsorList.listBytes)
        async let faces = download(SponsorList.facesFile, limit: SponsorList.facesBytes)
        let files = try await [SponsorList.listFile: list, SponsorList.facesFile: faces]
        let wall = try Wall(list: files[SponsorList.listFile] ?? Data(), faces: files[SponsorList.facesFile] ?? Data())
        if let known, wall.list.revision <= known.revision { return nil }
        try save(files)
        return wall
    }

    private func save(_ files: [String: Data]) throws {
        let manager = FileManager.default
        let folder = try manager.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: saved,
            create: true
        )
        defer { try? manager.removeItem(at: folder) }
        let fresh = folder.appending(path: saved.lastPathComponent, directoryHint: .isDirectory)
        try manager.createDirectory(at: fresh, withIntermediateDirectories: false)
        for (name, data) in files { try data.write(to: fresh.appending(path: name)) }
        try manager.createDirectory(at: saved.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try manager.replaceItemAt(saved, withItemAt: fresh)
    }

    private func download(_ name: String, limit: Int) async throws -> Data {
        let (data, response) = try await session.data(from: published.appending(path: name))
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= limit else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
