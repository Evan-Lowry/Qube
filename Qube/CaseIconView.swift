//
//  CaseIconView.swift
//  Qube
//
//  Compact case diagram: U / F / R faces (no nested chrome).
//

import SwiftUI

/// Flat U–F–R case icon using the same sticker style as `CubeNetView`.
/// No outer card — meant to sit directly in a list row.
struct CaseIconView: View {
    /// Kociemba 54-char facelets (URFDLB × 9).
    let facelets: String
    /// Width of one face (3 stickers).
    var faceSide: CGFloat = 34

    private var colors: [CubeColor] {
        let chars = Array(facelets.padding(toLength: 54, withPad: "U", startingAt: 0).prefix(54))
        return chars.map { CubeColor.from(facelet: $0) }
    }

    private var sticker: CGFloat { (faceSide - gap * 2) / 3 }
    private var gap: CGFloat { max(0.8, faceSide * 0.04) }

    var body: some View {
        //   [ U ]
        // [ F ][ R ]
        VStack(alignment: .leading, spacing: gap) {
            HStack(spacing: gap) {
                Color.clear.frame(width: faceSide, height: faceSide)
                faceGrid(base: 0) // U
            }
            HStack(spacing: gap) {
                faceGrid(base: 18) // F
                faceGrid(base: 9)  // R
            }
        }
        .accessibilityLabel("Case diagram")
    }

    private func faceGrid(base: Int) -> some View {
        VStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<3, id: \.self) { col in
                        let idx = base + row * 3 + col
                        RoundedRectangle(cornerRadius: max(1.2, sticker * 0.18), style: .continuous)
                            .fill(colors.indices.contains(idx) ? colors[idx].swiftUIColor : Color.gray)
                            .frame(width: sticker, height: sticker)
                            .overlay(
                                RoundedRectangle(cornerRadius: max(1.2, sticker * 0.18), style: .continuous)
                                    .strokeBorder(Color.black.opacity(0.28), lineWidth: 0.45)
                            )
                    }
                }
            }
        }
        .frame(width: faceSide, height: faceSide)
    }
}

#Preview {
    let sune = "RUFUUUUULBBURRRRRRBFUFFFFFFDDDDDDDDDFRRLLLLLLLLUBBBBBB"
    HStack(spacing: 20) {
        CaseIconView(facelets: Cube333.solvedFacelets)
        CaseIconView(facelets: sune)
        CaseIconView(facelets: Cube333.solved.applying(["R", "U", "R'", "U'"]).faceletsString)
    }
    .padding()
    .background(Color(.systemGroupedBackground))
}
