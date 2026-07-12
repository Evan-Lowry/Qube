import Foundation

private enum SimulationFailure: Error, CustomStringConvertible {
    case mismatch(String)

    var description: String {
        switch self {
        case .mismatch(let message): message
        }
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}

private struct Gen2PacketBuilder {
    var bytes = [UInt8](repeating: 0, count: 20)

    mutating func set(_ value: Int, at start: Int, length: Int) {
        for offset in 0..<length {
            let bit = (value >> (length - 1 - offset)) & 1
            let position = start + offset
            if bit == 1 {
                bytes[position / 8] |= UInt8(1 << (7 - position % 8))
            }
        }
    }

    static func move(
        serial: Int,
        newestFirst: [(face: Int, direction: Int)],
        elapsedMilliseconds: [Int] = []
    ) -> [UInt8] {
        var packet = Gen2PacketBuilder()
        packet.set(0x2, at: 0, length: 4)
        packet.set(serial & 0xFF, at: 4, length: 8)
        for (index, move) in newestFirst.prefix(7).enumerated() {
            packet.set(move.face, at: 12 + 5 * index, length: 4)
            packet.set(move.direction, at: 16 + 5 * index, length: 1)
            if index < elapsedMilliseconds.count {
                packet.set(elapsedMilliseconds[index], at: 47 + 16 * index, length: 16)
            }
        }
        return packet.bytes
    }

    static func facelets(serial: Int) -> [UInt8] {
        var packet = Gen2PacketBuilder()
        packet.set(0x4, at: 0, length: 4)
        packet.set(serial & 0xFF, at: 4, length: 8)
        return packet.bytes
    }
}

@main
private struct GanProtocolSimulationTests {
    static func main() throws {
        try randomizedFastBursts()
        try phaseBoundaryFastStart()
        try faceletsOvertakeRace()
        try duplicateAndWraparound()
        try unrecoverableGap()
        try gen2CubeClock()
        try gen4CoalescedMoves()
        print("PASS: 500 randomized fast-turn streams")
        print("PASS: first fast burst after phase transition")
        print("PASS: facelets/MOVE overtake race")
        print("PASS: duplicate packets and serial wraparound")
        print("PASS: gaps beyond seven turns request authoritative recovery")
        print("PASS: Gen2 cube timestamps survive delayed notification delivery")
        print("PASS: Gen4 coalesced MOVE records are all decoded")
    }

    private static func randomizedFastBursts() throws {
        var random = SeededGenerator(state: 0x5155_4245)
        let faces = Array("URFDLB")

        for trial in 0..<500 {
            let startSerial = Int.random(in: 0..<256, using: &random)
            let count = Int.random(in: 40...160, using: &random)
            let source = (0..<count).map { _ -> (face: Int, direction: Int) in
                (
                    Int.random(in: 0..<6, using: &random),
                    Int.random(in: 0..<2, using: &random)
                )
            }

            let decoder = GanMoveDecoder(protocolName: "Gen2")
            decoder.syncSerial(startSerial)
            var decoded: [String] = []
            var delivered = 0

            while delivered < source.count {
                delivered = min(
                    delivered + Int.random(in: 1...7, using: &random),
                    source.count
                )
                let history = Array(source[..<delivered].suffix(7).reversed())
                let result = decoder.handle(plaintext: Gen2PacketBuilder.move(
                    serial: startSerial + delivered,
                    newestFirst: history
                ))
                decoded.append(contentsOf: result.moves.map(\.notation))
            }

            let expected = source.map { move in
                String(faces[move.face]) + (move.direction == 1 ? "'" : "")
            }
            guard decoded == expected else {
                throw SimulationFailure.mismatch("random stream \(trial) lost or reordered turns")
            }

            var expectedCube = Cube333.solved
            var decodedCube = Cube333.solved
            expectedCube.apply(sequence: expected)
            decodedCube.apply(sequence: decoded)
            guard decodedCube == expectedCube else {
                throw SimulationFailure.mismatch("random stream \(trial) ended in the wrong cube state")
            }
        }
    }

