// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMScriptHost

struct ConfigScriptLaunchCapture: Equatable, Sendable {
    let argv: [String]
    let reference: UInt32
    let reads: ConfigScriptReads
}

extension ConfigScriptStage {
    static var launchCaptureCallback: omni_config_launch_capture_callback {
        { context, words, count, reference, reads, location, error, capacity in
            guard let context, let words else { return false }
            do throws(ConfigScriptError) {
                let stage = context.assumingMemoryBound(to: ConfigScriptStage.self)
                let argv = try Self.launchArguments(UnsafeBufferPointer(start: words, count: count))
                let capture = ConfigScriptLaunchCapture(
                    argv: argv, reference: reference, reads: ConfigScriptReads(rawValue: reads)
                )
                let index = stage.pointee.dispatched.count
                stage.pointee.dispatch(.launchCapture(capture), at: location)
                stage.pointee.launchCaptureMask |= UInt64(1) << index
                return true
            } catch let failure {
                return failure.write(to: error, capacity: capacity)
            }
        }
    }

    @inline(__always)
    static func launchArguments(_ words: UnsafeBufferPointer<omni_config_span>) throws(ConfigScriptError) -> [String] {
        var argv: [String] = []
        argv.reserveCapacity(words.count)
        for word in words { argv.append(try Self.string(word)) }
        return argv
    }

    static func launchText(_ argv: [String]) -> String {
        "launch [" + argv.map(\.debugDescription).joined(separator: ", ") + "]"
    }
}
