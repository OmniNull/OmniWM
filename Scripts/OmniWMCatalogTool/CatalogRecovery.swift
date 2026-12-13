// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

struct CatalogRecovery {
    let generatedAt: Date

    func run(previous: URL, removed: URL, output: URL, verified: URL? = nil) throws {
        let state = try CatalogPrevious(folder: previous, generatedAt: generatedAt)
        let removals = try CatalogBlocklist(at: removed)
        let writer = try CatalogDiscoveryOutput(folder: output)
        try run(state: state, removals: removals, writer: writer, verified: verified)
    }

    func run(
        state: CatalogPrevious, removals: CatalogBlocklist, writer: CatalogDiscoveryOutput, verified: URL? = nil
    ) throws {
        if let verified {
            guard let pending = state.pending else { throw CatalogToolFailure("There is no pending publication") }
            try pending.verify(CatalogStateFiles.read([CatalogReleaseProof].self, at: verified))
            var ledger = pending.ledger
            let filtered = removals.applying(to: pending.index, ledger: ledger, generatedAt: generatedAt)
            let index = ledger.recordListings(in: filtered, at: generatedAt)
            let publication = CatalogPublication(releases: [], index: index, ledger: ledger, crawl: pending.crawl)
            try writer.write(index: index, ledger: ledger, crawl: pending.crawl, publication: publication)
        } else {
            let index = removals.applying(to: state.index, ledger: state.ledger, generatedAt: generatedAt)
            let publication = state.pending
                ?? CatalogPublication(releases: [], index: index, ledger: state.ledger, crawl: state.crawl)
            try writer.write(
                index: index, ledger: state.ledger, crawl: state.crawl, publication: publication,
                note: state.pending == nil ? nil : "Pending releases need verification before the index can advance."
            )
        }
    }
}
