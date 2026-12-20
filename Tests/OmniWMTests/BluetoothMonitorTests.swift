// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class SimulatedBluetoothMonitor: BluetoothMonitor {
    private let attempt: @Sendable (String, Bool) -> Void

    init(value: ShellBluetooth?, attempt: @escaping @Sendable (String, Bool) -> Void) {
        self.attempt = attempt
        super.init(value: value)
    }

    override nonisolated func changeConnection(id: String, connect: Bool) {
        attempt(id, connect)
    }
}

final class BluetoothMonitorTests: XCTestCase {
    func testConnectionCommandsRequireOneDeviceID() {
        let id = "A0-B1-C2-D3-E4-F5"
        XCTAssertEqual(ShellAction("bluetooth connect \(id)"), .bluetooth(.connection(id: id, connect: true)))
        XCTAssertEqual(ShellAction("bluetooth disconnect \(id)"), .bluetooth(.connection(id: id, connect: false)))
        for invalid in ["connect", "disconnect", "pair \(id)", "connect \(id) extra", "disconnect \(id) \(id)"] {
            XCTAssertNil(ShellAction("bluetooth \(invalid)"))
        }
    }

    @MainActor
    func testOnlyAnAvailableDeviceCanChangeConnection() {
        let device = ShellBluetoothDevice(id: "A0-B1-C2-D3-E4-F5", name: "Pods", kind: "headphones", connected: false)
        let connect = ShellBluetoothCommand.connection(id: device.id, connect: true)
        let ready = ShellBluetooth(power: true, access: "granted", devices: [device])
        for snapshot in [
            nil,
            ShellBluetooth(power: false, access: "granted", devices: [device]),
            ShellBluetooth(power: true, access: "denied", devices: [device]),
            ShellBluetooth(power: true, access: "granted")
        ] {
            let monitor = SimulatedBluetoothMonitor(value: snapshot) { _, _ in XCTFail("Device unavailable") }
            monitor.perform(connect, mouseClick: true)
            XCTAssertFalse(monitor.changingConnection)
        }
        let monitor = SimulatedBluetoothMonitor(value: ready) { _, _ in XCTFail("Unexpected connection change") }
        monitor.perform(.connection(id: device.name, connect: true), mouseClick: true)
        monitor.perform(.connection(id: device.id.lowercased(), connect: true), mouseClick: true)
        monitor.perform(.connection(id: device.id, connect: false), mouseClick: true)
        monitor.perform(connect, mouseClick: false)
        XCTAssertFalse(monitor.changingConnection)
    }

    @MainActor
    func testDeviceNotificationsFromABackgroundThreadAreHandledOnMain() async {
        let monitor = BluetoothMonitor()
        let handled = expectation(description: "notifications handled")
        DispatchQueue.global().async {
            monitor.perform(NSSelectorFromString("connected:device:"), with: nil, with: nil)
            monitor.perform(NSSelectorFromString("disconnected:device:"), with: nil, with: nil)
            DispatchQueue.main.async { handled.fulfill() }
        }
        await fulfillment(of: [handled], timeout: failureBound)
    }
}
