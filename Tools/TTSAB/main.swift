// A/B test of German voices for Hintline. Not part of the app: built only with HINTLINE_TTSAB=1.
// Usage: tts-ab <text file> <output folder>
import Foundation
import CoreML
import AudioCommon
import KokoroTTS
import MagpieTTSCoreML
import SupertonicTTS

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: tts-ab <text file> <output folder> [kokoro,magpie,supertonic]")
    exit(2)
}
let text = try String(contentsOfFile: args[1], encoding: .utf8)
    .replacingOccurrences(of: "\n", with: " ")
    .trimmingCharacters(in: .whitespacesAndNewlines)
guard !text.isEmpty else {
    print("The text file is empty: copy a paragraph first.")
    exit(2)
}
let outDir = URL(fileURLWithPath: args[2], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
/// Which engines to run (all by default). Each engine can run in its own process,
/// so a crash inside one model (an abort, not a Swift error) does not lose the others.
let engines = Set((args.count > 3 ? args[3] : "kokoro,magpie,supertonic").split(separator: ",").map(String.init))
/// Supertonic on the GPU aborts on some Macs (MPSGraph dynamic shapes): run it on the Neural Engine or CPU.
let supertonicUnits: MLComputeUnits = ProcessInfo.processInfo.environment["SUPERTONIC_UNITS"] == "cpu"
    ? .cpuOnly : .cpuAndNeuralEngine
let reportURL = outDir.appendingPathComponent("отчёт.tsv")
if !FileManager.default.fileExists(atPath: reportURL.path) {
    try "Файл\tДлительность звука, с\tВремя синтеза, с\tБыстрее реального времени, раз\n"
        .write(to: reportURL, atomically: true, encoding: .utf8)
}
/// Every line goes to the report file at once, so a crash keeps what was done.
func appendReport(_ line: String) {
    if let h = try? FileHandle(forWritingTo: reportURL) {
        h.seekToEndOfFile()
        h.write(Data((line + "\n").utf8))
        try? h.close()
    }
}

/// Sentences, for models that take one short piece at a time.
func sentences(_ t: String) -> [String] {
    var out: [String] = []
    var cur = ""
    for ch in t {
        cur.append(ch)
        if ".!?…".contains(ch) {
            let s = cur.trimmingCharacters(in: .whitespaces)
            if !s.isEmpty { out.append(s) }
            cur = ""
        }
    }
    let rest = cur.trimmingCharacters(in: .whitespaces)
    if !rest.isEmpty { out.append(rest) }
    return out
}


func save(_ name: String, _ samples: [Float], rate: Int, started: Date) throws {
    let took = Date().timeIntervalSince(started)
    let url = outDir.appendingPathComponent(name + ".wav")
    try WAVWriter.write(samples: samples, sampleRate: rate, to: url)
    let dur = Double(samples.count) / Double(rate)
    let line = String(format: "%@\t%.1f\t%.1f\t%.1f", name, dur, took, took > 0 ? dur / took : 0)
    appendReport(line)
    print("saved " + line.replacingOccurrences(of: "\t", with: "  "))
}

func pause(_ rate: Int) -> [Float] { Array(repeating: 0, count: rate / 4) }

// 1. Kokoro, German voices (what the app has now)
if engines.contains("kokoro") {
for (id, label) in [(KokoroTTSModel.germanMartinModelId, "Martin"),
                    (KokoroTTSModel.germanVictoriaModelId, "Victoria")] {
    do {
        print("Kokoro \(label): loading…")
        let model = try await KokoroTTSModel.fromPretrained(modelId: id)
        let t0 = Date()
        let audio = try model.synthesize(text: text, voice: model.defaultBundleVoice, language: "de")
        try save("1-Kokoro-\(label)", audio, rate: KokoroTTSModel.outputSampleRate, started: t0)
    } catch {
        print("Kokoro \(label) failed: \(error)")
        appendReport("1-Kokoro-\(label)\tошибка: \(error)")
    }
}

}

// 2. NVIDIA Magpie (CoreML), all five voices, sentence by sentence (one piece is at most ~23 s)
if engines.contains("magpie") {
do {
    print("Magpie: loading (first time downloads ~350 MB)…")
    let model = try await MagpieTTSCoreML.fromPretrained()
    for speaker in MagpieCoreMLSpeaker.allCases {
        do {
            let t0 = Date()
            var audio: [Float] = []
            for s in sentences(text) {
                audio += try model.synthesize(text: s, speaker: speaker, language: .german)
                audio += pause(MagpieTTSCoreML.sampleRate)
            }
            try save("2-Magpie-\(speaker.displayName)", audio, rate: MagpieTTSCoreML.sampleRate, started: t0)
        } catch {
            print("Magpie \(speaker.displayName) failed: \(error)")
            appendReport("2-Magpie-\(speaker.displayName)\tошибка: \(error)")
        }
    }
} catch {
    print("Magpie failed: \(error)")
    appendReport("2-Magpie\tошибка: \(error)")
}

}

// 3. Supertonic-3 (CoreML), all its voices
if engines.contains("supertonic") {
do {
    print("Supertonic: loading (\(supertonicUnits == .cpuOnly ? "CPU" : "Neural Engine"))…")
    let model = try await SupertonicTTSModel.fromPretrained(computeUnits: supertonicUnits)
    for voice in model.availableVoices {
        do {
            let t0 = Date()
            let audio = try model.synthesize(text: text, voice: voice, language: "de")
            try save("3-Supertonic-\(voice)", audio, rate: model.sampleRate, started: t0)
        } catch {
            print("Supertonic \(voice) failed: \(error)")
            appendReport("3-Supertonic-\(voice)\tошибка: \(error)")
        }
    }
} catch {
    print("Supertonic failed: \(error)")
    appendReport("3-Supertonic\tошибка: \(error)")
}

}

print("Done: \(outDir.path)")
