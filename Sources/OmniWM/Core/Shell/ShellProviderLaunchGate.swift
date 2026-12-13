// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Synchronization

enum ShellProviderLaunchGate {
    struct Generation: Hashable, Sendable {
        fileprivate let id: UInt64
    }

    struct Hold: Sendable {
        fileprivate let package: String
        fileprivate let generation: Generation
        fileprivate let id: UUID
        fileprivate let providers: [ShellProvider]

        func retire() async {
            await withTaskGroup(of: Void.self) { group in
                for provider in providers {
                    group.addTask { await provider.retirePackageGeneration(generation) }
                }
            }
        }

        func finish(committed: Bool) async {
            let providers = ShellProviderLaunchGate.release(self, committed: committed)
            await withTaskGroup(of: Void.self) { group in
                for provider in providers {
                    group.addTask { await provider.resumePackageGeneration(generation) }
                }
            }
        }
    }

    private struct Provider: Sendable {
        weak var value: ShellProvider?
    }

    private struct Package: Sendable {
        var heldBy: UUID?
        var providers: [ObjectIdentifier: Provider] = [:]
    }

    private struct State: Sendable {
        var nextID: UInt64 = 0
        var generations: [String: Generation] = [:]
        var packages: [Generation: Package] = [:]

        mutating func generation(for key: String) -> Generation {
            if let generation = generations[key] { return generation }
            nextID += 1
            let generation = Generation(id: nextID)
            generations[key] = generation
            packages[generation] = Package()
            return generation
        }
    }

    private static let state = Mutex(State())

    static func generation(for package: URL) -> Generation {
        let key = packageKey(package)
        return state.withLock { $0.generation(for: key) }
    }

    static func allows(_ generation: Generation) -> Bool {
        state.withLock { state in
            guard let package = state.packages[generation] else { return false }
            return package.heldBy == nil
        }
    }

    static func permits(_ generation: Generation?) -> Bool {
        guard let generation else { return true }
        return allows(generation)
    }

    static func register(_ provider: ShellProvider, for generation: Generation?) -> Bool {
        guard let generation else { return true }
        return state.withLock { state in
            guard state.packages[generation] != nil else { return false }
            let owner = ObjectIdentifier(provider)
            if state.packages[generation]?.providers[owner]?.value == nil {
                state.packages[generation]?.providers[owner] = Provider(value: provider)
            }
            return state.packages[generation]?.heldBy == nil
        }
    }

    static func unregister(_ provider: ShellProvider, for generation: Generation?) {
        guard let generation else { return }
        state.withLock { state in
            _ = state.packages[generation]?.providers.removeValue(forKey: ObjectIdentifier(provider))
        }
    }

    static func beginHold(at package: URL) throws -> Hold {
        let key = packageKey(package)
        let id = UUID()
        return try state.withLock { state in
            let generation = state.generation(for: key)
            guard state.packages[generation]?.heldBy == nil else {
                throw ShellStyleInstaller.Failure("Programs in \(package.lastPathComponent) are already being retired.")
            }
            state.packages[generation]?.heldBy = id
            let providers = state.packages[generation]?.providers.values.compactMap(\.value) ?? []
            return Hold(package: key, generation: generation, id: id, providers: providers)
        }
    }

    private static func release(_ hold: Hold, committed: Bool) -> [ShellProvider] {
        state.withLock { state in
            guard state.packages[hold.generation]?.heldBy == hold.id else { return [] }
            if committed {
                state.generations.removeValue(forKey: hold.package)
                state.packages.removeValue(forKey: hold.generation)
                return []
            }
            state.packages[hold.generation]?.heldBy = nil
            return state.packages[hold.generation]?.providers.values.compactMap(\.value) ?? []
        }
    }

    private static func packageKey(_ package: URL) -> String {
        let resolved = package.resolvingSymlinksInPath().standardizedFileURL
        var ancestor = resolved
        while !FileManager.default.fileExists(atPath: ancestor.path) {
            let parent = ancestor.deletingLastPathComponent()
            guard parent != ancestor else { break }
            ancestor = parent
        }
        guard let values = try? ancestor.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]),
              values.volumeSupportsCaseSensitiveNames == false else { return resolved.path }
        return resolved.path.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }
}
