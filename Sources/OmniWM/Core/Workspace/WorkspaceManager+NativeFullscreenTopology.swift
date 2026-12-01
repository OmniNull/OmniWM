// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension WorkspaceManager {
    func commitSpaceTopology(_ topology: SpaceTopology) {
        let topology = topology.normalizingDisplayIdentifiers(using: monitors)
        guard topology != spaceTopology else { return }
        let changesBorder = if spaceTopology.fullscreenSpaceIds.isEmpty && topology.fullscreenSpaceIds.isEmpty {
            false
        } else if let token = borderFocusToken {
            spaceTopology.isDesktopWindowCoveredByFullscreen(token.windowId)
                != topology.isDesktopWindowCoveredByFullscreen(token.windowId)
        } else {
            false
        }
        let changesFullscreenSurfaces = displayShowsFullscreenFlags(spaceTopology)
            != displayShowsFullscreenFlags(topology)
        recordReconcileEvent(.spaceTopologyChanged(topology: topology, source: .service))
        if changesBorder {
            onRuntimeInvalidation?(nil, [], .border)
        }
        if changesFullscreenSurfaces {
            // Exiting native fullscreen destroys the fullscreen space without an
            // activeSpaceChanged, and the scene derivations read `spaceTopology`,
            // so without this pass a content-sized bar stays hidden until the
            // next space switch.
            onRuntimeInvalidation?(nil, [], .full)
        }
    }

    private func displayShowsFullscreenFlags(_ topology: SpaceTopology) -> [String: Bool] {
        var flags: [String: Bool] = [:]
        for display in topology.displays {
            flags[display.displayIdentifier] = display.currentSpaceId != 0
                && topology.fullscreenSpaceIds.contains(display.currentSpaceId)
        }
        return flags
    }

    func reconcileNativeFullscreenWithTopology() {
        let topology = spaceTopology
        guard topology.isPopulated else { return }
        for entry in allEntries() where entry.mode == .tiling {
            reconcileNativeFullscreenWithTopology(for: entry.token)
        }
    }

    @discardableResult
    func reconcileNativeFullscreenWithTopology(for token: WindowToken) -> Bool {
        let topology = spaceTopology
        guard topology.isPopulated,
              let entry = entry(for: token),
              entry.mode == .tiling,
              entry.windowId > 0,
              let spaceId = topology.spaceForWindow(entry.windowId)
        else {
            return false
        }

        let onFullscreenSpace = topology.isFullscreenSpace(spaceId)
        let isSuspended = entry.layoutReason == .nativeFullscreen
        if onFullscreenSpace, !isSuspended, topology.isCurrentSpace(spaceId) {
            return markNativeFullscreenSuspended(entry.token, ownsNativeFocus: false)
        }
        if !onFullscreenSpace, isSuspended {
            return restoreNativeFullscreenRecord(
                for: entry.token,
                clearsNativeFocusOwner: false
            )
        }
        return false
    }

    func isWindowOnObservedNativeFullscreenSpace(_ windowId: Int) -> Bool {
        spaceTopology.isWindowOnFullscreenSpace(windowId)
    }
}
