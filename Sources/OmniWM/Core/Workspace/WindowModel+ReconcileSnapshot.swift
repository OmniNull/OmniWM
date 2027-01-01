// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension WindowModel {
    private struct ReconcileWindowOrder {
        let index: EntryIndex
        let workspaceKey: UInt128
        let token: WindowToken
    }

    func containsEntry(where predicate: (borrowing WindowState) -> Bool) -> Bool {
        var index = entries.startIndex
        while index != entries.endIndex {
            if withEntry(at: index, predicate) { return true }
            entries.formIndex(after: &index)
        }
        return false
    }

    func reconcileWindowSnapshots() -> [ReconcileWindowSnapshot] {
        var order: [ReconcileWindowOrder] = []
        do {
            let values = entries.values
            order.reserveCapacity(values.count)
            for index in values.indices {
                let workspaceKey = withUnsafeBytes(of: values[index].workspaceId.uuid) {
                    UInt128(bigEndian: $0.loadUnaligned(as: UInt128.self))
                }
                order.append(ReconcileWindowOrder(index: index, workspaceKey: workspaceKey, token: values[index].token))
            }
        }
        order.sort {
            ($0.workspaceKey, $0.token.pid, $0.token.windowId) < ($1.workspaceKey, $1.token.pid, $1.token.windowId)
        }

        var snapshots: [ReconcileWindowSnapshot] = []
        snapshots.reserveCapacity(order.count)
        for item in order {
            snapshots.append(withEntry(at: item.index) { Self.reconcileWindowSnapshot(of: $0, order: item) })
        }
        return snapshots
    }

    private static func reconcileWindowSnapshot(
        of entry: borrowing WindowState,
        order: ReconcileWindowOrder
    ) -> ReconcileWindowSnapshot {
        ReconcileWindowSnapshot(
            token: order.token,
            workspaceId: entry.workspaceId,
            mode: entry.mode,
            lifecyclePhase: entry.lifecyclePhase,
            observedState: entry.observedState,
            desiredState: entry.desiredState,
            restoreWorkspaceId: entry.restoreIntent?.workspaceId,
            lifetimeAuthority: entry.lifetimeAuthority
        )
    }
}
