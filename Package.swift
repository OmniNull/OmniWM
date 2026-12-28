// swift-tools-version: 6.5
import Foundation
import PackageDescription

let packageDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let ghosttyMacOSLibraryDirectory = "\(packageDirectory)/Frameworks/GhosttyKit.xcframework/macos-arm64"
let scriptARCDirectory = ProcessInfo.processInfo.environment["OMNIWM_SCRIPT_ARC_DIRECTORY"]
let isolatedDesktop = ProcessInfo.processInfo.environment["OMNIWM_ISOLATED_DESKTOP"] == "1"
let liveChecks = ProcessInfo.processInfo.environment["OMNIWM_LIVE_CHECKS"] == "1"
if liveChecks && !isolatedDesktop {
    let message = "Live checks require OMNIWM_ISOLATED_DESKTOP=1 inside a disposable macOS VM or CI runner.\n"
    FileHandle.standardError.write(Data(message.utf8))
    exit(1)
}

let package = Package(
    name: "OmniWM",
    platforms: [
        .macOS(.v27)
    ],
    products: [
        .executable(
            name: "OmniWM",
            targets: ["OmniWMApp"]
        ),
        .executable(
            name: "omniwmctl",
            targets: ["OmniWMCtl"]
        ),
        .executable(name: "omniwm-catalog", targets: ["OmniWMCatalogTool"]),
        .library(
            name: "OmniWMNowPlaying",
            type: .dynamic,
            targets: ["OmniWMNowPlaying"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/mattt/swift-toml.git", revision: "827506c90475e82d5a7f191f950fb3025cbdc0d6")
    ],
    targets: [
        .binaryTarget(
            name: "GhosttyKit",
            path: "Frameworks/GhosttyKit.xcframework"
        ),
        .target(
            name: "OmniWMAutomation",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error)
            ]
        ),
        .target(
            name: "OmniWMIPC",
            dependencies: ["OmniWMAutomation"],
            path: "Sources/OmniWMIPC",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error)
            ]
        ),
        .target(
            name: "OmniWMLayerCorners",
            path: "Sources/OmniWMLayerCorners",
            cSettings: [
                .treatAllWarnings(as: .error)
            ]
        ),
        .target(
            name: "OmniWMAudioTap",
            path: "Sources/OmniWMAudioTap",
            cSettings: [
                .treatAllWarnings(as: .error)
            ]
        ),
        .target(
            name: "OmniWMNowPlaying",
            path: "Sources/OmniWMNowPlaying",
            cSettings: [
                .treatAllWarnings(as: .error)
            ],
            linkerSettings: [
                .linkedFramework("Foundation")
            ]
        ),
        .target(
            name: "OmniWMLauncherSPI",
            path: "Sources/OmniWMLauncherSPI",
            cSettings: [
                .treatAllWarnings(as: .error)
            ]
        ),
        .target(
            name: "OmniWMIndicatorSPI",
            path: "Sources/OmniWMIndicatorSPI",
            cSettings: [
                .treatAllWarnings(as: .error)
            ]
        ),
        .target(
            name: "OmniWMWiFiSPI",
            path: "Sources/OmniWMWiFiSPI",
            cSettings: [
                .treatAllWarnings(as: .error)
            ],
            linkerSettings: [
                .linkedFramework("CoreWLAN")
            ]
        ),
        .target(
            name: "OmniWMLuau",
            path: "Sources/OmniWMLuau",
            exclude: ["LICENSE.txt", "lua_LICENSE.txt", "VERSION", "Bytecode/src/BytecodeGraph.cpp"],
            cxxSettings: [
                .headerSearchPath("Common/include"),
                .headerSearchPath("Ast/include"),
                .headerSearchPath("Bytecode/include"),
                .headerSearchPath("Compiler/include"),
                .headerSearchPath("VM/include"),
                .headerSearchPath("VM/src"),
                .unsafeFlags(["-O2"], .when(configuration: .debug)),
                .treatAllWarnings(as: .error),
                .treatWarning("unused-command-line-argument", as: .warning)
            ]
        ),
        .target(
            name: "OmniWMScriptHost",
            dependencies: ["OmniWMLuau"],
            path: "Sources/OmniWMScriptHost",
            cxxSettings: [
                .headerSearchPath("../OmniWMLuau/Ast/include"),
                .headerSearchPath("../OmniWMLuau/Common/include"),
                .unsafeFlags(["-O2"], .when(configuration: .debug)),
                .treatAllWarnings(as: .error),
                .treatWarning("unused-command-line-argument", as: .warning)
            ] + (liveChecks ? [.define("OMNIWM_LIVE_CHECKS")] : [])
        ),
        .target(
            name: "OmniWMMetadata",
            dependencies: ["OmniWMScriptHost"]
        ),
        .target(
            name: "OmniWMCatalog",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error)
            ]
        ),
        .executableTarget(
            name: "OmniWMCatalogTool",
            dependencies: ["OmniWMCatalog", "OmniWMMetadata"],
            path: "Scripts/OmniWMCatalogTool",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error)
            ]
        ),
        .target(
            name: "OmniWMMaterialColor",
            path: "Sources/OmniWMMaterialColor",
            cxxSettings: [
                .headerSearchPath("."),
                .treatAllWarnings(as: .error),
                .treatWarning("unused-command-line-argument", as: .warning)
            ]
        ),
        .target(
            name: "OmniWMShellCore",
            path: "Sources/OmniWMShellCore",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error)
            ]
        ),
        .target(
            name: "OmniWMExternalClaims",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error)
            ]
        ),
        .target(
            name: "OmniWM",
            dependencies: [
                "GhosttyKit",
                "OmniWMAutomation",
                "OmniWMIPC",
                "OmniWMAudioTap",
                "OmniWMCatalog",
                "OmniWMIndicatorSPI",
                "OmniWMLayerCorners",
                "OmniWMLauncherSPI",
                "OmniWMWiFiSPI",
                "OmniWMMaterialColor",
                "OmniWMMetadata",
                "OmniWMScriptHost",
                "OmniWMExternalClaims",
                "OmniWMShellCore",
                .product(name: "TOML", package: "swift-toml")
            ],
            path: "Sources/OmniWM",
            exclude: scriptARCDirectory == nil ? [
                "ScriptARCWorkload.swift", "ScriptARCWorkerLifetime.swift", "ScriptARCFocusWorkload.swift",
                "ScriptARCTopologyWorkload.swift", "ScriptARCWindowEvents.swift", "ScriptARCTimerWorkload.swift",
                "ScriptARCWindowTransactions.swift", "ScriptARCEventOwnership.swift", "ScriptARCSnapshotWorkload.swift",
                "ScriptARCWorkspaceKeys.swift", "ScriptARCDwindleWorkload.swift", "ScriptARCGatherWorkload.swift",
                "ScriptARCNamedModeWorkload.swift", "ScriptARCStoreWorkload.swift", "ScriptARCMarkWorkload.swift",
                "ScriptARCDetailsPlatform.swift", "ScriptARCWorkspaceActionWorkload.swift",
                "ScriptARCWorkspaceScrollWorkload.swift", "ScriptARCOrdinaryNiriReconcile.swift",
                "ScriptARCRuleApplyWorkload.swift", "ScriptARCShellControlWorkload.swift",
                "ScriptARCLayoutChangedWorkload.swift", "ScriptARCHeldKeyWorkload.swift",
                "ScriptARCOneShotModeWorkload.swift", "ScriptARCWidgetFlexWorkload.swift",
                "ScriptARCAppEvents.swift", "ScriptARCWindowGeometry.swift", "ScriptARCShortcutYield.swift",
                "ScriptARCCalibration.swift", "ScriptARCLaunchCapture.swift", "ScriptARCBatchWorkload.swift",
                "ScriptARCExternalClaims.swift",
                "ScriptARCPlacementAdmission.swift", "ScriptARCGesturePreviews.swift", "ScriptARCProviderApproval.swift"
            ] : [],
            resources: [
                .process("Resources"),
                .copy("ShellDefault"),
                .copy("ShellApps")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error),
                .interoperabilityMode(.C),
                .unsafeFlags([
                    "-Xfrontend", "-disable-round-trip-debug-types"
                ])
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("QuartzCore"),
                .linkedLibrary("z"),
                .linkedLibrary("c++"),
                .unsafeFlags(["-L\(ghosttyMacOSLibraryDirectory)"]),
                .unsafeFlags(["-F/System/Library/PrivateFrameworks", "-framework", "SkyLight"])
            ]
        ),
        .executableTarget(
            name: "OmniWMApp",
            dependencies: ["OmniWM"],
            path: "Sources/OmniWMApp",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error)
            ]
        ),
        .executableTarget(
            name: "OmniWMCtl",
            dependencies: ["OmniWMAutomation", "OmniWMIPC"],
            path: "Sources/OmniWMCtl",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error)
            ]
        ),
        .testTarget(
            name: "OmniWMHeadlessTests",
            dependencies: ["OmniWMAutomation", "OmniWMIPC", "OmniWMShellCore"],
            resources: [.copy("Fixtures")],
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error)
            ]
        )
    ],
    cxxLanguageStandard: .cxx17
)

