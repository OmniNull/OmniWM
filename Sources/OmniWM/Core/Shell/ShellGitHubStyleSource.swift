// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

protocol ShellStyleSource: Sendable {
    var source: String { get }
    func styles() async throws -> [ShellStyleListing]
    func payload(for listing: ShellStyleListing) async throws -> ShellStylePayload
}

struct ShellGitHubStyleSource: ShellStyleSource {
    struct Repository: Hashable, Sendable, Identifiable {
        let owner: String
        let name: String

        var id: String {
            "\(owner)/\(name)"
        }

        var url: URL {
            URL(string: "https://github.com/\(id)")!
        }

        init?(source: String) {
            guard source.hasPrefix("github:") else { return nil }
            let tracking = source.dropFirst("github:".count)
            guard let separator = tracking.firstIndex(of: "@"), tracking.index(after: separator) < tracking.endIndex,
                  let repository = try? Self("https://github.com/\(tracking[..<separator])")
            else { return nil }
            self = repository
        }

        init(_ address: String) throws {
            guard let url = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
                  url.scheme?.lowercased() == "https", url.host?.lowercased() == "github.com",
                  url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil
            else { throw Self.invalidURL }
            var path = url.path
            if path.hasSuffix("/") { path.removeLast() }
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[0].isEmpty else { throw Self.invalidURL }
            let owner = String(parts[1]).lowercased()
            var name = String(parts[2]).lowercased()
            if name.hasSuffix(".git") { name.removeLast(".git".count) }
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_.")
            guard !owner.isEmpty, !name.isEmpty, name != ".", name != "..",
                  owner.unicodeScalars.allSatisfy(allowed.contains),
                  name.unicodeScalars.allSatisfy(allowed.contains)
            else { throw Self.invalidURL }
            self.owner = owner
            self.name = name
        }

        private static var invalidURL: ShellStyleInstaller.Failure {
            ShellStyleInstaller.Failure("Enter the repository's main page: https://github.com/owner/repository")
        }
    }

    struct Browse: Sendable {
        let source: ShellGitHubStyleSource
        let listings: [ShellStyleListing]
        let problems: [String]

        fileprivate func scanningPrograms(in sha: String) async throws -> Self {
            var source = source
            source.tree = try await source.scannedTree(sha)
            let scanned = source
            return Browse(source: scanned, listings: listings.map { listing in
                var listing = listing
                listing.programs = ShellGitHubStyleSource.programs(
                    in: scanned.tree,
                    under: scanned.isRootStyle ? "" : "\(ShellGitHubStyleSource.folder)/\(listing.name)/"
                )
                return listing
            }, problems: problems)
        }
    }

    private struct Metadata: Decodable {
        let id: Int64
        let defaultBranch: String
    }

    private struct Commit: Decodable {
        let sha: String
        let commit: CommitInfo
    }

    private struct CommitInfo: Decodable {
        let tree: TreeReference
    }

    private struct TreeReference: Decodable {
        let sha: String
    }

    private struct Entry: Decodable {
        let name: String
        let type: String
        let sha: String
    }

    fileprivate struct TreeItem: Decodable {
        let path: String
        let mode: String
        let type: String
    }

    private struct Tree: Decodable {
        let tree: [TreeItem]
        let truncated: Bool
    }

    private struct GitHubError: Decodable {
        let message: String
    }

    private struct MissingManifest: Error {}

    static let folder = "styles"
    private static let parallelDownloads = 12
    static let officialOwner = "OmniNull"
    static let officialRepository = "OmniWM"
    static let officialRepositoryID: Int64 = 1079924730

    static var officialRepositoryName: String {
        "\(officialOwner)/\(officialRepository)"
    }

    let owner: String
    let repository: String
    let ref: String
    var session: URLSession
    private let repositoryID: Int64?
    private var trackingRef: String?
    private var rootTree: String?
    fileprivate var tree: [TreeItem]?
    private var budget: CommunityGitHubBudget?

    init(owner: String, repository: String, ref: String, session: URLSession = .shared, repositoryID: Int64? = nil) {
        self.owner = owner
        self.repository = repository
        self.ref = ref
        self.session = session
        let official = owner == Self.officialOwner && repository == Self.officialRepository
        self.repositoryID = repositoryID ?? (official ? Self.officialRepositoryID : nil)
    }

    var repositoryName: String {
        "\(owner)/\(repository)"
    }

    var source: String {
        "github:\(repositoryName)@\(trackingRef ?? ref)"
    }

    var isRootStyle: Bool {
        rootTree != nil
    }

