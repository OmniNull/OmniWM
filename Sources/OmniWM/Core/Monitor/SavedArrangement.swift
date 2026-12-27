// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Dispatch
import Foundation

struct DisplayMode: Equatable, Sendable {
    let longSide: Double
    let shortSide: Double
    let scale: Double
    let refreshRate: Double
    let rotation: Double

    init(width: Double, height: Double, scale: Double, refreshRate: Double, rotation: Double) {
        longSide = max(width, height)
        shortSide = min(width, height)
        self.scale = scale
        self.refreshRate = refreshRate
        self.rotation = rotation
    }

    static func onScreen(_ id: CGDirectDisplayID) -> DisplayMode? {
        guard let mode = CGDisplayCopyDisplayMode(id), mode.width > 0 else { return nil }
        return DisplayMode(
            width: Double(mode.width), height: Double(mode.height),
            scale: Double(mode.pixelWidth) / Double(mode.width), refreshRate: mode.refreshRate,
            rotation: CGDisplayRotation(id)
        )
    }
}

struct SavedArrangement: Equatable, Sendable {
    let origins: [String: CGPoint]
    let hasModesOnScreen: Bool

    static func forDisplays(_ displays: [ConnectedDisplay]) -> SavedArrangement? {
        let domain = "com.apple.windowserver.displays" as CFString
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        let sets = CFPreferencesCopyValue(
            "DisplaySets" as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost
        )
        return SavedArrangement(of: displays, in: sets, mode: DisplayMode.onScreen)
    }

    init(origins: [String: CGPoint], hasModesOnScreen: Bool) {
        self.origins = origins
        self.hasModesOnScreen = hasModesOnScreen
    }

    init?(of displays: [ConnectedDisplay], in sets: Any?, mode: (CGDirectDisplayID) -> DisplayMode?) {
        guard let configurations = (sets as? [String: Any])?["Configs"] as? [[String: Any]] else { return nil }
        let uuids = Set(displays.compactMap(\.uuid))
        for configuration in configurations {
            guard let entries = configuration["DisplayConfig"] as? [[String: Any]], entries.count == uuids.count,
                  Set(entries.compactMap { DisplayUUID.canonical($0["UUID"] as? String) }) == uuids
            else { continue }
            var origins: [String: CGPoint] = [:]
            var hasModesOnScreen = true
            for entry in entries {
                guard let uuid = DisplayUUID.canonical(entry["UUID"] as? String),
                      let saved = Self.place(in: entry),
                      let display = displays.first(where: { $0.uuid == uuid })
                else { return nil }
                origins[uuid] = saved.origin
                if saved.mode != mode(display.id) { hasModesOnScreen = false }
            }
            self.init(origins: origins, hasModesOnScreen: hasModesOnScreen)
            return
        }
        self.init(origins: [:], hasModesOnScreen: false)
    }

    private static func place(in entry: [String: Any]) -> (origin: CGPoint, mode: DisplayMode)? {
        guard let info = entry["CurrentInfo"] as? [String: Any],
              let x = info["OriginX"] as? Double, let y = info["OriginY"] as? Double,
              let width = info["Wide"] as? Double, let height = info["High"] as? Double,
              let scale = info["Scale"] as? Double, let refreshRate = info["Hz"] as? Double
        else { return nil }
        return (CGPoint(x: x, y: y), DisplayMode(
            width: width, height: height, scale: scale, refreshRate: refreshRate,
            rotation: entry["Rotation"] as? Double ?? 0
        ))
    }
}

@MainActor
final class SavedArrangementWatch {
    private let source: DispatchSourceFileSystemObject

    init?(onChange: @escaping @MainActor () -> Void) {
        let folder = URL.libraryDirectory.appending(path: "Preferences/ByHost", directoryHint: .isDirectory)
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: .write, queue: .main
        )
        source.setEventHandler { onChange() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    isolated deinit {
        source.cancel()
    }
}
