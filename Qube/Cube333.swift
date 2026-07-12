//
//  Cube333.swift
//  Qube
//
//  Cubie model matching kociemba / gan-web-bluetooth:
//    Corners: URF UFL ULB UBR DFR DLF DBL DRB  (0…7)
//    Edges:   UR UF UL UB DR DF DL DB FR FL BL BR (0…11)
//  Facelets: Kociemba 54-char string UUU…BBB
//

import Foundation
import SwiftUI

struct Cube333: Equatable {
    /// Which corner cubie is at each position.
    var cp: [Int] = Array(0..<8)
    /// Orientation of corner at each position (0–2).
    var co: [Int] = Array(repeating: 0, count: 8)
    var ep: [Int] = Array(0..<12)
    var eo: [Int] = Array(repeating: 0, count: 12)

    static let solved = Cube333()
    static let solvedFacelets = "UUUUUUUUURRRRRRRRRFFFFFFFFFDDDDDDDDDLLLLLLLLLBBBBBBBBB"

    // MARK: - Solved

    var isSolved: Bool {
        // Prefer facelets identity — robust even if a cubie array is weirdly equal.
        faceletsString == Self.solvedFacelets
    }

    /// True when CP/CO/EP/EO look like a legal cube (filters bad BLE decrypts).
    var isValidCubieState: Bool {
        guard cp.count == 8, co.count == 8, ep.count == 12, eo.count == 12 else { return false }
        var seenC = Set<Int>()
        for (i, c) in cp.enumerated() {
            guard (0..<8).contains(c), seenC.insert(c).inserted else { return false }
            guard (0..<3).contains(co[i]) else { return false }
        }
        var seenE = Set<Int>()
        for (i, e) in ep.enumerated() {
            guard (0..<12).contains(e), seenE.insert(e).inserted else { return false }
            guard eo[i] == 0 || eo[i] == 1 else { return false }
        }
        // Orientation parities
        guard co.reduce(0, +) % 3 == 0 else { return false }
        guard eo.reduce(0, +) % 2 == 0 else { return false }
        return true
    }

    // MARK: - Facelets (Kociemba)

    /// 54 stickers, faces U R F D L B × 9, row-major, U face as if looking at white.
    var faceletsString: String {
        Self.toKociembaFacelets(cp: cp, co: co, ep: ep, eo: eo)
    }

    var facelets: [Character] {
        Array(faceletsString)
    }

    /// Color per sticker index 0…53 for UI.
    func stickerColors() -> [CubeColor] {
        facelets.map { CubeColor.from(facelet: $0) }
    }

    static func fromCubies(cp: [Int], co: [Int], ep: [Int], eo: [Int]) -> Cube333 {
        var c = Cube333()
        // Sanitize orientations into range
        c.cp = cp.map { max(0, min(7, $0)) }
        c.co = co.map { (($0 % 3) + 3) % 3 }
        c.ep = ep.map { max(0, min(11, $0)) }
        c.eo = eo.map { $0 & 1 }
        return c
    }

    /// Same mapping as gan-web-bluetooth `toKociembaFacelets`.
    static func toKociembaFacelets(cp: [Int], co: [Int], ep: [Int], eo: [Int]) -> String {
        let faces = Array("URFDLB")
        var facelets = [Character](repeating: "U", count: 54)
        for i in 0..<54 {
            facelets[i] = faces[i / 9]
        }
        for i in 0..<8 {
            let ori = ((co[i] % 3) + 3) % 3
            let cubie = max(0, min(7, cp[i]))
            for p in 0..<3 {
                let dest = cornerFaceletMap[i][(p + ori) % 3]
                let src = cornerFaceletMap[cubie][p]
                facelets[dest] = faces[src / 9]
            }
        }
        for i in 0..<12 {
            let ori = eo[i] & 1
            let cubie = max(0, min(11, ep[i]))
            for p in 0..<2 {
                let dest = edgeFaceletMap[i][(p + ori) % 2]
                let src = edgeFaceletMap[cubie][p]
                facelets[dest] = faces[src / 9]
            }
        }
        return String(facelets)
    }

    // Corner facelet indices (URF, UFL, …) — gan-web-bluetooth / kociemba
    private static let cornerFaceletMap: [[Int]] = [
        [8, 9, 20],   // URF
        [6, 18, 38],  // UFL
        [0, 36, 47],  // ULB
        [2, 45, 11],  // UBR
        [29, 26, 15], // DFR
        [27, 44, 24], // DLF
        [33, 53, 42], // DBL
        [35, 17, 51], // DRB
    ]

