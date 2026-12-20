// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreGraphics
import Foundation

enum DisplayUUID {
    static func canonical(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              let uuid = UUID(uuidString: trimmed)
        else { return nil }
        return uuid.uuidString
    }

    static func decode<Key: CodingKey>(
        from container: KeyedDecodingContainer<Key>,
        forKey key: Key
    ) throws -> String? {
        guard let value = try container.decodeIfPresent(String.self, forKey: key) else {
            return nil
        }
        guard let canonical = canonical(value) else {
            throw DecodingError.dataCorruptedError(
                forKey: key,
                in: container,
                debugDescription: "Invalid display UUID"
            )
        }
        return canonical
    }

    static func encode<Key: CodingKey>(
        _ value: String?,
        displayId: CGDirectDisplayID?,
        to container: inout KeyedEncodingContainer<Key>,
        uuidKey: Key,
        displayIdKey: Key
    ) throws {
        if let value {
            guard let canonical = canonical(value) else {
                throw EncodingError.invalidValue(
                    value,
                    EncodingError.Context(
                        codingPath: container.codingPath + [uuidKey],
                        debugDescription: "Invalid display UUID"
                    )
                )
            }
            try container.encode(canonical, forKey: uuidKey)
        } else {
            try container.encodeIfPresent(displayId, forKey: displayIdKey)
        }
    }
}

struct Monitor: Identifiable, Hashable {
    struct ID: Hashable {
        let displayId: CGDirectDisplayID

        var displayIdentifier: String {
            "display:\(displayId)"
        }

        static let fallback = ID(displayId: CGMainDisplayID())
    }

    let id: ID
    let displayId: CGDirectDisplayID
    let frame: CGRect
    let visibleFrame: CGRect
    let hasNotch: Bool
    let isMain: Bool
    var notchRange: ClosedRange<CGFloat>?
    let notchHeight: CGFloat
    let backingScale: CGFloat
    let physicalSize: CGSize?

    let name: String
    let displayUUID: String?
    let vendorID: UInt32
    let productID: UInt32
    let serialNumber: UInt32

    init(
        id: ID,
        displayId: CGDirectDisplayID,
        frame: CGRect,
        visibleFrame: CGRect,
        hasNotch: Bool,
        notchRange: ClosedRange<CGFloat>? = nil,
        notchHeight: CGFloat = 0,
        backingScale: CGFloat = 1,
        physicalSize: CGSize? = nil,
        name: String,
        displayUUID: String? = nil,
        vendorID: UInt32 = 0,
        productID: UInt32 = 0,
        serialNumber: UInt32 = 0,
        isMain: Bool? = nil
    ) {
        self.id = id
        self.displayId = displayId
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.hasNotch = hasNotch
        self.notchRange = notchRange
        self.notchHeight = notchHeight
        self.backingScale = backingScale
        self.physicalSize = physicalSize
        self.name = name
        self.displayUUID = DisplayUUID.canonical(displayUUID)
        self.vendorID = vendorID
        self.productID = productID
        self.serialNumber = serialNumber
        self.isMain = isMain ?? Self.isMain(displayId: displayId, frame: frame, mainDisplayId: Self.mainDisplayId())
    }

    static func current() -> [Monitor] {
        let monitors = allCurrentDisplays()
        let mainDisplayId = monitors.first(where: \.isMain)?.displayId
        return discardingAmbiguousDisplayUUIDs(in: unclaimedDisplays(
            monitors, mainDisplayID: mainDisplayId
        ))
    }

    static func unclaimedDisplays(
        _ monitors: [Monitor], mainDisplayID: UInt32?
    ) -> [Monitor] {
        monitors.filter { monitor in
            !ExternalClaimGate.shared.claims(
                displayID: monitor.displayId,
                uuid: monitor.displayUUID.flatMap(UUID.init(uuidString:)),
                mainDisplayID: mainDisplayID
            )
        }
    }

    static func rawCurrent() -> [Monitor] {
        allCurrentDisplays()
    }

