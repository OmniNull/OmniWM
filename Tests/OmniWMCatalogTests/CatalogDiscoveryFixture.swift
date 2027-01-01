// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
@testable import OmniWMCatalogTool
import Synchronization
import XCTest

@MainActor
struct CatalogDiscoveryFixture {
    struct Repository {
        let id: Int64
        let name: String
        var archived = false

        var packageID: String {
            "\(name)/\(Self.packageFolder)"
        }

        var apiPath: String {
            "/repos/\(name)"
        }

        var headPath: String {
            "\(apiPath)/commits"
        }

        static let packageFolder = "widgets/clock"

        func treePath(_ revision: Revision) -> String {
            "\(apiPath)/git/trees/\(revision.tree)"
        }
    }

    struct Revision {
        let sha: String
        let tree: String
        let version: String
        let code: String

        init(_ commitDigit: Character, version: String, code: String = "return {}") {
            sha = String(repeating: commitDigit, count: 40)
            tree = "feed" + sha.dropFirst("feed".count)
            self.version = version
            self.code = code
        }
    }

    struct Output {
        let folder: URL
        let index: CatalogIndex
        let plan: CatalogPublication

        init(folder: URL) throws {
            self.folder = folder
            index = try CatalogCodec.decodeIndex(Data(contentsOf: folder.appending(path: "index.json")))
            plan = try CatalogStateFiles.read(CatalogPublication.self, at: folder.appending(path: "publish.json"))
        }

        func payload(for package: CatalogPackage) throws -> CatalogPayload {
            let release = try XCTUnwrap(plan.releases.first { $0.id == package.id })
            let asset = folder.appending(path: "assets").appending(path: release.file)
            return try CatalogVerification.verify(Data(contentsOf: asset), against: package)
        }

        func summary() throws -> String {
            try String(contentsOf: folder.appending(path: "summary.md"), encoding: .utf8)
        }
    }

    struct Pending {
        let folder: URL
        let proofs: [CatalogReleaseProof]
    }

    private struct Reply {
        var status = 200
        var data = Data()
        var headers: [String: String] = [:]
        var target: URL?
    }

    private struct State {
        var replies: [String: Reply] = [:]
        var requests: [URLRequest] = []
    }

    private final class GitHub: URLProtocol {
        static let state = Mutex(State())

        override static func canInit(with _: URLRequest) -> Bool {
            true
        }

        override static func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {
            guard let url = request.url, let host = url.host else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            let reply = Self.state.withLock { state in
                state.requests.append(request)
                let exact = url.query.flatMap { state.replies[host + url.path + "?" + $0] }
                return exact ?? state.replies[host + url.path] ?? Reply(status: 404)
            }
            guard let response = HTTPURLResponse(
                url: url, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers
            ) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            if let target = reply.target {
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.data)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    static let topic = "omniwm-package"
    static let searchPath = "/search/repositories"
    static let stylePath = "/repos/OmniNull/OmniWM/git/trees/main:styles"
    static let coreResource = "core"
    static let searchResource = "search"
    static let unavailableStatus = 503
    private static let deadlineHeader = "X-RateLimit-Reset"
    private static let apiHost = "api.github.com"
    private static let rawHost = "raw.githubusercontent.com"
    private static let webHost = "github.com"
    private static let avatarHost = "avatars.githubusercontent.com"

    let date: Date
    let nextDate: Date
    let root: URL
    let session: URLSession

    let current = "1.2.0"
    let higher = "1.10.0"
    let lower = "1.1.0"
    let publisher = "studio"
    let primary = Repository(id: 1, name: "studio/clock")
    let draftID: Int64 = 89

    var empty: URL {
        root.appending(path: "empty")
    }

    var removed: URL {
        root.appending(path: "removed.luau")
    }

    var requestPaths: [String] {
        GitHub.state.withLock { $0.requests.compactMap { $0.url?.path } }
    }

    var hostsWithToken: Set<String> {
        GitHub.state.withLock { state in
            Set(state.requests.filter { $0.value(forHTTPHeaderField: "Authorization") != nil }.compactMap(\.url?.host))
        }
    }

    static func sponsorsPath(_ login: String) -> String {
        "/sponsors/\(login)"
    }

    init() throws {
        date = try Date("2025-05-15T10:00:00Z", strategy: .iso8601)
        nextDate = try Date("2025-05-15T11:00:00Z", strategy: .iso8601)
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GitHub.self]
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
        GitHub.state.withLock { $0 = State() }
        try setBlocklist("return {}")
    }

    func remove() {
        session.invalidateAndCancel()
        try? FileManager.default.removeItem(at: root)
    }

    func setBlocklist(_ contents: String) throws {
        try Data(contents.utf8).write(to: removed, options: .atomic)
    }

    func clearRequests() {
        GitHub.state.withLock { $0.requests.removeAll() }
    }

    func list(_ repositories: [Repository]) throws {
        let items: [[String: Any]] = repositories.map { repository in
            [
                "id": repository.id,
                "full_name": repository.name,
                "archived": repository.archived,
                "default_branch": "main",
                "stargazers_count": 0
            ]
        }
        try reply(["total_count": items.count, "incomplete_results": false, "items": items], at: Self.searchPath)
    }

