// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Dispatch

struct ConnectedDisplay: Equatable, Sendable {
    let id: CGDirectDisplayID
    let uuid: String?
    let frame: CGRect
    let isMain: Bool
    let isMirrored: Bool
}

struct DisplayPositioning: Sendable {
    let connected: @Sendable () -> [ConnectedDisplay]
    let saved: @Sendable ([ConnectedDisplay]) -> SavedArrangement?
    var watchSaved: @MainActor (@escaping @MainActor () -> Void) -> AnyObject? = { _ in nil }
    let move: @Sendable ([CGDirectDisplayID: CGPoint], CGConfigureOption) async -> CGError

    static let live = DisplayPositioning(
        connected: { connectedDisplays() }, saved: { SavedArrangement.forDisplays($0) },
        watchSaved: { SavedArrangementWatch(onChange: $0) }, move: { await moveOffMain($0, $1) }
    )

    private static let queue = DispatchQueue(label: "OmniWM.DisplayArrangement", qos: .userInitiated)

    private static func connectedDisplays() -> [ConnectedDisplay] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { id in
            ConnectedDisplay(
                id: id, uuid: DisplayUUID.canonical(SkyLight.displayUUID(for: id)), frame: CGDisplayBounds(id),
                isMain: CGDisplayIsMain(id) != 0, isMirrored: CGDisplayIsInMirrorSet(id) != 0
            )
        }
    }

    private static func moveOffMain(
        _ origins: [CGDirectDisplayID: CGPoint], _ option: CGConfigureOption
    ) async -> CGError {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: commit(origins, option)) }
        }
    }

    private static func commit(_ origins: [CGDirectDisplayID: CGPoint], _ option: CGConfigureOption) -> CGError {
        var configuration: CGDisplayConfigRef?
        let begun = CGBeginDisplayConfiguration(&configuration)
        guard begun == .success, let configuration else { return begun == .success ? .failure : begun }
        for (id, origin) in origins {
            let configured = CGConfigureDisplayOrigin(configuration, id, Int32(origin.x), Int32(origin.y))
            guard configured == .success else {
                CGCancelDisplayConfiguration(configuration)
                return configured
            }
        }
        return CGCompleteDisplayConfiguration(configuration, option)
    }
}
