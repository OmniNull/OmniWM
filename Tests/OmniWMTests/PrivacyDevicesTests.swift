// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreAudio
import CoreMediaIO
@testable import OmniWM
import XCTest

@MainActor
final class PrivacyDevicesTests: XCTestCase {
    private struct AudioSubscription {
        let address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    private struct VideoSubscription {
        let address: CMIOObjectPropertyAddress
        let block: CMIOObjectPropertyListenerBlock
    }

    @MainActor
    private final class Hardware {
        var processes: [AudioObjectID] = [10, 20]
        var cameras: [CMIOObjectID] = [30]
        var inputs: [AudioObjectID: Bool] = [:]
        var unreadableInputs: Set<AudioObjectID> = []
        var runningCameras: [CMIOObjectID: Bool] = [:]
        var processReads = 0
        var deviceReads = 0
        var inputReads: [AudioObjectID] = []
        var cameraReads: [CMIOObjectID] = []
        var audioAdds: [AudioObjectID] = []
        var videoAdds: [CMIOObjectID] = []
        var audioRemoves: [AudioObjectID] = []
        var videoRemoves: [CMIOObjectID] = []
        var audio: [AudioObjectID: AudioSubscription] = [:]
        var video: [CMIOObjectID: VideoSubscription] = [:]
        var recordingApps: [AudioObjectID: String] = [:]
        var changes: [PrivacyActivity] = []
        var notifyOnRegistration = false
        var pending: [() -> Void] = []

        func devices() -> PrivacyDevices {
            PrivacyDevices(hardware: operations, queue: .main) { self.changes.append($0) }
        }

        var operations: PrivacyDevices.Hardware {
            PrivacyDevices.Hardware(
                processes: {
                    self.processReads += 1
                    return self.processes
                },
                cameras: {
                    self.deviceReads += 1
                    return self.cameras
                },
                inputRunning: { object in
                    self.inputReads.append(object)
                    return self.unreadableInputs.contains(object) ? nil : self.inputs[object] ?? false
                },
                cameraRunning: { object in
                    self.cameraReads.append(object)
                    return self.runningCameras[object] ?? false
                },
                recordingApp: { self.recordingApps[$0] },
                addAudioListener: { object, address, block in
                    self.audioAdds.append(object)
                    self.audio[object] = AudioSubscription(address: address, block: block)
                    if self.notifyOnRegistration, let topology = self.audio[AudioObjectID(kAudioObjectSystemObject)] {
                        self.pending.append { Self.send(topology.block, [ShellAudio.processesAddress]) }
                    }
                    return noErr
                },
                removeAudioListener: { object, _, _ in
                    self.audioRemoves.append(object)
                    self.audio[object] = nil
                    return noErr
                },
                addVideoListener: { object, address, block in
                    self.videoAdds.append(object)
                    self.video[object] = VideoSubscription(address: address, block: block)
                    if self.notifyOnRegistration, let topology = self.video[CMIOObjectID(kCMIOObjectSystemObject)] {
                        self.pending.append { Self.send(
                            topology.block,
                            [Self.videoAddress(kCMIOHardwarePropertyDevices)]
                        ) }
                    }
                    return noErr
                },
                removeVideoListener: { object, _, _ in
                    self.videoRemoves.append(object)
                    self.video[object] = nil
                    return noErr
                }
            )
        }

        func audioChanged(_ object: AudioObjectID, _ addresses: [AudioObjectPropertyAddress]) throws {
            Self.send(try XCTUnwrap(audio[object]).block, addresses)
        }

        func videoChanged(_ object: CMIOObjectID, _ addresses: [CMIOObjectPropertyAddress]) throws {
            Self.send(try XCTUnwrap(video[object]).block, addresses)
        }

        func drainRegistrationCallbacks() {
            let callbacks = pending
            pending.removeAll()
            for callback in callbacks { callback() }
            XCTAssertTrue(pending.isEmpty)
        }

        static func send(_ block: AudioObjectPropertyListenerBlock, _ addresses: [AudioObjectPropertyAddress]) {
            addresses.withUnsafeBufferPointer { buffer in
                if let base = buffer.baseAddress {
                    block(UInt32(buffer.count), base)
                }
            }
        }

