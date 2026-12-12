import Foundation
import AVFoundation

/// Compresses synthesised speech to AAC (.m4a, ~32 kbit/s mono): about 4 KB per second instead of
/// ~48 KB for WAV. Used for the local audio cache and, later, for flashcard audio in iCloud.
enum AudioCodec {

    /// AAC data from WAV data; nil if conversion fails (the caller then keeps the WAV).
    static func aac(fromWAV wav: Data, bitRate: Int = 32_000) -> Data? {
        let tmp = FileManager.default.temporaryDirectory
        let input = tmp.appendingPathComponent(UUID().uuidString + ".wav")
        let output = tmp.appendingPathComponent(UUID().uuidString + ".m4a")
        defer {
            try? FileManager.default.removeItem(at: input)
            try? FileManager.default.removeItem(at: output)
        }
        do {
            try wav.write(to: input)
            let source = try AVAudioFile(forReading: input)
            let format = source.processingFormat
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: Int(format.channelCount),
                AVEncoderBitRateKey: bitRate,
            ]
            do {
                let target = try AVAudioFile(forWriting: output, settings: settings,
                                             commonFormat: format.commonFormat, interleaved: format.isInterleaved)
                let frames: AVAudioFrameCount = 8192
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
                while source.framePosition < source.length {
                    try source.read(into: buffer, frameCount: frames)
                    if buffer.frameLength == 0 { break }
                    try target.write(from: buffer)
                }
            } // target is closed (and the file finalised) here
            let data = try Data(contentsOf: output)
            return data.isEmpty ? nil : data
        } catch {
            return nil
        }
    }

    /// Writes compressed audio to `base` + ".m4a" (or ".wav" if compression failed) and returns the bytes to play.
    static func store(_ wav: Data, at base: URL) -> Data {
        if let m4a = aac(fromWAV: wav) {
            try? m4a.write(to: base.appendingPathExtension("m4a"), options: .atomic)
            return m4a
        }
        try? wav.write(to: base.appendingPathExtension("wav"), options: .atomic)
        return wav
    }

    /// Cached audio for `base` (.m4a first, then an older .wav).
    static func cached(at base: URL) -> Data? {
        for ext in ["m4a", "wav"] {
            if let d = try? Data(contentsOf: base.appendingPathExtension(ext)), !d.isEmpty { return d }
        }
        return nil
    }
}
