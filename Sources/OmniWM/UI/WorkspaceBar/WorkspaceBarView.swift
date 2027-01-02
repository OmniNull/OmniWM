// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
struct WorkspaceBarView: View {
    let model: WorkspaceBarModel
    var slice: WorkspaceBarIslandSlice = .all
    @Bindable var motionPolicy: MotionPolicy
    var fitsOverflow = false
    var editGap: BarEditGap?
    var shellSurface: ((String) -> NSView?)?
    var shaderBackground: (() -> NSView?)?
    var openFailures: (CGRect) -> Void = { _ in }

    var body: some View {
        if model.content.orientation.isVertical, model.zones == nil, editGap == nil {
            ScrollView(.vertical) {
                content.fixedSize(horizontal: false, vertical: true)
            }
            .scrollIndicators(.hidden)
            .frame(width: model.content.barHeight)
        } else {
            content
        }
    }

    private var content: some View {
        WorkspaceBarContentView(
            content: model.content,
            slice: slice,
            hiddenBarJoinEdge: slice == .secondary ? nil : model.hiddenBarJoinEdge,
            zones: model.zones,
            fitsOverflow: fitsOverflow,
            editGap: editGap,
            animationsEnabled: motionPolicy.animationsEnabled,
            shellSurface: shellSurface,
            shaderBackground: shaderBackground,
            openFailures: openFailures
        )
    }
}

extension WorkspaceBarView {
    static func contentThickness(forBarHeight barHeight: CGFloat) -> CGFloat {
        max(16, barHeight - 4) + 4
    }

    static func barShape(
        joinedAt edge: PopupAttachment.Edge?,
        radius: CGFloat = WorkspaceBarGeometry.cornerRadius
    ) -> UnevenRoundedRectangle {
        return UnevenRoundedRectangle(
            topLeadingRadius: edge == .above || edge == .left ? 0 : radius,
            bottomLeadingRadius: edge == .below || edge == .left ? 0 : radius,
            bottomTrailingRadius: edge == .below || edge == .right ? 0 : radius,
            topTrailingRadius: edge == .above || edge == .right ? 0 : radius,
            style: .continuous
        )
    }
}

@MainActor
private struct WorkspaceBarContentView: View {
    let content: WorkspaceBarContent
    var slice: WorkspaceBarIslandSlice = .all
    var hiddenBarJoinEdge: PopupAttachment.Edge?
    var zones: WorkspaceBarZones?
    var fitsOverflow = false
    var editGap: BarEditGap?
    let animationsEnabled: Bool
    var shellSurface: ((String) -> NSView?)?
    var shaderBackground: (() -> NSView?)?
    let openFailures: (CGRect) -> Void

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.colorScheme) private var colorScheme

    private var barShape: UnevenRoundedRectangle {
        WorkspaceBarView.barShape(
            joinedAt: hiddenBarJoinEdge,
            radius: zones != nil || content.backgroundStyle == .solidBlack ? 0 : WorkspaceBarGeometry.cornerRadius
        )
    }

    var body: some View {
        let thickness = WorkspaceBarView.contentThickness(forBarHeight: content.barHeight)
        widgets
            .frame(
                width: content.orientation.isVertical ? thickness : nil,
                height: content.orientation.isVertical ? nil : thickness
            )
            .background { background }
            .animation(
                animationsEnabled && hiddenBarJoinEdge == nil ? .easeOut(duration: 0.12) : nil,
                value: hiddenBarJoinEdge
            )
            .environment(\.layoutDirection, .leftToRight)
    }

    private var layoutZones: WorkspaceBarZones? {
        if let zones { return zones }
        return fitsOverflow || editGap != nil ? WorkspaceBarZones(notch: nil, mode: .off) : nil
    }

    @ViewBuilder
    private var widgets: some View {
        if let zones = layoutZones {
            WorkspaceBarZoneLayout(zones: zones, vertical: content.orientation.isVertical) {
                slots
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(animationsEnabled ? Self.makingRoom : nil, value: edited)
        } else {
            content.orientation.stack(spacing: WorkspaceBarZoneLayout.slotSpacing) {
                slots
            }
            .padding(content.orientation.isVertical ? .vertical : .horizontal, WorkspaceBarZoneLayout.edgeInset)
            .frame(maxWidth: content.backgroundStyle == .solidBlack ? .infinity : nil, alignment: .leading)
        }
    }

    private static let makingRoom = Animation.snappy(duration: 0.2)

    private struct Edit: Equatable {
        let place: BarPlace?
        let order: BarOrder
    }

    private var edited: Edit? {
        editGap.map { Edit(place: $0.place, order: $0.order) }
    }

    private func widgets(in lane: ShellLane) -> [WorkspaceBarShellWidget] {
        var slots = editGap?.projected?.filter { $0.lane == lane } ?? slice.shellWidgets(in: content, lane: lane)
        editGap?.project(&slots, in: lane)
        return slots
    }

    private var slots: some View {
        ForEach(ShellLane.allCases, id: \.self) { lane in
            ForEach(widgets(in: lane)) { widget in
                slot(widget)
                    .layoutValue(key: WorkspaceBarZoneLayout.Lane.self, value: lane)
                    .layoutValue(key: WorkspaceBarZoneLayout.Priority.self, value: widget.priority)
                    .layoutValue(key: WorkspaceBarZoneLayout.Stops.self, value: widget.stops)
            }
        }
    }

    @ViewBuilder
    private func slot(_ widget: WorkspaceBarShellWidget) -> some View {
        if editGap != nil, widget.id == BarEditGap.slot {
            BarEditGapView(size: widget.size)
        } else if widget.id == ShellFailureBadge.slot {
            ShellFailureBadge(failures: content.shellFailures, open: openFailures)
        } else {
            ShellWidgetSlot(
                widget: widget, view: editGap?.pictures[widget.id] ?? shellSurface?(widget.id),
                cuttable: layoutZones != nil,
                resizeAnchor: layoutZones?.resizeAnchor(for: widget.lane, vertical: content.orientation.isVertical)
            )
        }
    }

    @ViewBuilder
    private var background: some View {
        let style = content.backgroundStyle
        let outline = style.outline(contrast: colorSchemeContrast, colorScheme: colorScheme)
        if style != .transparent {
            WorkspaceBarSurfaceFill(
                shape: barShape,
                backgroundStyle: style,
                backgroundOpacity: content.backgroundOpacity
            )
            if style != .solidBlack, content.barShader != nil, let view = shaderBackground?() {
                WorkspaceBarShaderBackground(view: view)
                    .id(ObjectIdentifier(view))
                    .clipShape(barShape)
                    .opacity(content.backgroundOpacity)
            }
            if let outline, zones == nil || style != .material {
                barShape.strokeBorder(outline.color, lineWidth: outline.width)
            }
        }
    }
}

@MainActor
private struct WorkspaceBarShaderBackground: NSViewRepresentable {
    let view: NSView

    func makeNSView(context _: Context) -> WorkspaceBarShaderHost {
        WorkspaceBarShaderHost(content: view)
    }

    func updateNSView(_: WorkspaceBarShaderHost, context _: Context) {}
}

private final class WorkspaceBarShaderHost: NSView {
    private let content: NSView

    init(content: NSView) {
        self.content = content
        super.init(frame: .zero)
        if content.superview == nil { adopt() }
    }

    required init?(coder _: NSCoder) {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, content.superview !== self { adopt() }
    }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    private func adopt() {
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }
}