        static func send(_ block: CMIOObjectPropertyListenerBlock, _ addresses: [CMIOObjectPropertyAddress]) {
            addresses.withUnsafeBufferPointer { buffer in
                if let base = buffer.baseAddress {
                    block(UInt32(buffer.count), base)
                }
            }
        }

        static func videoAddress(_ selector: Int) -> CMIOObjectPropertyAddress {
            CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(selector),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
            )
        }
    }

    func testRegistrationCallbacksDrainWithoutRebuildingListenersOrRereadingActivity() {
        let hardware = Hardware()
        hardware.notifyOnRegistration = true
        let devices = hardware.devices()
        defer { devices.setListening(false) }

        devices.setListening(true)
        hardware.drainRegistrationCallbacks()

        XCTAssertEqual(hardware.audioAdds.count, 3)
        XCTAssertEqual(hardware.videoAdds.count, 2)
        XCTAssertTrue(hardware.audioRemoves.isEmpty)
        XCTAssertTrue(hardware.videoRemoves.isEmpty)
        XCTAssertEqual(Set(hardware.inputReads), [10, 20])
        XCTAssertEqual(hardware.inputReads.count, 2)
        XCTAssertEqual(hardware.cameraReads, [30])
        XCTAssertEqual(devices.listenerCount, 5)
        XCTAssertEqual(devices.activity, PrivacyActivity())
    }

    func testUnchangedTopologyOnlyEnumeratesItsOwnDomain() throws {
        let hardware = Hardware()
        let devices = hardware.devices()
        defer { devices.setListening(false) }
        devices.setListening(true)

        for _ in 0 ..< 10 {
            try hardware.audioChanged(AudioObjectID(kAudioObjectSystemObject), [ShellAudio.processesAddress])
        }

        XCTAssertEqual(hardware.processReads, 11)
        XCTAssertEqual(hardware.deviceReads, 1)
        for _ in 0 ..< 10 {
            try hardware.videoChanged(
                CMIOObjectID(kCMIOObjectSystemObject),
                [Hardware.videoAddress(kCMIOHardwarePropertyDevices)]
            )
        }

        XCTAssertEqual(hardware.processReads, 11)
        XCTAssertEqual(hardware.deviceReads, 11)
        XCTAssertEqual(hardware.audioAdds.count, 3)
        XCTAssertEqual(hardware.videoAdds.count, 2)
        XCTAssertTrue(hardware.audioRemoves.isEmpty)
        XCTAssertTrue(hardware.videoRemoves.isEmpty)
        XCTAssertEqual(hardware.inputReads.count, 2)
        XCTAssertEqual(hardware.cameraReads, [30])
    }

    func testTopologyChangesOnlyReconcileChangedObjectsAndClearTheLastActiveObject() throws {
        let hardware = Hardware()
        hardware.recordingApps[10] = "recorder"
        hardware.inputs[10] = true
        hardware.runningCameras[30] = true
        let devices = hardware.devices()
        defer { devices.setListening(false) }
        devices.setListening(true)
        XCTAssertEqual(devices.activity, PrivacyActivity(microphone: ["recorder"], camera: true))

        hardware.processes = [20, 40]
        try hardware.audioChanged(AudioObjectID(kAudioObjectSystemObject), [ShellAudio.processesAddress])

        XCTAssertEqual(hardware.audioRemoves, [10])
        XCTAssertEqual(hardware.audioAdds.count, 4)
        XCTAssertEqual(hardware.audioAdds.last, 40)
        XCTAssertEqual(hardware.inputReads.count, 3)
        XCTAssertEqual(hardware.inputReads.last, 40)
        XCTAssertEqual(hardware.deviceReads, 1)
        XCTAssertEqual(hardware.videoAdds.count, 2)
        XCTAssertTrue(hardware.videoRemoves.isEmpty)
        XCTAssertEqual(hardware.cameraReads, [30])
        XCTAssertEqual(devices.activity, PrivacyActivity(camera: true))

        hardware.cameras = []
        try hardware.videoChanged(
            CMIOObjectID(kCMIOObjectSystemObject),
            [Hardware.videoAddress(kCMIOHardwarePropertyDevices)]
        )

        XCTAssertEqual(hardware.videoRemoves, [30])
        XCTAssertEqual(hardware.processReads, 2)
        XCTAssertEqual(hardware.inputReads.count, 3)
        XCTAssertEqual(devices.activity, PrivacyActivity())
    }

