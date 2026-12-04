// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices

struct NativeNotificationBanner: Equatable, Sendable {
    let affectedBand: CGRect
    let level: Int

    init?(axFrame: CGRect, hostFrame: CGRect, level: Int) {
        let band = CGRect(x: hostFrame.minX, y: axFrame.minY, width: hostFrame.width, height: axFrame.height)
            .intersection(hostFrame)
        guard !axFrame.isEmpty, !band.isEmpty else { return nil }
        affectedBand = band
        self.level = level
    }

    static func visible(for pid: pid_t) throws -> [Self] {
        guard let onScreenWindows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        )
            as? [[String: Any]] else { throw AXErrorWrapper.cannotGetWindowId }
        var hosts: [CGWindowID: (frame: CGRect, level: Int)] = [:]
        for window in onScreenWindows where window[kCGWindowOwnerPID as String] as? pid_t == pid {
            if let id = window[kCGWindowNumber as String] as? CGWindowID,
               let level = window[kCGWindowLayer as String] as? Int, level > 0,
               let bounds = window[kCGWindowBounds as String] as? NSDictionary,
               let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty
            {
                hosts[id] = (frame, level)
            }
        }
        guard !hosts.isEmpty else { return [] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, MenuBarItemLocator.messagingTimeoutSeconds)
        var banners: [Self] = []
        for window in try windows(of: app) {
            guard let id = getWindowId(from: window) else { throw AXErrorWrapper.cannotGetWindowId }
            guard let host = hosts[id] else { continue }
            var remaining = 128
            func visit(_ node: AXUIElement, depth: Int) throws {
                guard depth <= 12, remaining > 0 else { return }
                remaining -= 1
                let subrole = try attribute(node, kAXSubroleAttribute) as? String
                if subrole == "AXNotificationCenterBanner" || subrole == "AXNotificationCenterBannerStack" {
                    guard let frame = try AXAttributeValue.rectValue(attribute(node, "AXFrame")) else {
                        throw AXErrorWrapper.cannotGetAttribute
                    }
                    if let banner = Self(axFrame: frame, hostFrame: host.frame, level: host.level) {
                        banners.append(banner)
                    }
                    return
                }
                guard try attribute(node, kAXIdentifierAttribute) as? String != "AXNotificationListItems",
                      let role = try attribute(node, kAXRoleAttribute) as? String,
                      role == kAXWindowRole || role == kAXGroupRole || role == kAXScrollAreaRole
                else { return }
                for child in try attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                    try visit(child, depth: depth + 1)
                }
            }
            try visit(window, depth: 0)
        }
        return banners
    }

    static func windows(of app: AXUIElement) throws -> [AXUIElement] {
        guard let windows = try attribute(app, kAXWindowsAttribute) as? [AXUIElement] else {
            throw AXErrorWrapper.cannotGetAttribute
        }
        return windows
    }

    private static func attribute(_ element: AXUIElement, _ name: String) throws -> CFTypeRef? {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(element, name as CFString, &value) {
        case .success: return value
        case .attributeUnsupported,
             .noValue: return nil
        default: throw AXErrorWrapper.cannotGetAttribute
        }
    }
}

struct NativeNotificationBannerSubscriptions {
    static let fallbackPollInterval: Duration = .seconds(1)

    private(set) var pending = [
        kAXWindowCreatedNotification,
        kAXLayoutChangedNotification,
        kAXUIElementDestroyedNotification
    ]
    private var installed: Set<String> = []

    mutating func register(_ add: (String) -> AXError) {
        pending = pending.filter { name in
            switch add(name) {
            case .success,
                 .notificationAlreadyRegistered:
                installed.insert(name)
                return false
            case .notificationUnsupported: return false
            default: return true
            }
        }
    }

    func pollInterval(after snapshot: [NativeNotificationBanner]?) -> Duration? {
        guard let snapshot else { return Self.fallbackPollInterval }
        let lifecycleEvent = snapshot.isEmpty ? kAXWindowCreatedNotification : kAXUIElementDestroyedNotification
        if installed.contains(kAXLayoutChangedNotification) || installed.contains(lifecycleEvent) { return nil }
        return Self.fallbackPollInterval
    }
}

