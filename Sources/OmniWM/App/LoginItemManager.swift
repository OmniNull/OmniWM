// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Observation
import ServiceManagement

@MainActor
protocol LoginItemService {
    func readStatus() async -> SMAppService.Status
    func register() throws
    func unregister() throws
}

private struct MainAppLoginItemService: LoginItemService {
    @concurrent
    nonisolated func readStatus() async -> SMAppService.Status {
        SMAppService.mainApp.status
    }

    func register() throws {
        try SMAppService.mainApp.register()
    }

    func unregister() throws {
        try SMAppService.mainApp.unregister()
    }
}

@MainActor
@Observable
final class LoginItemManager {
    private let service: any LoginItemService
    @ObservationIgnored private var revision = 0

    private(set) var isRefreshing = true
    private(set) var isEnabled = false
    private(set) var requiresApproval = false
    private(set) var lastErrorDescription: String?

    init(service: any LoginItemService = MainAppLoginItemService()) {
        self.service = service
    }

    func refresh() async {
        await updateStatus()
    }

    func setEnabled(_ enabled: Bool) async {
        guard !Task.isCancelled, enabled != isEnabled else { return }
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            await updateStatus(error: error.localizedDescription)
            return
        }
        await updateStatus()
    }

    private func updateStatus(error: String? = nil) async {
        guard !Task.isCancelled else { return }
        revision &+= 1
        let request = revision
        isRefreshing = true
        let status = await service.readStatus()
        guard request == revision else { return }
        isRefreshing = false
        guard !Task.isCancelled else { return }
        lastErrorDescription = error
        isEnabled = status == .enabled
        requiresApproval = status == .requiresApproval
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
