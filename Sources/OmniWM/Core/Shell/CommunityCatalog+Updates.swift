// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

extension CommunityCatalog {
    func requestUpdate(_ listing: CommunityListing) async {
        guard case .update = status(of: listing), let receipt = receipt(for: listing),
              !isRemoved(listing) else { return }
        guard listing.kind != .palette, listing.kind != .flex else {
            return await requestDirectUpdate(listing, receipt: receipt)
        }
        do {
            guard let prepared = try await prepareUpdate(listing, receipt: receipt),
                  receipt == self.receipt(for: listing), isCurrent(listing) else { return }
            if let pending = try pending(listing, prepared, receipt: receipt) {
                if confirmationSlotIsFree { pendingUpdate = pending }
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
        } else if listing.kind == .palette || listing.kind == .flex {
            await applyUpdate(listing, receipt: receipt, confirmedEdits: confirmedEdits)
        } else {
            do {
                guard let prepared = try await prepareUpdate(listing, receipt: receipt) else { return }
                let programs = try ShellPackagePrograms.validate(prepared.update)
                guard programs.isEmpty else {
                    if confirmationSlotIsFree { pendingUpdate = try pending(listing, prepared, receipt: receipt) }
                    return
                }
                await commit(listing, prepared, confirmedEdits: confirmedEdits)
            } catch {
                notice = Self.message(for: error)
            }
        }
    }
}

extension CommunityCatalog {
    static func addedCapabilities(
        _ package: CatalogPackage, since receipt: ShellStyleInstaller.Receipt, network: Bool = true
    ) -> [String] {
        let shown = { (capabilities: CatalogCapabilities) in
            network ? capabilities : CatalogCapabilities(files: capabilities.files, clipboard: capabilities.clipboard)
        }
        let current = CatalogPackage.capabilityLines(
            kind: package.kind, capabilities: shown(package.capabilities), isPlainWidget: package.isPlainWidget
        )
        guard let previous = receipt.capabilities else { return current }
        let installed = CatalogPackage.capabilityLines(
            kind: package.kind, capabilities: shown(previous),
            isPlainWidget: CatalogPackage.isPlainWidget(package.kind, paths: receipt.files.keys)
        )
        var added: [String] = []
        for line in current where !installed.contains(line) {
            added.append(line)
        }
        return added
    }

    private func applyUpdate(
        _ listing: CommunityListing, receipt: ShellStyleInstaller.Receipt, confirmedEdits: Bool
    ) async {
        guard !isRemoved(listing), case let .catalog(package) = listing, let source else { return }
        let expected = ShellStyleInstaller.Expectation(receipt: receipt, confirmedEdits: confirmedEdits)
        await perform(listing.id) { [self] in
            try await placeCatalogPackage(package, payload: source.payload(for: package), expected: expected)
        }
    }

    private func requestDirectUpdate(_ listing: CommunityListing, receipt: ShellStyleInstaller.Receipt) async {
        if recipe(for: listing)?.enabled == true {
            guard recipeState(listing).running else {
                notice = "Review \(listing.name) or keep it off before you update it."
                return
            }
            return await requestRecipeUpdate(listing, receipt: receipt)
        }
        let name = listing.name
        let shell = configuration.shellDirectory
        let palette = listing.kind == .palette
        let changed = await Task.detached {
            palette && (try? ShellStyleInstaller.paletteHasChanges(name, in: shell, from: receipt)) ?? palette
        }.value
        guard receipt == self.receipt(for: listing) else { return }
        let added = listing.package.map { Self.addedCapabilities($0, since: receipt) } ?? []
        if changed || !added.isEmpty {
            guard confirmationSlotIsFree else { return }
            pendingUpdate = PendingUpdate(
                listing: listing, addedCapabilities: added, addedHosts: [], programs: [], editedLocally: changed,
                receipt: receipt, prepared: nil
            )
        } else {
            await applyUpdate(listing, receipt: receipt, confirmedEdits: false)
        }
    }

    private func pending(
        _ listing: CommunityListing, _ prepared: ShellPreparedNetworkUpdate, receipt: ShellStyleInstaller.Receipt
    ) throws -> PendingUpdate? {
        let added = listing.package.map { Self.addedCapabilities($0, since: receipt, network: false) } ?? []
        let hosts = prepared.delta.changes.filter { !$0.added.isEmpty }
        let programs = try ShellPackagePrograms.validate(prepared.update).map(\.path)
        guard prepared.editedLocally || !added.isEmpty || !hosts.isEmpty || !programs.isEmpty else { return nil }
        return PendingUpdate(
            listing: listing, addedCapabilities: added, addedHosts: hosts, programs: programs,
            editedLocally: prepared.editedLocally, receipt: receipt, prepared: prepared
        )
    }

    func isCurrent(_ listing: CommunityListing) -> Bool {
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
            update = try await .style(Self.fetchStyle(offer).payload, catalog: nil)
        case let .catalog(package):
            guard let source, package.kind != .palette, package.kind != .flex else { return nil }
            let payload = try await source.payload(for: package)
            let catalog = ShellStyleInstaller.Catalog(package)
            update = switch package.kind {
            case .style: .style(payload, catalog: catalog)
            case .app: .app(payload, version: package.version, catalog: catalog)
            case .widget,
                 .palette,
                 .flex: .widget(payload, version: package.version, catalog: catalog)
            }
        case .installed,
             .recipe:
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