@MainActor
final class NativeNotificationBannerWatcher {
    private var subscriptions = NativeNotificationBannerSubscriptions()
    private var observer: AXObserver?
    private var runningApps: NSKeyValueObservation?
    private var agent: NSRunningApplication?
    private var readTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var registrationRetry: Task<Void, Never>?
    private var registrationAttempts = 0
    private var needsRead = false
    var onChange: (([NativeNotificationBanner]) -> Void)?
    private(set) var banners: [NativeNotificationBanner] = [] {
        didSet { if banners != oldValue { onChange?(banners) } }
    }

    isolated deinit { disconnect() }

    func setActive(_ active: Bool) {
        guard active else {
            runningApps = nil
            disconnect()
            return
        }
        guard runningApps == nil else { return }
        runningApps = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.observeAgent() }
        }
        observeAgent()
    }

    private func observeAgent() {
        guard runningApps != nil else { return }
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first
        guard app?.processIdentifier != agent?.processIdentifier else { return }
        disconnect()
        guard let app else { return }
        agent = app
        registerNotifications(for: app.processIdentifier)
        read()
    }

    private func registerNotifications(for pid: pid_t) {
        guard !subscriptions.pending.isEmpty else { return }
        defer { if !subscriptions.pending.isEmpty { retryRegistration(for: pid) } }
        if observer == nil {
            var created: AXObserver?
            guard AXObserverCreate(pid, { _, _, _, context in
                guard let context else { return }
                let watcher = Unmanaged<NativeNotificationBannerWatcher>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { watcher.read() }
            }, &created) == .success, let created else { return }
            observer = created
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        }
        guard let observer else { return }
        let element = AXUIElementCreateApplication(pid)
        let context = Unmanaged.passUnretained(self).toOpaque()
        subscriptions.register { AXObserverAddNotification(observer, element, $0 as CFString, context) }
    }

    private func read() {
        guard let pid = agent?.processIdentifier else { return }
        needsRead = true
        guard readTask == nil else { return }
        readTask = Task { [weak self] in
            while let self, needsRead, !Task.isCancelled {
                needsRead = false
                let snapshot = await Task
                    .detached(priority: .utility) { try? NativeNotificationBanner.visible(for: pid) }
                    .value
                guard !Task.isCancelled else { return }
                if let snapshot { banners = snapshot }
                updatePolling(after: snapshot)
            }
            if !Task.isCancelled { self?.readTask = nil }
        }
    }

    private func retryRegistration(for pid: pid_t) {
        guard registrationRetry == nil else { return }
        let delay = registrationAttempts < 5 ? Duration.milliseconds(250 << registrationAttempts) : .seconds(30)
        registrationAttempts = min(registrationAttempts + 1, 5)
        registrationRetry = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, agent?.processIdentifier == pid else { return }
            registrationRetry = nil
            registerNotifications(for: pid)
            read()
        }
    }

    private func updatePolling(after snapshot: [NativeNotificationBanner]?) {
        guard agent != nil, let interval = subscriptions.pollInterval(after: snapshot) else {
            pollTask?.cancel()
            pollTask = nil
            return
        }
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            try? await Task.sleep(for: interval)
            guard !Task.isCancelled, let self else { return }
            pollTask = nil
            read()
        }
    }

    private func disconnect() {
        registrationRetry?.cancel()
        registrationRetry = nil
        registrationAttempts = 0
        pollTask?.cancel()
        pollTask = nil
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        banners = []
        observer = nil
        subscriptions = NativeNotificationBannerSubscriptions()
        agent = nil
        readTask?.cancel()
        readTask = nil
        needsRead = false
    }
}

extension WorkspaceBarManager {
    func installNativeObservers() {
        menuBarOverflow = NativeMenuBarOverflowWatcher()
        let watcher = NativeNotificationBannerWatcher()
        watcher.onChange = { [weak self] banners in
            guard let self else { return }
            for instance in barsByMonitor.values {
                instance.primary.applyNotificationBanners(banners)
                instance.secondary?.applyNotificationBanners(banners)
            }
        }
        bannerWatcher = watcher
    }
}
