// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreBluetooth
import CoreLocation
import EventKit

enum FeatureAccess: String, Codable, CaseIterable, Identifiable {
    case previews, appVolume, wifiName, events, bluetooth, notifications

    enum Way {
        case question, settings, nowhere
    }

    @MainActor private static let location = CLLocationManager()
    @MainActor private static let calendars = EKEventStore()
    @MainActor private static var bluetoothQuestion: BluetoothQuestion?

    var id: Self {
        self
    }

    var page: PrivacyPage {
        switch self {
        case .previews: .screenRecording
        case .appVolume: .systemAudio
        case .wifiName: .location
        case .events: .calendars
        case .bluetooth: .bluetooth
        case .notifications: .fullDiskAccess
        }
    }

    func way(questionsBlocked: Bool = PrivacyAccess.questionsAreBlocked) -> Way {
        switch self {
        case .previews,
             .notifications: .settings
        case .wifiName: .question
        case .appVolume,
             .bluetooth: questionsBlocked ? .settings : .question
        case .events: questionsBlocked ? .nowhere : .question
        }
    }

    @MainActor var current: PrivacyAnswer {
        switch self {
        case .previews:
            let answer = answer(for: PrivacyAccess.screenCapture)
            ScreenCapturePermissionMonitor.shared.note(answer == .granted)
            return answer
        case .appVolume: return answer(for: PrivacyAccess.audioCapture)
        case .bluetooth: return answer(for: PrivacyAccess.bluetooth)
        case .notifications: return answer(for: PrivacyAccess.allFiles)
        case .wifiName:
            return switch Self.location.authorizationStatus {
            case .notDetermined: .unknown
            case .authorized,
                 .authorizedAlways,
                 .authorizedWhenInUse: .granted
            default: .denied
            }
        case .events:
            return switch EKEventStore.authorizationStatus(for: .event) {
            case .notDetermined: .unknown
            case .fullAccess: .granted
            default: .denied
            }
        }
    }

    private func answer(for service: String) -> PrivacyAnswer {
        PrivacyAnswer(
            here: PrivacyAccess.current(for: service) ?? .unknown, listed: PrivacyAccess.listed(for: service),
            comesFromSettings: way() == .settings
        )
    }

    @MainActor
    static func restart() {
        do {
            guard Bundle.main.bundleURL.pathExtension == "app" else { throw AppSelfUpdateError.missingApp }
            try AppSelfUpdater().relaunch()
        } catch {
            let alert = NSAlert()
            alert.messageText = "OmniWM couldn’t restart by itself"
            alert.informativeText = "Quit OmniWM and open it again. Your choices are kept."
            alert.window.level = .floating
            NSApplication.shared.activate()
            alert.runModal()
        }
    }

    @MainActor
    func ask(_ resources: ShellResources?, answered: @escaping @MainActor () -> Void = {}) {
        let macOSAsks = way() == .question || self == .previews && !PrivacyAccess.questionsAreBlocked
        guard macOSAsks, current == .unknown else {
            page.open()
            return
        }
        switch (self, resources) {
        case (.previews, _): _ = CGRequestScreenCaptureAccess()
        case (.notifications, _): page.open()
        case let (.appVolume, resources?): resources.perform(.volume(.permission))
        case let (.wifiName, resources?): resources.perform(.wifi(.authorize))
        case let (.events, resources?): resources.perform(.calendar(.authorize))
        case let (.bluetooth, resources?): resources.perform(.bluetooth(.authorize))
        case (.appVolume, nil): _ = AudioCapturePermission.request { _ in Task { @MainActor in answered() } }
        case (.wifiName, nil): Self.location.requestWhenInUseAuthorization()
        case (.events, nil):
            Self.calendars.requestFullAccessToEvents { _, _ in Task { @MainActor in answered() } }
        case (.bluetooth, nil): Self.bluetoothQuestion = BluetoothQuestion(answered: answered)
        }
    }
}

@MainActor
private final class BluetoothQuestion: NSObject, CBCentralManagerDelegate {
    private let answered: @MainActor () -> Void
    private var manager: CBCentralManager?

    init(answered: @escaping @MainActor () -> Void) {
        self.answered = answered
        super.init()
        manager = CBCentralManager(delegate: self, queue: .main)
    }

    nonisolated func centralManagerDidUpdateState(_: CBCentralManager) {
        MainActor.assumeIsolated { answered() }
    }
}
