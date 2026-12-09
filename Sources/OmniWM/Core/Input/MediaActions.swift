// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
import OmniWMIPC

extension IPCMediaCommand {
    func actionDisplayName() -> String {
        switch self {
        case .volumeUp: "Volume Up"
        case .volumeDown: "Volume Down"
        case .volumeMute: "Mute or Unmute Volume"
        case .playPause: "Play or Pause Media"
        case .next: "Next Track"
        case .previous: "Previous Track"
        }
    }

    func actionSpec() -> ActionSpec {
        let id: String
        let keywords: [String]
        switch self {
        case .volumeUp:
            id = "volumeUp"
            keywords = ["volume", "louder", "sound", "audio"]
        case .volumeDown:
            id = "volumeDown"
            keywords = ["volume", "quieter", "sound", "audio"]
        case .volumeMute:
            id = "volumeMute"
            keywords = ["volume", "mute", "sound", "audio"]
        case .playPause:
            id = "mediaPlayPause"
            keywords = ["media", "music", "play", "pause"]
        case .next:
            id = "mediaNext"
            keywords = ["media", "music", "next", "skip", "track"]
        case .previous:
            id = "mediaPrevious"
            keywords = ["media", "music", "previous", "back", "track"]
        }
        return ActionCatalog.action(
            id: id,
            command: .media(self),
            category: .focus,
            binding: .unassigned,
            keywords: keywords
        )
    }
}
