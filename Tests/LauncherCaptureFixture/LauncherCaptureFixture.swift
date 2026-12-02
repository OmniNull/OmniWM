// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

@main
enum LauncherCaptureFixture {
    private enum Action: String {
        case literal
        case sized
        case signal
        case hold
        case inherit
    }

    static func main() throws {
        let argv = CommandLine.arguments
        guard let mode = argv.dropFirst().first.flatMap(Action.init(rawValue:)) else { exit(EXIT_FAILURE) }
        switch mode {
        case .literal:
            let (code, byte) = try (number(argv[2], as: Int32.self), number(argv[3], as: UInt8.self))
            let out = Data(argv.dropFirst(4).flatMap { Array($0.utf8) + [0] })
            try FileHandle.standardOutput.write(contentsOf: out)
            try FileHandle.standardError.write(contentsOf: Data([byte]))
            exit(code)
        case .sized:
            try writeStream(count: argv[2], byte: number(argv[3], as: UInt8.self), to: .standardOutput)
            try writeStream(count: argv[4], byte: number(argv[5], as: UInt8.self), to: .standardError)
        case .signal:
            let code = try number(argv[2], as: Int32.self)
            guard raise(code) == 0 else { throw posixFailure() }
            exit(EXIT_FAILURE)
        case .hold:
            try hold(ready: argv[2], gate: argv[3])
            if argv.count > 6 {
                try writeStream(count: argv[5], byte: UInt8(ascii: "o"), to: .standardOutput)
                try writeStream(count: argv[6], byte: UInt8(ascii: "e"), to: .standardError)
            }
            exit(try number(argv[4], as: Int32.self))
        case .inherit:
            let descendant = Process()
            descendant.executableURL = URL(fileURLWithPath: argv[0])
            descendant.arguments = ["hold", argv[2], argv[3], String(EXIT_SUCCESS)]
            descendant.standardOutput = FileHandle.standardOutput
            descendant.standardError = FileHandle.standardError
            try descendant.run()
            try FileHandle.standardOutput.write(contentsOf: Data(argv[4].utf8))
            try FileHandle.standardError.write(contentsOf: Data(argv[5].utf8))
            _exit(EXIT_SUCCESS)
        }
    }

    private static func writeStream(count: String, byte: UInt8, to handle: FileHandle) throws {
        try handle.write(contentsOf: Data(repeating: byte, count: number(count, as: Int.self)))
    }

    private static func number<T: FixedWidthInteger>(_ text: String, as _: T.Type) throws -> T {
        guard let number = T(text) else { throw POSIXError(.EINVAL) }
        return number
    }

    private static func hold(ready: String, gate: String) throws {
        let gate = open(gate, O_RDONLY | O_CLOEXEC)
        guard gate >= 0 else { throw posixFailure() }
        defer { close(gate) }
        let descriptor = open(ready, O_WRONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw posixFailure() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var pid = getpid()
        try withUnsafeBytes(of: &pid) { try handle.write(contentsOf: Data($0)) }
        try handle.close()
        var byte: UInt8 = 0
        guard read(gate, &byte, MemoryLayout.size(ofValue: byte)) == MemoryLayout.size(ofValue: byte) else {
            throw posixFailure()
        }
    }

    private static func posixFailure() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
