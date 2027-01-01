// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreAudio
import CoreMediaIO
import Foundation

struct PrivacyActivity: Equatable, Sendable {
    static let unnamed = ""

    var microphone: Set<String>?
    var camera = false
}

final class PrivacyDevices {
    struct Hardware {
        var processes: () -> [AudioObjectID] = ShellAudio.otherProcesses
        var cameras: () -> [CMIOObjectID] = PrivacyDevices.cameras
        var inputRunning: (AudioObjectID) -> Bool? = ShellAudio.isRunningInput
        var cameraRunning: (CMIOObjectID) -> Bool = PrivacyDevices.isRunningSomewhere
        var recordingApp: (AudioObjectID) -> String? = { ShellAudio.app(of: $0)?.bundle }
        var addAudioListener: ((
            AudioObjectID, AudioObjectPropertyAddress, @escaping AudioObjectPropertyListenerBlock
        ) -> OSStatus)?

        var removeAudioListener: ((
            AudioObjectID, AudioObjectPropertyAddress, @escaping AudioObjectPropertyListenerBlock
        ) -> OSStatus)?

        var addVideoListener: ((
            CMIOObjectID, CMIOObjectPropertyAddress, @escaping CMIOObjectPropertyListenerBlock
        ) -> OSStatus)?

        var removeVideoListener: ((
            CMIOObjectID, CMIOObjectPropertyAddress, @escaping CMIOObjectPropertyListenerBlock
        ) -> OSStatus)?
    }

    private struct AudioListener {
        let registration: AudioPropertyListener
        var running = false
        var app: String?
    }

    private struct VideoListener {
        let registration: VideoPropertyListener
        var running = false
    }

    private(set) var activity: PrivacyActivity?
    private let hardware: Hardware
    private let queue: DispatchQueue
    private let onChange: (PrivacyActivity) -> Void
    private var listening = false
    private var generation = 0
    private var audio: [AudioObjectID: AudioListener] = [:]
    private var video: [CMIOObjectID: VideoListener] = [:]

    init(hardware: Hardware = Hardware(), queue: DispatchQueue, onChange: @escaping (PrivacyActivity) -> Void) {
        self.hardware = hardware
        self.queue = queue
        self.onChange = onChange
    }

    var listenerCount: Int {
        audio.count + video.count
    }

    func setListening(_ listening: Bool) {
        guard listening != self.listening else { return }
        self.listening = listening
        generation += 1
        guard listening else {
            removeListeners()
            activity = nil
            return
        }
        listenToAudio()
        listen(to: CMIOObjectID(kCMIOObjectSystemObject), Self.address(kCMIOHardwarePropertyDevices))
        _ = reconcileVideo()
        report()
    }

    func startOverAudio() {
        guard listening else { return }
        removeAudioListeners()
        listenToAudio()
    }

    private func listenToAudio() {
        listen(to: AudioObjectID(kAudioObjectSystemObject), ShellAudio.processesAddress)
        _ = reconcileAudio()
        report()
    }

    private func reconcileAudio() -> Bool {
        let processes = Set(hardware.processes())
        let removed = audio.keys.filter { $0 != kAudioObjectSystemObject && !processes.contains($0) }
        var changed = !removed.isEmpty
        for process in removed {
            if let listener = audio.removeValue(forKey: process) {
                remove(listener.registration)
            }
        }
        for process in processes {
            if let index = audio.index(forKey: process) {
                guard audio.values[index].running, hardware.inputRunning(process) == false else { continue }
                audio.values[index].running = false
                changed = true
            } else {
                listen(to: process, ShellAudio.runningInputAddress)
                if audio[process] != nil {
                    readInput(of: process)
                    changed = true
                }
            }
        }
        return changed
    }

    private func reconcileVideo() -> Bool {
        let cameras = Set(hardware.cameras())
        let removed = video.keys.filter { $0 != kCMIOObjectSystemObject && !cameras.contains($0) }
        var changed = !removed.isEmpty
        for camera in removed {
            if let listener = video.removeValue(forKey: camera) {
                remove(listener.registration)
            }
        }
        for camera in cameras where video[camera] == nil {
            listen(to: camera, Self.address(kCMIODevicePropertyDeviceIsRunningSomewhere))
            if video[camera] != nil {
                video[camera]?.running = hardware.cameraRunning(camera)
                changed = true
            }
        }
        return changed
    }

    private func audioChanged(_ object: AudioObjectID, generation: Int) {
        guard listening, generation == self.generation, audio[object] != nil else { return }
        if object == kAudioObjectSystemObject {
            guard reconcileAudio() else { return }
        } else {
            readInput(of: object)
        }
        report()
    }

    private func readInput(of process: AudioObjectID) {
        let running = hardware.inputRunning(process) ?? false
        audio[process]?.running = running
        audio[process]?.app = running ? hardware.recordingApp(process) : nil
    }

    private func videoChanged(_ object: CMIOObjectID, generation: Int) {
        guard listening, generation == self.generation, video[object] != nil else { return }
        if object == kCMIOObjectSystemObject {
            guard reconcileVideo() else { return }
        } else {
            video[object]?.running = hardware.cameraRunning(object)
        }
        report()
    }

