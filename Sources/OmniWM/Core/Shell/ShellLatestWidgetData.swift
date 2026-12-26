// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Synchronization

final class ShellLatestWidgetData: Sendable {
    struct Snapshot: Sendable {
        var revision: UInt64 = 0
        var data = ShellWidgetData()
    }

    struct Bars: Sendable {
        var revision: UInt64 = 0
        var data: [ShellBarKey: ShellBarData] = [:]
    }

    private struct StatusItems {
        var revision: UInt64 = 0
        var data = ShellStatusItemsData()
    }

    private let snapshot = Mutex(Snapshot())
    private let bars = Mutex(Bars())
    private let statusItemStore = Mutex(StatusItems())

    var statusItems: ShellStatusItemsData {
        statusItemStore.withLock { $0.data }
    }

    @discardableResult
    func publish(_ data: ShellWidgetData) -> UInt64 {
        snapshot.withLock { snapshot in
            let changed = data.changedKeys(from: snapshot.data)
            guard changed != 0 else { return 0 }
            snapshot.data = data
            snapshot.revision += 1
            return changed
        }
    }

    func read(after revision: UInt64) -> Snapshot? {
        snapshot.withLock { $0.revision == revision ? nil : $0 }
    }

    func setBars(_ data: [ShellBarKey: ShellBarData]) {
        bars.withLock { bars in
            bars.data = data
            bars.revision += 1
        }
    }

    func bars(after revision: UInt64) -> Bars? {
        bars.withLock { $0.revision == revision ? nil : $0 }
    }

    func setStatusItems(_ data: ShellStatusItemsData) -> UInt64? {
        statusItemStore.withLock { store in
            guard store.data != data else { return nil }
            store.data = data
            store.revision &+= 1
            return store.revision
        }
    }

    func reset() {
        publish(ShellWidgetData())
        setBars([:])
        statusItemStore.withLock { $0.data = ShellStatusItemsData() }
    }
}
