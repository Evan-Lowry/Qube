//
//  GanProtocol.swift
//  Qube
//
//  Bit-level GAN Gen2 / Gen3 / Gen4 packet decoding.
//  Reference: https://github.com/afedotov/gan-web-bluetooth
//

import Foundation

// MARK: - Public models

struct CubeMove: Identifiable, Equatable {
    let id = UUID()
    let notation: String   // e.g. "R", "U'"
    let serial: Int
    let date: Date
    /// Cube-side monotonic time in seconds. This is independent of BLE delivery
    /// latency and lets the timer finish at the actual move time.
    let cubeTimestamp: TimeInterval?

    init(
        notation: String,
        serial: Int,
        date: Date,
        cubeTimestamp: TimeInterval? = nil
    ) {
        self.notation = notation
        self.serial = serial
        self.date = date
        self.cubeTimestamp = cubeTimestamp
    }
}

struct CubeSnapshot: Equatable {
    let state: Cube333
    let serial: Int
    let receivedAt: Date
}

struct DecodeResult {
    var moves: [CubeMove] = []
    var status: String = ""
    /// Present when a facelets packet was decoded.
    var cubeState: Cube333? = nil
    /// Hardware move counter captured atomically with `cubeState`.
    var stateSerial: Int? = nil
    /// Number of turns represented by a gap or recovered burst (0 = none).
    var serialGap: Int = 0
    /// True when the app should pull facelets to heal the model.
    var needsStateResync: Bool = false
    /// Battery percentage 0–100 when a battery event is decoded.
    var batteryLevel: Int? = nil
}

// MARK: - Bit reader

/// Reads arbitrary-length bit fields from a GAN event buffer (MSB-first per byte).
struct GanMessageView {
    private let bits: String

    init(_ message: [UInt8]) {
        bits = message.map { byte in
            String((Int(byte) + 0x100), radix: 2).suffix(8)
        }.joined()
    }

    func word(_ start: Int, _ length: Int, littleEndian: Bool = false) -> Int {
        if length <= 8 {
            let slice = String(bits.dropFirst(start).prefix(length))
            return Int(slice, radix: 2) ?? 0
        }
        if length == 16 || length == 32 {
            let byteCount = length / 8
            var buf = [UInt8](repeating: 0, count: byteCount)
            for i in 0..<byteCount {
                let slice = String(bits.dropFirst(8 * i + start).prefix(8))
                buf[i] = UInt8(Int(slice, radix: 2) ?? 0)
            }
            if length == 16 {
                return littleEndian
                    ? Int(UInt16(buf[0]) | (UInt16(buf[1]) << 8))
                    : Int((UInt16(buf[0]) << 8) | UInt16(buf[1]))
            }
            return littleEndian
                ? Int(UInt32(buf[0]) | (UInt32(buf[1]) << 8) | (UInt32(buf[2]) << 16) | (UInt32(buf[3]) << 24))
                : Int((UInt32(buf[0]) << 24) | (UInt32(buf[1]) << 16) | (UInt32(buf[2]) << 8) | UInt32(buf[3]))
        }
        return 0
    }
}

// MARK: - Decoder

/// Stateful decoder. Gen2 only fully arms after FACELETS (or bootstraps from the first MOVE).
final class GanMoveDecoder {
    enum Kind { case gen2, gen3, gen4 }

    private let kind: Kind
    private var lastSerial: Int = -1
    private(set) var isArmed = false
    private(set) var moveCount = 0
    private var gen2CubeTimestampMilliseconds = 0

    init(protocolName: String) {
        switch protocolName {
        case "Gen3": kind = .gen3
        case "Gen4": kind = .gen4
        default: kind = .gen2
        }
    }

    func reset() {
        lastSerial = -1
        isArmed = false
        moveCount = 0
        // After a model reset, do not replay a multi-move history window.
        allowHistoryReplay = false
    }

    /// Clear per-phase UI counts without throwing away the hardware serial
    /// baseline. Keeping that baseline is essential when a solve begins: the
    /// first fast packet may already contain several new turns.
    func resetMoveCountKeepingSerial() {
        moveCount = 0
    }

    /// Align serial with a facelets snapshot so the next MOVE only emits *new* turns.
    func syncSerial(_ serial: Int) {
        lastSerial = serial & 0xFF
        isArmed = true
        allowHistoryReplay = true
    }

    /// When false, only the newest move in a packet is emitted (safe after reset/resync).
    private var allowHistoryReplay = false

    func handle(plaintext: [UInt8]) -> DecodeResult {
        switch kind {
        case .gen2: return handleGen2(plaintext)
        case .gen3: return handleGen3(plaintext)
        case .gen4: return handleGen4(plaintext)
        }
    }

    // MARK: Gen2 (GAN356 i Carry, i3, …)