    private func report() {
        var next = PrivacyActivity(camera: video.values.contains(where: \.running))
        for listener in audio.values where listener.running {
            next.microphone = (next.microphone ?? []).union([listener.app ?? PrivacyActivity.unnamed])
        }
        guard next != activity else { return }
        activity = next
        onChange(next)
    }

    private func listen(to object: AudioObjectID, _ address: AudioObjectPropertyAddress) {
        let generation = generation
        let block: AudioObjectPropertyListenerBlock = { [weak self] count, addresses in
            guard UnsafeBufferPointer(start: addresses, count: Int(count)).contains(where: {
                $0.mSelector == address.mSelector && $0.mScope == address.mScope && $0.mElement == address.mElement
            }) else { return }
            self?.audioChanged(object, generation: generation)
        }
        if let add = hardware.addAudioListener {
            if add(object, address, block) == noErr {
                audio[object] = AudioListener(registration: AudioPropertyListener(
                    object: object,
                    address: address,
                    block: block
                ))
            }
        } else if let listener = AudioPropertyListener
            .listen(to: object, address: address, queue: queue, block: block)
        {
            audio[object] = AudioListener(registration: listener)
        }
    }

    private func listen(to object: CMIOObjectID, _ address: CMIOObjectPropertyAddress) {
        let generation = generation
        let block: CMIOObjectPropertyListenerBlock = { [weak self] count, addresses in
            guard UnsafeBufferPointer(start: addresses, count: Int(count)).contains(where: {
                $0.mSelector == address.mSelector && $0.mScope == address.mScope && $0.mElement == address.mElement
            }) else { return }
            self?.videoChanged(object, generation: generation)
        }
        if let add = hardware.addVideoListener {
            if add(object, address, block) == noErr {
                video[object] = VideoListener(registration: VideoPropertyListener(
                    object: object,
                    address: address,
                    block: block
                ))
            }
        } else if let listener = VideoPropertyListener
            .listen(to: object, address: address, queue: queue, block: block)
        {
            video[object] = VideoListener(registration: listener)
        }
    }

    private func remove(_ listener: borrowing AudioPropertyListener) {
        if let block = listener.block, let remove = hardware.removeAudioListener {
            let status = remove(listener.object, listener.address, block)
            if status != noErr { Log.shell.error("Removing a privacy audio listener failed with status \(status)") }
        } else {
            listener.remove(on: queue)
        }
    }

    private func remove(_ listener: borrowing VideoPropertyListener) {
        if let block = listener.block, let remove = hardware.removeVideoListener {
            let status = remove(listener.object, listener.address, block)
            if status != noErr { Log.shell.error("Removing a privacy camera listener failed with status \(status)") }
        } else {
            listener.remove(on: queue)
        }
    }

    private func removeListeners() {
        removeAudioListeners()
        for listener in video.values {
            remove(listener.registration)
        }
        video.removeAll()
    }

    private func removeAudioListeners() {
        for listener in audio.values {
            remove(listener.registration)
        }
        audio.removeAll()
    }

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(selector),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
    }

    private static func cameras() -> [CMIOObjectID] {
        var address = address(kCMIOHardwarePropertyDevices)
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var cameras = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &cameras) == noErr else { return [] }
        return Array(cameras.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    private static func isRunningSomewhere(_ camera: CMIOObjectID) -> Bool {
        var address = address(kCMIODevicePropertyDeviceIsRunningSomewhere)
        var running: UInt32 = 0
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        return CMIOObjectGetPropertyData(camera, &address, 0, nil, size, &used, &running) == noErr && running != 0
    }
}

actor PrivacyDeviceWatch {
    private let queue = DispatchSerialQueue(label: "com.barut.OmniWM.privacy", qos: .userInitiated)
    private var devices: PrivacyDevices?
    private var restarts: AudioPropertyListener?

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    nonisolated func start(_ onChange: @escaping @Sendable (PrivacyActivity) -> Void) {
        queue.async { self.assumeIsolated { $0.listen(onChange) } }
    }

    nonisolated func stop() {
        queue.async { self.assumeIsolated { $0.end() } }
    }

    var listenerCount: Int {
        devices?.listenerCount ?? 0
    }

    func audioServiceRestarted() {
        guard let devices else { return }
        restarts?.remove(on: queue)
        devices.startOverAudio()
        followRestarts()
    }

    private func listen(_ onChange: @escaping @Sendable (PrivacyActivity) -> Void) {
        let devices = PrivacyDevices(queue: queue, onChange: onChange)
        self.devices = devices
        devices.setListening(true)
        followRestarts()
    }

    private func followRestarts() {
        restarts = AudioPropertyListener.listen(
            to: AudioObjectID(kAudioObjectSystemObject), address: ShellAudio.serviceRestartedAddress, queue: queue
        ) { [weak self] _, _ in
            guard let self else { return }
            queue.async { self.assumeIsolated { $0.audioServiceRestarted() } }
        }
    }

    private func end() {
        restarts?.remove(on: queue)
        restarts = nil
        devices?.setListening(false)
        devices = nil
    }
}
