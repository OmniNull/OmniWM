// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
import OmniWMAutomation
import OmniWMIPC

struct DriverError: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

func uptimeNs() -> UInt64 {
    clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
}

enum UnixSocket {
    static func address(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw DriverError("socket path too long: \(path)")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    static func withSockaddr<Result>(
        _ address: inout sockaddr_un,
        _ body: (UnsafePointer<sockaddr>, socklen_t) -> Result
    ) -> Result {
        withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}

struct Reply {
    let line: Data
    let response: IPCResponse
    let sentAt: UInt64
    let receivedAt: UInt64
}

final class IPCLink {
    let fileDescriptor: Int32
    private let token: String?
    private var reader: LineReader

    init(socketPath: String) throws {
        var address = try UnixSocket.address(socketPath)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw DriverError("socket() failed: errno \(errno)") }
        var noSigPipe: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        guard UnixSocket.withSockaddr(&address, { connect(descriptor, $0, $1) }) == 0 else {
            let code = errno
            close(descriptor)
            throw DriverError("connect(\(socketPath)) failed: errno \(code)")
        }
        fileDescriptor = descriptor
        reader = LineReader(fileDescriptor: descriptor)
        token = (try? String(contentsOfFile: IPCSocketPath.secretPath(forSocketPath: socketPath), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    deinit {
        close(fileDescriptor)
    }

    func send(_ request: IPCRequest) throws -> UInt64 {
        let line = try IPCWire.encodeRequestLine(request.authorizing(with: token))
        let sentAt = uptimeNs()
        try line.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let written = write(fileDescriptor, bytes.baseAddress! + offset, bytes.count - offset)
                if written < 0, errno == EINTR { continue }
                guard written > 0 else { throw DriverError("IPC write failed: errno \(errno)") }
                offset += written
            }
        }
        return sentAt
    }

    func exchange(_ request: IPCRequest, within span: UInt64 = Deadline.setupNs) throws -> Reply {
        let sentAt = try send(request)
        return try reply(to: request, sentAt: sentAt, until: Deadline.after(span, from: sentAt))
    }

    func reply(to request: IPCRequest, sentAt: UInt64, until deadline: UInt64) throws -> Reply {
        while true {
            guard let line = try reader.next(until: deadline) else {
                throw DriverError("OmniWM closed the IPC connection")
            }
            let receivedAt = uptimeNs()
            let response = try IPCWire.decodeResponse(from: line)
            if response.id == request.id || response.id.isEmpty {
                return Reply(line: line, response: response, sentAt: sentAt, receivedAt: receivedAt)
            }
        }
    }

    func result(_ request: IPCRequest) throws -> IPCResult.Payload? {
        let response = try exchange(request).response
        guard response.ok else { throw Self.failure(request, response) }
        return response.result?.payload
    }

    static func failure(_ request: IPCRequest, _ response: IPCResponse) -> DriverError {
        DriverError(
            "\(request.kind.rawValue) request failed: \(response.status.rawValue) \(response.code?.rawValue ?? "")"
        )
    }
}

enum Requests {
    static func newID() -> String {
        UUID().uuidString
    }

    static func command(_ words: String..., id: String = newID()) throws -> IPCRequest {
        guard let command = IPCCommandRequest(commandWords: words) else {
            throw DriverError("not a command: \(words.joined(separator: " "))")
        }
        return IPCRequest(id: id, command: command)
    }

    static func window(_ words: String..., id: String = newID()) throws -> IPCRequest {
        guard let window = IPCWindowRequest(actionWords: words) else {
            throw DriverError("not a window action: \(words.joined(separator: " "))")
        }
        return IPCRequest(id: id, window: window)
    }

    static func query(
        _ name: IPCQueryName,
        _ selectors: IPCQuerySelectors = IPCQuerySelectors(),
        fields: [String] = [],
        id: String = newID()
    ) -> IPCRequest {
        IPCRequest(id: id, query: IPCQueryRequest(name: name, selectors: selectors, fields: fields))
    }

    static func capture(_ capture: IPCCaptureRequest, id: String = newID()) -> IPCRequest {
        IPCRequest(id: id, capture: capture)
    }

    static func focusWorkspace(_ name: String, id: String = newID()) -> IPCRequest {
        IPCRequest(id: id, workspace: .focusName(target: WorkspaceTarget(resolvingInput: name)))
    }

    static func subscribe(_ channels: [IPCSubscriptionChannel], id: String = newID()) -> IPCRequest {
        IPCRequest(id: id, subscribe: IPCSubscribeRequest(channels: channels, sendInitial: false))
    }

    static func plain(_ kind: IPCRequestKind, id: String = newID()) -> IPCRequest {
        IPCRequest(id: id, kind: kind)
    }
}
