// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Darwin
import Dispatch
import Foundation
import OmniWMIPC
import Synchronization

struct FixtureEvent: Codable, Sendable {
    static let geometryEvents: Set = ["opened", "framed", "moved", "resized"]

    let event: String
    let label: String?
    let pid: Int32
    let window: Int?
    let visible: Bool?
    let frame: [Double]?
    let message: String?
    let tNs: UInt64

    enum CodingKeys: String, CodingKey {
        case event, label, pid, window, visible, frame, message
        case tNs = "t_ns"
    }

    var rect: CGRect? {
        guard let frame, frame.count == 4 else { return nil }
        return CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3])
    }
}

enum Observation: Sendable {
    case focus(IPCFocusedWindowSnapshot?, eventId: String)
    case activeWorkspace(IPCActiveWorkspaceQueryResult)
    case windowsChanged
    case response(id: String, ok: Bool)
    case fixture(FixtureEvent)
}

struct Stamped: Sendable {
    let time: UInt64
    let arrival: UInt64
    let observation: Observation
}

struct ReadTimeout: Error, CustomStringConvertible {
    let description = "no reply before the deadline"
}

final class EventHub: Sendable {
    private let entries = Mutex<[Stamped]>([])
    private let arrivals = DispatchSemaphore(value: 0)

    var mark: Int {
        entries.withLock { $0.count }
    }

    func append(_ stamped: Stamped) {
        entries.withLock { $0.append(stamped) }
        arrivals.signal()
    }

    func snapshot() -> [Stamped] {
        entries.withLock { $0 }
    }

    func first<Value>(after mark: Int, until deadline: UInt64, _ match: (Stamped) -> Value?) -> Value? {
        while arrivals.wait(timeout: .now()) == .success {}
        var cursor = mark
        while true {
            let fresh = entries.withLock { entries -> [Stamped] in
                defer { cursor = entries.count }
                return Array(entries[min(cursor, entries.count)...])
            }
            for stamped in fresh {
                if let value = match(stamped) { return value }
            }
            guard Deadline.wait(arrivals, until: deadline) else { return nil }
        }
    }

    @discardableResult
    func startIPCReader(fileDescriptor: Int32) -> DispatchSemaphore {
        let finished = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [self] in
            defer { finished.signal() }
            var reader = LineReader(fileDescriptor: fileDescriptor)
            while let line = try? reader.next() {
                let arrivedAt = uptimeNs()
                if let event = try? IPCWire.decodeEvent(from: line) {
                    append(Stamped(time: arrivedAt, arrival: arrivedAt, observation: Self.observation(event)))
                } else if let response = try? IPCWire.decodeResponse(from: line) {
                    let observation = Observation.response(id: response.id, ok: response.ok)
                    append(Stamped(time: arrivedAt, arrival: arrivedAt, observation: observation))
                }
            }
        }
        return finished
    }

    func startFixtureReader(fileDescriptor: Int32) {
        Thread.detachNewThread { [self] in
            var reader = LineReader(fileDescriptor: fileDescriptor)
            let decoder = JSONDecoder()
            while let line = try? reader.next() {
                let arrivedAt = uptimeNs()
                guard let event = try? decoder.decode(FixtureEvent.self, from: line) else { continue }
                append(Stamped(time: event.tNs, arrival: arrivedAt, observation: .fixture(event)))
            }
        }
    }

    private static func observation(_ event: IPCEventEnvelope) -> Observation {
        switch event.result.payload {
        case let .focusedWindow(result):
            .focus(result.window, eventId: event.id)
        case let .activeWorkspace(result):
            .activeWorkspace(result)
        default:
            .windowsChanged
        }
    }
}

struct LineReader {
    let fileDescriptor: Int32
    private var pending: [UInt8] = []
    private var chunk = [UInt8](repeating: 0, count: 1 << 16)

    init(fileDescriptor: Int32) {
        self.fileDescriptor = fileDescriptor
    }

    mutating func next(until deadline: UInt64? = nil) throws -> Data? {
        while true {
            if let newline = pending.firstIndex(of: 0x0A) {
                let line = Data(pending[..<newline])
                pending.removeSubrange(...newline)
                return line
            }
            if let deadline {
                let now = uptimeNs()
                guard now < deadline else { throw ReadTimeout() }
                var ready = pollfd(fd: fileDescriptor, events: Int16(POLLIN), revents: 0)
                guard poll(&ready, 1, Deadline.milliseconds(until: deadline, from: now)) > 0 else { continue }
            }
            let count = chunk.withUnsafeMutableBytes { read(fileDescriptor, $0.baseAddress!, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }
            pending.append(contentsOf: chunk[..<count])
        }
    }
}
