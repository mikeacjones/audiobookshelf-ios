import AVFoundation
import XCTest
@testable import SpokenShelf
@testable import ShelfCore

@MainActor
final class PerBookSpeedTests: XCTestCase {
    private var tempDir: URL!
    private let suite = "speed-tests-" + UUID().uuidString
    private let a = StubbedStream.book("a"), b = StubbedStream.book("b")

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws {
        OfflineURLProtocol.reset()
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// A player as the app builds one at launch: the speeds are read from
    /// what was kept.
    private func engine() throws -> PlayerEngine {
        let engine = try StubbedStream.engine(progress: tempDir)
        engine.speeds = SpeedStore(defaults: UserDefaults(suiteName: suite)!)
        engine.defaultSpeed = 1.25
        return engine
    }

    func test_eachBookKeepsItsOwnSpeedAndANewBookStartsAtTheDefault() async throws {
        let engine = try engine()
        await engine.load(item: a)
        engine.setRate(1.5)

        await engine.load(item: b)
        XCTAssertEqual(engine.rate, 1.25, "a book not heard before starts at the default")
        engine.setRate(2)

        await engine.load(item: a)
        XCTAssertEqual(engine.rate, 1.5, "and the first book's speed is not the second's")
        engine.teardown()
    }

    func test_aBooksSpeedIsBackAfterARelaunchBeforeAnythingIsPlayed() throws {
        let before = try engine()
        before.restore(item: a, chapters: [])
        before.setRate(1.75)
        before.teardown()

        let after = try engine()
        after.restore(item: a, chapters: [])
        XCTAssertEqual(after.state, .paused)
        XCTAssertEqual(after.rate, 1.75)
        after.teardown()
    }

    func test_timeLeftAtOneAndAHalfTimesSpeedIsTwoThirdsOfTheBooksOwn() throws {
        let engine = try engine()
        engine.restore(item: a, chapters: [])
        engine.setRate(1.5)
        XCTAssertEqual(engine.bookTimeLeft, StubbedStream.length)
        XCTAssertEqual(engine.timeLeftInBook, StubbedStream.length * 2 / 3, accuracy: 0.001)
        engine.teardown()
    }

    func test_voiceBoostStaysWithTheBookItWasTurnedOnFor() async throws {
        let engine = try engine()
        await engine.load(item: a)
        engine.setVoiceBoost(true)

        await engine.load(item: b)
        XCTAssertFalse(engine.voiceBoost)
        await engine.load(item: a)
        XCTAssertTrue(engine.voiceBoost)
        engine.teardown()
    }
}

final class VoiceBoostTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_quietSpeechComesOutAboutTwoAndAHalfTimesAsLoud() {
        for quiet: Float in [0.01, -0.05, 0.2] {
            XCTAssertEqual(VoiceBoost.process(quiet) / quiet, 2.4, accuracy: 0.1)
        }
    }

    func test_nothingComesOutAboveFullScaleAndLouderInIsNeverQuieterOut() {
        var last = VoiceBoost.process(-4)
        for step in -3999...4000 {
            let out = VoiceBoost.process(Float(step) / 1000)
            XCTAssertLessThanOrEqual(abs(out), 1, "at \(step)")
            XCTAssertGreaterThanOrEqual(out, last, "at \(step)")
            last = out
        }
    }

    /// The tap itself, on recordings: a second of a tone at a given peak,
    /// read back through the audio mix the player uses.
    func test_aQuietRecordingIsRaisedAndALoudOneIsNotClipped() async throws {
        let quiet = try await peakThroughTheBoost(ofAToneAt: 0.1)
        XCTAssertEqual(quiet, 0.24, accuracy: 0.02)
        let loud = try await peakThroughTheBoost(ofAToneAt: 0.9)
        XCTAssertGreaterThan(loud, 0.9)
        XCTAssertLessThanOrEqual(loud, 1)
    }

    private func peakThroughTheBoost(ofAToneAt peak: Float) async throws -> Float {
        let url = tempDir.appendingPathComponent("tone-\(peak).caf")
        do {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
            buffer.frameLength = 44_100
            let samples = try XCTUnwrap(buffer.floatChannelData)[0]
            for i in 0..<44_100 { samples[i] = peak * sin(2 * .pi * 440 * Float(i) / 44_100) }
            try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        }

        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        let boost = await VoiceBoost.audioMix(for: asset)
        output.audioMix = try XCTUnwrap(boost)
        let reader = try AVAssetReader(asset: asset)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var loudest: Float = 0
        while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
            var floats = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size)
            let status = floats.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            XCTAssertEqual(status, kCMBlockBufferNoErr)
            loudest = max(loudest, floats.map(abs).max() ?? 0)
        }
        XCTAssertEqual(reader.status, .completed)
        return loudest
    }
}