    func throttle(_ path: String, resource: String) {
        set(Reply(status: 429, headers: [
            "X-RateLimit-Resource": resource,
            "X-RateLimit-Remaining": "0",
            Self.deadlineHeader: String(Int(nextDate.timeIntervalSince1970))
        ]), at: path)
    }

    func fail(_ path: String, status: Int) {
        set(Reply(status: status), at: path)
    }

    func openSponsorsPage(of login: String) {
        set(Reply(), at: Self.sponsorsPath(login), host: Self.webHost)
    }

    func closeSponsorsPage(of login: String) throws {
        let profile = try XCTUnwrap(URL(string: "https://\(Self.webHost)/\(login)"))
        set(Reply(status: 302, target: profile), at: Self.sponsorsPath(login), host: Self.webHost)
        set(Reply(), at: profile.path, host: Self.webHost)
    }

    func page(_ html: String, at path: String) {
        set(Reply(data: Data(html.utf8)), at: path, host: Self.webHost)
    }

    func face(_ picture: Data?, of id: Int64) {
        set(
            picture.map { Reply(data: $0) } ?? Reply(status: Self.unavailableStatus),
            at: "/u/\(id)",
            host: Self.avatarHost
        )
    }

    func failSponsorsPage(of login: String) {
        set(Reply(status: Self.unavailableStatus), at: Self.sponsorsPath(login), host: Self.webHost)
    }

    func head(
        _ revision: Revision, for repository: Repository, extra: String = "", pictures: [String: Data] = [:]
    ) throws {
        let date = date.formatted(.iso8601)
        try reply([[
            "sha": revision.sha,
            "commit": ["tree": ["sha": revision.tree], "committer": ["date": date]]
        ]], at: repository.headPath)
        let prefix = Repository.packageFolder + "/"
        let manifest = """
        return { version = "\(revision.version)", views = { "bar" }, license = "MIT",
                 category = "\(CatalogCategory.utilities.rawValue)" \(extra) }
        """
        var files = [
            prefix + CatalogManifest.widgetFile: manifest,
            prefix + CatalogManifest.widgetCode: revision.code,
            "LICENSE": "Licence notice in repository root"
        ].mapValues { Data($0.utf8) }
        for (name, data) in pictures { files[prefix + "previews/" + name] = data }
        try reply(["truncated": false, "tree": files.map { path, contents -> [String: Any] in
            ["path": path, "type": "blob", "mode": "100644", "size": contents.count]
        }], at: repository.treePath(revision))
        for (path, contents) in files {
            set(Reply(data: contents), at: "/\(repository.name)/\(revision.sha)/\(path)", host: Self.rawHost)
        }
    }

    func discover(previous: URL? = nil, at time: Date? = nil) async throws -> Output {
        let time = time ?? date
        let folder = root.appending(path: UUID().uuidString)
        let discovery = CatalogDiscovery(
            topic: Self.topic,
            generatedAt: time,
            github: CatalogGitHubClient(session: session, token: "fixture", now: { time })
        )
        try await discovery.run(previous: previous ?? empty, removed: removed, output: folder)
        return try Output(folder: folder)
    }

    func recover(previous: URL, verified: URL? = nil, at time: Date? = nil) throws -> Output {
        let folder = root.appending(path: UUID().uuidString)
        try CatalogRecovery(generatedAt: time ?? date).run(
            previous: previous,
            removed: removed,
            output: folder,
            verified: verified
        )
        return try Output(folder: folder)
    }

    func pending(_ proposed: Output, after previous: URL? = nil) throws -> Pending {
        let folder = root.appending(path: UUID().uuidString)
        if let previous {
            try FileManager.default.copyItem(at: previous, to: folder)
        } else {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        let plan = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: proposed.folder.appending(path: "publish.json"))
        ) as? [String: Any])
        var draft = plan
        var releases = try XCTUnwrap(draft["releases"] as? [[String: Any]])
        XCTAssertEqual(releases.count, proposed.plan.releases.count)
        var proofs: [CatalogReleaseProof] = []
        for (offset, release) in proposed.plan.releases.enumerated() {
            let id = draftID + Int64(offset)
            releases[offset]["draftID"] = id
            proofs.append(.init(
                tag: release.tag,
                draftID: id,
                size: release.size,
                sha256: release.sha256,
                immutable: true
            ))
        }
        draft["releases"] = releases
        try JSONSerialization.data(withJSONObject: draft).write(to: folder.appending(path: "pending.json"))
        return Pending(folder: folder, proofs: proofs)
    }

    func verification(_ proofs: [CatalogReleaseProof]) throws -> URL {
        let file = root.appending(path: UUID().uuidString)
        try CatalogStateFiles.write(proofs, to: file)
        return file
    }

    func data(_ data: Data, at path: String, raw: Bool = false) {
        set(Reply(data: data), at: path, host: raw ? Self.rawHost : Self.apiHost)
    }

    func reply(_ json: Any, at path: String) throws {
        try set(Reply(data: JSONSerialization.data(withJSONObject: json)), at: path)
    }

    private func set(_ reply: Reply, at path: String, host: String = Self.apiHost) {
        GitHub.state.withLock { $0.replies[host + path] = reply }
    }
}
