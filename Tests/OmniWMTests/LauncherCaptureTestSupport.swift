// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
@testable import OmniWM
import Synchronization
import XCTest

@MainActor
enum LauncherCaptureTestSupport {
    static var executable: URL {
        get throws {
            let url = Bundle(for: LauncherCaptureTests.self).bundleURL.deletingLastPathComponent()
                .appendingPathComponent("LauncherCaptureFixture")
            guard FileManager.default.isExecutableFile(atPath: url.path) else {
                throw LauncherFailure("The native capture fixture was not built at \(url.path)")
            }
            return url
        }
    }

    static func command(_ arguments: [String]) throws -> [String] {
        try [executable.path] + arguments
    }

    static func luaArguments(_ arguments: [String]) -> String {
        let escaped = arguments.map { argument in
            let literal = argument.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
            return "\"" + literal + "\""
        }
        return "{ " + escaped.joined(separator: ", ") + " }"
    }

    static func assertReaped(_ pid: pid_t, file: StaticString = #filePath, line: UInt = #line) {
        let probe = kill(pid, 0)
        let failure = errno
        XCTAssertEqual(probe, -1, file: file, line: line)
        XCTAssertEqual(failure, ESRCH, file: file, line: line)
    }
}

@MainActor
final class LauncherCaptureControl {
    private final class ProcessID: Sendable {
        let value = Mutex<pid_t?>(nil)
    }

    private let root: URL
    private let ready: URL
    private let gate: URL
    private let gateDescriptor: Int32
    private let source: any DispatchSourceRead
    private let readiness: XCTestExpectation
    private let processID: ProcessID
    private var released = false

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("capture-control-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let ready = root.appendingPathComponent("ready")
        let gate = root.appendingPathComponent("gate")
        let readiness = XCTestExpectation(description: "The native child opened its control pipe")
        let processID = ProcessID()
        do {
            try Self.makeFIFO(ready)
            try Self.makeFIFO(gate)
            let gateDescriptor = try Self.openFIFO(gate)
            do {
                source = try Self.watchReadiness(ready, processID: processID, readiness: readiness)
            } catch {
                close(gateDescriptor)
                throw error
            }
            self.gateDescriptor = gateDescriptor
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
        self.root = root
        self.ready = ready
        self.gate = gate
        self.readiness = readiness
        self.processID = processID
    }

    isolated deinit {
        try? release()
        source.cancel()
        close(gateDescriptor)
        try? FileManager.default.removeItem(at: root)
    }

    func holdCommand(code: Int32 = EXIT_SUCCESS) throws -> [String] {
        try LauncherCaptureTestSupport.command(["hold", ready.path, gate.path, String(code)])
    }

    func inheritCommand(stdout: String, stderr: String) throws -> [String] {
        try LauncherCaptureTestSupport.command(["inherit", ready.path, gate.path, stdout, stderr])
    }

    func waitForChild(file: StaticString = #filePath, line: UInt = #line) async throws -> pid_t {
        let outcome = await XCTWaiter.fulfillment(of: [readiness], timeout: failureBound)
        XCTAssertEqual(outcome, .completed, file: file, line: line)
        return try XCTUnwrap(processID.value.withLock { $0 }, file: file, line: line)
    }

    func release() throws {
        guard !released else { return }
        var byte: UInt8 = 1
        guard write(gateDescriptor, &byte, MemoryLayout.size(ofValue: byte)) == MemoryLayout.size(ofValue: byte)
        else { throw Self.posixFailure() }
        released = true
    }

    private static func watchReadiness(
        _ url: URL, processID: ProcessID, readiness: XCTestExpectation
    ) throws -> any DispatchSourceRead {
        let descriptor = try openFIFO(url)
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .global())
        source.setEventHandler { @Sendable in
            var pid: pid_t = 0
            let size = MemoryLayout.size(ofValue: pid)
            guard read(descriptor, &pid, size) == size, pid > 0 else { return }
            let first = processID.value.withLock { stored in
                guard stored == nil else { return false }
                stored = pid
                return true
            }
            if first { readiness.fulfill() }
        }
        source.setCancelHandler { @Sendable in close(descriptor) }
        source.resume()
        return source
    }

    private static func makeFIFO(_ url: URL) throws {
        guard mkfifo(url.path, S_IRUSR | S_IWUSR) == 0 else { throw posixFailure() }
    }

    private static func openFIFO(_ url: URL) throws -> Int32 {
        let fd = open(url.path, O_RDWR | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw posixFailure() }
        return fd
    }

    private static func posixFailure() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