    func testTopologyCallbacksClearAnActiveInputWhoseStopWasMissed() throws {
        let hardware = Hardware()
        hardware.inputs[10] = true
        let devices = hardware.devices()
        defer { devices.setListening(false) }
        devices.setListening(true)
        XCTAssertEqual(devices.activity?.microphone, [PrivacyActivity.unnamed])

        hardware.inputs[10] = false
        hardware.processes = [10, 20, 40]
        try hardware.audioChanged(AudioObjectID(kAudioObjectSystemObject), [ShellAudio.processesAddress])

        XCTAssertEqual(devices.activity, PrivacyActivity())
        XCTAssertEqual(hardware.inputReads.filter { $0 == 10 }.count, 2)
        XCTAssertEqual(hardware.inputReads.filter { $0 == 20 }.count, 1)
    }

    func testTopologyRecheckKeepsAnActiveInputWhoseReadFails() throws {
        let hardware = Hardware()
        hardware.inputs[10] = true
        let devices = hardware.devices()
        defer { devices.setListening(false) }
        devices.setListening(true)

        hardware.unreadableInputs = [10]
        hardware.processes = [10, 20, 40]
        try hardware.audioChanged(AudioObjectID(kAudioObjectSystemObject), [ShellAudio.processesAddress])
        XCTAssertEqual(devices.activity?.microphone, [PrivacyActivity.unnamed])

        hardware.unreadableInputs = []
        hardware.inputs[10] = false
        hardware.processes = [10, 20]
        try hardware.audioChanged(AudioObjectID(kAudioObjectSystemObject), [ShellAudio.processesAddress])
        XCTAssertEqual(devices.activity, PrivacyActivity())
    }

    func testActivityCallbacksFilterAddressesAndReadOnlyTheChangedObject() throws {
        let hardware = Hardware()
        let devices = hardware.devices()
        defer { devices.setListening(false) }
        devices.setListening(true)

        var wrongElement = ShellAudio.runningInputAddress
        wrongElement.mElement += 1
        var wrongScope = ShellAudio.runningInputAddress
        wrongScope.mScope = kAudioDevicePropertyScopeOutput
        try hardware.audioChanged(10, [wrongElement, wrongScope])
        try hardware.audioChanged(AudioObjectID(kAudioObjectSystemObject), [ShellAudio.devicesAddress])
        try hardware.videoChanged(30, [Hardware.videoAddress(kCMIOHardwarePropertyDevices)])
        XCTAssertEqual(hardware.inputReads.count, 2)
        XCTAssertEqual(hardware.cameraReads.count, 1)
        XCTAssertEqual(hardware.processReads, 1)

        hardware.inputs[10] = true
        try hardware.audioChanged(10, [ShellAudio.devicesAddress, ShellAudio.runningInputAddress])
        XCTAssertEqual(hardware.inputReads.count, 3)
        XCTAssertEqual(hardware.inputReads.last, 10)
        XCTAssertEqual(devices.activity, PrivacyActivity(microphone: [PrivacyActivity.unnamed]))

        hardware.inputs[20] = true
        let changes = hardware.changes.count
        try hardware.audioChanged(20, [ShellAudio.runningInputAddress])
        XCTAssertEqual(hardware.changes.count, changes)
        hardware.inputs[10] = false
        try hardware.audioChanged(10, [ShellAudio.runningInputAddress])
        XCTAssertEqual(devices.activity?.microphone, [PrivacyActivity.unnamed])
        hardware.inputs[20] = false
        try hardware.audioChanged(20, [ShellAudio.runningInputAddress])
        XCTAssertEqual(devices.activity, PrivacyActivity())

        hardware.runningCameras[30] = true
        try hardware.videoChanged(30, [
            Hardware.videoAddress(kCMIOHardwarePropertyDevices),
            Hardware.videoAddress(kCMIODevicePropertyDeviceIsRunningSomewhere)
        ])
        XCTAssertEqual(hardware.cameraReads, [30, 30])
        XCTAssertEqual(hardware.processReads, 1)
        XCTAssertEqual(hardware.deviceReads, 1)
        XCTAssertEqual(devices.activity, PrivacyActivity(camera: true))
    }

