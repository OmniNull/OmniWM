// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum MouseTrace {
    struct Record: Sendable {
        let timestamp: Date
        let uptime: UInt64
        let detail: String
    }

    static let shared = SessionTraceRecorder<Record>(
        sectionTitle: "Mouse Trace",
        capacity: 512
    ) { record in
        "\(record.timestamp.ISO8601Format()) \(record.detail) t_ns=\(record.uptime)"
    }

    static func record(_ detail: @autoclosure () -> String) {
        guard shared.isActive else { return }
        shared.record(Record(timestamp: Date(), uptime: DispatchTime.now().uptimeNanoseconds, detail: detail()))
    }
}
