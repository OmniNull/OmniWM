// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Synchronization

struct MenuBarItemKey: Hashable, Sendable {
    let bundleID: String
    let ordinal: Int
}

struct MenuBarItemSemanticIdentity: Equatable, Hashable, Sendable {
    let identifier: String?
    let title: String?
    let accessibilityDescription: String?
    let help: String?
}

struct ResolvedMenuBarItem: Sendable {
    let key: MenuBarItemKey
    let pid: pid_t
    let bounds: CGRect
    let semanticIdentity: MenuBarItemSemanticIdentity?

    init(
        key: MenuBarItemKey,
        pid: pid_t,
        bounds: CGRect,
        semanticIdentity: MenuBarItemSemanticIdentity? = nil
    ) {
        self.key = key
        self.pid = pid
        self.bounds = bounds
        self.semanticIdentity = semanticIdentity
    }
}

struct MenuBarItemResolution: Sendable {
    let itemsByBundleID: [String: [ResolvedMenuBarItem]]

    static let empty = MenuBarItemResolution(itemsByBundleID: [:])

    var items: [ResolvedMenuBarItem] {
        itemsByBundleID.values.flatMap { $0 }
    }
}

struct MenuBarItemActivationCandidate: Sendable {
    let pid: pid_t
    let useAXPress: Bool
    var allowsClick = true
}

final class MenuBarItemDispatch: Sendable {
    private let sequence: @Sendable () -> UInt64
    private let sentAfter = Atomic(UInt64.max)

    init(sequence: @escaping @Sendable () -> UInt64) {
        self.sequence = sequence
    }

    func send() {
        sentAfter.store(sequence(), ordering: .releasing)
    }

    func admits(_ event: UInt64) -> Bool {
        event > sentAfter.load(ordering: .acquiring)
    }
}

enum MenuBarItemActivation: Sendable {
    case axPressed
    case clickFrame(CGRect)
    case unavailable
}

enum MenuBarItemLocator {
    static let messagingTimeoutSeconds: Float = 0.1
    private static let settlePollInterval: TimeInterval = 0.05
    private static let locateDeadline: Duration = .seconds(2)

    static func menuTarget(
        matching target: ResolvedMenuBarItem,
        cachedItems: [ResolvedMenuBarItem],
        environment: MenuExtractorEnvironment
    ) throws -> AXUIElement? {
        let deadline = MenuAXDeadline(start: environment.now(), timeout: 0.25)
        let children = try extrasChildren(pid: target.pid, environment: environment, deadline: deadline)
        let names = ["AXIdentifier", "AXTitle", "AXDescription", "AXHelp"]
        var freshItems: [ResolvedMenuBarItem] = []
        freshItems.reserveCapacity(children.count)
        for (index, child) in children.enumerated() {
            let values = try environment.readAttributes(
                child, names as CFArray, deadline.remaining(at: environment.now())
            )
            let attributes = try MenuAXReader.decodeAttributeValues(names: names, values: values)
            var strings: [String: String] = [:]
            for (name, value) in attributes {
                guard let value = value as? String else { throw MenuExtractionError.invalidResponse }
                let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !normalized.isEmpty { strings[name] = normalized }
            }
            let identity = semanticIdentity(includesHelp: children.count > 1) { strings[$0] }
            freshItems.append(ResolvedMenuBarItem(
                key: MenuBarItemKey(bundleID: target.key.bundleID, ordinal: index),
                pid: target.pid, bounds: .zero, semanticIdentity: identity
            ))
        }
        guard let match = HiddenBarActivationPolicy.activationTarget(
            for: target.key, cachedItems: cachedItems, cachedIcons: [:],
            freshItems: freshItems, freshIcons: [:]
        ) else { return nil }
        return children[match.key.ordinal]
    }

    static func resolveItems(
        candidates: [MenuBarAppCandidate],
        bundleIDs: Set<String>,
        allowEmptyBundleIDs: Set<String>,
        job: RunLoopJob
    ) throws -> MenuBarItemResolution {
        guard !bundleIDs.isEmpty else { return .empty }

        var resolved: [String: [ResolvedMenuBarItem]] = [:]
        let clock = ContinuousClock()
        var tracker = MenuBarItemSampleTracker(clock: clock, startedAt: clock.now)
        while resolved.count < bundleIDs.count {
            guard tracker.shouldContinue(at: clock.now) else { break }
            try job.checkCancellation()
            let agent = HostedItemIndex()
            for bundleID in bundleIDs where resolved[bundleID] == nil {
                try job.checkCancellation()
                if let items = try resolveStableItems(bundleID: bundleID, tracker: &tracker, sample: {
                    try itemSample(
                        candidates: candidates,
                        bundleID: bundleID,
                        allowEmpty: allowEmptyBundleIDs.contains(bundleID),
                        agent: agent,
                        job: job
                    )
                }) {
                    resolved[bundleID] = items
                }
            }
            if resolved.count < bundleIDs.count {
                Thread.sleep(forTimeInterval: settlePollInterval)
            }
        }
        let agent = HostedItemIndex()
        for bundleID in allowEmptyBundleIDs where resolved[bundleID] == nil {
            try job.checkCancellation()
            guard let pid = tracker.authoritativeEmptyPID(for: bundleID),
                  let sample = try itemSample(
                      candidates: candidates,
                      bundleID: bundleID,
                      allowEmpty: true,
                      agent: agent,
                      job: job
                  ),
                  sample.pid == pid, sample.items.isEmpty
            else { continue }
            resolved[bundleID] = []
        }
        return MenuBarItemResolution(itemsByBundleID: resolved)
    }

