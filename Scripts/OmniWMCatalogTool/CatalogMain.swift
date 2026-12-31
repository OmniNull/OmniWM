// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct CatalogToolFailure: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? {
        message
    }
}

@main
enum CatalogMain {
    static let usage = """
    Usage:
      omniwm-catalog --sources <file.luau> --out <folder> [--generated-at <ISO-8601>] [--programs-min-omniwm <x.y.z>]
      omniwm-catalog discover --topic <name> --previous <folder> --removed <removed.luau> --out <folder>
        [--generated-at <ISO-8601>] [--programs-min-omniwm <x.y.z>]
      omniwm-catalog recover --previous <folder> --removed <removed.luau> --out <folder>
        [--verified <verified.json>] [--generated-at <ISO-8601>]
      omniwm-catalog sponsors --account <login> --previous <folder> --out <folder>
    """

    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--help"] || arguments == ["-h"] {
            print(usage)
            return
        }
        do {
            try await run(arguments, token: ProcessInfo.processInfo.environment["GITHUB_TOKEN"])
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    private static func run(_ arguments: [String], token: String?) async throws {
        switch arguments.first {
        case "discover":
            let options = try Options(arguments.dropFirst(), allowing: [
                "--topic", "--previous", "--removed", "--programs-min-omniwm"
            ])
            let topic = try options.require("--topic")
            let alphabet = "abcdefghijklmnopqrstuvwxyz0123456789-".utf8
            guard topic.utf8.count <= 50, topic.utf8.allSatisfy({ alphabet.contains($0) }),
                  !topic.hasPrefix("-"), !topic.hasSuffix("-")
            else { throw CatalogToolFailure("--topic must be a GitHub topic name") }
            let discovery = CatalogDiscovery(
                topic: topic, generatedAt: try options.generatedAt, programsFloor: try options.programsFloor,
                github: CatalogGitHubClient(token: token)
            )
            try await discovery.run(
                previous: options.directory("--previous"), removed: options.file("--removed"), output: options.output
            )
        case "recover":
            let options = try Options(arguments.dropFirst(), allowing: ["--previous", "--removed", "--verified"])
            let recovery = CatalogRecovery(generatedAt: try options.generatedAt)
            try recovery.run(
                previous: options.directory("--previous"), removed: options.file("--removed"), output: options.output,
                verified: options.values["--verified"].map { URL(fileURLWithPath: $0) }
            )
        case "sponsors":
            let options = try Options(arguments.dropFirst(), allowing: ["--account", "--previous"])
            let account = try options.require("--account")
            guard SponsorList.isLogin(account) else { throw CatalogToolFailure("--account must be a GitHub login") }
            let update = SponsorListUpdate(account: account, github: CatalogGitHubClient(token: token))
            try await print(update.run(previous: options.directory("--previous"), output: options.output))
        default:
            let options = try Options(arguments[...], allowing: ["--sources", "--programs-min-omniwm"])
            let builder = CatalogBuilder(
                generatedAt: try options.generatedAt, token: token, programsFloor: try options.programsFloor
            )
            let output = try options.output
            let index = try await builder.build(sourcesFile: options.file("--sources"), output: output)
            print("Wrote \(index.packages.count) packages to \(output.path); skipped \(index.skipped.count)")
            for skip in index.skipped {
                print("Skipped \(skip.source): \(skip.reason)")
            }
        }
    }

    private struct Options {
        var values: [String: String] = [:]

        var output: URL {
            get throws { try directory("--out") }
        }

        var generatedAt: Date {
            get throws {
                if let timestamp = values["--generated-at"] { return try Date(timestamp, strategy: .iso8601) }
                return .now
            }
        }

        var programsFloor: String? {
            get throws {
                guard let floor = values["--programs-min-omniwm"] else { return nil }
                guard CatalogManifest.isVersion(floor)
                else { throw CatalogToolFailure("--programs-min-omniwm must look like 1.2.3") }
                return floor
            }
        }

        init(_ arguments: ArraySlice<String>, allowing extra: Set<String>) throws {
            let allowed = extra.union(["--out", "--generated-at"])
            var remaining = arguments.makeIterator()
            while let key = remaining.next() {
                guard allowed.contains(key), values[key] == nil,
                      let value = remaining.next(), !value.isEmpty, !value.hasPrefix("--")
                else { throw CatalogToolFailure(CatalogMain.usage) }
                values[key] = value
            }
        }

        func require(_ key: String) throws -> String {
            guard let value = values[key] else { throw CatalogToolFailure(CatalogMain.usage) }
            return value
        }

        func directory(_ key: String) throws -> URL {
            try URL(fileURLWithPath: require(key), isDirectory: true)
        }

        func file(_ key: String) throws -> URL {
            try URL(fileURLWithPath: require(key))
        }
    }
}
