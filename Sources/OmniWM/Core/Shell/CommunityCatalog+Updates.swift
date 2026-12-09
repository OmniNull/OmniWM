// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

extension CommunityCatalog {
    func requestUpdate(_ listing: CommunityListing) async {
        guard case .update = status(of: listing), let receipt = receipt(for: listing),
              !isRemoved(listing) else { return }
        guard listing.kind != .palette else { return await requestPaletteUpdate(listing, receipt: receipt) }
        do {
            guard let prepared = try await prepareUpdate(listing, receipt: receipt),
                  receipt == self.receipt(for: listing), isCurrent(listing) else { return }
            let added = listing.package.map { Self.addedCapabilities($0, since: receipt, network: false) } ?? []
            let hosts = prepared.delta.changes.filter { !$0.added.isEmpty }
            if prepared.editedLocally || !added.isEmpty || !hosts.isEmpty {
                pendingUpdate = PendingUpdate(
                    listing: listing, addedCapabilities: added, addedHosts: hosts,
                    editedLocally: prepared.editedLocally, receipt: receipt, prepared: prepared
                )
            } else {
                await commit(listing, prepared, confirmedEdits: false)
            }
        } catch {
            notice = Self.message(for: error)
        }
    }

    func update(_ listing: CommunityListing, confirmedEdits: Bool) async {
        let confirmed = pendingUpdate
        pendingUpdate = nil
        guard isCurrent(listing) else { return }
        guard case .update = status(of: listing), let receipt = receipt(for: listing) else { return }
        if let confirmed, confirmed.listing != listing || confirmed.receipt != receipt {
            notice = "\(listing.name) changed. Review the update again."
            return
        }
        if let prepared = confirmed?.prepared {
            await commit(listing, prepared, confirmedEdits: confirmedEdits)
        } else if listing.kind == .palette {
            await applyUpdate(listing, receipt: receipt, confirmedEdits: confirmedEdits)
        } else {
            do {
                guard let prepared = try await prepareUpdate(listing, receipt: receipt) else { return }
                await commit(listing, prepared, confirmedEdits: confirmedEdits)
            } catch {
                notice = Self.message(for: error)
            }
        }
    }
}

extension CommunityCatalog {
    private func applyUpdate(
        _ listing: CommunityListing, receipt: ShellStyleInstaller.Receipt, confirmedEdits: Bool
    ) async {
        guard !isRemoved(listing) else { return }
        let expected = ShellStyleInstaller.Expectation(receipt: receipt, confirmedEdits: confirmedEdits)
        await perform(listing.id) { [self] in try await place(listing, expected: expected) }
    }

    private func requestPaletteUpdate(_ listing: CommunityListing, receipt: ShellStyleInstaller.Receipt) async {
        let name = listing.name
        let shell = configuration.shellDirectory
        let changed = await Task.detached {
            (try? ShellStyleInstaller.paletteHasChanges(name, in: shell, from: receipt)) ?? true
        }.value
        guard receipt == self.receipt(for: listing) else { return }
        let added = listing.package.map { Self.addedCapabilities($0, since: receipt) } ?? []
        if changed || !added.isEmpty {
            pendingUpdate = PendingUpdate(
                listing: listing, addedCapabilities: added, addedHosts: [], editedLocally: changed,
                receipt: receipt, prepared: nil
            )
        } else {
            await applyUpdate(listing, receipt: receipt, confirmedEdits: false)
        }
    }

    private func isCurrent(_ listing: CommunityListing) -> Bool {
        guard !isRemoved(listing), sorted.contains(listing) else {
            notice = "\(listing.name) changed. Review the update again."
            return false
        }
        return true
    }

    private func prepareUpdate(
        _ listing: CommunityListing, receipt: ShellStyleInstaller.Receipt
    ) async throws -> ShellPreparedNetworkUpdate? {
        let update: ShellPackageNetworkUpdate
        switch listing {
        case let .style(offer):
            update = try await .style(stylePayload(offer), catalog: nil)
        case let .catalog(package):
            guard let source, package.kind != .palette else { return nil }
            let payload = try await source.payload(for: package)
            let catalog = ShellStyleInstaller.Catalog(package)
            update = switch package.kind {
            case .style: .style(payload, catalog: catalog)
            case .app: .app(payload, version: package.version, catalog: catalog)
            case .widget,
                 .palette: .widget(payload, version: package.version, catalog: catalog)
            }
        case .installed:
            return nil
        }
        return try await configuration.prepareNetworkUpdate(update, expected: receipt)
    }

    private func commit(
        _ listing: CommunityListing, _ prepared: ShellPreparedNetworkUpdate, confirmedEdits: Bool
    ) async {
        guard isCurrent(listing) else { return }
        await perform(listing.id) { [self] in
            try await configuration.commitNetworkUpdate(prepared, confirmedEdits: confirmedEdits)
        }
    }
}