    private static let edgeFaceletMap: [[Int]] = [
        [5, 10],  // UR
        [7, 19],  // UF
        [3, 37],  // UL
        [1, 46],  // UB
        [32, 16], // DR
        [28, 25], // DF
        [30, 43], // DL
        [34, 52], // DB
        [23, 12], // FR
        [21, 41], // FL
        [50, 39], // BL
        [48, 14], // BR
    ]

    // MARK: - Moves (faces, slices, wide, whole-cube)

    /// Applies one token: faces `URFDLB`, slices `MES`, wide `r l u d f b`, rotations `x y z`.
    mutating func apply(_ move: String) {
        let trimmed = move.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let kind = Self.parseKind(trimmed) else { return }
        let turns = kind.turns
        switch kind.base {
        case .face(let i):
            for _ in 0..<turns { multiply(by: Self.moveCube[i]) }
        case .sliceM:
            for _ in 0..<turns { applyMOnce() }
        case .sliceE:
            for _ in 0..<turns { applyEOnce() }
        case .sliceS:
            for _ in 0..<turns { applySOnce() }
        case .wideR: // r = R M'
            for _ in 0..<turns { multiply(by: Self.moveCube[1]); applyMOnceInverse() }
        case .wideL: // l = L M
            for _ in 0..<turns { multiply(by: Self.moveCube[4]); applyMOnce() }
        case .wideU: // u = U E'
            for _ in 0..<turns { multiply(by: Self.moveCube[0]); applyEOnceInverse() }
        case .wideD: // d = D E
            for _ in 0..<turns { multiply(by: Self.moveCube[3]); applyEOnce() }
        case .wideF: // f = F S
            for _ in 0..<turns { multiply(by: Self.moveCube[2]); applySOnce() }
        case .wideB: // b = B S'
            for _ in 0..<turns { multiply(by: Self.moveCube[5]); applySOnceInverse() }
        case .rotX: // x = R M' L'
            for _ in 0..<turns {
                multiply(by: Self.moveCube[1])
                applyMOnceInverse()
                for _ in 0..<3 { multiply(by: Self.moveCube[4]) }
            }
        case .rotY: // y = U E' D'
            for _ in 0..<turns {
                multiply(by: Self.moveCube[0])
                applyEOnceInverse()
                for _ in 0..<3 { multiply(by: Self.moveCube[3]) }
            }
        case .rotZ: // z = F S B'
            for _ in 0..<turns {
                multiply(by: Self.moveCube[2])
                applySOnce()
                for _ in 0..<3 { multiply(by: Self.moveCube[5]) }
            }
        }
    }

    mutating func apply(sequence: [String]) {
        for m in sequence { apply(m) }
    }

    func applying(_ moves: [String]) -> Cube333 {
        var c = self
        c.apply(sequence: moves)
        return c
    }

