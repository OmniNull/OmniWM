// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import OmniWMScriptHost
import OmniWMShellCore
import QuartzCore

@MainActor
final class ShellWidgetLayout {
    static let nodeCapacity = 4096

    private static let scratch: UnsafeMutablePointer<TreeNode> = {
        let nodes = UnsafeMutablePointer<TreeNode>.allocate(capacity: nodeCapacity)
        nodes.initialize(repeating: TreeNode(kind: .group, subtreeEnd: 1), count: nodeCapacity)
        return nodes
    }()

    private(set) var core = SurfaceCore(capacity: 128)
    private(set) var patches = PatchBuffer(capacity: 256)
    private(set) var text: ShellTextStore?

    isolated deinit {
        core.forgetText()
        returnShapedText()
    }

    var size: CGSize {
        let frame = core.rootFrame
        return CGSize(width: CGFloat(frame.width), height: CGFloat(frame.height))
    }

    var naturalSize: CGSize {
        let size = core.rootSize
        return CGSize(width: CGFloat(size.width), height: CGFloat(size.height))
    }

    func apply(_ output: [UInt8], text: ShellTextStore, visibleBounds: CGRect? = nil) -> Bool {
        let nodes = Self.scratch
        let count = output.withUnsafeBytes { buffer -> Int in
            guard let base = buffer.baseAddress else { return 0 }
            return ShellWireDecoder.decode(base, length: buffer.count, into: nodes, capacity: Self.nodeCapacity)
        }
        guard count > 0 else { return false }
        patches.removeAll()
        if self.text !== text {
            core.forgetText()
            returnShapedText()
            self.text = text
        }
        core.apply(
            UnsafeBufferPointer(start: nodes, count: count),
            measure: shellMeasureText,
            shape: shellShapeText,
            context: UnsafeMutableRawPointer(text.table),
            into: &patches
        )
        returnShapedText()
        if let visibleBounds {
            core.setRootLimit(
                limit(showing: visibleBounds) ?? Size2(width: .infinity, height: .infinity),
                into: &patches
            )
        }
        return true
    }

    func limit(showing bounds: CGRect) -> Size2? {
        guard bounds.origin == .zero, hasMarquee || scrolls(cutTo: bounds.size) else { return nil }
        return Size2(width: Float(bounds.width), height: Float(bounds.height))
    }

    func scroll(_ handle: ElementHandle, by delta: Float) -> Float? {
        core.scroll(handle, by: delta)
    }

    func handle(forKey key: String) -> ElementHandle? {
        core.firstHandle(withKey: Self.elementKey(key))
    }

    static func elementKey(_ key: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        hash &= ~(UInt64(3) << 62)
        return hash == 0 ? 1 : hash
    }

    func fillRootLimit() {
        core.rootFillsLimit = true
    }

    func setRootBleed(_ bleed: Insets) {
        patches.removeAll()
        core.setRootBleed(bleed, into: &patches)
    }

    func setRootLimit(_ limit: Size2) {
        patches.removeAll()
        core.setRootLimit(limit, into: &patches)
    }

    func reset(text next: ShellTextStore) {
        patches.removeAll()
        core.apply(
            UnsafeBufferPointer(start: Self.scratch, count: 0),
            measure: shellMeasureText,
            context: nil,
            into: &patches
        )
        returnShapedText()
        text = next
    }

    private func returnShapedText() {
        core.takeReleasedText { text?.release($0) }
    }
}

struct ShellScrollAnchor {
    let container: UInt64
    let item: UInt64?
    let top: Float
    let offset: Float
}

struct ShellPopoutChrome: Equatable {
    var glass = false
    var clear = false
    var radius: CGFloat = 10
}

enum ShellFocusAxis {
    case horizontal
    case vertical
}

struct ShellAnchor {
    let frame: CGRect
    let level: NSWindow.Level
    var container: CGRect?
}

struct ShellClick {
    let action: UInt32
    let opensPopout: Bool
    let anchor: ShellAnchor
    let event: ShellEvent
    var target: UInt32 = 0
    var source = ElementHandle.none
    var sequence: Int?
}

extension ShellEvent {
    init(button: Button, modifiers: NSEvent.ModifierFlags) {
        self.init(
            button: button,
            shift: modifiers.contains(.shift),
            option: modifiers.contains(.option),
            control: modifiers.contains(.control),
            command: modifiers.contains(.command)
        )
    }

    func acts(on content: Content) -> Bool {
        action(of: content) != 0
    }

    func action(of content: Content) -> UInt32 {
        switch button {
        case .right: content.secondaryAction
        case .none: content.scrollAction
        case .left,
             .middle: content.action
        }
    }
}

struct ShellMenuEvent {
    let target: UInt32
    let anchor: ShellAnchor
    var label: CGRect?
}

struct ShellPreviewEvent {
    let target: UInt32
    let anchor: ShellAnchor?
}

extension ShellWidgetSurface {
    struct ShaderFailure: Equatable {
        let message: String
        let source: URL?
    }
}

struct ShellTooltipEvent {
    let text: String
    let location: CGPoint
    let level: NSWindow.Level
}

enum ShellDragEvent {
    case began(target: UInt32, at: CGPoint)
    case moved(CGPoint)
    case ended(CGPoint)
    case cancelled
}

struct ShellTargetFrame {
    let target: UInt32
    let frame: CGRect
    let drop: Bool
}
