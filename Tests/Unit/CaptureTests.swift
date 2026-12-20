import AVFoundation
import XCTest

/// Collects what a recording streams, standing in for the open upload.
private final class Streamed: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ chunk: Data) { lock.lock(); data.append(chunk); lock.unlock() }
    var bytes: Data { lock.lock(); defer { lock.unlock() }; return data }
}

final class CaptureTests: XCTestCase {
    func testCanonicalConversionAndFiniteValidation() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let streamed = Streamed()
        let recording = try PCMRecording(format: format, sink: streamed.append)
        let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800)!
        input.frameLength = 4_800
        for i in 0..<4_800 { input.floatChannelData![0][i] = 0.25 }
        try recording.append(input)
        // Streamed during capture, before Stop: no recording buffer waits for finish.
        let bytes = streamed.bytes
        XCTAssertGreaterThan(bytes.count, 5_000)
        XCTAssertLessThanOrEqual(bytes.count, 6_400)
        XCTAssertEqual(bytes.count % 4, 0)
        // Independently decode little-endian samples, not converter internals.
        let middle = bytes.count / 8 * 4
        let bits = bytes[middle..<(middle + 4)].enumerated().reduce(UInt32(0)) {
            $0 | UInt32($1.element) << (8 * $1.offset)
        }
        XCTAssertEqual(Float(bitPattern: bits), 0.25, accuracy: 0.001)
        XCTAssertEqual(recording.finish(), bytes.count)
        XCTAssertThrowsError(try recording.append(input))
        XCTAssertEqual(streamed.bytes, bytes, "a finished recording streams nothing more")

        let empty = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1)!
        let oversized = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_385)!
        oversized.frameLength = 16_385
        for rejected in [empty, oversized] {
            let interruptedStream = Streamed()
            let interrupted = try PCMRecording(format: format, sink: interruptedStream.append)
            try interrupted.append(input)
            let prefix = interruptedStream.bytes
            XCTAssertThrowsError(try interrupted.append(rejected))
            // Stop can win against the queued main-actor failure event. The
            // recording itself must already report the failure so Stop cancels
            // the upload instead of ending its body.
            XCTAssertEqual(interrupted.finish(), 0, "failed capture never completes its upload")
            XCTAssertThrowsError(try interrupted.append(input))
            XCTAssertEqual(interrupted.finish(), 0)
            XCTAssertEqual(interruptedStream.bytes, prefix, "nothing is streamed after the failure")
        }

        let invalidStream = Streamed()
        let invalid = try PCMRecording(format: format, sink: invalidStream.append)
        input.floatChannelData![0][100] = .nan
        XCTAssertThrowsError(try invalid.append(input))
        XCTAssertEqual(invalid.finish(), 0)
        XCTAssertTrue(invalidStream.bytes.isEmpty, "an invalid chunk is never partly streamed")
    }

    /// Decodes the canonical little-endian Float32 samples a recording streamed.
    private func samples(_ bytes: Data) -> [Float] {
        stride(from: 0, to: bytes.count, by: 4).map { offset in
            Float(bitPattern: (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[offset + $1]) << (8 * $1) })
        }
    }

    func testClippedSpeechIsKeptWithinFullScale() throws {
        // Loud speech flattens at ±1 in the device's 48 kHz format; resampling to
        // 16 kHz overshoots those edges. That chunk used to end the recording.
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let streamed = Streamed()
        let recording = try PCMRecording(format: format, sink: streamed.append)
        let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800)!
        input.frameLength = 4_800
        for i in 0..<4_800 {
            input.floatChannelData![0][i] = max(-1, min(1, 1.5 * sin(Float(i) * 2 * .pi * 300 / 48_000)))
        }
        for _ in 0..<3 { try recording.append(input) }
        let decoded = samples(streamed.bytes)
        XCTAssertGreaterThan(decoded.count, 4_000)
        XCTAssertTrue(decoded.allSatisfy { abs($0) <= 1 })
        XCTAssertEqual(decoded.map(abs).max() ?? 0, 1, accuracy: 0.001, "clipped peaks stay at full scale")
        XCTAssertEqual(recording.finish(), streamed.bytes.count)
    }

    func testANewInputFormatContinuesTheSameUpload() throws {
        // The engine restarted on a reconfigured device: 48 kHz stereo becomes 44.1 kHz mono.
        let first = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let second = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let streamed = Streamed()
        let recording = try PCMRecording(format: first, sink: streamed.append)
        for (format, value) in [(first, Float(0.25)), (second, Float(-0.5))] {
            let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_410)!
            input.frameLength = 4_410
            for channel in 0..<Int(format.channelCount) {
                for i in 0..<4_410 { input.floatChannelData![channel][i] = value }
            }
            let before = streamed.bytes.count
            try recording.append(input)
            let chunk = samples(streamed.bytes.subdata(in: before..<streamed.bytes.count))
            // 4,410 frames are about 1,470 at 16 kHz in either format.
            XCTAssertGreaterThan(chunk.count, 1_300, "\(format.sampleRate)")
            XCTAssertEqual(chunk[chunk.count / 2], value, accuracy: 0.01, "\(format.sampleRate)")
        }
        XCTAssertEqual(recording.finish(), streamed.bytes.count, "the upload completes")
    }

    func testLevelIsEachChunksLoudnessOnAFixedScale() throws {
        // 0 at -55 dBFS RMS or quieter, 1 at -10 dBFS or louder, linear in decibels:
        // a constant 0.01 is -40 dBFS, one third of the way up.
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let recording = try PCMRecording(format: format, sink: { _ in })
        XCTAssertEqual(recording.level, 0)
        let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_600)!
        input.frameLength = 1_600
        for (amplitude, level): (Float, Float) in [(0.01, 1.0 / 3), (0, 0), (0.1, 35.0 / 45), (1, 1), (0.001, 0)] {
            for i in 0..<1_600 { input.floatChannelData![0][i] = amplitude }
            try recording.append(input)
            XCTAssertEqual(recording.level, level, accuracy: 0.01, "amplitude \(amplitude)")
        }
    }

    func testWarningCapAndStopAreBounded() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000)!
        input.frameLength = 16_000
        input.floatChannelData![0].initialize(repeating: 0, count: 16_000)
        let streamed = Streamed()
        let recording = try PCMRecording(format: format, sink: streamed.append)
        for _ in 0..<(maxSeconds - warningSeconds - 1) { try recording.append(input) }
        XCTAssertFalse(recording.nearLimit)
        try recording.append(input)
        XCTAssertTrue(recording.nearLimit)
        XCTAssertFalse(recording.atLimit)
        for _ in (maxSeconds - warningSeconds)..<maxSeconds { try recording.append(input) }
        XCTAssertTrue(recording.atLimit)
        try recording.append(input) // Already capped input cannot grow the upload.
        XCTAssertEqual(streamed.bytes.count, 76_800_000)
        XCTAssertEqual(recording.finish(), 76_800_000)

        let stoppedStream = Streamed()
        let stopped = try PCMRecording(format: format, sink: stoppedStream.append)
        try stopped.append(input)
        XCTAssertEqual(stopped.finish(), 64_000)
        XCTAssertThrowsError(try stopped.append(input))
        XCTAssertEqual(stoppedStream.bytes.count, 64_000)
    }
}
