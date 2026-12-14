import AudioToolbox
import Foundation

/// AAC (Low Complexity) in an MPEG-4 file, by Apple's encoder through Extended Audio File Services, at the voice's
/// rate. The file records the encoder's priming and the padding at the end, so players start and stop exactly on
/// the sound.
final class M4AWriter: AudioFileWriter {
    let sampleRate: Int
    private(set) var framesWritten: Int64 = 0
    private var file: ExtAudioFileRef?

    init(url: URL, sampleRate: Int, kbps: Int) throws {
        self.sampleRate = sampleRate
        var aac = AudioStreamBasicDescription(mSampleRate: Double(sampleRate), mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0,
                                              mBytesPerPacket: 0, mFramesPerPacket: 1024, mBytesPerFrame: 0, mChannelsPerFrame: 1,
                                              mBitsPerChannel: 0, mReserved: 0)
        var ref: ExtAudioFileRef?
        try Self.check(ExtAudioFileCreateWithURL(url as CFURL, kAudioFileM4AType, &aac, nil,
                                                 AudioFileFlags.eraseFile.rawValue, &ref), "create")
        guard let ref else { throw AudioFileError.cannotCreate }
        file = ref
        do {
            #if os(iOS)
            // the software encoder, which also works while the app is in the background
            var codec = kAppleSoftwareAudioCodecManufacturer
            try Self.check(ExtAudioFileSetProperty(ref, kExtAudioFileProperty_CodecManufacturer,
                                                   UInt32(MemoryLayout.size(ofValue: codec)), &codec), "codec")
            #endif
            var pcm = AudioStreamBasicDescription(mSampleRate: Double(sampleRate), mFormatID: kAudioFormatLinearPCM,
                                                  mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                                  mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
                                                  mBitsPerChannel: 16, mReserved: 0)
            try Self.check(ExtAudioFileSetProperty(ref, kExtAudioFileProperty_ClientDataFormat,
                                                   UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &pcm), "client format")
            // the bit rate, set on the file's converter, which then takes the new settings
            var converter: AudioConverterRef?
            var size = UInt32(MemoryLayout<AudioConverterRef?>.size)
            try Self.check(ExtAudioFileGetProperty(ref, kExtAudioFileProperty_AudioConverter, &size, &converter), "converter")
            if let converter {
                var bitrate = UInt32(kbps * 1000)
                try Self.check(AudioConverterSetProperty(converter, kAudioConverterEncodeBitRate,
                                                         UInt32(MemoryLayout<UInt32>.size), &bitrate), "bit rate")
                var config: Unmanaged<CFArray>?
                try Self.check(ExtAudioFileSetProperty(ref, kExtAudioFileProperty_ConverterConfig,
                                                       UInt32(MemoryLayout<Unmanaged<CFArray>?>.size), &config), "converter settings")
            }
        } catch {
            ExtAudioFileDispose(ref)
            file = nil
            throw error
        }
    }

    deinit {
        if let file { ExtAudioFileDispose(file) }
    }

    private static func check(_ status: OSStatus, _ what: String) throws {
        guard status == noErr else { throw AudioFileError.encoder("M4A \(what): \(status)") }
    }

    func write(_ samples: UnsafeBufferPointer<Int16>) throws {
        guard let file, !samples.isEmpty, let base = samples.baseAddress else { return }
        var list = AudioBufferList(mNumberBuffers: 1,
                                   mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(samples.count * 2),
                                                         mData: UnsafeMutableRawPointer(mutating: base)))
        try Self.check(ExtAudioFileWrite(file, UInt32(samples.count), &list), "write")
        framesWritten += Int64(samples.count)
    }

    func finish() throws {
        guard let file else { return }
        self.file = nil
        try Self.check(ExtAudioFileDispose(file), "close")
    }

    func abandon() {
        if let file { ExtAudioFileDispose(file) }
        file = nil
    }
}