    private func handleGen2(_ data: [UInt8]) -> DecodeResult {
        let msg = GanMessageView(data)
        let eventType = msg.word(0, 4)

        switch eventType {
        case 0x1:
            return DecodeResult(status: isArmed ? "Tracking" : "Waiting for cube state…")
        case 0x2:
            return decodeGen2Moves(msg)
        case 0x4:
            let serial = msg.word(4, 8)
            let state = Self.parseGen2Facelets(msg)
            return handleFacelets(state, serial: serial)
        case 0x5:
            return DecodeResult(status: "Hardware info received")
        case 0x9:
            let level = min(msg.word(8, 8), 100)
            return DecodeResult(status: "Battery \(level)%", batteryLevel: level)
        default:
            return DecodeResult(status: String(format: "Event 0x%X", eventType))
        }
    }

    private func decodeGen2Moves(_ msg: GanMessageView) -> DecodeResult {
        let serial = msg.word(4, 8)

        // A reset deliberately starts unarmed. The first packet establishes a
        // fresh baseline and contributes only its newest turn.
        if lastSerial == -1 || !allowHistoryReplay {
            lastSerial = serial
            isArmed = true
            allowHistoryReplay = true
            return emitGen2LatestMove(msg, serial: serial)
        }

        let rawDiff = (serial - lastSerial) & 0xFF
        guard rawDiff > 0 else {
            return DecodeResult(status: "Ready · \(moveCount) moves")
        }

        lastSerial = serial

        // Gen2 MOVE packets carry the newest seven turns. Replaying them oldest
        // to newest is what keeps rapid turns from being dropped between BLE
        // notifications. Larger gaps cannot be repaired from this packet alone.
        guard rawDiff <= 7 else {
            return DecodeResult(
                status: "Recovering missed turns…",
                serialGap: rawDiff,
                needsStateResync: true
            )
        }

        var decoded: [(notation: String, serial: Int, cubeTimestamp: TimeInterval)] = []
        for historyIndex in stride(from: rawDiff - 1, through: 0, by: -1) {
            let face = msg.word(12 + 5 * historyIndex, 4)
            let direction = msg.word(16 + 5 * historyIndex, 1)
            guard (0..<6).contains(face) else {
                return DecodeResult(
                    status: "Recovering cube state…",
                    serialGap: rawDiff,
                    needsStateResync: true
                )
            }

            let faces = Array("URFDLB")
            let notation = String(faces[face]) + (direction == 1 ? "'" : "")
            let elapsed = msg.word(47 + 16 * historyIndex, 16)
            gen2CubeTimestampMilliseconds += elapsed
            decoded.append((
                notation: notation,
                serial: (serial - historyIndex) & 0xFF,
                cubeTimestamp: Double(gen2CubeTimestampMilliseconds) / 1_000
            ))
        }

        let receivedAt = Date()
        let newestCubeTimestamp = decoded.last?.cubeTimestamp ?? 0
        let moves = decoded.map { move in
            CubeMove(
                notation: move.notation,
                serial: move.serial,
                date: receivedAt.addingTimeInterval(move.cubeTimestamp - newestCubeTimestamp),
                cubeTimestamp: move.cubeTimestamp
            )
        }

        moveCount += moves.count
        let latest = moves.last?.notation ?? "Move"
        return DecodeResult(
            moves: moves,
            status: "\(latest) · \(moveCount) moves",
            serialGap: rawDiff
        )
    }

    private func emitGen2LatestMove(
        _ msg: GanMessageView,
        serial: Int,
        serialGap: Int = 1
    ) -> DecodeResult {
        let face = msg.word(12, 4)
        let direction = msg.word(16, 1)
        guard (0..<6).contains(face) else {
            return DecodeResult(status: "Ready · \(moveCount) moves", serialGap: serialGap)
        }
        let faces = Array("URFDLB")
        let notation = String(faces[face]) + (direction == 1 ? "'" : "")
        gen2CubeTimestampMilliseconds += msg.word(47, 16)
        moveCount += 1
        let move = CubeMove(
            notation: notation,
            serial: serial,
            date: Date(),
            cubeTimestamp: Double(gen2CubeTimestampMilliseconds) / 1_000
        )
        return DecodeResult(
            moves: [move],
            status: "\(notation) · \(moveCount) moves",
            serialGap: serialGap,
            needsStateResync: false
        )
    }