    private static func allCurrentDisplays() -> [Monitor] {
        let screens = NSScreen.screens
        var menuBar = MenuBarInsetSample(autoHides: MenuBarInsetSample.autohidePreference == true)
        let mainDisplayId = Self.mainDisplayId { screens.first { $0.frame.origin == .zero }?.displayId }
        let monitors = screens.compactMap { screen -> Monitor? in
            guard let displayId = screen.displayId else {
                FallbackFiringRecorder.shared.note(.monitor, "nsScreenDisplayIdNil")
                return nil
            }
            let safeAreaTop = screen.safeAreaInsets.top
            return Monitor(
                id: ID(displayId: displayId),
                displayId: displayId,
                frame: screen.frame,
                visibleFrame: menuBar.visibleFrame(
                    screen.visibleFrame,
                    screen: screen.frame,
                    safeAreaTop: safeAreaTop,
                    displayBounds: CGDisplayBounds(displayId)
                ),
                hasNotch: safeAreaTop > 0,
                notchRange: notchRange(of: screen),
                notchHeight: safeAreaTop,
                backingScale: screen.backingScaleFactor,
                physicalSize: physicalSize(reported: CGDisplayScreenSize(displayId), logical: screen.frame.size),
                name: screen.localizedName,
                displayUUID: SkyLight.displayUUID(for: displayId),
                vendorID: CGDisplayVendorNumber(displayId),
                productID: CGDisplayModelNumber(displayId),
                serialNumber: CGDisplaySerialNumber(displayId),
                isMain: isMain(displayId: displayId, frame: screen.frame, mainDisplayId: mainDisplayId)
            )
        }
        return monitors
    }

    static func physicalSize(reported: CGSize, logical: CGSize) -> CGSize? {
        guard reported.width.isFinite, reported.height.isFinite, reported.width > 0, reported.height > 0 else {
            return nil
        }
        if logical.width != logical.height, (reported.width < reported.height) != (logical.width < logical.height) {
            return CGSize(width: reported.height, height: reported.width)
        }
        return reported
    }

    static func mainDisplayId(
        native: CGDirectDisplayID = CGMainDisplayID(),
        originScreenDisplayId: () -> CGDirectDisplayID? = {
            NSScreen.screens.first { $0.frame.origin == .zero }?.displayId
        }
    ) -> CGDirectDisplayID? {
        native != 0 ? native : originScreenDisplayId()
    }

    static func isMain(displayId: CGDirectDisplayID, frame: CGRect, mainDisplayId: CGDirectDisplayID?) -> Bool {
        guard let mainDisplayId else { return frame.minX == 0 && frame.minY == 0 }
        return displayId == mainDisplayId
    }

    static func namesMatch(_ lhs: String, _ rhs: String) -> Bool {
        !lhs.isEmpty &&
            !rhs.isEmpty &&
            lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }

    static func discardingAmbiguousDisplayUUIDs(in monitors: [Monitor]) -> [Monitor] {
        let uuidCounts = monitors.reduce(into: [String: Int]()) { counts, monitor in
            guard let displayUUID = monitor.displayUUID else { return }
            counts[displayUUID, default: 0] += 1
        }
        guard uuidCounts.values.contains(where: { $0 > 1 }) else { return monitors }
        FallbackFiringRecorder.shared.note(.monitor, "duplicateDisplayUUID")

        return monitors.map { monitor in
            guard let displayUUID = monitor.displayUUID,
                  uuidCounts[displayUUID, default: 0] > 1
            else { return monitor }
            return Monitor(
                id: monitor.id,
                displayId: monitor.displayId,
                frame: monitor.frame,
                visibleFrame: monitor.visibleFrame,
                hasNotch: monitor.hasNotch,
                notchRange: monitor.notchRange,
                notchHeight: monitor.notchHeight,
                backingScale: monitor.backingScale,
                physicalSize: monitor.physicalSize,
                name: monitor.name,
                vendorID: monitor.vendorID,
                productID: monitor.productID,
                serialNumber: monitor.serialNumber,
                isMain: monitor.isMain
            )
        }
    }

    private static func notchRange(of screen: NSScreen) -> ClosedRange<CGFloat>? {
        guard let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea,
              left.maxX < right.minX
        else {
            return nil
        }
        return left.maxX ... right.minX
    }