    func testRemovedAndPreviousLifetimeCallbacksCannotReadOrPublish() throws {
        let hardware = Hardware()
        let devices = hardware.devices()
        defer { devices.setListening(false) }
        devices.setListening(true)
        let oldAudio = try XCTUnwrap(hardware.audio[10])
        let oldVideo = try XCTUnwrap(hardware.video[30])
        let oldAudioTopology = try XCTUnwrap(hardware.audio[AudioObjectID(kAudioObjectSystemObject)])
        let oldVideoTopology = try XCTUnwrap(hardware.video[CMIOObjectID(kCMIOObjectSystemObject)])
        hardware.processes = [20]
        hardware.cameras = []
        try hardware.audioChanged(AudioObjectID(kAudioObjectSystemObject), [ShellAudio.processesAddress])
        try hardware.videoChanged(
            CMIOObjectID(kCMIOObjectSystemObject),
            [Hardware.videoAddress(kCMIOHardwarePropertyDevices)]
        )
        Hardware.send(oldAudio.block, [oldAudio.address])
        Hardware.send(oldVideo.block, [oldVideo.address])
        XCTAssertEqual(hardware.inputReads.count, 2)
        XCTAssertEqual(hardware.cameraReads.count, 1)
        XCTAssertEqual(devices.activity, PrivacyActivity())

        devices.setListening(false)
        XCTAssertEqual(devices.listenerCount, 0)
        XCTAssertTrue(hardware.audio.isEmpty)
        XCTAssertTrue(hardware.video.isEmpty)
        XCTAssertNil(devices.activity)
        hardware.processes = [10]
        hardware.cameras = [30]
        devices.setListening(true)
        let processReads = hardware.processReads
        let deviceReads = hardware.deviceReads
        let inputReads = hardware.inputReads.count
        let cameraReads = hardware.cameraReads.count
        let changes = hardware.changes.count
        hardware.inputs[10] = true
        hardware.runningCameras[30] = true

        Hardware.send(oldAudioTopology.block, [oldAudioTopology.address])
        Hardware.send(oldVideoTopology.block, [oldVideoTopology.address])
        Hardware.send(oldAudio.block, [oldAudio.address])
        Hardware.send(oldVideo.block, [oldVideo.address])

        XCTAssertEqual(hardware.processReads, processReads)
        XCTAssertEqual(hardware.deviceReads, deviceReads)
        XCTAssertEqual(hardware.inputReads.count, inputReads)
        XCTAssertEqual(hardware.cameraReads.count, cameraReads)
        XCTAssertEqual(hardware.changes.count, changes)
        XCTAssertEqual(devices.activity, PrivacyActivity())
    }

    func testStartingOverWithTheAudioServiceKeepsTheCameraAndReadsEveryProcessAgain() throws {
        let hardware = Hardware()
        hardware.runningCameras[30] = true
        hardware.inputs[10] = true
        let devices = hardware.devices()
        defer { devices.setListening(false) }
        devices.setListening(true)
        XCTAssertEqual(devices.activity, PrivacyActivity(microphone: [PrivacyActivity.unnamed], camera: true))
        let changes = hardware.changes.count
        let added = hardware.audioAdds

        hardware.inputs[10] = false
        hardware.inputs[20] = true
        hardware.recordingApps[20] = "recorder"
        devices.startOverAudio()
        XCTAssertEqual(Set(hardware.audioRemoves), Set(added))
        XCTAssertEqual(Set(hardware.audioAdds.dropFirst(added.count)), Set(added))
        XCTAssertTrue(hardware.videoRemoves.isEmpty)
        XCTAssertEqual(hardware.cameraReads, [30])
        XCTAssertEqual(
            Array(hardware.changes.dropFirst(changes)), [PrivacyActivity(microphone: ["recorder"], camera: true)]
        )
    }

    func testTheWatchRemovesEveryListenerWhenItStops() async {
        let watch = PrivacyDeviceWatch()
        let told = expectation(description: "The hardware was read")
        told.assertForOverFulfill = false
        watch.start { _ in told.fulfill() }
        await fulfillment(of: [told], timeout: failureBound)
        for _ in 0 ..< 2 {
            let listening = await watch.listenerCount
            XCTAssertGreaterThanOrEqual(listening, 2)
            await watch.audioServiceRestarted()
        }
        watch.stop()
        let stopped = await watch.listenerCount
        XCTAssertEqual(stopped, 0)
    }
}
