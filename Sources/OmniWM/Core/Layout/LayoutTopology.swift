// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum ActiveLayoutKind: String, Equatable {
    case niri
    case dwindle
}

enum NiriMemberOrder {
    static func screenOrder<Members: BidirectionalCollection>(
        _ members: consuming Members
    ) -> ReversedCollection<Members> {
        members.reversed()
    }

    static func storageInsertPosition(for position: InsertPosition) -> InsertPosition {
        switch position {
        case .before: .after
        case .after: .before
        case .swap: .swap
        }
    }
}

struct LayoutTopology: Equatable {
    struct Tile: Equatable {
        let nodeId: NodeId
        let token: WindowToken
        let isFullscreen: Bool
    }

    enum Column: Equatable, RandomAccessCollection {
        case single(Tile)
        case group(ContiguousArray<Tile>)

        var startIndex: Int {
            0
        }

        var endIndex: Int {
            switch self {
            case .single: 1
            case let .group(tiles): tiles.count
            }
        }

        subscript(index: Int) -> Tile {
            switch self {
            case let .single(tile):
                precondition(index == startIndex)
                return tile
            case let .group(tiles):
                return tiles[index]
            }
        }
    }

    var columns: [Column] = []
    var dwindleFullscreenTokens: Set<WindowToken> = []
}

extension LayoutTopology {
    var hasColumns: Bool {
        !columns.isEmpty
    }

    func containsNiriWindow(_ token: WindowToken) -> Bool {
        columns.contains { column in
            column.contains { $0.token == token }
        }
    }

    func token(for nodeId: NodeId) -> WindowToken? {
        for column in columns {
            if let tile = column.first(where: { $0.nodeId == nodeId }) {
                return tile.token
            }
        }
        return nil
    }

    func isFullscreen(_ token: WindowToken) -> Bool {
        if dwindleFullscreenTokens.contains(token) {
            return true
        }
        return columns.contains { column in
            column.contains { $0.token == token && $0.isFullscreen }
        }
    }
}

extension NiriLayoutEngine {
    func topologyColumns(in workspaceId: WorkspaceDescriptor.ID) -> [LayoutTopology.Column] {
        let columns = columns(in: workspaceId)
        return columns.indices.map { index in
            let nodes = columns[index].windowNodes
            let members = nodes.span
            if members.count == 1 { return .single(Self.topologyTile(members[0])) }
            var tiles = ContiguousArray<LayoutTopology.Tile>()
            tiles.reserveCapacity(members.count)
            for offset in 0 ..< members.count {
                tiles.append(Self.topologyTile(members[offset]))
            }
            return .group(tiles)
        }
    }

    private static func topologyTile(_ node: NiriWindow) -> LayoutTopology.Tile {
        LayoutTopology.Tile(nodeId: node.id, token: node.token, isFullscreen: node.isFullscreen)
    }
}
