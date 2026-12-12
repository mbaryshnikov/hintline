// Copied from speech-swift (https://github.com/soniqo/speech-swift, revision 8effd8f8),
// Sources/SupertonicTTS — Apache License 2.0, see HintVoice/ThirdParty/speech-swift-LICENSE.txt.
// Changed for Hint Cards: no AudioCommon dependency (own model download, plain compute units).

import Foundation

public enum SupertonicError: Error, CustomStringConvertible {
    case badAsset(String)
    case unsupportedLanguage(String)
    case missingFile(String)
    case inference(String)
    case voiceNotFound(String)

    public var description: String {
        switch self {
        case .badAsset(let s): return "Supertonic: bad asset — \(s)"
        case .unsupportedLanguage(let l): return "Supertonic: unsupported language '\(l)'"
        case .missingFile(let f): return "Supertonic: missing file \(f)"
        case .inference(let s): return "Supertonic: inference failed — \(s)"
        case .voiceNotFound(let v): return "Supertonic: unknown voice '\(v)'"
        }
    }
}