    /// CP/CO/EP/EO layout from gan-web-bluetooth Gen2 FACELETS event.
    private static func parseGen2Facelets(_ msg: GanMessageView) -> Cube333 {
        var cp: [Int] = []
        var co: [Int] = []
        var ep: [Int] = []
        var eo: [Int] = []

        for i in 0..<7 {
            cp.append(msg.word(12 + i * 3, 3))
            co.append(msg.word(33 + i * 2, 2))
        }
        cp.append(28 - cp.reduce(0, +))
        co.append((3 - (co.reduce(0, +) % 3)) % 3)

        for i in 0..<11 {
            ep.append(msg.word(47 + i * 4, 4))
            eo.append(msg.word(91 + i, 1))
        }
        ep.append(66 - ep.reduce(0, +))
        eo.append((2 - (eo.reduce(0, +) % 2)) % 2)

        return Cube333.fromCubies(cp: cp, co: co, ep: ep, eo: eo)
    }

    // MARK: Gen3 (i Carry 2)

    private func handleGen3(_ data: [UInt8]) -> DecodeResult {
        let msg = GanMessageView(data)
        let magic = msg.word(0, 8)
        let eventType = msg.word(8, 8)
        let dataLength = msg.word(16, 8)

        guard magic == 0x55, dataLength > 0 else {
            return DecodeResult(status: "Waiting for cube data…")
        }

        switch eventType {
        case 0x01:
            return decodeGen3Move(msg)
        case 0x02:
            let serial = msg.word(24, 16, littleEndian: true)
            return handleFacelets(Self.parseGen3Facelets(msg), serial: serial)
        case 0x06:
            return DecodeResult(status: "Move history recovered")
        case 0x07:
            return DecodeResult(status: "Hardware info received")
        case 0x10:
            let level = min(msg.word(24, 8), 100)
            return DecodeResult(status: "Battery \(level)%", batteryLevel: level)
        default:
            return DecodeResult(status: String(format: "Event 0x%02X", eventType))
        }
    }

    private func decodeGen3Move(_ msg: GanMessageView) -> DecodeResult {
        let serial = msg.word(56, 16, littleEndian: true) & 0xFF
        let cubeTimestamp = Double(msg.word(24, 32, littleEndian: true)) / 1_000
        let direction = msg.word(72, 2) & 1
        let faceBits = msg.word(74, 6)
        let face = [2, 32, 8, 1, 16, 4].firstIndex(of: faceBits) ?? -1

        guard face >= 0 else { return DecodeResult(status: "Ready · \(moveCount) moves") }
        if lastSerial == -1 {
            lastSerial = serial
            isArmed = true
        } else if serial == lastSerial {
            return DecodeResult(status: "Ready · \(moveCount) moves")
        } else {
            let rawDiff = (serial - lastSerial) & 0xFF
            lastSerial = serial
            guard rawDiff == 1 else {
                return DecodeResult(
                    status: "Recovering missed turns…",
                    serialGap: rawDiff,
                    needsStateResync: true
                )
            }
        }

        let faces = Array("URFDLB")
        let notation = String(faces[face]) + (direction == 1 ? "'" : "")
        moveCount += 1
        return DecodeResult(
            moves: [CubeMove(
                notation: notation,
                serial: serial,
                date: Date(),
                cubeTimestamp: cubeTimestamp
            )],
            status: "\(notation) · \(moveCount) moves",
            serialGap: 1
        )
    }

    private static func parseGen3Facelets(_ msg: GanMessageView) -> Cube333 {
        var cp: [Int] = []
        var co: [Int] = []
        var ep: [Int] = []
        var eo: [Int] = []

        for i in 0..<7 {
            cp.append(msg.word(40 + i * 3, 3))
            co.append(msg.word(61 + i * 2, 2))
        }
        cp.append(28 - cp.reduce(0, +))
        co.append((3 - (co.reduce(0, +) % 3)) % 3)

        for i in 0..<11 {
            ep.append(msg.word(77 + i * 4, 4))
            eo.append(msg.word(121 + i, 1))
        }
        ep.append(66 - ep.reduce(0, +))
        eo.append((2 - (eo.reduce(0, +) % 2)) % 2)

        return Cube333.fromCubies(cp: cp, co: co, ep: ep, eo: eo)
    }

    // MARK: Gen4

    private func handleGen4(_ data: [UInt8]) -> DecodeResult {
        let msg = GanMessageView(data)
        let eventType = msg.word(0, 8)

        switch eventType {
        case 0x01:
            return decodeGen4Moves(data)
        case 0xED:
            let serial = msg.word(16, 16, littleEndian: true)
            return handleFacelets(Self.parseGen4Facelets(msg), serial: serial)
        case 0xEC:
            return DecodeResult(status: isArmed ? "Tracking" : "Waiting for cube state…")
        case 0xEF:
            // Gen4 battery payload layout is not fully documented; leave level nil.
            return DecodeResult(status: "Battery update", batteryLevel: nil)
        default:
            return DecodeResult(status: String(format: "Event 0x%02X", eventType))
        }
    }

