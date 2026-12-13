// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

enum CatalogLicense {
    static func validate(_ value: String) throws {
        var expression = Expression(remaining: value[...])
        guard expression.matchesAllowlist() else {
            throw CatalogToolFailure("license must be an SPDX expression using allowed redistribution licences")
        }
    }

    private struct Expression {
        var remaining: Substring
        private var depth = 0
        private var expectsLicense = true
        private var followsWord = false

        init(remaining: Substring) {
            self.remaining = remaining
        }

        mutating func matchesAllowlist() -> Bool {
            while !remaining.isEmpty {
                let separated = remaining.drop(while: { $0 == " " || $0 == "\t" })
                let hadWhitespace = separated.startIndex != remaining.startIndex
                remaining = separated
                guard let first = remaining.first else { break }
                switch first {
                case "(":
                    guard expectsLicense else { return false }
                    depth += 1
                    remaining.removeFirst()
                    followsWord = false
                case ")":
                    guard !expectsLicense, depth > 0 else { return false }
                    depth -= 1
                    remaining.removeFirst()
                    followsWord = false
                default:
                    guard !followsWord || hadWhitespace,
                          let word = remaining.prefixMatch(of: /[a-zA-Z0-9.-]+\+?/),
                          accepts(word.output)
                    else { return false }
                    remaining = remaining[word.range.upperBound...]
                    followsWord = true
                }
            }
            return depth == 0 && !expectsLicense
        }

        private mutating func accepts(_ word: Substring) -> Bool {
            if expectsLicense {
                let identifier = word.last == "+" ? word.dropLast() : word
                guard CatalogLicense.spdxAllowlist.contains(identifier.lowercased()) else { return false }
            } else {
                guard word == "AND" || word == "and" || word == "OR" || word == "or" else { return false }
            }
            expectsLicense.toggle()
            return true
        }
    }

    private static let spdxAllowlist = Set("""
    0BSD AAL AFL-1.1 AFL-1.2 AFL-2.0 AFL-2.1 AFL-3.0 AGPL-3.0 AGPL-3.0-only AGPL-3.0-or-later
    ALGLIB-Documentation Apache-1.1 Apache-2.0 APL-1.0 APSL-1.0 APSL-1.1 APSL-1.2 APSL-2.0
    Artistic-1.0 Artistic-1.0-cl8 Artistic-1.0-Perl Artistic-2.0 BlueOak-1.0.0 BSD-1-Clause
    BSD-2-Clause BSD-2-Clause-Patent BSD-3-Clause BSD-3-Clause-LBNL BSD-3-Clause-Open-MPI
    BSD-ask-to-endorse BSL-1.0 CAL-1.0 CAL-1.0-Combined-Work-Exception CATOSL-1.1 CC-BY-4.0
    CC-BY-SA-4.0 CC0-1.0 CDDL-1.0 CDDL-1.1 CECILL-2.1 CERN-OHL-P-2.0 CERN-OHL-S-2.0 CERN-OHL-W-2.0
    CNRI-Python CNRI-Python-GPL-Compatible CPAL-1.0 CPL-1.0 CUA-OPL-1.0 curl ECL-1.0 ECL-2.0 EFL-1.0
    EFL-2.0 Entessa EPL-1.0 EPL-2.0 EUDatagrid EUPL-1.1 EUPL-1.2 Fair Frameworx-1.0 GPL-2.0 GPL-2.0+
    GPL-2.0-only GPL-2.0-or-later GPL-3.0 GPL-3.0+ GPL-3.0-only GPL-3.0-or-later
    GPL-3.0-with-GCC-exception HPND ICU Intel IPA IPL-1.0 ISC Jam LGPL-2.0 LGPL-2.0+ LGPL-2.0-only
    LGPL-2.0-or-later LGPL-2.1 LGPL-2.1+ LGPL-2.1-only LGPL-2.1-or-later LGPL-3.0 LGPL-3.0+
    LGPL-3.0-only LGPL-3.0-or-later LiLiQ-P-1.1 LiLiQ-R-1.1 LiLiQ-Rplus-1.1 LPL-1.0 LPL-1.02
    LPPL-1.3c MirOS MIT MIT-0 MIT-Modern-Variant Motosoto MPL-1.0 MPL-1.1 MPL-2.0
    MPL-2.0-no-copyleft-exception MS-PL MS-RL MulanPSL-2.0 Multics NASA-1.3 Naumen NCSA NGPL Nokia
    NPOSL-3.0 NTP OCLC-2.0 OFL-1.1 OFL-1.1-no-RFN OFL-1.1-RFN OGTSL OLDAP-2.8 OLFL-1.3 OSC-1.0
    OSET-PL-2.1 OSL-1.0 OSL-2.0 OSL-2.1 OSL-3.0 PHP-3.0 PHP-3.01 PostgreSQL Python-2.0 Python-2.0.1
    QPL-1.0 RPL-1.1 RPL-1.5 RPSL-1.0 RSCPL SimPL-2.0 SISSL Sleepycat SPL-1.0 UCL-1.0 Unicode-3.0
    Unicode-DFS-2016 Unlicense UPL-1.0 VSL-1.0 W3C W3C-20150513 Watcom-1.0 WordNet wxWindows Xnet
    Zlib ZPL-2.0 ZPL-2.1
    """.lowercased().split(whereSeparator: \.isWhitespace).map(String.init))
}
