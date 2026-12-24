// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@preconcurrency import AppKit
@preconcurrency import Carbon
@preconcurrency import CoreGraphics
import Foundation

// A tracking menu consumes its keys in a nested loop that local event monitors never see, so the
// palette's result chords become arrow keys before they arrive.
@MainActor
final class MenuAnywhereNavigationTap {
    typealias Factory = (
        CGEventTapLocation, CGEventTapPlacement, CGEventTapOptions, CGEventMask, CGEventTapCallBack,
        UnsafeMutableRawPointer?
    ) -> CFMachPort?

    private static let trackingMode = CFRunLoopMode(rawValue: RunLoop.Mode.eventTracking.rawValue as CFString)
    private let frontmostProcessIdentifier: @MainActor () -> pid_t?
    private let createTap: Factory
    private var trackingProcessIdentifier: pid_t?
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var next: [KeyBinding] = []
    private var previous: [KeyBinding] = []

    var isActive: Bool {
        tap != nil
    }

    init(
        frontmostProcessIdentifier: @escaping @MainActor () -> pid_t? = {
            NSWorkspace.shared.frontmostApplication?.processIdentifier
        },
        createTap: @escaping Factory = CGEvent.tapCreate
    ) {
        self.frontmostProcessIdentifier = frontmostProcessIdentifier
        self.createTap = createTap
    }

    func start(next: [KeyBinding], previous: [KeyBinding]) {
        guard tap == nil, !next.isEmpty || !previous.isEmpty,
              let frontmost = frontmostProcessIdentifier(), frontmost > 0 else { return }
        self.next = next
        self.previous = previous
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.tapDisabledByTimeout.rawValue)
            | (1 << CGEventType.tapDisabledByUserInput.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let navigation = Unmanaged<MenuAnywhereNavigationTap>.fromOpaque(userInfo).takeUnretainedValue()
            return MainActor.assumeIsolated {
                navigation.handle(type: type, event: event)
            }
        }
        guard let created = createTap(
            .cgSessionEventTap, .tailAppendEventTap, .defaultTap, CGEventMask(mask), callback,
            Unmanaged.passUnretained(self).toOpaque()
        ) else {
            self.next = []
            self.previous = []
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0) else {
            CFMachPortInvalidate(created)
            self.next = []
            self.previous = []
            return
        }
        trackingProcessIdentifier = frontmost
        tap = created
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, Self.trackingMode)
    }

    func stop() {
        trackingProcessIdentifier = nil
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, Self.trackingMode)
        }
        EventTapTeardown.tearDown(tap: &tap, runLoopSource: &runLoopSource)
        next = []
        previous = []
    }

    func arrowKeyCode(for event: CGEvent) -> CGKeyCode? {
        // Session-tap events are not reliably targeted at the process hosting the tracking menu.
        guard event.type == .keyDown, let trackingProcessIdentifier else { return nil }
        guard frontmostProcessIdentifier() == trackingProcessIdentifier else {
            self.trackingProcessIdentifier = nil
            return nil
        }
        let keyCode = UInt32(event.getIntegerValueField(.keyboardEventKeycode))
        let rawFlags = UInt64(event.flags.rawValue)
        let matches: ([KeyBinding]) -> Bool = { chords in
            chords.contains { CommandHotkeyTapMatcher.matches($0, keyCode: keyCode, rawFlags: rawFlags) }
        }
        if matches(next) { return CGKeyCode(kVK_DownArrow) }
        if matches(previous) { return CGKeyCode(kVK_UpArrow) }
        return nil
    }

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        } else if let arrow = arrowKeyCode(for: event) {
            event.setIntegerValueField(.keyboardEventKeycode, value: Int64(arrow))
            event.flags = []
        }
        return Unmanaged.passUnretained(event)
    }
}
