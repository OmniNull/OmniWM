// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import ServiceManagement
import XCTest

@MainActor
final class LoginItemManagerTests: XCTestCase {
    private struct StubError: LocalizedError {
        var errorDescription: String? {
            "registration denied"
        }
    }

    private final class FakeLoginItemService: LoginItemService {
        var status: SMAppService.Status = .notRegistered
        var registerCalls = 0
        var unregisterCalls = 0
        var errorToThrow: Error?

        var duringRead: (() async -> Void)?

        func readStatus() async -> SMAppService.Status {
            let snapshot = status
            let callback = duringRead
            duringRead = nil
            await callback?()
            return snapshot
        }

        func register() throws {
            registerCalls += 1
            if let errorToThrow { throw errorToThrow }
            status = .enabled
        }

        func unregister() throws {
            unregisterCalls += 1
            if let errorToThrow { throw errorToThrow }
            status = .notRegistered
        }
    }

    func testCancelledRefreshLeavesTheLastConfirmedStatusAlone() async {
        let service = FakeLoginItemService()
        let manager = LoginItemManager(service: service)
        service.status = .enabled
        await manager.refresh()

        service.status = .requiresApproval
        service.duringRead = {
            XCTAssertTrue(manager.isRefreshing)
            withUnsafeCurrentTask { $0?.cancel() }
        }
        await Task { await manager.refresh() }.value

        XCTAssertFalse(manager.isRefreshing)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertFalse(manager.requiresApproval)
    }

    func testSlowRefreshCannotOverwriteANewerResult() async {
        let service = FakeLoginItemService()
        let manager = LoginItemManager(service: service)
        service.duringRead = {
            service.status = .requiresApproval
            await manager.refresh()
        }
        await manager.refresh()

        XCTAssertFalse(manager.isRefreshing)
        XCTAssertTrue(manager.requiresApproval)
    }

    func testRefreshReflectsCurrentStatus() async {
        let service = FakeLoginItemService()
        service.status = .enabled

        let manager = LoginItemManager(service: service)
        await manager.refresh()

        XCTAssertTrue(manager.isEnabled)
        XCTAssertFalse(manager.requiresApproval)
    }

    func testEnablingRegistersAndRefreshes() async {
        let service = FakeLoginItemService()
        let manager = LoginItemManager(service: service)

        await manager.setEnabled(true)

        XCTAssertEqual(service.registerCalls, 1)
        XCTAssertTrue(manager.isEnabled)
        XCTAssertNil(manager.lastErrorDescription)
    }

    func testDisablingUnregistersAndRefreshes() async {
        let service = FakeLoginItemService()
        service.status = .enabled
        let manager = LoginItemManager(service: service)
        await manager.refresh()

        await manager.setEnabled(false)

        XCTAssertEqual(service.unregisterCalls, 1)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertNil(manager.lastErrorDescription)
    }

    func testRedundantToggleDoesNotCallService() async {
        let service = FakeLoginItemService()
        service.status = .enabled
        let manager = LoginItemManager(service: service)
        await manager.refresh()

        await manager.setEnabled(true)

        XCTAssertEqual(service.registerCalls, 0)
        XCTAssertEqual(service.unregisterCalls, 0)
    }

    func testRequiresApprovalIsNotReportedAsEnabled() async {
        let service = FakeLoginItemService()
        service.status = .requiresApproval
        let manager = LoginItemManager(service: service)
        await manager.refresh()

        XCTAssertFalse(manager.isEnabled)
        XCTAssertTrue(manager.requiresApproval)

        await manager.setEnabled(true)
        XCTAssertEqual(service.registerCalls, 1)
    }

    func testRefreshClearsStaleError() async {
        let service = FakeLoginItemService()
        service.errorToThrow = StubError()
        let manager = LoginItemManager(service: service)

        await manager.setEnabled(true)
        XCTAssertEqual(manager.lastErrorDescription, "registration denied")

        service.errorToThrow = nil
        service.status = .enabled
        await manager.refresh()

        XCTAssertNil(manager.lastErrorDescription)
        XCTAssertTrue(manager.isEnabled)
    }

    func testRegistrationFailureIsSurfacedAndStateRefreshed() async {
        let service = FakeLoginItemService()
        service.errorToThrow = StubError()
        let manager = LoginItemManager(service: service)

        await manager.setEnabled(true)

        XCTAssertEqual(manager.lastErrorDescription, "registration denied")
        XCTAssertFalse(manager.isEnabled)

        service.errorToThrow = nil
        await manager.setEnabled(true)

        XCTAssertTrue(manager.isEnabled)
        XCTAssertNil(manager.lastErrorDescription)
    }
}
