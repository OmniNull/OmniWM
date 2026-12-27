// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ObjectiveC

@MainActor
enum DesktopThemeMacAppearance {
    enum IconStyle: UInt32 {
        case regularAutomatic = 0 // Dark → Auto in System Settings
        case tintedAutomatic = 6
    }

    static func apply(
        _ request: DesktopThemeSystemColors.Request, expiry: LauncherExpiry
    ) async -> DesktopThemeSystemColors.Status {
        switch request {
        case let .accent(color):
            return setAccent(color) ? .applied : .failed(String(localized: "macOS could not apply the accent color."))
        case let .icons(tint):
            return DesktopThemeIconAppearance.set(tint: tint) ? .applied : .failed(
                String(localized: "macOS could not apply the icon and widget style.")
            )
        case let .highlight(color):
            let rgb = [color.red, color.green, color.blue].map { String(Int($0) * 257) }.joined(separator: ", ")
            let script = """
            tell application "/System/Library/CoreServices/System Events.app"
                set highlight color of appearance preferences to {\(rgb)}
            end tell
            """
            do {
                let result = try await LauncherProcess.run(
                    executable: "/usr/bin/osascript", arguments: ["-e", script],
                    environment: ProcessInfo.processInfo.environment, deadline: 90, expiry: expiry
                )
                if result.status == 0 { return .applied }
                if String(decoding: result.output, as: UTF8.self).contains("-1743") {
                    return .failed(
                        String(localized: "Check OmniWM’s Automation access to System Events in System Settings.")
                    )
                }
            } catch {
                return .failed(error.localizedDescription)
            }
            return .failed(String(localized: "macOS could not apply the text highlight color."))
        }
    }

    // AppKit offers a fixed set of system control accents. Match hue independently of lightness.
    static func nearestAccent(_ color: AppThemeColor) -> Int {
        let hsl = color.hsl
        guard hsl.saturation > 0.12 else { return -1 } // Graphite
        let hues = [0.0, 30, 55, 130, 218, 280, 335] // AppKit NSUserAccentColor order
        func distance(_ hue: Double) -> Double {
            let delta = abs(hsl.hue - hue)
            return min(delta, 360 - delta)
        }
        return hues.indices.min { distance(hues[$0]) < distance(hues[$1]) } ?? -1
    }

    private static func setAccent(_ color: AppThemeColor) -> Bool {
        // WebKit's NSColorSPI.h describes these optional AppKit symbols.
        let loaded = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let getter = dlsym(loaded, "NSColorGetUserAccentColor"),
              let setter = dlsym(loaded, "NSColorSetUserAccentColor")
        else { return false }
        let get = unsafeBitCast(getter, to: (@convention(c) () -> Int).self)
        let set = unsafeBitCast(setter, to: (@convention(c) (Int, ObjCBool) -> Void).self)
        let value = nearestAccent(color)
        if get() != value { set(value, true) }
        return get() == value
    }
}

// System Settings uses SkyLight to notify Dock and Finder of icon appearance changes.
// Check each Objective-C signature before applying anything, including the CGColor pointer ABI.
@MainActor
private enum DesktopThemeIconAppearance {
    private typealias Fetch = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
    private typealias ReadNumber = @convention(c) (AnyObject, Selector) -> UInt32
    private typealias WriteNumber = @convention(c) (AnyObject, Selector, UInt32) -> Void
    private typealias ReadColor = @convention(c) (AnyObject, Selector) -> Unmanaged<CGColor>?
    private typealias WriteColor = @convention(c) (AnyObject, Selector, CGColor) -> Void
    private typealias Save = @convention(c) (AnyObject, Selector) -> Void

    private static func function<T>(_ cls: AnyClass, _ name: String, _ encoding: String, as _: T.Type) -> T? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let actual = method_getTypeEncoding(method), String(cString: actual) == encoding
        else { return nil }
        return unsafeBitCast(method_getImplementation(method), to: T.self)
    }

    static func set(tint color: AppThemeColor?) -> Bool {
        let fetchName = "fetchCurrentIconAppearanceConfiguration"
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        guard (26 ... 27).contains(major),
              let cls = NSClassFromString("SLSIconAppearanceConfiguration"), let meta = object_getClass(cls),
              let fetch = function(meta, fetchName, "@16@0:8", as: Fetch.self),
              let theme = function(cls, "iconAppearanceTheme", "I16@0:8", as: ReadNumber.self),
              let setTheme = function(cls, "setIconAppearanceTheme:", "v20@0:8I16", as: WriteNumber.self),
              let save = function(cls, "save", "v16@0:8", as: Save.self)
        else { return false }

        func current() -> AnyObject? {
            fetch(cls as AnyObject, NSSelectorFromString(fetchName))?.takeUnretainedValue()
        }

        guard let configuration = current() else { return false }
        let themeSelector = NSSelectorFromString("iconAppearanceTheme")
        let setThemeSelector = NSSelectorFromString("setIconAppearanceTheme:")
        guard let color else {
            let regularAutomatic = DesktopThemeMacAppearance.IconStyle.regularAutomatic.rawValue
            if theme(configuration, themeSelector) == regularAutomatic { return true }
            setTheme(configuration, setThemeSelector, regularAutomatic)
            save(configuration, NSSelectorFromString("save"))
            return current().map { theme($0, themeSelector) == regularAutomatic } == true
        }
        guard let tint = function(cls, "iconTintColorName", "I16@0:8", as: ReadNumber.self),
              let setTint = function(cls, "setIconTintColorName:", "v20@0:8I16", as: WriteNumber.self),
              let readColor = function(cls, "otherIconTintColor", "^{CGColor=}16@0:8", as: ReadColor.self),
              let setColor = function(cls, "setOtherIconTintColor:", "v24@0:8^{CGColor=}16", as: WriteColor.self)
        else { return false }
        let automaticTintedStyle = DesktopThemeMacAppearance.IconStyle.tintedAutomatic.rawValue
        let customTint: UInt32 = 10
        let desired = color.opaque.rgba.cgColor
        func matches(_ configuration: AnyObject) -> Bool {
            guard theme(configuration, themeSelector) == automaticTintedStyle,
                  tint(configuration, NSSelectorFromString("iconTintColorName")) == customTint,
                  let stored = readColor(configuration, NSSelectorFromString("otherIconTintColor"))?
                      .takeUnretainedValue()
            else { return false }
            return AppThemeColor(ShellRGBA(stored)).opaque == color.opaque
        }

        if matches(configuration) { return true }
        setTheme(configuration, setThemeSelector, automaticTintedStyle)
        setTint(configuration, NSSelectorFromString("setIconTintColorName:"), customTint)
        setColor(configuration, NSSelectorFromString("setOtherIconTintColor:"), desired)
        save(configuration, NSSelectorFromString("save"))
        return current().map(matches) == true
    }
}
