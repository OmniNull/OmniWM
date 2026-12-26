// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class LaunchPermissionsTests: XCTestCase {
    private final class State {
        var accessibilityGranted = false
        var inputMonitoringGranted = false
        var screenRecordingGranted = false
        var requested: [LaunchPermissionKind] = []
    }

    func testRequiredPermissionMatrix() {
        for accessibilityGranted in [false, true] {
            for inputMonitoringGranted in [false, true] {
                let snapshot = LaunchPermissionSnapshot(
                    accessibilityGranted: accessibilityGranted,
                    inputMonitoringGranted: inputMonitoringGranted,
                    screenRecordingGranted: false
                )
                XCTAssertEqual(
                    snapshot.requiredGranted,
                    accessibilityGranted && inputMonitoringGranted
                )
            }
        }
    }

    func testAccessibilityIsRequiredForAllApps() throws {
        guard #available(macOS 27.3, *) else { return }
        let allApps = try XCTUnwrap(AccessibilityAccess.allApps)
        let options = AccessibilityAccess.options(prompts: false) as NSDictionary
        XCTAssertEqual(options[allApps.option] as? String, allApps.target)
    }

    func testScreenRecordingIsOptional() {
        let snapshot = LaunchPermissionSnapshot(
            accessibilityGranted: true,
            inputMonitoringGranted: true,
            screenRecordingGranted: false
        )

        XCTAssertTrue(snapshot.requiredGranted)
        XCTAssertFalse(snapshot.allGranted)
    }

    func testDeclinedScreenRecordingSkipsPromptOnlyWhenRequiredPermissionsAreGranted() {
        let expectations: [[Bool]: Bool] = [
            [true, true, false, false]: true,
            [true, true, false, true]: false,
            [true, true, true, false]: false,
            [true, true, true, true]: false,
            [false, true, false, true]: true,
            [true, false, true, true]: true,
            [false, false, false, true]: true
        ]
        for (flags, expected) in expectations {
            let snapshot = LaunchPermissionSnapshot(
                accessibilityGranted: flags[0],
                inputMonitoringGranted: flags[1],
                screenRecordingGranted: flags[2]
            )
            XCTAssertEqual(snapshot.needsPrompt(screenRecordingDeclined: flags[3]), expected, "\(flags)")
        }
    }

    func testRequestRoutesToSelectedPermissionAndRefreshes() {
        let state = State()
        let model = LaunchPermissionsModel(environment: environment(state), runtimeState: runtimeState())

        model.request(.inputMonitoring)
        XCTAssertEqual(state.requested, [.inputMonitoring])
        XCTAssertFalse(model.snapshot.inputMonitoringGranted)

        state.inputMonitoringGranted = true
        model.refresh()
        XCTAssertTrue(model.snapshot.inputMonitoringGranted)
    }

    func testPrimaryActionDescribesOptionalDegradation() {
        let state = State()
        state.accessibilityGranted = true
        state.inputMonitoringGranted = true
        let model = LaunchPermissionsModel(environment: environment(state), runtimeState: runtimeState())

        XCTAssertEqual(model.primaryActionTitle, "Continue Without Screen Recording")

        state.screenRecordingGranted = true
        model.refresh()
        XCTAssertEqual(model.primaryActionTitle, "Start OmniWM")
    }

    func testConfirmStartPersistsDeclineOnlyOnceRequiredPermissionsAreGranted() {
        let state = State()
        state.accessibilityGranted = true
        let directory = temporaryDirectory()
        let model = LaunchPermissionsModel(
            environment: environment(state),
            runtimeState: RuntimeStateStore(directory: directory, deferSaves: false)
        )
        model.screenRecordingDeclined = true

        XCTAssertFalse(model.confirmStart())
        XCTAssertFalse(RuntimeStateStore(directory: directory, deferSaves: false).screenRecordingPromptDeclined)

        state.inputMonitoringGranted = true
        XCTAssertTrue(model.confirmStart())
        let reopened = RuntimeStateStore(directory: directory, deferSaves: false)
        XCTAssertTrue(reopened.screenRecordingPromptDeclined)
        XCTAssertFalse(LaunchPermissionsModel(environment: environment(state), runtimeState: reopened).needsPrompt)
    }

    private func temporaryDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LaunchPermissionsTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func runtimeState() -> RuntimeStateStore {
        RuntimeStateStore(directory: temporaryDirectory(), deferSaves: false)
    }

    private func environment(_ state: State) -> LaunchPermissionEnvironment {
        LaunchPermissionEnvironment(
            accessibilityGranted: { state.accessibilityGranted },
            requestAccessibility: { state.requested.append(.accessibility) },
            inputMonitoringGranted: { state.inputMonitoringGranted },
            requestInputMonitoring: { state.requested.append(.inputMonitoring) },
            screenRecordingGranted: { state.screenRecordingGranted },
            requestScreenRecording: { state.requested.append(.screenRecording) }
        )
    }
}