    /// Gen4 cubes can pack multiple 9-byte MOVE records into one fixed-size
    /// BLE value when turning quickly. Treating the whole value as one record
    /// loses every record after the first without necessarily creating a serial
    /// gap. Split the length-prefixed frames before serial reconciliation.
    private func decodeGen4Moves(_ data: [UInt8]) -> DecodeResult {
        var offset = 0
        var moves: [CubeMove] = []
        var status = "Ready · \(moveCount) moves"
        var serialGap = 0

        while offset + 2 <= data.count, data[offset] == 0x01 {
            let payloadLength = Int(data[offset + 1])
            let frameLength = payloadLength + 2
            guard payloadLength >= 7, offset + frameLength <= data.count else { break }

            let frame = Array(data[offset..<(offset + frameLength)])
            let result = decodeGen4Move(GanMessageView(frame))
            status = result.status
            serialGap = max(serialGap, result.serialGap)

            if result.needsStateResync {
                return DecodeResult(
                    status: result.status,
                    serialGap: max(result.serialGap, 1),
                    needsStateResync: true
                )
            }
            moves.append(contentsOf: result.moves)
            offset += frameLength
        }

        return DecodeResult(moves: moves, status: status, serialGap: serialGap)
    }

    private func decodeGen4Move(_ msg: GanMessageView) -> DecodeResult {
        let serial = msg.word(48, 16, littleEndian: true) & 0xFF
        let cubeTimestamp = Double(msg.word(16, 32, littleEndian: true)) / 1_000
        let direction = msg.word(64, 2) & 1
        let faceBits = msg.word(66, 6)
        let face = [2, 32, 8, 1, 16, 4].firstIndex(of: faceBits) ?? -1

        guard face >= 0 else { return DecodeResult(status: "Ready · \(moveCount) moves") }
        if lastSerial == -1 {
            lastSerial = serial
            isArmed = true
        } else if serial == lastSerial {
            return DecodeResult(status: "Ready · \(moveCount) moves")
        } else {
            let rawDiff = (serial - lastSerial) & 0xFF
            lastSerial = serial
            guard rawDiff == 1 else {
                return DecodeResult(
                    status: "Recovering missed turns…",
                    serialGap: rawDiff,
                    needsStateResync: true
                )
            }
        }

        let faces = Array("URFDLB")
        let notation = String(faces[face]) + (direction == 1 ? "'" : "")
        moveCount += 1
        return DecodeResult(
            moves: [CubeMove(
                notation: notation,
                serial: serial,
                date: Date(),
                cubeTimestamp: cubeTimestamp
            )],
            status: "\(notation) · \(moveCount) moves",
            serialGap: 1
        )
    }

    // MARK: Shared serial recovery

    /// A periodic facelets packet doubles as a loss detector. It only advances
    /// the move baseline when its counter proves that notifications were missed.
    private func handleFacelets(_ state: Cube333, serial: Int) -> DecodeResult {
        let serial = serial & 0xFF
        guard lastSerial != -1 else {
            syncSerial(serial)
            return DecodeResult(status: "Cube state updated", cubeState: state, stateSerial: serial)
        }

        // Gen2 MOVE notifications already contain the latest seven turns. A
        // requested FACELETS response can overtake a MOVE notification and show
        // a counter one step ahead; treating that as loss advances the baseline,
        // drops the real MOVE when it arrives, and repaints the model from a
        // racing snapshot. Keep the move stream authoritative once armed.
        if case .gen2 = kind {
            return DecodeResult(status: "Cube state updated", cubeState: state, stateSerial: serial)
        }

        let rawDiff = (serial - lastSerial) & 0xFF
        // A large backwards-looking delta is a stale response, not 128+ turns.
        guard rawDiff > 0, rawDiff < 128 else {
            return DecodeResult(status: "Cube state updated", cubeState: state, stateSerial: serial)
        }

        lastSerial = serial
        isArmed = true
        allowHistoryReplay = true
        return DecodeResult(
            status: "Recovered current cube state",
            cubeState: state,
            stateSerial: serial,
            serialGap: rawDiff,
            needsStateResync: true
        )
    }

    private static func parseGen4Facelets(_ msg: GanMessageView) -> Cube333 {
        var cp: [Int] = []
        var co: [Int] = []
        var ep: [Int] = []
        var eo: [Int] = []

        for i in 0..<7 {
            cp.append(msg.word(32 + i * 3, 3))
            co.append(msg.word(53 + i * 2, 2))
        }
        cp.append(28 - cp.reduce(0, +))
        co.append((3 - (co.reduce(0, +) % 3)) % 3)

        for i in 0..<11 {
            ep.append(msg.word(69 + i * 4, 4))
            eo.append(msg.word(113 + i, 1))
        }
        ep.append(66 - ep.reduce(0, +))
        eo.append((2 - (eo.reduce(0, +) % 2)) % 2)

        return Cube333.fromCubies(cp: cp, co: co, ep: ep, eo: eo)
    }
}
