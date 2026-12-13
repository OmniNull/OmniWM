// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum Usage {
    static let text = """
    usage:
      interaction-baseline run [--pass latency|attribution] [--blocks N] [--attempts N] [--seed N] [--cadence-ms N]
                               [--borders on|off] [--cases NAME,...] [--out DIR] [--products DIR] [--fixtures DIR]
                               [--quit-running-omniwm]
      interaction-baseline check-encoding [--ctl PATH]
    cases: \(Case.all.map(\.name).joined(separator: ", "))
    defaults: products, fixtures and runs live next to this binary's build folder (see build.sh)
    """

    static func fail() -> DriverError {
        DriverError(text)
    }
}

enum Layout {
    static let binary = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        .deletingLastPathComponent()
    static let scratch = binary.deletingLastPathComponent()
    static let products = scratch.appending(path: "products/out/Products/Release", directoryHint: .isDirectory)

    static func runFolder(pass: String) -> URL {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        return scratch.appending(path: "runs/\(stamp)-\(pass)", directoryHint: .isDirectory)
    }
}

func flags(
    _ arguments: ArraySlice<String>,
    switches: Set<String>
) throws -> (values: [String: String], set: Set<String>) {
    var values: [String: String] = [:]
    var set: Set<String> = []
    var rest = arguments
    while let flag = rest.popFirst() {
        guard flag.hasPrefix("--") else { throw Usage.fail() }
        let name = String(flag.dropFirst(2))
        if switches.contains(name) {
            set.insert(name)
        } else if let value = rest.popFirst() {
            values[name] = value
        } else {
            throw Usage.fail()
        }
    }
    return (values, set)
}

func positive(_ text: String?, default value: Int) throws -> Int {
    guard let text else { return value }
    guard let number = Int(text), number > 0 else { throw Usage.fail() }
    return number
}

func runOptions(_ arguments: ArraySlice<String>) throws -> RunOptions {
    let (values, set) = try flags(arguments, switches: ["quit-running-omniwm"])
    let allowed: Set = [
        "pass", "blocks", "attempts", "seed", "cadence-ms", "borders", "cases", "out", "products", "fixtures"
    ]
    guard Set(values.keys).isSubset(of: allowed) else { throw Usage.fail() }
    let pass = values["pass"] ?? "latency"
    guard ["latency", "attribution"].contains(pass) else { throw Usage.fail() }
    let borders = values["borders"] ?? "on"
    guard ["on", "off"].contains(borders) else { throw Usage.fail() }
    var options = RunOptions(
        products: values["products"].map { URL(fileURLWithPath: $0) } ?? Layout.products,
        fixtures: values["fixtures"].map { URL(fileURLWithPath: $0) } ?? Layout.binary,
        output: values["out"].map { URL(fileURLWithPath: $0) } ?? Layout.runFolder(pass: pass)
    )
    options.pass = pass
    options.blocks = try positive(values["blocks"], default: options.blocks)
    options.attempts = try positive(values["attempts"], default: options.attempts)
    options.cadenceMs = try values["cadence-ms"].map { try positive($0, default: 0) }
    options.bordersEnabled = borders == "on"
    options.quitRunningOmniWM = set.contains("quit-running-omniwm")
    if let seed = values["seed"] {
        guard let value = UInt64(seed) else { throw Usage.fail() }
        options.seed = value
    }
    if let names = values["cases"] {
        let wanted = names.split(separator: ",").map(String.init)
        options.cases = Case.all.filter { wanted.contains($0.name) }
        guard options.cases.count == Set(wanted).count else { throw Usage.fail() }
    }
    return options
}

do {
    let arguments = CommandLine.arguments.dropFirst()
    switch arguments.first {
    case "run":
        let options = try runOptions(arguments.dropFirst())
        try Runner(options: options).run()
        print(options.output.path)
    case "check-encoding":
        let (values, _) = try flags(arguments.dropFirst(), switches: [])
        guard Set(values.keys).isSubset(of: ["ctl"]) else { throw Usage.fail() }
        let ctl = values["ctl"].map { URL(fileURLWithPath: $0) } ?? Layout.products.appending(path: "omniwmctl")
        try EncodingCheck.run(ctl: ctl)
    default:
        throw Usage.fail()
    }
} catch {
    FileHandle.standardError.write(Data("interaction-baseline: \(error)\n".utf8))
    exit(1)
}
