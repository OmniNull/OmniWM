// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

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
    static let usage =
        "Usage: omniwm-catalog --sources <file.luau> --out <folder> [--generated-at <ISO-8601>] [--programs-min-omniwm <x.y.z>]"

    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--help"] || arguments == ["-h"] {
            print(usage)
            return
        }
        do {
            let options = try Options(arguments)
            let builder = CatalogBuilder(
                generatedAt: options.generatedAt,
                token: ProcessInfo.processInfo.environment["GITHUB_TOKEN"],
                programsFloor: options.programsFloor
            )
            let index = try await builder.build(sourcesFile: options.sources, output: options.output)
            print("Wrote \(index.packages.count) packages to \(options.output.path); skipped \(index.skipped.count)")
            for skip in index.skipped {
                print("Skipped \(skip.source): \(skip.reason)")
            }
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    private struct Options {
        let sources: URL
        let output: URL
        let generatedAt: Date
        let programsFloor: String?

        init(_ arguments: [String]) throws {
            var values: [String: String] = [:]
            var remaining = arguments.makeIterator()
            while let key = remaining.next() {
                guard ["--sources", "--out", "--generated-at", "--programs-min-omniwm"].contains(key),
                      values[key] == nil,
                      let value = remaining.next(), !value.isEmpty, !value.hasPrefix("--")
                else { throw CatalogToolFailure(CatalogMain.usage) }
                values[key] = value
            }
            guard let sourcesPath = values["--sources"], let outputPath = values["--out"] else {
                throw CatalogToolFailure(CatalogMain.usage)
            }
            sources = URL(fileURLWithPath: sourcesPath)
            output = URL(fileURLWithPath: outputPath, isDirectory: true)
            if let floor = values["--programs-min-omniwm"] {
                guard CatalogManifest.isVersion(floor)
                else { throw CatalogToolFailure("--programs-min-omniwm must look like 1.2.3") }
                programsFloor = floor
            } else {
                programsFloor = nil
            }
            if let timestamp = values["--generated-at"] {
                generatedAt = try Date(timestamp, strategy: .iso8601)
            } else {
                generatedAt = .now
            }
        }
    }
}
