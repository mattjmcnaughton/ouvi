import AudioToolbox
import Foundation
import XCTest

final class BatchAudioTests: XCTestCase {
    private func floatPCM(_ samples: [Float]) -> Data {
        var data = Data(capacity: samples.count * 4)
        for sample in samples {
            var bits = sample.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }
        return data
    }

    private func decodeM4AInMemory(_ m4aData: Data) throws -> (asbd: AudioStreamBasicDescription, samples: [Float]) {
        final class Reader { let data: Data; init(_ data: Data) { self.data = data } }
        let reader = Reader(m4aData)
        let ref = Unmanaged.passRetained(reader).toOpaque()
        defer { Unmanaged<Reader>.fromOpaque(ref).release() }

        let readProc: AudioFile_ReadProc = { client, position, requestCount, buffer, actualCount in
            let r = Unmanaged<Reader>.fromOpaque(client).takeUnretainedValue()
            let start = Int(position)
            guard start >= 0 else { return kAudioFilePositionError }
            let count = min(Int(requestCount), max(0, r.data.count - start))
            if count > 0 {
                r.data.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), from: start..<(start + count))
            }
            actualCount.pointee = UInt32(count)
            return noErr
        }
        let getSizeProc: AudioFile_GetSizeProc = { client in
            Int64(Unmanaged<Reader>.fromOpaque(client).takeUnretainedValue().data.count)
        }

        var audioFile: AudioFileID?
        XCTAssertEqual(
            AudioFileOpenWithCallbacks(ref, readProc, nil, getSizeProc, nil, kAudioFileM4AType, &audioFile),
            noErr
        )
        let af = try XCTUnwrap(audioFile)
        defer { AudioFileClose(af) }

        var extFile: ExtAudioFileRef?
        XCTAssertEqual(ExtAudioFileWrapAudioFileID(af, false, &extFile), noErr)
        let ef = try XCTUnwrap(extFile)
        defer { ExtAudioFileDispose(ef) }

        var fileFormat = AudioStreamBasicDescription()
        var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        XCTAssertEqual(ExtAudioFileGetProperty(ef, kExtAudioFileProperty_FileDataFormat, &formatSize, &fileFormat), noErr)

        var clientFormat = AudioStreamBasicDescription(
            mSampleRate: 16_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0
        )
        XCTAssertEqual(
            ExtAudioFileSetProperty(ef, kExtAudioFileProperty_ClientDataFormat,
                                    UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &clientFormat),
            noErr
        )

        var decoded: [Float] = []
        var chunk = [Float](repeating: 0, count: 4_096)
        while true {
            var frameCount = UInt32(chunk.count)
            let status = chunk.withUnsafeMutableBytes { raw in
                var abl = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(
                        mNumberChannels: 1,
                        mDataByteSize: UInt32(raw.count),
                        mData: raw.baseAddress
                    )
                )
                return ExtAudioFileRead(ef, &frameCount, &abl)
            }
            XCTAssertEqual(status, noErr)
            if frameCount == 0 { break }
            decoded.append(contentsOf: chunk.prefix(Int(frameCount)))
        }
        return (fileFormat, decoded)
    }

    func testDestinationBatchAudioFormatPolicy() {
        for destination in [
            Destination(provider: "openai"),
            Destination(provider: "openai", override: "https://api.openai.com/v1"),
            Destination(provider: "openai", override: "https://us.api.openai.com/v1"),
            Destination(provider: "openrouter"),
            Destination(provider: "openrouter", override: "https://openrouter.ai/api/v1"),
            Destination(provider: "openrouter", override: "https://eu.openrouter.ai/api/v1"),
        ] {
            XCTAssertEqual(destination.batchAudioFormat, .m4a, "\(destination)")
            XCTAssertEqual(destination.batchAudioFormat.filename, "audio.m4a")
            XCTAssertEqual(destination.batchAudioFormat.contentType, "audio/mp4")
        }

        for destination in [
            Destination(provider: "custom", override: "http://127.0.0.1:8180/v1"),
            Destination(provider: "custom", override: "http://localhost:8000/v1"),
            Destination(provider: "custom", override: "https://whisper.example.com/v1"),
        ] {
            XCTAssertEqual(destination.batchAudioFormat, .wav, "\(destination)")
            XCTAssertEqual(destination.batchAudioFormat.filename, "audio.wav")
            XCTAssertEqual(destination.batchAudioFormat.contentType, "audio/wav")
        }
    }

    func testM4AEncodesInMemoryWithExpectedFormatDurationAndSize() throws {
        // 2 seconds of speech-band multi-harmonic audio at 16 kHz mono.
        let sampleCount = 32_000
        let samples = (0..<sampleCount).map { i -> Float in
            let t = Float(i) / 16_000
            return 0.35 * sin(2 * .pi * 220 * t) + 0.2 * sin(2 * .pi * 550 * t) + 0.1 * sin(2 * .pi * 1_200 * t)
        }
        let pcm = floatPCM(samples)
        let wav = try XCTUnwrap(try BatchAudio.encode(pcm, format: .wav))
        let m4a = try XCTUnwrap(try BatchAudio.encode(pcm, format: .m4a))

        XCTAssertGreaterThan(m4a.count, 12)
        XCTAssertEqual(String(decoding: m4a[4..<8], as: UTF8.self), "ftyp")
        XCTAssertLessThan(m4a.count * 4, wav.count, "32 kbps M4A should be at least 4x smaller than WAV")

        let (asbd, decoded) = try decodeM4AInMemory(m4a)
        XCTAssertEqual(asbd.mFormatID, kAudioFormatMPEG4AAC)
        XCTAssertEqual(asbd.mSampleRate, 16_000)
        XCTAssertEqual(asbd.mChannelsPerFrame, 1)
        // Allow AAC priming/padding frames around the 32,000-sample input.
        XCTAssertGreaterThan(decoded.count, 30_000)
        XCTAssertLessThan(decoded.count, 35_000)
        let rms = sqrt(decoded.reduce(Float(0)) { $0 + $1 * $1 } / Float(decoded.count))
        XCTAssertGreaterThan(rms, 0.15, "decoded M4A audio should preserve signal energy")
    }

    func testWAVEncodesCanonicalPCMWithExactHeaderAndRounding() throws {
        let pcm = floatPCM([-1.0, -0.5, 0.0, 0.25, 1.0])
        let wav = try XCTUnwrap(try BatchAudio.encode(pcm, format: .wav))

        func u16(_ offset: Int) -> UInt16 {
            wav.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self).littleEndian }
        }
        func u32(_ offset: Int) -> UInt32 {
            wav.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian }
        }
        func i16(_ offset: Int) -> Int16 {
            wav.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Int16.self).littleEndian }
        }

        XCTAssertEqual(String(decoding: wav[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(u32(4), 46)
        XCTAssertEqual(String(decoding: wav[8..<16], as: UTF8.self), "WAVEfmt ")
        XCTAssertEqual(u32(16), 16)
        XCTAssertEqual(u16(20), 1)
        XCTAssertEqual(u16(22), 1)
        XCTAssertEqual(u32(24), 16_000)
        XCTAssertEqual(u32(28), 32_000)
        XCTAssertEqual(u16(32), 2)
        XCTAssertEqual(u16(34), 16)
        XCTAssertEqual(String(decoding: wav[36..<40], as: UTF8.self), "data")
        XCTAssertEqual(u32(40), 10)
        XCTAssertEqual((0..<5).map { i16(44 + $0 * 2) }, [-32_767, -16_384, 0, 8_192, 32_767])
    }

    func testSilenceValidationAndBoundaryFrameCounts() throws {
        for format in [BatchAudioFormat.wav, .m4a] {
            XCTAssertNil(try BatchAudio.encode(floatPCM([0, 0, 0, 0]), format: format))
            XCTAssertNil(try BatchAudio.encode(floatPCM([0.0005, -0.0005]), format: format))
            XCTAssertNotNil(try BatchAudio.encode(floatPCM([0.001]), format: format))
            XCTAssertNotNil(try BatchAudio.encode(floatPCM([-0.001]), format: format))
        }

        // Sub-frame, exact AAC frame (1024), and partial second frame boundaries.
        for count in [1, 100, 1_024, 1_025] {
            let pcm = floatPCM((0..<count).map { sin(Float($0 + 1) * 0.1) * 0.5 })
            let m4a = try XCTUnwrap(try BatchAudio.encode(pcm, format: .m4a))
            XCTAssertEqual(String(decoding: m4a[4..<8], as: UTF8.self), "ftyp", "count=\(count)")
        }

        let invalidInputs: [Data] = [
            Data(),
            Data([0, 1, 2, 3, 4]),
            floatPCM([1.001]),
            floatPCM([-1.001]),
            floatPCM([.nan]),
            floatPCM([.infinity]),
            Data(count: maxPCM + 4),
        ]
        for format in [BatchAudioFormat.wav, .m4a] {
            for invalid in invalidInputs {
                XCTAssertThrowsError(try BatchAudio.encode(invalid, format: format)) { error in
                    XCTAssertEqual(error as? BatchAudioError, .invalidAudio)
                }
            }
        }
    }
}
