// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum CatalogGitHubError: LocalizedError {
    case rateLimited(until: Date, reason: String)
    case response(path: String, status: Int)
    case unavailable(String)

    var isRateLimited: Bool {
        retryAt != nil
    }

    var retryAt: Date? {
        if case let .rateLimited(until, _) = self { return until }
        return nil
    }

    var errorDescription: String? {
        switch self {
        case let .rateLimited(until, reason):
            "\(reason); resume after \(until.formatted(.iso8601))"
        case let .response(path, status):
            "GitHub could not send \(path) (HTTP \(status))"
        case let .unavailable(reason):
            reason
        }
    }
}

final class CatalogGitHubClient {
    static let publishingReserve = 100
    static let api = URL(string: "https://api.github.com")!
    static let raw = URL(string: "https://raw.githubusercontent.com")!
    static let web = URL(string: "https://github.com")!
    static let avatars = URL(string: "https://avatars.githubusercontent.com")!

    private enum Bucket {
        case search
        case core
        case raw

        init(_ url: URL) {
            if url.host != CatalogGitHubClient.api.host {
                self = .raw
            } else {
                self = url.path.hasPrefix("/search/") ? .search : .core
            }
        }
    }

    private static let metadataLimit = 16 << 20
    private static let errorBodyLimit = 16 << 10
    private static let pageLimit = 4 << 20
    private static let faceLimit = 4 << 20
    private static let secondaryBackoff: TimeInterval = 60
    private static let primaryBackoff: TimeInterval = 3600

    private let session: URLSession
    private let token: String?
    private let now: @Sendable () -> Date
    private let publishingReserve: Int
    private var limitedUntil: [Bucket: Date] = [:]
    private var secondaryUntil: Date?

    init(
        session: URLSession? = nil, token: String?,
        now: @escaping @Sendable () -> Date = { .now }, publishingReserve: Int = CatalogGitHubClient.publishingReserve
    ) {
        self.session = session ?? CatalogGitHubRedirect.session
        self.token = token
        self.now = now
        self.publishingReserve = token == nil || token?.isEmpty == true ? 0 : max(0, publishingReserve)
    }

    func resume(after checkpoint: Date?) throws {
        if let checkpoint, checkpoint > now() {
            throw CatalogGitHubError.rateLimited(until: checkpoint, reason: "GitHub requested a pause")
        }
    }

