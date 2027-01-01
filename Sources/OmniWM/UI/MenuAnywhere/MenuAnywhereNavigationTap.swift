// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon

private struct MenuTapContext {
    let keys: MenuNavigationKeys
    var port: CFMachPort?
}

private func routeMenuKey(
    _: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let context = userInfo?.assumingMemoryBound(to: MenuTapContext.self) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port = context.pointee.port { CGEvent.tapEnable(tap: port, enable: true) }
        } else {
            context.pointee.keys.translate(type, event: event)
        }
    }
    return .passUnretained(event)
}

extension MenuNavigationKeys {
    typealias TapFactory = (
        pid_t, CGEventTapPlacement, CGEventTapOptions, CGEventMask, CGEventTapCallBack, UnsafeMutableRawPointer?
    ) -> CFMachPort?

    func translate(_ type: CGEventType, event: CGEvent) {
        guard type == .keyDown,
              let code = UInt32(exactly: event.getIntegerValueField(.keyboardEventKeycode)) else { return }
        let flags = event.flags.rawValue
        let arrow: Int
        if let next, CommandHotkeyTapMatcher.matches(next, keyCode: code, rawFlags: flags) {
            arrow = kVK_DownArrow
        } else if let previous, CommandHotkeyTapMatcher.matches(previous, keyCode: code, rawFlags: flags) {
            arrow = kVK_UpArrow
        } else {
            return
        }
        event.setIntegerValueField(.keyboardEventKeycode, value: Int64(arrow))
        event.flags = []
    }

    @MainActor
    func duringMenu(create: TapFactory, present: () -> Void) {
        guard next != nil || previous != nil else { return present() }
        var context = MenuTapContext(keys: self)
        withUnsafeMutablePointer(to: &context) { pointer in
            guard let tap = create(
                getpid(), .tailAppendEventTap, .defaultTap,
                CGEventMask(1) << CGEventType.keyDown.rawValue, routeMenuKey, pointer
            ) else { return present() }
            defer { CFMachPortInvalidate(tap) }
            guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { return present() }
            pointer.pointee.port = tap
            let loop = CFRunLoopGetMain()
            let mode = CFRunLoopMode(rawValue: RunLoop.Mode.eventTracking.rawValue as CFString)
            CFRunLoopAddSource(loop, source, mode)
            defer { CFRunLoopRemoveSource(loop, source, mode) }
            present()
        }
    }
}
