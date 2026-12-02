// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

@MainActor
final class OverviewInputSession {
    private let environment: OverviewEnvironment
    private weak var wmController: WMController?
    private var reservesKeyboard = false
    private var localEventMonitor: Any?
    private var applicationDidResignObserver: NSObjectProtocol?
    private var screenParametersObserver: NSObjectProtocol?
    private var inputHandler: OverviewInputHandler?
    private var onResignActive: (() -> Void)?
    private var onDisplayChange: (() -> Void)?

    init(environment: OverviewEnvironment, wmController: WMController) {
        self.environment = environment
        self.wmController = wmController
    }

    func start(
        inputHandler: OverviewInputHandler?,
        onResignActive: @escaping () -> Void,
        onDisplayChange: @escaping () -> Void
    ) {
        self.inputHandler = inputHandler
        self.onResignActive = onResignActive
        self.onDisplayChange = onDisplayChange
        refreshShortcutsIfActive()
        installLocalEventMonitor()
        installApplicationDidResignObserver()
        installScreenParametersObserver()
    }

    func claimKeyboard() {
        guard !reservesKeyboard, let inputHandler, let wmController else { return }
        reservesKeyboard = true
        wmController.hotkeys.setOverviewShortcutChords(inputHandler.shortcuts.overviewChords)
    }

    func refreshShortcutsIfActive() {
        guard let inputHandler, let wmController else { return }
        let shortcuts = wmController.presentationShortcuts()
        inputHandler.shortcuts = shortcuts
        if reservesKeyboard {
            wmController.hotkeys.setOverviewShortcutChords(shortcuts.overviewChords)
        }
    }

    func releaseKeyboard() {
        guard reservesKeyboard else { return }
        reservesKeyboard = false
        wmController?.hotkeys.setOverviewShortcutChords([])
    }

    func stop() {
        releaseKeyboard()
        removeLocalEventMonitor()
        removeApplicationDidResignObserver()
        removeScreenParametersObserver()
        inputHandler = nil
        onResignActive = nil
        onDisplayChange = nil
    }

    private func installLocalEventMonitor() {
        removeLocalEventMonitor()
        localEventMonitor = environment.addLocalEventMonitor([.keyDown, .magnify]) { [weak self] event in
            guard let self else { return event }
            let handled = if event.type == .magnify {
                self.inputHandler?.handleMagnification(event) == true
            } else {
                self.inputHandler?.handleKeyDown(event) == true
            }
            return handled ? nil : event
        }
    }

    private func removeLocalEventMonitor() {
        if let localEventMonitor {
            environment.removeEventMonitor(localEventMonitor)
            self.localEventMonitor = nil
        }
    }

    private func installApplicationDidResignObserver() {
        removeApplicationDidResignObserver()
        applicationDidResignObserver = environment.notificationCenter.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onResignActive?()
            }
        }
    }

    private func removeApplicationDidResignObserver() {
        if let applicationDidResignObserver {
            environment.notificationCenter.removeObserver(applicationDidResignObserver)
            self.applicationDidResignObserver = nil
        }
    }

    private func installScreenParametersObserver() {
        removeScreenParametersObserver()
        screenParametersObserver = environment.notificationCenter.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onDisplayChange?()
            }
        }
    }

    private func removeScreenParametersObserver() {
        if let screenParametersObserver {
            environment.notificationCenter.removeObserver(screenParametersObserver)
            self.screenParametersObserver = nil
        }
    }
}