    private static func phaseBoundaryFastStart() throws {
        let decoder = GanMoveDecoder(protocolName: "Gen2")
        decoder.syncSerial(90)
        decoder.resetMoveCountKeepingSerial()

        let result = decoder.handle(plaintext: Gen2PacketBuilder.move(
            serial: 93,
            newestFirst: [(2, 0), (0, 1), (1, 0)]
        ))
        guard result.moves.map(\.notation) == ["R", "U'", "F"] else {
            throw SimulationFailure.mismatch("the first fast solve burst dropped history")
        }
    }

    private static func faceletsOvertakeRace() throws {
        let decoder = GanMoveDecoder(protocolName: "Gen2")
        decoder.syncSerial(40)
        _ = decoder.handle(plaintext: Gen2PacketBuilder.facelets(serial: 41))

        let result = decoder.handle(plaintext: Gen2PacketBuilder.move(
            serial: 41,
            newestFirst: [(1, 0)]
        ))
        guard result.moves.map(\.notation) == ["R"] else {
            throw SimulationFailure.mismatch("a racing facelets response swallowed the real move")
        }
    }

    private static func duplicateAndWraparound() throws {
        let decoder = GanMoveDecoder(protocolName: "Gen2")
        decoder.syncSerial(254)
        let packet = Gen2PacketBuilder.move(
            serial: 0,
            newestFirst: [(3, 1), (5, 0)]
        )
        let first = decoder.handle(plaintext: packet)
        let duplicate = decoder.handle(plaintext: packet)
        guard first.moves.map(\.notation) == ["B", "D'"], duplicate.moves.isEmpty else {
            throw SimulationFailure.mismatch("wraparound or duplicate filtering failed")
        }
    }

    private static func unrecoverableGap() throws {
        let decoder = GanMoveDecoder(protocolName: "Gen2")
        decoder.syncSerial(10)
        let result = decoder.handle(plaintext: Gen2PacketBuilder.move(
            serial: 18,
            newestFirst: [(0, 0)]
        ))
        guard result.moves.isEmpty, result.needsStateResync, result.serialGap == 8 else {
            throw SimulationFailure.mismatch("an eight-turn gap was applied as incomplete history")
        }
    }

    private static func gen2CubeClock() throws {
        let decoder = GanMoveDecoder(protocolName: "Gen2")
        decoder.syncSerial(0)
        let result = decoder.handle(plaintext: Gen2PacketBuilder.move(
            serial: 2,
            newestFirst: [(0, 0), (1, 0)],
            elapsedMilliseconds: [80, 120]
        ))
        let timestamps = result.moves.compactMap(\.cubeTimestamp)
        guard timestamps.count == 2,
              abs(timestamps[0] - 0.120) < 0.0001,
              abs(timestamps[1] - 0.200) < 0.0001 else {
            throw SimulationFailure.mismatch("Gen2 elapsed fields were not converted into cube time")
        }
    }

    private static func gen4CoalescedMoves() throws {
        // Captured from the physical Gen4 cube while turning quickly: two
        // length-prefixed MOVE records, serials 191 and 192, in one value.
        let packet: [UInt8] = [
            0x01, 0x07, 0xB0, 0xDB, 0x02, 0x00, 0xBF, 0x00, 0x08,
            0x01, 0x07, 0xB3, 0xDB, 0x02, 0x00, 0xC0, 0x00, 0x44,
            0x7E, 0x09,
        ]
        let decoder = GanMoveDecoder(protocolName: "Gen4")
        decoder.syncSerial(190)
        let result = decoder.handle(plaintext: packet)
        guard result.moves.map(\.serial) == [191, 192],
              result.moves.count == 2,
              !result.needsStateResync else {
            throw SimulationFailure.mismatch("Gen4 coalesced MOVE records were not split")
        }
    }
}
