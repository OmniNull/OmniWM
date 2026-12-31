// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

struct OverviewAxis {
    let orientation: Monitor.Orientation

    init(_ orientation: Monitor.Orientation) {
        self.orientation = orientation
    }

    func minimum(_ frame: CGRect) -> CGFloat {
        orientation == .horizontal ? frame.minX : frame.minY
    }

    func maximum(_ frame: CGRect) -> CGFloat {
        orientation == .horizontal ? frame.maxX : frame.maxY
    }

    func span(_ frame: CGRect) -> CGFloat {
        orientation == .horizontal ? frame.width : frame.height
    }

    func offset(_ frame: CGRect, by delta: CGFloat) -> CGRect {
        frame.offsetBy(dx: orientation == .horizontal ? delta : 0, dy: orientation == .vertical ? delta : 0)
    }

    func frame(start: CGFloat, span: CGFloat, across bounds: CGRect) -> CGRect {
        orientation == .horizontal
            ? CGRect(x: start, y: bounds.minY, width: span, height: bounds.height)
            : CGRect(x: bounds.minX, y: start, width: bounds.width, height: span)
    }
}

struct OverviewTabControl {
    enum Style: Equatable {
        case segmented
        case pickerOnly
    }

    enum Segment: CaseIterable {
        case previous
        case picker
        case next
    }

    let handle: WindowHandle
    let previousHandle: WindowHandle?
    let nextHandle: WindowHandle?
    let frame: CGRect
    let positionLabel: String
    var style: Style = .segmented
    var unit: CGFloat = 1

    func frame(for segment: Segment) -> CGRect {
        if style == .pickerOnly {
            return segment == .picker ? frame : .null
        }
        let buttonWidth = 24 * unit
        switch segment {
        case .previous:
            return CGRect(x: frame.minX, y: frame.minY, width: buttonWidth, height: frame.height)
        case .picker:
            return frame.insetBy(dx: buttonWidth, dy: 0)
        case .next:
            return CGRect(x: frame.maxX - buttonWidth, y: frame.minY, width: buttonWidth, height: frame.height)
        }
    }

    func label(for segment: Segment) -> String {
        switch segment {
        case .previous: "‹"
        case .picker: positionLabel
        case .next: "›"
        }
    }

    func steppedHandle(at point: CGPoint) -> WindowHandle? {
        if frame(for: .previous).contains(point) { return previousHandle }
        if frame(for: .next).contains(point) { return nextHandle }
        return nil
    }

    func isEnabled(_ segment: Segment) -> Bool {
        if style == .pickerOnly { return segment == .picker }
        return switch segment {
        case .previous: previousHandle != nil
        case .picker: true
        case .next: nextHandle != nil
        }
    }
}

@MainActor
extension OverviewLayout {
    func tabControls(for section: OverviewWorkspaceSection) -> [OverviewTabControl] {
        let isDwindle = dwindleGroupsByWorkspace[section.workspaceId] != nil
        return tabbedWindowGroups(in: section.workspaceId).compactMap { group in
            let members = group.filter { window(for: $0)?.matchesSearch == true }
            guard members.count > 1,
                  let activeIndex = members.firstIndex(where: { window(for: $0)?.isDisplayed == true }),
                  let active = window(for: members[activeIndex])
            else { return nil }
            let bounds = active.overviewFrame.intersection(section.contentFrame)
            let unit = metrics.unit
            let frame: CGRect
            let label: String
            let style: OverviewTabControl.Style
            if bounds.width >= 100 * unit, bounds.height >= (isDwindle ? 92 : 60) * unit {
                frame = CGRect(
                    x: bounds.minX + 8 * unit, y: bounds.minY + metrics.caption + (isDwindle ? 12 : 8) * unit,
                    width: min(112 * unit, bounds.width - 16 * unit), height: 22 * unit
                )
                label = "\(activeIndex + 1) / \(members.count)"
                style = .segmented
            } else if isDwindle, bounds.width >= 74 * unit, bounds.height >= 68 * unit {
                label = "\(members.count) ▾"
                let width = max(32 * unit, OverviewLabelWidth.of(label, size: 12 * unit) + 12 * unit)
                guard bounds.width >= width + 42 * unit else { return nil }
                frame = CGRect(
                    x: bounds.minX + 8 * unit, y: bounds.maxY - 30 * unit, width: width, height: 22 * unit
                )
                style = .pickerOnly
            } else {
                return nil
            }
            return OverviewTabControl(
                handle: active.handle,
                previousHandle: activeIndex > 0 ? members[activeIndex - 1] : nil,
                nextHandle: activeIndex + 1 < members.count ? members[activeIndex + 1] : nil,
                frame: frame, positionLabel: label, style: style, unit: unit
            )
        }
    }

    func tabControl(at point: CGPoint) -> OverviewTabControl? {
        let adjusted = contentPoint(at: point)
        return workspaceSections.lazy.flatMap { tabControls(for: $0) }.first { $0.frame.contains(adjusted) }
    }

    func tabMembers(for handle: WindowHandle) -> [OverviewWindowItem] {
        guard let window = window(for: handle),
              let group = tabGroup(containing: handle, in: window.workspaceId) else { return [] }
        return group.compactMap { self.window(for: $0) }.filter(\.matchesSearch)
    }

    var searchResultCount: Int {
        workspaceSections.reduce(0) { count, section in
            count + section.windows.lazy.filter(\.matchesSearch).count
        }
    }

    var searchClearFrame: CGRect {
        let width = min(36, searchBarFrame.width)
        return CGRect(
            x: searchBarFrame.maxX - width,
            y: searchBarFrame.minY,
            width: width,
            height: searchBarFrame.height
        )
    }

    func searchFeedback(query: String) -> String {
        guard !query.isEmpty else { return "" }
        let found = searchResultCount
        return found == 0 ? "No windows" : "\(found) of \(workspaceSections.reduce(0) { $0 + $1.windows.count })"
    }
}