    /// Tokenize a written algorithm (strips parentheses) into move tokens.
    static func tokenize(_ algorithm: String) -> [String] {
        let cleaned = algorithm
            .replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
            .replacingOccurrences(of: "[", with: " ")
            .replacingOccurrences(of: "]", with: " ")
        var tokens: [String] = []
        let pattern = #"([URFDLBurfdlbMESxyz])(2'|2|'|)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return algorithm.split(whereSeparator: \.isWhitespace).map(String.init)
        }
        let ns = cleaned as NSString
        let matches = regex.matches(in: cleaned, range: NSRange(location: 0, length: ns.length))
        for match in matches {
            guard match.numberOfRanges >= 2,
                  let faceRange = Range(match.range(at: 1), in: cleaned) else { continue }
            let face = String(cleaned[faceRange])
            var suffix = ""
            if match.numberOfRanges >= 3, let sRange = Range(match.range(at: 2), in: cleaned) {
                suffix = String(cleaned[sRange])
                if suffix == "2'" { suffix = "2" }
            }
            tokens.append(face + suffix)
        }
        return tokens
    }

    struct ParsedMove {
        let face: Int
        let turns: Int
    }

    /// Legacy face-only parse (`URFDLB` + suffix). Prefer `parseKind` for full notation.
    static func parse(_ move: String) -> ParsedMove? {
        guard let kind = parseKind(move), case .face(let i) = kind.base else { return nil }
        return ParsedMove(face: i, turns: kind.turns)
    }

    enum MoveBase: Equatable {
        case face(Int) // 0…5 URFDLB
        case sliceM, sliceE, sliceS
        case wideR, wideL, wideU, wideD, wideF, wideB
        case rotX, rotY, rotZ
    }

    struct MoveKind {
        let base: MoveBase
        let turns: Int // 1, 2, or 3
    }

    static func parseKind(_ move: String) -> MoveKind? {
        let trimmed = move.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let faceChar = trimmed.first else { return nil }
        let turns: Int
        if trimmed.hasSuffix("2") { turns = 2 }
        else if trimmed.hasSuffix("'") { turns = 3 }
        else { turns = 1 }

        let base: MoveBase?
        switch faceChar {
        case "U": base = .face(0)
        case "R": base = .face(1)
        case "F": base = .face(2)
        case "D": base = .face(3)
        case "L": base = .face(4)
        case "B": base = .face(5)
        case "M": base = .sliceM
        case "E": base = .sliceE
        case "S": base = .sliceS
        case "r": base = .wideR
        case "l": base = .wideL
        case "u": base = .wideU
        case "d": base = .wideD
        case "f": base = .wideF
        case "b": base = .wideB
        case "x": base = .rotX
        case "y": base = .rotY
        case "z": base = .rotZ
        default: base = nil
        }
        guard let base else { return nil }
        return MoveKind(base: base, turns: turns)
    }

    static func isRecognizedMove(_ move: String) -> Bool {
        parseKind(move) != nil
    }

    static func inverse(_ move: String) -> String? {
        guard let kind = parseKind(move) else { return nil }
        let face = String(move.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1))
        switch kind.turns {
        case 1: return face + "'"
        case 2: return face + "2"
        case 3: return face
        default: return nil
        }
    }

    // Edges: UR0 UF1 UL2 UB3 DR4 DF5 DL6 DB7 FR8 FL9 BL10 BR11
    // M same direction as L (from L): UF→UB→DB→DF, flip EO
    private mutating func applyMOnce() {
        let e = ep
        let o = eo
        ep[1] = e[5]; eo[1] = o[5] ^ 1
        ep[5] = e[7]; eo[5] = o[7] ^ 1
        ep[7] = e[3]; eo[7] = o[3] ^ 1
        ep[3] = e[1]; eo[3] = o[1] ^ 1
    }

    private mutating func applyMOnceInverse() {
        applyMOnce(); applyMOnce(); applyMOnce()
    }

    // E same direction as D: FR→FL→BL→BR
    private mutating func applyEOnce() {
        let e = ep
        let o = eo
        ep[8] = e[11]; eo[8] = o[11]
        ep[11] = e[10]; eo[11] = o[10]
        ep[10] = e[9]; eo[10] = o[9]
        ep[9] = e[8]; eo[9] = o[8]
    }

    private mutating func applyEOnceInverse() {
        applyEOnce(); applyEOnce(); applyEOnce()
    }

    // S same direction as F: UR→DR→DL→UL with EO flip
    private mutating func applySOnce() {
        let e = ep
        let o = eo
        ep[0] = e[2]; eo[0] = o[2] ^ 1
        ep[2] = e[6]; eo[2] = o[6] ^ 1
        ep[6] = e[4]; eo[6] = o[4] ^ 1
        ep[4] = e[0]; eo[4] = o[0] ^ 1
    }

    private mutating func applySOnceInverse() {
        applySOnce(); applySOnce(); applySOnce()
    }

    /// Apply basic move cubie `b` on the right: self = self * b  (kociemba cornerMultiply/edgeMultiply).
    private mutating func multiply(by b: Cube333) {
        var ncp = [Int](repeating: 0, count: 8)
        var nco = [Int](repeating: 0, count: 8)
        var nep = [Int](repeating: 0, count: 12)
        var neo = [Int](repeating: 0, count: 12)

        for c in 0..<8 {
            // Cubie that ends up at c comes from b.cp[c] in current cube.
            ncp[c] = cp[b.cp[c]]
            let oriA = co[b.cp[c]]
            let oriB = b.co[c]
            nco[c] = (oriA + oriB) % 3
        }
        for e in 0..<12 {
            nep[e] = ep[b.ep[e]]
            neo[e] = (eo[b.ep[e]] + b.eo[e]) & 1
        }
        cp = ncp
        co = nco
        ep = nep
        eo = neo
    }

    /// Basic face turns from solved — tables from kociemba `get_moveCube()`.
    private static let moveCube: [Cube333] = {
        // U R F D L B
        let tables: [(cp: [Int], co: [Int], ep: [Int], eo: [Int])] = [
            // U
            (
                [3, 0, 1, 2, 4, 5, 6, 7],
                [0, 0, 0, 0, 0, 0, 0, 0],
                [3, 0, 1, 2, 4, 5, 6, 7, 8, 9, 10, 11],
                [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
            ),
            // R
            (
                [4, 1, 2, 0, 7, 5, 6, 3],
                [2, 0, 0, 1, 1, 0, 0, 2],
                [8, 1, 2, 3, 11, 5, 6, 7, 4, 9, 10, 0],
                [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
            ),
            // F
            (
                [1, 5, 2, 3, 0, 4, 6, 7],
                [1, 2, 0, 0, 2, 1, 0, 0],
                [0, 9, 2, 3, 4, 8, 6, 7, 1, 5, 10, 11],
                [0, 1, 0, 0, 0, 1, 0, 0, 1, 1, 0, 0]
            ),
            // D
            (
                [0, 1, 2, 3, 5, 6, 7, 4],
                [0, 0, 0, 0, 0, 0, 0, 0],
                [0, 1, 2, 3, 5, 6, 7, 4, 8, 9, 10, 11],
                [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
            ),
            // L
            (
                [0, 2, 6, 3, 4, 1, 5, 7],
                [0, 1, 2, 0, 0, 2, 1, 0],
                [0, 1, 10, 3, 4, 5, 9, 7, 8, 2, 6, 11],
                [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
            ),
            // B
            (
                [0, 1, 3, 7, 4, 5, 2, 6],
                [0, 0, 1, 2, 0, 0, 2, 1],
                [0, 1, 2, 11, 4, 5, 6, 10, 8, 9, 3, 7],
                [0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 1, 1]
            ),
        ]
        return tables.map { Cube333(cp: $0.cp, co: $0.co, ep: $0.ep, eo: $0.eo) }
    }()

    // MARK: - Scramble

    static func generateScramble(length: Int = 20) -> [String] {
        let faces = Array("URFDLB")
        let suffixes = ["", "'", "2"]
        var result: [String] = []
        var lastFace = -1
        for _ in 0..<length {
            var face = Int.random(in: 0..<6)
            while face == lastFace
                || (lastFace >= 0 && face % 3 == lastFace % 3 && face != lastFace) {
                face = Int.random(in: 0..<6)
            }
            lastFace = face
            result.append(String(faces[face]) + suffixes.randomElement()!)
        }
        return result
    }

    /// Expand tokens to single quarter-turn tokens (including slices / wide / rotations).
    /// `U2` → `U U`, `r'` → `r'`, `M2` → `M M`.
    static func expandToQuarterTurns(_ scramble: [String]) -> [String] {
        scramble.flatMap { token -> [String] in
            guard let kind = parseKind(token) else { return [] }
            let face = String(token.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1))
            switch kind.turns {
            case 1: return [face]
            case 2: return [face, face]
            case 3: return [face + "'"]
            default: return []
            }
        }
    }

    /// True if every token is a recognized face / slice / wide / rotation move.
    static func canApplyAll(_ tokens: [String]) -> Bool {
        !tokens.isEmpty && tokens.allSatisfy { isRecognizedMove($0) }
    }
}

// MARK: - Sticker colors

enum CubeColor: String, CaseIterable {
    case white, red, green, yellow, orange, blue, unknown

    static func from(facelet: Character) -> CubeColor {
        switch facelet {
        case "U": return .white
        case "R": return .red
        case "F": return .green
        case "D": return .yellow
        case "L": return .orange
        case "B": return .blue
        default: return .unknown
        }
    }

    var swiftUIColor: Color {
        switch self {
        case .white: return Color(white: 0.96)
        case .red: return Color(red: 0.86, green: 0.15, blue: 0.15)
        case .green: return Color(red: 0.15, green: 0.65, blue: 0.30)
        case .yellow: return Color(red: 0.95, green: 0.82, blue: 0.10)
        case .orange: return Color(red: 0.95, green: 0.45, blue: 0.10)
        case .blue: return Color(red: 0.15, green: 0.35, blue: 0.85)
        case .unknown: return Color.gray.opacity(0.4)
        }
    }
}
