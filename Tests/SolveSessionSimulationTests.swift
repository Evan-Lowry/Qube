import Foundation

@main
private struct SolveSessionSimulationTests {
    static func main() async {
        await MainActor.run {
            testOffScrambleMovesAccumulate()
            testDelayedDeliveryUsesCubeClock()
            testStaleSnapshotCannotOverwriteConfirmedState()
            testDoubleTurnAcceptsEitherDirection()
            print("PASS: off-scramble turns accumulate without resetting the model")
            print("PASS: delayed solve delivery uses cube-side timing")
            print("PASS: stale snapshots cannot overwrite a confirmed state")
            print("PASS: double-turn scrambles accept either quarter-turn direction")
        }
    }

    @MainActor
    private static func testOffScrambleMovesAccumulate() {
        let faces = Array("URFDLB")

        // Generate until a deliberately different first turn is confirmed as
        // off-sequence. This keeps the check deterministic despite random scrambles.
        for _ in 0..<100 {
            let session = SolveSession()
            session.cubeConnectionChanged(connected: true, streamLive: true)
            session.confirmSolvedForScramble()

            guard let expectedFirst = session.nextScrambleToken?.first,
                  let wrongFace = faces.first(where: { $0 != expectedFirst }) else {
                continue
            }

            let first = String(wrongFace)
            session.handleMove(first)
            guard session.scrambleProgress == 0, session.isOffScramble else {
                continue
            }

            let secondFace = faces.first(where: { $0 != wrongFace }) ?? "R"
            let second = String(secondFace)
            var expected = Cube333.solved
            expected.apply(sequence: [first, second])

            session.handleMove(second)
            precondition(
                session.liveCube == expected,
                "The second turn replaced the first instead of accumulating"
            )
            return
        }

        preconditionFailure("Could not construct an off-scramble simulation")
    }

    @MainActor
    private static func testDelayedDeliveryUsesCubeClock() {
        let session = readySession()
        let inverse = session.expandedScramble.reversed().compactMap(Cube333.inverse)
        precondition(!inverse.isEmpty)

        let delayedDelivery = Date()
        let moves = inverse.enumerated().map { index, notation in
            CubeMove(
                notation: notation,
                serial: index + 1,
                date: delayedDelivery,
                cubeTimestamp: 100 + Double(index) * 0.083
            )
        }
        session.handleMoves(moves)

        let expected = Double(max(moves.count - 1, 0)) * 0.083
        precondition(session.phase == .finished)
        precondition(abs((session.finishTime ?? -1) - expected) < 0.0001)
    }

    @MainActor
    private static func testStaleSnapshotCannotOverwriteConfirmedState() {
        let session = readySession()
        let confirmed = session.liveCube
        let now = Date()
        session.updateStateFromCube(CubeSnapshot(state: confirmed, serial: 40, receivedAt: now))
        session.updateStateFromCube(CubeSnapshot(state: .solved, serial: 39, receivedAt: now))
        precondition(session.liveCube == confirmed)
    }

    @MainActor
    private static func readySession() -> SolveSession {
        let session = SolveSession()
        session.cubeConnectionChanged(connected: true, streamLive: true)
        session.confirmSolvedForScramble()
        session.markScrambleDone()
        precondition(session.phase == .ready)
        return session
    }

    @MainActor
    private static func testDoubleTurnAcceptsEitherDirection() {
        for _ in 0..<100 {
            let session = SolveSession()
            session.cubeConnectionChanged(connected: true, streamLive: true)
            session.confirmSolvedForScramble()

            var progress = 0
            var target: (face: String, progress: Int)?
            for token in session.scramble {
                if token.hasSuffix("2") {
                    target = (String(token.prefix(1)), progress)
                    break
                }
                progress += Cube333.expandToQuarterTurns([token]).count
            }
            guard let target else { continue }

            let prefix = Array(session.expandedScramble.prefix(target.progress))
            let start = Date()
            session.handleMoves(prefix.enumerated().map { index, move in
                CubeMove(notation: move, serial: index + 1, date: start)
            })
            precondition(session.phase == .scrambling)
            precondition(session.scrambleProgress == target.progress)

            let inverseQuarter = target.face + "'"
            session.handleMoves([CubeMove(
                notation: inverseQuarter,
                serial: target.progress + 1,
                date: start
            )])
            precondition(!session.isOffScramble)
            precondition(session.nextScrambleToken == inverseQuarter)

            session.handleMoves([CubeMove(
                notation: inverseQuarter,
                serial: target.progress + 2,
                date: start
            )])
            precondition(!session.isOffScramble)
            precondition(session.scrambleProgress >= target.progress + 2)
            return
        }

        preconditionFailure("Could not generate a scramble containing a double turn")
    }
}