    private static func resolveStableItems(
        bundleID: String,
        tracker: inout MenuBarItemSampleTracker,
        sample takeSample: () throws -> (pid: pid_t, items: [MenuBarItemElement])?
    ) throws -> [ResolvedMenuBarItem]? {
        let attempt = tracker.beginAttempt(for: bundleID)
        guard let sample = try takeSample() else {
            tracker.discardSample(for: bundleID)
            return nil
        }
        let frames = sample.items.map(\.frame)
        guard tracker.recordSample(pid: sample.pid, frames: frames, for: bundleID, attempt: attempt) else {
            return nil
        }
        return sample.items.enumerated().map { ordinal, item in
            ResolvedMenuBarItem(
                key: MenuBarItemKey(bundleID: bundleID, ordinal: ordinal),
                pid: sample.pid,
                bounds: item.frame,
                semanticIdentity: semanticIdentity(of: item.element, includesHelp: sample.items.count > 1)
            )
        }
    }

    static func fallback(for candidate: MenuBarItemActivationCandidate, frame: CGRect) -> MenuBarItemActivation {
        candidate.allowsClick ? .clickFrame(frame) : .unavailable
    }

    static func activate(
        candidates: [MenuBarItemActivationCandidate],
        target: ResolvedMenuBarItem,
        settles: Bool = true,
        dispatched: MenuBarItemDispatch? = nil,
        job: RunLoopJob
    ) throws -> MenuBarItemActivation {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: locateDeadline)
        var previousFrames: [pid_t: CGRect] = [:]