    func withBudget(_ budget: CommunityGitHubBudget?) -> Self {
        var copy = self
        copy.budget = budget
        return copy
    }

    static func official(bundle: Bundle = .main) -> Self? {
        guard let ref = bundle.canaryReleaseTag ?? bundle.appVersion.map({ "v" + $0 }) else { return nil }
        return Self(owner: officialOwner, repository: officialRepository, ref: ref)
    }

    static func browse(
        _ address: String, session: URLSession = .shared, budget: CommunityGitHubBudget? = nil
    ) async throws -> Browse {
        let repository = try Repository(address)
        let unresolved = Self(owner: repository.owner, repository: repository.name, ref: "", session: session)
            .withBudget(budget)
        let metadata = try await unresolved.decode(Metadata.self, from: unresolved.api())
        guard metadata.id > 0 else { throw ShellStyleInstaller.Failure("GitHub returned an invalid repository ID") }
        let commit = try await unresolved.decode(
            Commit.self,
            from: unresolved.api("commits").appending(component: metadata.defaultBranch)
        )
        var source = Self(
            owner: repository.owner, repository: repository.name, ref: commit.sha, session: session,
            repositoryID: metadata.id
        ).withBudget(budget)
        source.trackingRef = metadata.defaultBranch
        let browse: Browse
        do {
            let data = try await source.fetch(
                source.raw.appending(path: ShellStyleManifest.fileName),
                missingAllowed: true
            )
            let manifest = try ShellStyleManifest.parse(data)
            guard ShellProfiles.isStyleName(manifest.name) else {
                throw ShellStyleInstaller.Failure("\(manifest.name) is not a valid style name")
            }
            source.rootTree = commit.commit.tree.sha
            browse = try Browse(source: source, listings: [ShellStyleListing(
                name: manifest.name, manifest: manifest, folder: source.raw, revision: source.rootTree
            )], problems: [])
        } catch is MissingManifest {
            browse = try await source.collection(toleratingInvalid: true)
        }
        return try await browse.scanningPrograms(in: commit.commit.tree.sha)
    }

    func styles() async throws -> [ShellStyleListing] {
        if let rootTree {
            let data = try await fetch(raw.appending(path: ShellStyleManifest.fileName))
            let manifest = try ShellStyleManifest.parse(data)
            return try [ShellStyleListing(name: manifest.name, manifest: manifest, folder: raw, revision: rootTree)]
        }
        return try await collection(toleratingInvalid: false).listings
    }

    func payload(for listing: ShellStyleListing) async throws -> ShellStylePayload {
        let items = try await items(of: listing).filter { $0.type != "tree" && Self.installs($0.path) }
        if let item = items.first(where: { $0.type != "blob" || !["100644", "100755"].contains($0.mode) }) {
            throw ShellStyleInstaller.Failure("\(listing.name)/\(item.path) is not a regular file")
        }
        let folder = folder(of: listing.name)
        let files = try await Self.inParallel(items) { item in
            try await ShellStyleFile(
                path: item.path, data: fetch(folder.appending(path: item.path)), executable: item.mode == "100755"
            )
        }
        let origin = repositoryID.map {
            ShellStyleInstaller.Origin(repository: $0, kind: CatalogKind.style.rawValue, path: stylePath(listing.name))
        }
        return ShellStylePayload(
            name: listing.name, source: source, files: files.sorted { $0.path < $1.path }, origin: origin
        )
    }

