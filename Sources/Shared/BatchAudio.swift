import AudioToolbox
import Foundation

enum BatchAudioError: Error, Equatable {
    case invalidAudio
}

/// Encodes canonical 16 kHz mono Float32 PCM into a batch upload payload purely
/// in memory, never writing temporary audio files to disk.
enum BatchAudio {
    static let aacBitRate: UInt32 = 32_000

    /// Returns encoded audio bytes, or `nil` when the recording is silent.
    static func encode(_ pcm: Data, format: BatchAudioFormat) throws -> Data? {
        guard try isAudible(pcm) else { return nil }
        switch format {
        case .wav: return wav(pcm)
        case .m4a: return try m4a(pcm)
        }
    }

    private static func isAudible(_ pcm: Data) throws -> Bool {
        guard !pcm.isEmpty, pcm.count <= maxPCM, pcm.count % 4 == 0 else {
            throw BatchAudioError.invalidAudio
        }
        var audible = false
        try pcm.withUnsafeBytes { bytes in
            for offset in stride(from: 0, to: bytes.count, by: 4) {
                let sample = bytes.loadUnaligned(fromByteOffset: offset, as: Float.self)
                guard abs(sample) <= 1 else { throw BatchAudioError.invalidAudio }
                if abs(sample) >= 0.001 { audible = true }
            }
        }
        return audible
    }

    private static func wav(_ pcm: Data) -> Data {
        let size = UInt32(pcm.count / 2)
        var data = Data("RIFF".utf8)
        data.reserveCapacity(44 + Int(size))
        func write<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        write(36 + size)
        data.append(contentsOf: "WAVEfmt ".utf8)
        write(UInt32(16)); write(UInt16(1)); write(UInt16(1))
        write(UInt32(16_000)); write(UInt32(32_000)); write(UInt16(2)); write(UInt16(16))
        data.append(contentsOf: "data".utf8)
        write(size)
        pcm.withUnsafeBytes { bytes in
            for offset in stride(from: 0, to: bytes.count, by: 4) {
                let sample = bytes.loadUnaligned(fromByteOffset: offset, as: Float.self)
                write(Int16((sample * 32_767).rounded(.toNearestOrEven)))
            }
        }
        return data
    }

    private static func m4a(_ pcm: Data) throws -> Data {
        final class MemoryBuffer { var data = Data() }

        let readProc: AudioFile_ReadProc = { client, position, requestCount, buffer, actualCount in
            let storage = Unmanaged<MemoryBuffer>.fromOpaque(client).takeUnretainedValue()
            let start = Int(position)
            guard start >= 0 else { return kAudioFilePositionError }
            let count = min(Int(requestCount), max(0, storage.data.count - start))
            if count > 0 {
                storage.data.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), from: start..<(start + count))
            }
            actualCount.pointee = UInt32(count)
            return noErr
        }
        let writeProc: AudioFile_WriteProc = { client, position, requestCount, buffer, actualCount in
            let storage = Unmanaged<MemoryBuffer>.fromOpaque(client).takeUnretainedValue()
            let start = Int(position), count = Int(requestCount)
            guard start >= 0 else { return kAudioFilePositionError }
            if start + count > storage.data.count {
                storage.data.append(Data(count: start + count - storage.data.count))
            }
            storage.data.replaceSubrange(start..<(start + count),
                                         with: buffer.assumingMemoryBound(to: UInt8.self), count: count)
            actualCount.pointee = requestCount
            return noErr
        }
        let getSizeProc: AudioFile_GetSizeProc = { client in
            Int64(Unmanaged<MemoryBuffer>.fromOpaque(client).takeUnretainedValue().data.count)
        }
        let setSizeProc: AudioFile_SetSizeProc = { client, size in
            let storage = Unmanaged<MemoryBuffer>.fromOpaque(client).takeUnretainedValue()
            let target = Int(size)
            guard target >= 0 else { return kAudioFilePositionError }
            if target < storage.data.count { storage.data.removeSubrange(target..<storage.data.count) }
            else if target > storage.data.count { storage.data.append(Data(count: target - storage.data.count)) }
            return noErr
        }

        let storage = MemoryBuffer()
        let ref = Unmanaged.passRetained(storage).toOpaque()
        defer { Unmanaged<MemoryBuffer>.fromOpaque(ref).release() }

        var destination = AudioStreamBasicDescription(
            mSampleRate: 16_000, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0,
            mBytesPerPacket: 0, mFramesPerPacket: 1_024, mBytesPerFrame: 0,
            mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0
        )
        var audioFile: AudioFileID?
        guard AudioFileInitializeWithCallbacks(
            ref, readProc, writeProc, getSizeProc, setSizeProc,
            kAudioFileM4AType, &destination, .dontPageAlignAudioData, &audioFile
        ) == noErr, let audioFile else { throw BatchAudioError.invalidAudio }

        // Size the reserved moov space to the recording so short clips do not carry ~22 KB of free padding.
        var reserveDuration: Float64 = Double(pcm.count / 4) / 16_000
        _ = AudioFileSetProperty(audioFile, kAudioFilePropertyReserveDuration,
                                 UInt32(MemoryLayout<Float64>.size), &reserveDuration)

        var extFile: ExtAudioFileRef?
        guard ExtAudioFileWrapAudioFileID(audioFile, true, &extFile) == noErr, let extFile else {
            AudioFileClose(audioFile)
            throw BatchAudioError.invalidAudio
        }

        var source = AudioStreamBasicDescription(
            mSampleRate: 16_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0
        )
        guard ExtAudioFileSetProperty(extFile, kExtAudioFileProperty_ClientDataFormat,
                                      UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &source) == noErr else {
            ExtAudioFileDispose(extFile)
            AudioFileClose(audioFile)
            throw BatchAudioError.invalidAudio
        }

        var converter: AudioConverterRef?
        var converterSize = UInt32(MemoryLayout<AudioConverterRef?>.size)
        guard ExtAudioFileGetProperty(extFile, kExtAudioFileProperty_AudioConverter,
                                      &converterSize, &converter) == noErr, let converter else {
            ExtAudioFileDispose(extFile)
            AudioFileClose(audioFile)
            throw BatchAudioError.invalidAudio
        }
        var bitRate = aacBitRate
        guard AudioConverterSetProperty(converter, kAudioConverterEncodeBitRate,
                                        UInt32(MemoryLayout<UInt32>.size), &bitRate) == noErr else {
            ExtAudioFileDispose(extFile)
            AudioFileClose(audioFile)
            throw BatchAudioError.invalidAudio
        }
        var emptyConfig: UnsafeRawPointer?
        _ = ExtAudioFileSetProperty(extFile, kExtAudioFileProperty_ConverterConfig,
                                    UInt32(MemoryLayout<CFArray?>.size), &emptyConfig)

        let writeStatus = pcm.withUnsafeBytes { raw in
            var buffers = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: 1,
                    mDataByteSize: UInt32(raw.count),
                    mData: UnsafeMutableRawPointer(mutating: raw.baseAddress!)
                )
            )
            return ExtAudioFileWrite(extFile, UInt32(pcm.count / 4), &buffers)
        }
        let disposeStatus = ExtAudioFileDispose(extFile)
        let closeStatus = AudioFileClose(audioFile)
        guard writeStatus == noErr, disposeStatus == noErr, closeStatus == noErr, !storage.data.isEmpty else {
            throw BatchAudioError.invalidAudio
        }
        return storage.data
    }
}
