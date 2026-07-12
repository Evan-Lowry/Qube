//
//  CFOPCatalog.swift
//  Qube
//
//  Bundled CFOP algorithm catalog (OLL / PLL / F2L / Triggers) + preferred-alg prefs.
//

import Foundation
import Combine

struct CFOPCase: Identifiable, Hashable {
    let id: String
    let name: String
    let category: String
    /// Preset algorithms (space-separated tokens). Index 0 is catalog default.
    let algorithms: [String]
    /// Kociemba facelets for the case (setup from inverse of default primary).
    let setupFacelets: String

    /// Catalog default (first entry).
    var defaultAlgorithm: String { algorithms.first ?? "" }

    /// User-preferred if set, otherwise default.
    var preferredAlgorithm: String {
        PreferredAlgStore.shared.preferredAlgorithm(for: id, presets: algorithms)
    }

    var preferredIndex: Int {
        PreferredAlgStore.shared.preferredIndex(for: id, presets: algorithms)
    }

    var preferredTokens: [String] {
        Cube333.tokenize(preferredAlgorithm)
    }

    var isCubeTrackable: Bool {
        Cube333.canApplyAll(preferredTokens)
    }

    var inverseAlgorithm: String {
        preferredTokens.reversed().compactMap { Cube333.inverse($0) }.joined(separator: " ")
    }

    /// Setup facelets recomputed from the preferred alg when possible.
    var preferredSetupFacelets: String {
        let tokens = preferredTokens
        guard Cube333.canApplyAll(tokens) else { return setupFacelets }
        let inv = tokens.reversed().compactMap { Cube333.inverse($0) }
        guard inv.count == tokens.count else { return setupFacelets }
        return Cube333.solved.applying(inv).faceletsString
    }
}

enum CFOPCategory: String, CaseIterable, Identifiable {
    case all = "All"
    case triggers = "Triggers"
    case f2l = "F2L"
    case oll = "OLL"
    case pll = "PLL"

    var id: String { rawValue }

    var matches: (String) -> Bool {
        { category in
            switch self {
            case .all: return true
            case .triggers: return category == "Triggers"
            case .f2l: return category == "F2L"
            case .oll: return category == "OLL"
            case .pll: return category == "PLL"
            }
        }
    }
}

// MARK: - Preferred algorithm store

/// Persists which preset alg the user prefers per case (`caseId → index`).
@MainActor
final class PreferredAlgStore: ObservableObject {
    static let shared = PreferredAlgStore()

    @Published private(set) var indexByCaseId: [String: Int] = [:]

    private let defaultsKey = "practicePreferredAlgs.v1"

    private init() { load() }

    func preferredIndex(for caseId: String, presets: [String]) -> Int {
        guard !presets.isEmpty else { return 0 }
        let idx = indexByCaseId[caseId] ?? 0
        return min(max(0, idx), presets.count - 1)
    }

    func preferredAlgorithm(for caseId: String, presets: [String]) -> String {
        guard !presets.isEmpty else { return "" }
        return presets[preferredIndex(for: caseId, presets: presets)]
    }

    func setPreferredIndex(_ index: Int, for caseId: String, presets: [String]) {
        guard !presets.isEmpty else { return }
        let clamped = min(max(0, index), presets.count - 1)
        indexByCaseId[caseId] = clamped
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([String: Int].self, from: data) else {
            return
        }
        indexByCaseId = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(indexByCaseId) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }
}

// MARK: - Catalog load

enum CFOPCatalog {
    private static var cached: [CFOPCase]?

    static var allCases: [CFOPCase] {
        if let cached { return cached }
        let loaded = load()
        cached = loaded
        return loaded
    }

    static func cases(in category: CFOPCategory) -> [CFOPCase] {
        allCases.filter { category.matches($0.category) }
    }

    private static func load() -> [CFOPCase] {
        guard let url = Bundle.main.url(forResource: "CFOPAlgorithms", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([RawCase].self, from: data) else {
            #if DEBUG
            print("[CFOPCatalog] Failed to load CFOPAlgorithms.json")
            #endif
            return fallbackCases
        }
        return raw.map {
            CFOPCase(
                id: $0.id,
                name: $0.name,
                category: $0.category,
                algorithms: $0.algorithms.isEmpty ? [""] : $0.algorithms,
                setupFacelets: $0.setupFacelets.count == 54 ? $0.setupFacelets : Cube333.solvedFacelets
            )
        }
    }

    private struct RawCase: Codable {
        let id: String
        let name: String
        let category: String
        let algorithms: [String]
        let setupFacelets: String
    }

    private static var fallbackCases: [CFOPCase] {
        [
            CFOPCase(
                id: "sexy",
                name: "Sexy move",
                category: "Triggers",
                algorithms: ["R U R' U'"],
                setupFacelets: Cube333.solved.applying(["U", "R", "U'", "R'"]).faceletsString
            ),
            CFOPCase(
                id: "sune",
                name: "Sune",
                category: "OLL",
                algorithms: ["R U R' U R U2 R'", "R U R' U R U2 R'"],
                setupFacelets: Cube333.solved.applying(["R", "U2", "R'", "U'", "R", "U'", "R'"]).faceletsString
            ),
            CFOPCase(
                id: "tperm",
                name: "T perm",
                category: "PLL",
                algorithms: ["R U R' U' R' F R2 U' R' U' R U R' F'"],
                setupFacelets: Cube333.solvedFacelets
            ),
        ]
    }
}