    func decode<T: Decodable>(_ url: URL) async throws -> T {
        let data = try await read(url, limit: Self.metadataLimit)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw CatalogGitHubError.unavailable("GitHub sent invalid metadata for \(url.path): \(error)")
        }
    }

    func hasSponsorsPage(_ login: String) async throws -> Bool {
        let page = Self.web.appending(path: "sponsors").appending(path: login)
        let bucket = Bucket(page)
        try checkBudget(bucket)
        var request = Self.request(page)
        request.httpMethod = "HEAD"
        let (_, answer) = try await session.data(for: request)
        guard let response = answer as? HTTPURLResponse, response.url?.host == page.host
        else { throw CatalogGitHubError.unavailable("Unexpected GitHub response for \(page.path)") }
        try updateBudget(from: response, bucket: bucket, message: nil)
        switch (response.statusCode, response.url?.path) {
        case (200, page.path): return true
        case (200, "/\(login)"),
             (404, _): return false
        default: throw CatalogGitHubError.response(path: page.path, status: response.statusCode)
        }
    }

    func sponsorsPage(_ path: some StringProtocol) async throws -> String {
        guard let url = URL(string: String(path), relativeTo: Self.web)?.absoluteURL
        else { throw CatalogGitHubError.unavailable("Invalid address on the Sponsors page") }
        return try await String(decoding: read(url, limit: Self.pageLimit), as: UTF8.self)
    }

    func face(of id: Int64, pixels: Int) async throws -> Data {
        let url = Self.avatars.appending(path: "u/\(id)").appending(queryItems: [.init(name: "s", value: "\(pixels)")])
        return try await read(url, limit: Self.faceLimit)
    }

    func read(
        _ url: URL, limit: Int, accept: String = "application/vnd.github+json"
    ) async throws -> Data {
        guard url.scheme == "https", url.port == nil, url.user == nil, url.password == nil,
              [Self.api, Self.raw, Self.web, Self.avatars].contains(where: { $0.host == url.host })
        else { throw CatalogGitHubError.unavailable("Invalid GitHub download URL") }
        let bucket = Bucket(url)
        try checkBudget(bucket)
        var request = Self.request(url)
        if bucket != .raw {
            request.setValue(accept, forHTTPHeaderField: "Accept")
            if let token, !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        }
        do {
            let (file, response) = try await session.download(for: request)
            defer { try? FileManager.default.removeItem(at: file) }
            return try receive(file, response: response, bucket: bucket, url: url, limit: limit)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled && Task.isCancelled {
            throw CancellationError()
        } catch let error as CatalogGitHubError {
            throw error
        } catch {
            throw CatalogGitHubError.unavailable("GitHub could not send \(url.path): \(error.localizedDescription)")
        }
    }

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("omniwm-catalog", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func receive(_ file: URL, response: URLResponse, bucket: Bucket, url: URL, limit: Int) throws -> Data {
        guard let response = response as? HTTPURLResponse,
              response.url?.scheme == url.scheme, response.url?.host == url.host, response.url?.port == url.port
        else { throw CatalogGitHubError.unavailable("Unexpected GitHub response for \(url.path)") }
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let status = response.statusCode
        let message = status == 403 && bucket != .raw && (size ?? .max) <= Self.errorBodyLimit
            ? (try? Data(contentsOf: file)).map { String(decoding: $0, as: UTF8.self) }
            : nil
        try updateBudget(from: response, bucket: bucket, message: message)
        guard status == 200 else { throw CatalogGitHubError.response(path: url.path, status: status) }
        guard let size, size <= limit
        else { throw CatalogGitHubError.unavailable("\(url.path) exceeds the download size limit") }
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }

    private func checkBudget(_ bucket: Bucket) throws {
        if let secondaryUntil, secondaryUntil > now() {
            throw CatalogGitHubError.rateLimited(until: secondaryUntil, reason: "GitHub requested a pause")
        }
        if let until = limitedUntil[bucket], until > now() {
            let reason = bucket == .core ? "GitHub REST budget reserved for publishing" : "GitHub search budget used"
            throw CatalogGitHubError.rateLimited(until: until, reason: reason)
        }
    }

    private func updateBudget(from response: HTTPURLResponse, bucket: Bucket, message: String?) throws {
        let current = now()
        let remaining = response.value(forHTTPHeaderField: "X-RateLimit-Remaining").flatMap(Int.init)
        let reset = response.value(forHTTPHeaderField: "X-RateLimit-Reset")
            .flatMap(TimeInterval.init).flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil }
        let fallback = current.addingTimeInterval(bucket == .core ? Self.primaryBackoff : Self.secondaryBackoff)
        if bucket != .raw, let remaining, remaining <= (bucket == .core ? publishingReserve : 0) {
            limitedUntil[bucket] = reset ?? fallback
        }
        let status = response.statusCode
        let retry = response.value(forHTTPHeaderField: "Retry-After").flatMap { Self.retryDate($0, from: current) }
        if status == 429 || (status == 403 && (remaining == 0 || retry != nil ||
                message?.localizedCaseInsensitiveContains("rate limit") == true)) || (status == 503 && retry != nil)
        {
            let primary = remaining == 0 ? reset ?? fallback : nil
            let until = [retry, primary].compactMap { $0 }.max()
                ?? current.addingTimeInterval(Self.secondaryBackoff)
            if remaining == 0, retry == nil, bucket != .raw {
                limitedUntil[bucket] = until
            } else {
                secondaryUntil = until
            }
            throw CatalogGitHubError.rateLimited(until: until, reason: "GitHub is limiting downloads")
        }
    }

    private static func retryDate(_ value: String, from now: Date) -> Date? {
        if let delay = TimeInterval(value), delay.isFinite, delay >= 0 {
            return now.addingTimeInterval(delay)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return formatter.date(from: value)
    }
}

private final class CatalogGitHubRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    static let session = URLSession(
        configuration: .ephemeral,
        delegate: CatalogGitHubRedirect(),
        delegateQueue: nil
    )

    func urlSession(
        _: URLSession, task: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let original = task.originalRequest?.url, let url = request.url,
              url.scheme == "https", url.host == original.host, url.port == original.port,
              url.user == nil, url.password == nil
        else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