    static func refreshRate(for displayId: CGDirectDisplayID) -> Double {
        guard let mode = CGDisplayCopyDisplayMode(displayId), mode.refreshRate > 0 else {
            FallbackFiringRecorder.shared.note(.monitor, "refreshRateFallback60")
            return 60.0
        }
        return mode.refreshRate
    }

    static func fallback() -> Monitor {
        if NSScreen.main == nil {
            FallbackFiringRecorder.shared.note(.monitor, "nsScreenMainNil")
        }
        let frame = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let displayId = NSScreen.main?.displayId ?? CGMainDisplayID()
        let hasNotch = NSScreen.main?.safeAreaInsets.top ?? 0 > 0
        return Monitor(
            id: .fallback,
            displayId: displayId,
            frame: frame,
            visibleFrame: frame,
            hasNotch: hasNotch,
            notchRange: NSScreen.main.flatMap { notchRange(of: $0) },
            notchHeight: NSScreen.main?.safeAreaInsets.top ?? 0,
            backingScale: NSScreen.main?.backingScaleFactor ?? 1,
            name: "Fallback"
        )
    }
}

struct MonitorNeighborAxes: Equatable {
    let horizontal: Bool
    let vertical: Bool

    static let none = MonitorNeighborAxes(horizontal: false, vertical: false)
}

extension Monitor {
    enum Orientation: String, Codable, CaseIterable, Equatable {
        case horizontal
        case vertical
    }

    func neighborAxes(among monitors: [Monitor]) -> MonitorNeighborAxes {
        var horizontal = false
        var vertical = false
        for other in monitors where other.id != id {
            if (other.frame.minY ..< other.frame.maxY).overlaps(frame.minY ..< frame.maxY) {
                horizontal = true
            }
            if (other.frame.minX ..< other.frame.maxX).overlaps(frame.minX ..< frame.maxX) {
                vertical = true
            }
        }
        return MonitorNeighborAxes(horizontal: horizontal, vertical: vertical)
    }

    var autoOrientation: Orientation {
        frame.width >= frame.height ? .horizontal : .vertical
    }

    var workspaceAnchorPoint: CGPoint {
        frame.topLeftCorner
    }

    func relation(to monitor: Monitor) -> Orientation {
        let otherYRange = monitor.frame.minY ..< monitor.frame.maxY
        let myYRange = frame.minY ..< frame.maxY
        return myYRange.overlaps(otherYRange) ? .horizontal : .vertical
    }

    static func sortedByPosition(_ monitors: [Monitor]) -> [Monitor] {
        monitors.sorted {
            if $0.frame.minX != $1.frame.minX {
                return $0.frame.minX < $1.frame.minX
            }
            return $0.frame.maxY > $1.frame.maxY
        }
    }
}

extension NSScreen {
    var displayId: CGDirectDisplayID? {
        cgDirectDisplayID
    }
}

extension CGRect {
    var topLeftCorner: CGPoint {
        CGPoint(x: minX, y: maxY)
    }
}

extension CGRect {
    func distanceSquared(to point: CGPoint) -> CGFloat {
        // Keep fallback distance calculations aligned with CGRect.contains(_:),
        // which treats maxX/maxY as exclusive bounds.
        let maxInclusiveX = maxX > minX ? maxX.nextDown : minX
        let maxInclusiveY = maxY > minY ? maxY.nextDown : minY
        let clampedX = min(max(point.x, minX), maxInclusiveX)
        let clampedY = min(max(point.y, minY), maxInclusiveY)
        let dx = point.x - clampedX
        let dy = point.y - clampedY
        return dx * dx + dy * dy
    }
}

extension CGPoint {
    func monitorApproximation(in monitors: [Monitor]) -> Monitor? {
        if let containing = monitors.first(where: { $0.frame.contains(self) }) {
            return containing
        }
        return monitors.min(by: { $0.frame.distanceSquared(to: self) < $1.frame.distanceSquared(to: self) })
    }
}

extension Monitor {
    static func isUsableConfiguration(_ monitors: [Monitor]) -> Bool {
        !monitors.isEmpty
            && monitors.allSatisfy { $0.frame.width > 1 && $0.frame.height > 1 }
    }
}