if isolatedDesktop {
    package.targets += [
        .executableTarget(
            name: "LauncherCaptureFixture",
            path: "Tests/LauncherCaptureFixture",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error)
            ]
        ),
        .testTarget(
            name: "OmniWMTests",
            dependencies: [
                "OmniWM", "OmniWMAudioTap", "OmniWMAutomation", "OmniWMCatalog", "OmniWMCtl", "OmniWMLayerCorners",
                "OmniWMMaterialColor",
                "OmniWMScriptHost",
                "OmniWMExternalClaims",
                "OmniWMShellCore", "LauncherCaptureFixture"
            ],
            path: "Tests/OmniWMTests",
            resources: [
                .copy("Fixtures")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error)
            ] + (liveChecks ? [.define("OMNIWM_LIVE_CHECKS")] : [])
        ),
        .testTarget(
            name: "OmniWMCatalogTests",
            dependencies: ["OmniWM", "OmniWMCatalog", "OmniWMCatalogTool"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .treatAllWarnings(as: .error)
            ]
        )
    ]
}

if let auditDirectory = scriptARCDirectory {
    let counters = "ScriptARCCounters"
    package.targets.append(.target(name: counters, path: "Scripts/script-arc-audit/Counters"))
    package.targets.append(.executableTarget(
        name: "ScriptARCRunner", dependencies: ["OmniWM"], path: "Scripts/script-arc-audit/Runner"
    ))
    package.products.append(.executable(name: "script-arc-audit", targets: ["ScriptARCRunner"]))
    let host = package.targets.first { $0.name == "OmniWMScriptHost" }!
    host.cxxSettings = (host.cxxSettings ?? []) + [.define("lua_resume", to: "script_arc_lua_resume")]
    let app = package.targets.first { $0.name == "OmniWM" }!
    app.dependencies.append(.byName(name: counters))
    app.swiftSettings = (app.swiftSettings ?? []) + [.define("OMNIWM_SCRIPT_ARC_AUDIT")]
    app.linkerSettings = (app.linkerSettings ?? []) + [.unsafeFlags(["-L" + auditDirectory, "-lScriptARC"])]
}
