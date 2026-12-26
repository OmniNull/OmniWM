// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import OmniWMScriptHost
import OmniWMShellCore
import QuartzCore

@MainActor
final class ShellWidgetSurface {
    static var reducesTransparencyOverride: Bool?
    static var reducesTransparency: Bool {
        reducesTransparencyOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    static var savesPowerOverride: Bool?
    static var savesPower: Bool {
        savesPowerOverride ?? ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    let sourceID = ShellInvocation.next()
    let view: ShellSurfaceView
    var scale: CGFloat
    var allowsFlexCommands = false
    var onAction: (@MainActor (ShellClick) -> Void)?
    var onShapeChange: (@MainActor () -> Void)?
    var onLayoutMenu: (@MainActor (ShellAnchor) -> Void)?
    var onMenu: (@MainActor (ShellMenuEvent) -> Void)?
    var onPreview: (@MainActor (ShellPreviewEvent) -> Void)?
    var onDrag: (@MainActor (ShellDragEvent) -> Void)?
    var onTooltip: (@MainActor (ShellTooltipEvent?) -> Void)?
    var onMove: (@MainActor () -> Void)?
    var onScroll: (@MainActor () -> Void)?
    var onWorkspaceScroll: (@MainActor (CGFloat, Bool) -> Bool)?
    var onVisibleBoundsChange: (@MainActor () -> Void)?
    var onFocusChange: (@MainActor (Bool) -> Void)?
    var onUnhandledEscape: (() -> Void)?
    var onMissingPicture: (@MainActor (String) -> Void)?
    var sequence = 0
    var drawing = 0
    var resourceImages: [Int32: ResourceImageBinding] = [:]
    var resourceDragBridge: ShellDragOutBridge? {
        didSet { resourceDragTracker?.cancel()
            resourceDragTracker = nil
        }
    }

    var resourceDragTracker: ShellDragOutTracker?
    var resourceDropBridge: ShellDropBridge? {
        didSet { cancelResourceDrop()
            dropPreflight = nil
            onResourceDropInvalidated?()
        }
    }

    var onResourceDrop: (@MainActor (
        ShellDropReservation,
        ShellDropSnapshot,
        CGPoint,
        @escaping @Sendable (ShellDropReservation) -> Void
    ) -> Void)?
    var onResourceDropInvalidated: (@MainActor () -> Void)?
    var onResourceDropDeclined: (@MainActor (String) -> Void)?
    var dropPreflight: ShellDropPreflight?
    var hasResourceDrops = false
    var onResourceDropRegistrationChange: (() -> Void)?
    var onResourceDragEnd: (() -> Void)?
    var dropTarget: ShellPointerCapture?
    var dropPoint: CGPoint?
    var dropOffered: ShellDropTypes = []
    var dropHoverTypes: ShellDropTypes = []
    var dropCanCopy = false
    var dropPasteboardChange: Int?
    var dropSequence: Int?
    let layout = ShellWidgetLayout()
    let scene: ShellLayerScene
    let resources: ShellResources
    var palette: ShellPalette
    let motionPolicy: MotionPolicy
    var animates = false
    var drawsRootMaterial = false
    var glassShapeHandles: [ElementHandle] = []
    var icons: [IconKey: NSImage] = [:]
    var colorSpace: CGColorSpace?
    var pointer: CGPoint?
    var restingPointer: CGPoint?
    private(set) var visibleBounds: CGRect?
    var followedTarget: String? {
        didSet {
            guard followedTarget != oldValue else { return }
            revealFollowedTarget()
        }
    }

    var followedFrame: Rect?

    var hovered: [ElementHandle] = []
    var hoverScratch: [ElementHandle] = []
    var focused = ElementHandle.none
    var ringed = ElementHandle.none
    var focusAxis: ShellFocusAxis?
    var declaredFocus = false
    var keyDeclaration: UInt32 = 0
    var declaredKeys: Set<String> = []
    var tooltipTarget = ElementHandle.none
    var tooltipTimer: DispatchWorkItem?
    var shownTooltip: (help: UInt32, location: CGPoint)?
    var previewed = ElementHandle.none
    var previewFrame: CGRect?
    var pressed = ElementHandle.none
    var pressedButton = ShellEvent.Button.left
    var pressCapture: ShellPointerCapture?
    var pressInside = false
    var hasHoverHandlers = false
    var outsidePressTargets: [ElementHandle] = []
    var hoverIntent: ShellPointerCapture?
    var hoverPoint = CGPoint.zero
    var hoverActive = false
    var hoverEnding = false
    var hoverTimer: DispatchWorkItem?
    var pointerGesture: ShellPointerGesture?
    var gestureCapture: ShellPointerCapture?
    var presenceRecipes: [UInt32: ShellPresenceRecipe] = [:]
    var gestureTrackRecipes: [UInt32: ShellGestureTrackRecipe] = [:]
    var gestureTracking: ShellTrackedGesture?
    var manipulation: ShellManipulationState? {
        didSet { followChangeSnapshot = nil }
    }

    var manipulationTargets: [ElementHandle: ElementHandle] = [:]
    var selectedManipulation = ElementHandle.none
    var follows: [ElementHandle: ShellManipulationFollow] = [:] {
        didSet { followChangeSnapshot = nil }
    }

    var followChangeSnapshot: [ShellFollowChange]?
    var boundShapes: [ElementHandle: ShellBoundDeclaration] = [:]
    var reveals: [ElementHandle: ShellRevealRoot] = [:]
    var retiringReveals: [ShellLayerIdentity: ShellReveal] = [:]
    var revealTokens: UInt64 = 0
    var clock: () -> CFTimeInterval = CACurrentMediaTime {
        didSet { scene.clock = clock }
    }

    var gesturePosition = CGPoint.zero
    var gesturePointer = CGPoint.zero
    var sliding = ElementHandle.none
    var dragStart: (handle: ElementHandle, point: CGPoint)?
    var dragging = false
    var textInputs: [ElementHandle: ShellTextInput] = [:]
    var inputAppearances: [ElementHandle: ShellOwnedInputAppearance] = [:]
    var pinnedInput: ShellTextInput?
    var pinnedInputKey: UInt64 = 0
    weak var text: ShellTextStore?

    struct IconKey: Hashable {
        let source: IconSource
        let reference: String
    }

    struct ShaderBinding {
        let handle: ElementHandle
        let source: String
        var program: ShellShaderProgram
        var assetURL: URL?
        var textureURL: URL?
    }

    struct AssetImageBinding {
        let handle: ElementHandle
        let source: String
        var url: URL?
        var frames: ShellImageFrames?
    }

    let directories: [URL]
    let shaderDirectories: [URL]
    var shaders: [Int32: ShaderBinding] = [:]
    var effects: [Int32: EffectBinding] = [:]
    var assetImages: [Int32: AssetImageBinding] = [:]
    var assetFolders: [String: URL] = [:] {
        didSet {
            if assetFolders != oldValue { refreshAssets() }
        }
    }

    var paths: [Int32: ShellLayerPath] = [:]
    var pathCache: [String: ShellPathData?] = [:]
    static let pathCacheLimit = 64
    var maskOwners: [Int32: ElementHandle] = [:]
    var fittedPaths: [Int32: (size: CGSize, path: CGPath)] = [:]
    var samples: [Int32: (point: CGPoint, inside: Bool)] = [:]
    var sampling: Set<Int32> = []
    var wantedSamples: [Int32: CGPoint] = [:]
    static let alphaThreshold: Float = 0.1
    private(set) var visible = true
    private(set) var transition = ShellShaderTransition.settled

    init(scale: CGFloat, resources: ShellResources, directories: [URL]) {
        self.resources = resources
        self.directories = directories
        shaderDirectories = directories.prefix(1) + directories.dropFirst().map {
            $0.appendingPathComponent("shaders", isDirectory: true)
        }
        palette = resources.palette
        motionPolicy = resources.motion
        let container = CALayer()
        container.anchorPoint = .zero
        container.contentsScale = scale
        view = ShellSurfaceView(container: container)
        scene = ShellLayerScene(container: container, scale: scale)
        self.scale = scale
        view.surface = self
        let settled: @MainActor @Sendable (Int32, UInt64, UInt64) -> Void = { [weak self] slot, token, _ in
            self?.manipulationSettled(slot, token: token)
        }
        let revealed: @MainActor @Sendable (Int32, UInt64) -> Void = { [weak self] slot, token in
            self?.revealSettled(slot, token: token)
        }
        let missing: @MainActor @Sendable (String, Int) -> Void = { [weak self] name, drawing in
            self?.report("There is no symbol named \"\(name)\".", from: drawing)
        }
        ShellLayerScene.engineQueue.async { [scene] in
            scene.onManipulationSettled = settled
            scene.presence.onRevealSettled = revealed
            scene.onMissingSymbol = missing
        }
        colorSpace = Self.drawable(NSScreen.screens.first?.colorSpace?.cgColorSpace)
        if let colorSpace { scene.colorSpace = colorSpace }
    }

    isolated deinit {
        onResourceDropInvalidated?()
        dropPreflight?.clear()
        for entry in resourceImages.values {
            if let binding = entry.binding { resources.resourceImages?.release(binding) }
        }
    }
}

extension ShellWidgetSurface {
    var size: CGSize {
        layout.size
    }

    var naturalSize: CGSize {
        layout.naturalSize
    }

    func placeBarContent() {
        guard view.isResizingBar, view.bounds.size == size, scene.container.position != view.barOffset else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scene.container.position = view.barOffset
        CATransaction.commit()
    }

    func setVisibleBounds(_ bounds: CGRect?) {
        guard bounds != visibleBounds else { return }
        visibleBounds = bounds
        updatePreview()
        onVisibleBoundsChange?()
    }

    var chrome: ShellPopoutChrome {
        let root = layout.core.rootHandle
        guard layout.core.contains(root) else { return ShellPopoutChrome() }
        let paint = layout.core.paint(of: root)
        return ShellPopoutChrome(
            glass: paint.material == OMNI_MATERIAL_GLASS,
            clear: paint.material == OMNI_MATERIAL_CLEAR,
            radius: paint.cornerRadius > 0 ? CGFloat(paint.cornerRadius) : ShellPopoutChrome().radius
        )
    }

    @discardableResult
    func apply(
        _ output: [UInt8],
        text: ShellTextStore,
        gestureAcknowledgement: UInt64 = 0,
        keeping anchor: ShellScrollAnchor? = nil
    ) -> Bool {
        let followerExits = followerExitBindings()
        let scrollLimit = rootScroll?.limit
        let priorSize = view.barAnchor == nil ? CGSize.zero : size
        guard layout.apply(output, text: text, visibleBounds: visibleBounds) else {
            acknowledgeGesture(through: gestureAcknowledgement)
            return false
        }
        if let alignment = view.barAnchor, size != priorSize, animates, motionPolicy.animationsEnabled,
           layout.core.contains(layout.core.rootHandle), layout.core.content(of: layout.core.rootHandle).motion != 0
        {
            view.resizeBar(from: priorSize, to: size, alignment: alignment)
        }
        let anchored = anchor.flatMap(keep)
        if self.text !== text { keyDeclaration = 0
            declaredKeys = []
        }
        self.text = text
        updateInputDeclarations()
        reconcileInput()
        updateDeclaredKeys()
        ShellFrameTraceDisplayLink.prepare(screen: view.window?.screen)
        updatePreview()
        if focusAxis != nil, !layout.core.contains(focused) {
            focused = focusLines().items.first ?? .none
        }
        var commands = followerExits.compactMap { target, followers -> ShellLayerCommand? in
            let retiring = followers.filter { !layout.core.contains($0.shape) }
            return layout.core.contains(target) || retiring.isEmpty ? nil
                : .followExit(target: target.slot, followers: retiring)
        }
        if manipulation == nil, layout.core.contains(selectedManipulation) {
            commands.append(.raise(slot: selectedManipulation.slot, false))
            selectedManipulation = .none
        }
        reconcileOwnedEditorFocus()
        commands += self.commands(text: text)
        if let anchored { commands.append(anchored) }
        reconcileResourceDrop()
        updateHover(into: &commands, reapply: true)
        if tooltipTarget.slot >= 0 { refreshTooltip(text: text) }
        let receipt = finishManipulationLayout(through: gestureAcknowledgement, commands: &commands)
        appendFollow(into: &commands)
        appendGestureAcknowledgement(gestureAcknowledgement, into: &commands)
        scene.submit(commands, animated: animates && motionPolicy.animationsEnabled) { [weak self] in
            if let receipt {
                DispatchQueue.main.async { [weak self] in self?.manipulationApplied(receipt) }
            }
        }
        animates = true
        onMove?()
        if rootScroll?.limit != scrollLimit || followedItem.map(contentFrame) != followedFrame {
            revealFollowedTarget()
            onScroll?()
        }
        return true
    }

    var failedShader: ShellShaderProgram? {
        shaders.values.lazy.map(\.program).first { $0.failure != nil }
            ?? effects.values.lazy.map(\.program).first { $0.failure != nil }
    }

    func refreshShaders(includingAssets: Bool = true) {
        scene.submit([.spectrumMotion(motionPolicy.snapshot())], animated: false)
        guard !shaders.isEmpty || !effects.isEmpty else { return }
        var commands: [ShellLayerCommand] = []
        for (slot, binding) in shaders where layout.core.contains(binding.handle)
            && (includingAssets || !binding.source.hasPrefix(ShellAsset.prefix))
        {
            let program = resources.shaders.program(
                source: binding.source,
                directories: shaderDirectories,
                packages: assetFolders
            )
            shaders[slot]?.program = program
            shaders[slot]?.assetURL = assetURL(binding.source)
            commands.append(.shader(
                slot: slot,
                program: program,
                input: shaderInput(layout.core.content(of: binding.handle))
            ))
        }
        if let text { commands += effectCommands(text: text, refresh: true) }
        commands += effectNeutralCommands()
        scene.submit(commands, animated: false)
    }

    var bridges: Bool {
        rootContent?.bridges == true
    }

    var attaches: Bool {
        rootContent?.attaches == true
    }

    private var rootContent: Content? {
        let root = layout.core.rootHandle
        return layout.core.contains(root) ? layout.core.content(of: root) : nil
    }

    var timing: ShellTiming {
        let root = layout.core.rootHandle
        guard layout.core.contains(root) else { return ShellTiming() }
        let content = layout.core.content(of: root)
        return ShellTiming(open: content.openDuration, close: content.closeDuration)
    }

    func setStage(_ stage: ShellShaderStage?) {
        scene.submit([.stage(stage)], animated: false)
    }

    func setRootBleed(_ bleed: Insets) {
        guard bleed != layout.core.rootBleed, let text else { return }
        layout.setRootBleed(bleed)
        var commands = commands(text: text)
        appendFollow(into: &commands)
        scene.submit(commands, animated: false)
    }

    func setRootLimit(_ limit: CGSize?) {
        let size = limit.map { Size2(width: Float($0.width), height: Float($0.height)) }
            ?? Size2(width: .infinity, height: .infinity)
        guard size != layout.core.rootLimit else { return }
        cancelManipulation(reason: "display-changed", immediate: true)
        finishSettle()
        layout.setRootLimit(size)
        reconcileInput()
        reconcileResourceDrop()
        updatePreview()
        guard let text else { return }
        var commands = commands(text: text)
        layoutTextInputs(into: &commands)
        appendFollow(into: &commands)
        scene.submit(commands, animated: false)
        onMove?()
        revealFollowedTarget()
    }

    func setTransition(_ next: ShellShaderTransition) {
        guard transition != next else { return }
        transition = next
        scene.submit([.transition(next)], animated: false)
    }

    func setVisible(_ isVisible: Bool) {
        guard visible != isVisible else { return }
        visible = isVisible
        if !isVisible {
            onResourceDropInvalidated?()
            cancelResourceDrop()
            clearPointerOnHide()
            cancelInput()
            finishSettle()
            finishReveals()
            let hadDeclaredFocus = declaredFocus
            blurDeclaredFocus()
            if !hadDeclaredFocus { onFocusChange?(false) }
        }
        scene.submit([.visibility(isVisible)], animated: false)
        if isVisible { realizeTextInputFocus() }
    }

    func reset(text: ShellTextStore) {
        drawing += 1
        onResourceDropInvalidated?()
        cancelResourceDrop()
        updateResourceDropRegistration(false)
        clearResourceImages()
        cancelInput()
        finishSettle()
        follows.removeAll()
        boundShapes.removeAll()
        reveals.removeAll()
        retiringReveals.removeAll()
        blurDeclaredFocus()
        for input in textInputs.values where input !== pinnedInput { input.remove() }
        pinnedInput?.unbind()
        textInputs.removeAll(keepingCapacity: true)
        inputAppearances.removeAll(keepingCapacity: true)
        self.text = text
        layout.reset()
        glassShapeHandles.removeAll(keepingCapacity: true)
        hasHoverHandlers = false
        gestureTrackRecipes.removeAll(keepingCapacity: true)
        presenceRecipes.removeAll(keepingCapacity: true)
        outsidePressTargets.removeAll(keepingCapacity: true)
        shaders.removeAll()
        assetImages.removeAll()
        previewFrame = nil
        if previewed.slot >= 0 {
            previewed = .none
            onPreview?(ShellPreviewEvent(target: 0, anchor: nil))
        }
        icons.removeAll()
        hovered = []
        focused = .none
        ringed = .none
        hideTooltip()
        pressed = .none
        animates = false
        scene.submit([.clearExits] + commands(text: text), animated: false)
        onMove?()
    }
}

extension CGRect {
    init(_ rect: Rect) {
        self.init(x: CGFloat(rect.x), y: CGFloat(rect.y), width: CGFloat(rect.width), height: CGFloat(rect.height))
    }
}

extension Color {
    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }
}
