import XCTest
@testable import ShelfCore

/// Every situation in which the server's copy of a place in a book meets
/// this device's, and which stands.
final class ProgressVerdictTests: XCTestCase {
    private static let earlier: Int64 = 1_000
    private static let later: Int64 = 2_000

    private static func ours(_ place: Double, at stamp: Int64 = earlier, sent: Bool = true, finished: Bool = false) -> PlaybackProgressRecord {
        PlaybackProgressRecord(itemId: "b", duration: 600, currentTime: place, progress: place / 600, isFinished: finished,
                               updatedAt: stamp, pendingSync: !sent)
    }

    private static func theirs(_ place: Double, at stamp: Int64? = later, finished: Bool = false) -> MediaProgress {
        MediaProgress(id: "p", libraryItemId: "b", episodeId: nil, duration: 600, progress: place / 600, currentTime: place,
                      isFinished: finished, lastUpdate: stamp)
    }

    private struct Row {
        let situation: String
        let verdict: ProgressVerdict
        let expected: ProgressVerdict
    }

    private static let rows: [Row] = [
        Row(situation: "first play here of a book heard elsewhere",
            verdict: .init(ours: nil, theirs: theirs(112)), expected: .theirs),
        Row(situation: "heard here, the server has nothing yet",
            verdict: .init(ours: ours(40, sent: false), theirs: nil), expected: .ours(send: true)),
        Row(situation: "sent from here, the server has nothing (nothing to send again)",
            verdict: .init(ours: ours(40), theirs: nil), expected: .ours(send: false)),
        Row(situation: "another device moved on since this device last sent; or the session lands on it",
            verdict: .init(ours: ours(20), theirs: theirs(112)), expected: .theirs),
        Row(situation: "the server's copy is older than what was sent from here",
            verdict: .init(ours: ours(20, at: later), theirs: theirs(10, at: earlier)), expected: .ours(send: false)),
        Row(situation: "the server's copy is this device's own place, said back at the same moment",
            verdict: .init(ours: ours(20, at: later), theirs: theirs(20, at: later)), expected: .ours(send: false)),
        Row(situation: "a copy with no time is the oldest there is",
            verdict: .init(ours: ours(20), theirs: theirs(112, at: nil)), expected: .ours(send: false)),
        Row(situation: "listened offline, the server older: sent",
            verdict: .init(ours: ours(40, at: later, sent: false), theirs: theirs(10, at: earlier), sending: true), expected: .ours(send: true)),
        Row(situation: "listened offline, another device later: shown until it is sent",
            verdict: .init(ours: ours(700, sent: false), theirs: theirs(10)), expected: .ours(send: true)),
        Row(situation: "listened offline, another device later: at the send the later copy wins",
            verdict: .init(ours: ours(40, sent: false), theirs: theirs(70), sending: true), expected: .theirs),
        Row(situation: "this device's own word arriving late, its newer place not yet sent",
            verdict: .init(ours: ours(300, at: earlier, sent: false), theirs: theirs(120), isLateWord: true, sending: true),
            expected: .ours(send: true)),
        Row(situation: "this device's own word arriving late after its newer place was sent: sent again over it",
            verdict: .init(ours: ours(300), theirs: theirs(120), isLateWord: true), expected: .ours(send: true)),
        Row(situation: "finished on another device",
            verdict: .init(ours: ours(100), theirs: theirs(600, finished: true)), expected: .theirs),
        Row(situation: "taken up again elsewhere after being finished",
            verdict: .init(ours: ours(600, finished: true), theirs: theirs(120)), expected: .theirs),
        Row(situation: "the mark made here coming back from the server",
            verdict: .init(ours: ours(600, finished: true), theirs: theirs(600, finished: true)), expected: .theirs),
        Row(situation: "marked unplayed on another device",
            verdict: .init(ours: ours(250), theirs: theirs(0)), expected: .theirs),
        Row(situation: "another device's move while the book plays here",
            verdict: .init(ours: ours(250), theirs: theirs(400), playing: true), expected: .ours(send: false)),
        Row(situation: "another device's move while the book plays here with nothing saved yet",
            verdict: .init(ours: nil, theirs: theirs(400), playing: true), expected: .ours(send: false)),
        Row(situation: "the session not yet open on a book played from its files: nothing recorded",
            verdict: .init(ours: nil, theirs: nil, sessionOutstanding: true), expected: .wait),
        Row(situation: "a copy arriving while the session is still awaited",
            verdict: .init(ours: ours(20), theirs: theirs(112), sessionOutstanding: true), expected: .wait),
        Row(situation: "the session lands after the listener chose a place on a book never played here",
            verdict: .init(ours: nil, theirs: theirs(112), listenerChose: true), expected: .ours(send: true)),
        Row(situation: "the session lands after the listener chose a place in a book with an older record here",
            verdict: .init(ours: ours(20), theirs: theirs(112), listenerChose: true), expected: .ours(send: true)),
    ]

    func test_eachSituationHasItsVerdict() {
        for row in Self.rows {
            XCTAssertEqual(row.verdict, row.expected, row.situation)
        }
    }
}