        while clock.now < deadline {
            try job.checkCancellation()
            let agent = HostedItemIndex()
            for candidate in candidates where candidate.pid == target.pid {
                try job.checkCancellation()
                guard let elements = itemElements(pid: candidate.pid, agent: agent),
                      target.key.ordinal < elements.count
                else {
                    previousFrames.removeValue(forKey: candidate.pid)
                    continue
                }
                let item = elements[target.key.ordinal]
                guard item.frame == target.bounds else {
                    previousFrames.removeValue(forKey: candidate.pid)
                    continue
                }
                if !settles || item.frame == previousFrames[candidate.pid] {
                    try job.checkCancellation()
                    guard semanticIdentity(of: item.element, includesHelp: elements.count > 1) == target
                        .semanticIdentity
                    else { return .unavailable }
                    if usesAXPress(for: candidate, hosted: item.hosted) {
                        dispatched?.send()
                        let result = performAXAction(
                            item.element,
                            "AXPress" as CFString,
                            noteKey: "hiddenBarAXPressFailed"
                        )
                        MouseTrace.record("status.axPress pid=\(target.pid) result=\(result.rawValue)")
                        if result == .success { return .axPressed }
                    }
                    return fallback(for: candidate, frame: item.frame, hosted: item.hosted)
                }
                previousFrames[candidate.pid] = item.frame
            }
            guard settles else { break }
            Thread.sleep(forTimeInterval: settlePollInterval)
        }
        return .unavailable
    }

    private static let hitTargetRetryInterval: TimeInterval = 0.05

    static func isHitTarget(
        _ target: ResolvedMenuBarItem,
        retryingUntil deadline: ContinuousClock.Instant?,
        job: RunLoopJob
    ) -> Bool {
        let hosted = HostedItemIndex(expired: { job.isCancelled })
        guard !job.isCancelled,
              let owner = NSRunningApplication(processIdentifier: target.pid),
              owner.bundleIdentifier == target.key.bundleID,
              let items = itemElements(pid: target.pid, agent: hosted, job: job),
              items.indices.contains(target.key.ordinal)
        else { return false }
        let item = items[target.key.ordinal]
        guard item.frame == target.bounds, !job.isCancelled else { return false }
        let element = bounded(item.element)
        let identity = semanticIdentity(includesHelp: items.count > 1) {
            job.isCancelled ? nil : stringAttribute($0, of: element)
        }
        guard identity == target.semanticIdentity, !job.isCancelled else { return false }
        let systemWide = AXUIElementCreateSystemWide()
        let point = item.frame.center
        func isHit() -> Bool {
            var hit: AXUIElement?
            return AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit) == .success
                && hit.map { CFEqual($0, item.element) } == true
        }
        guard let deadline else { return isHit() }
        while !job.isCancelled, ContinuousClock.now < deadline {
            if isHit() { return true }
            Thread.sleep(forTimeInterval: hitTargetRetryInterval)
        }
        return false
    }

    private static func itemSample(
        candidates: [MenuBarAppCandidate],
        bundleID: String,
        allowEmpty: Bool,
        agent: HostedItemIndex,
        job: RunLoopJob
    ) throws -> (pid: pid_t, items: [MenuBarItemElement])? {
        var emptyPID: pid_t?
        for candidate in candidates where candidate.bundleID == bundleID {
            try job.checkCancellation()
            guard let items = itemElements(pid: candidate.pid, agent: agent) else { continue }
            if !items.isEmpty {
                return (candidate.pid, items)
            }
            if emptyPID == nil {
                emptyPID = candidate.pid
            }
        }
        guard allowEmpty, let emptyPID else { return nil }
        return (emptyPID, [])
    }

    struct MenuBarItemElement {
        let element: AXUIElement
        let frame: CGRect
        var hosted = false
    }

    private static func itemElements(
        pid: pid_t,
        agent: HostedItemIndex,
        job: RunLoopJob? = nil
    ) -> [MenuBarItemElement]? {
        guard job?.isCancelled != true else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, messagingTimeoutSeconds)
        defer { AXUIElementSetMessagingTimeout(appElement, 0) }

        var extrasRef: CFTypeRef?
        let extrasResult = AXUIElementCopyAttributeValue(appElement, "AXExtrasMenuBar" as CFString, &extrasRef)
        if extrasResult == .noValue { return agent.items(for: pid) }
        guard extrasResult == .success, job?.isCancelled != true,
              let extras = extrasRef, CFGetTypeID(extras) == AXUIElementGetTypeID()
        else { return nil }

        let extrasElement = unsafeDowncast(extras as AnyObject, to: AXUIElement.self)
        var childrenRef: CFTypeRef?
        let extrasForRead = job == nil ? extrasElement : bounded(extrasElement)
        guard AXUIElementCopyAttributeValue(extrasForRead, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement]
        else { return nil }

        var items: [MenuBarItemElement] = []
        items.reserveCapacity(children.count)
        for child in children {
            guard job?.isCancelled != true,
                  let frame = frame(of: job == nil ? child : bounded(child)), !frame.isEmpty
            else { return nil }
            items.append(MenuBarItemElement(
                element: child,
                frame: frame
            ))
        }
        return items.sorted { $0.frame.minX < $1.frame.minX }
    }

    private static func semanticIdentity(
        of element: AXUIElement,
        includesHelp: Bool
    ) -> MenuBarItemSemanticIdentity? {
        semanticIdentity(includesHelp: includesHelp) { stringAttribute($0, of: element) }
    }

    private static func semanticIdentity(
        includesHelp: Bool,
        read: (String) -> String?
    ) -> MenuBarItemSemanticIdentity? {
        if let identifier = read("AXIdentifier") {
            return MenuBarItemSemanticIdentity(
                identifier: identifier,
                title: nil,
                accessibilityDescription: nil,
                help: nil
            )
        }
        let identity = MenuBarItemSemanticIdentity(
            identifier: nil,
            title: read(kAXTitleAttribute),
            accessibilityDescription: read(kAXDescriptionAttribute),
            help: includesHelp ? read(kAXHelpAttribute) : nil
        )
        guard identity.identifier != nil || identity.title != nil
            || identity.accessibilityDescription != nil || identity.help != nil
        else { return nil }
        return identity
    }

    private static func stringAttribute(_ attribute: String, of element: AXUIElement) -> String? {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &valueRef) == .success,
              let value = valueRef as? String
        else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXFrame" as CFString, &valueRef) == .success else { return nil }
        return AXAttributeValue.rectValue(valueRef)
    }
}

extension MenuBarItemLocator {
    static func currentItems(
        candidates: [MenuBarAppCandidate],
        agent: HostedItemIndex = HostedItemIndex(),
        job: RunLoopJob
    ) throws -> [String: [ResolvedMenuBarItem]] {
        var resolved: [String: [ResolvedMenuBarItem]] = [:]
        for candidate in candidates where resolved[candidate.bundleID]?.isEmpty != false {
            try job.checkCancellation()
            guard let elements = itemElements(pid: candidate.pid, agent: agent, job: job) else { continue }
            resolved[candidate.bundleID] = elements.enumerated().map { ordinal, item in
                ResolvedMenuBarItem(
                    key: MenuBarItemKey(bundleID: candidate.bundleID, ordinal: ordinal),
                    pid: candidate.pid,
                    bounds: item.frame,
                    semanticIdentity: semanticIdentity(of: item.element, includesHelp: elements.count > 1)
                )
            }
        }
        return resolved
    }
}
