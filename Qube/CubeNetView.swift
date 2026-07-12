//
//  CubeNetView.swift
//  Qube
//
//  2D sticker net preview (U on top, L F R B middle, D bottom).
//

import SwiftUI

struct CubeNetView: View {
    let cube: Cube333
    var stickerSize: CGFloat = 14
    var gap: CGFloat = 1.5

    private var colors: [CubeColor] { cube.stickerColors() }

    var body: some View {
        let s = stickerSize
        let g = gap
        let face = s * 3 + g * 2

        VStack(spacing: g * 2) {
            // U
            HStack {
                Spacer().frame(width: face + g * 2)
                faceGrid(faceIndex: 0)
                Spacer().frame(width: face * 2 + g * 4)
            }

            // L F R B
            HStack(spacing: g * 2) {
                faceGrid(faceIndex: 4) // L
                faceGrid(faceIndex: 2) // F
                faceGrid(faceIndex: 1) // R
                faceGrid(faceIndex: 5) // B
            }

            // D
            HStack {
                Spacer().frame(width: face + g * 2)
                faceGrid(faceIndex: 3)
                Spacer().frame(width: face * 2 + g * 4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cube state")
        .accessibilityValue(cube.isSolved ? "Solved" : "Mixed")
        .accessibilityHint("A flat net showing the up, left, front, right, back, and down faces")
    }

    /// faceIndex: 0U 1R 2F 3D 4L 5B — nine stickers at faceIndex*9 .. +8
    private func faceGrid(faceIndex: Int) -> some View {
        let base = faceIndex * 9
        return VStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<3, id: \.self) { col in
                        let idx = base + row * 3 + col
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(colors.indices.contains(idx) ? colors[idx].swiftUIColor : Color.gray)
                            .frame(width: stickerSize, height: stickerSize)
                            .overlay(
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .strokeBorder(Color.black.opacity(0.25), lineWidth: 0.5)
                            )
                    }
                }
            }
        }
    }
}

#Preview {
    VStack(spacing: 20) {
        CubeNetView(cube: .solved)
        CubeNetView(cube: Cube333.solved.applying(["R", "U", "R'", "U'"]))
    }
    .padding()
    .background(Color.gray.opacity(0.15))
}