    private func collection(toleratingInvalid: Bool) async throws -> Browse {
        let entries: [Entry]
        do {
            entries = try await decode(
                [Entry].self, from: api("contents/\(Self.folder)", .init(name: "ref", value: ref)),
                missingAllowed: toleratingInvalid
            )
        } catch is MissingManifest {
            throw ShellStyleInstaller.Failure("\(repositoryName) has no style.luau or styles/<name>/style.luau")
        }
        var listings: [ShellStyleListing] = []
        var problems: [String] = []
        for entry in entries where entry.type == "dir" {
            do {
                guard ShellProfiles.isStyleName(entry.name) else {
                    if !toleratingInvalid { continue }
                    throw ShellStyleInstaller.Failure("not a valid style folder name")
                }
                let folder = folder(of: entry.name)
                let data = try await fetch(folder.appending(path: ShellStyleManifest.fileName))
                listings.append(try ShellStyleListing(
                    name: entry.name, manifest: ShellStyleManifest.parse(data), folder: folder, revision: entry.sha
                ))
            } catch {
                if !toleratingInvalid || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    throw error
                }
                problems.append("\(repositoryName)/\(Self.folder)/\(entry.name): \(error.localizedDescription)")
            }
        }
        if toleratingInvalid, listings.isEmpty, problems.isEmpty {
            problems.append("\(repositoryName) has no installable styles.")
        }
        return Browse(
            source: self,
            listings: listings.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
            problems: problems
        )
    }

    private static func inParallel<Item: Sendable, Result: Sendable>(
        _ items: [Item], _ work: @escaping @Sendable (Item) async throws -> Result
    ) async throws -> [Result] {
        try await withThrowingTaskGroup(of: Result.self) { group in
            var results: [Result] = []
            results.reserveCapacity(items.count)
            for (index, item) in items.enumerated() {
                if index >= parallelDownloads, let result = try await group.next() { results.append(result) }
                group.addTask { try await work(item) }
            }
            for try await result in group { results.append(result) }
            return results
        }
    }

    private static func installs(_ path: String) -> Bool {
        let components = path.split(separator: "/")
        return components.first.map(String.init) != ShellStyleRepository.previewsFolder
            && !components.contains { $0.hasPrefix(".") }
    }

    private func api(_ path: String = "", _ query: URLQueryItem? = nil) -> URL {
        let base = URL(string: "https://api.github.com/repos/\(repositoryName)")!
        let url = path.isEmpty ? base : base.appending(path: path)
        return query.map { url.appending(queryItems: [$0]) } ?? url
    }

    private var raw: URL {
        URL(string: "https://raw.githubusercontent.com/\(repositoryName)/\(ref)")!
    }

    private func folder(of style: String) -> URL {
        isRootStyle ? raw : raw.appending(path: stylePath(style))
    }

    private func stylePath(_ style: String) -> String {
        isRootStyle ? "" : "\(Self.folder)/\(style)"
    }

    private func decode<Value: Decodable>(
        _ type: Value.Type, from url: URL, missingAllowed: Bool = false
    ) async throws -> Value {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(type, from: await fetch(url, missingAllowed: missingAllowed))
    }

    private func fetch(_ url: URL, missingAllowed: Bool = false) async throws -> Data {
        var configuredRequest = URLRequest(url: url)
        configuredRequest.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        configuredRequest.setValue("OmniWM", forHTTPHeaderField: "User-Agent")
        let request = configuredRequest
        let (data, response) = if let budget, url.host(percentEncoded: false) == "api.github.com" {
            try await budget.perform { try await session.data(for: request) }
        } else {
            try await session.data(for: request)
        }
        let status = (response as? HTTPURLResponse)?.statusCode
        if missingAllowed, status == 404 { throw MissingManifest() }
        guard let status, (200 ... 299).contains(status) else {
            let detail = (try? JSONDecoder().decode(GitHubError.self, from: data))?.message
            throw ShellStyleInstaller.Failure(detail ?? "GitHub could not send \(url.path)")
        }
        return data
    }
}

extension ShellGitHubStyleSource {
    fileprivate func scannedTree(_ sha: String) async throws -> [TreeItem]? {
        do {
            let tree = try await decode(Tree.self, from: api("git/trees/\(sha)", .init(name: "recursive", value: "1")))
            return tree.truncated ? nil : tree.tree
        } catch is CommunityGitHubBudget.Throttled {
            return nil
        }
    }

    private func items(of listing: ShellStyleListing) async throws -> [TreeItem] {
        if let tree {
            let prefix = isRootStyle ? "" : "\(stylePath(listing.name))/"
            return tree.compactMap { item in
                guard item.path.hasPrefix(prefix) else { return nil }
                return TreeItem(path: String(item.path.dropFirst(prefix.count)), mode: item.mode, type: item.type)
            }
        }
        guard let revision = listing.revision
        else { throw ShellStyleInstaller.Failure("\(listing.name) has no revision") }
        let tree = try await decode(Tree.self, from: api("git/trees/\(revision)", .init(name: "recursive", value: "1")))
        guard !tree.truncated else { throw ShellStyleInstaller.Failure("GitHub listed only part of \(listing.name)") }
        return tree.tree
    }

    fileprivate static func programs(in tree: [TreeItem]?, under prefix: String) -> [String]? {
        guard let tree else { return nil }
        var paths: [String] = []
        for item in tree where item.type == "blob" && item.mode == "100755" && item.path.hasPrefix(prefix) {
            let path = String(item.path.dropFirst(prefix.count))
            if installs(path) { paths.append(path) }
        }
        return paths
    }
}
