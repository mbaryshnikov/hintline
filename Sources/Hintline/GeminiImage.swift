import Foundation
import HintCardsCore

/// Pictures for cards drawn by a Gemini image model ("Nano Banana") with the same Google key as translation.
/// Image models work only on Google's paid tier (about 3 US cents per picture for the Lite model).
enum GeminiImage {
    static let modelKey = "cards.imageModel"
    static let defaultModel = "gemini-3.1-flash-lite-image"

    static var model: String {
        let m = (UserDefaults.standard.string(forKey: modelKey) ?? "").trimmingCharacters(in: .whitespaces)
        return m.isEmpty ? defaultModel : m
    }

    enum Failure: LocalizedError {
        case noKey, http(Int, String), noImage
        var errorDescription: String? {
            switch self {
            case .noKey: return L("voice.no_google_key_enter_it")
            case .http(let code, let msg): return L("image.http_error", code, msg)
            case .noImage: return L("image.no_image")
            }
        }
    }

    static func generate(_ description: String) async throws -> Data {
        let key = GoogleKey.current() ?? ""
        guard !key.isEmpty else { throw Failure.noKey }
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            throw Failure.http(0, L("voice.wrong_model_name"))
        }
        // simple, text-free picture: letters in pictures are often wrong and would give the answer away
        let prompt = "A simple, friendly flat illustration for a vocabulary flashcard, clean background, "
            + "one clear scene, no text, no letters, no captions. Subject: " + description
        var request = URLRequest(url: url, timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let body: [String: Any] = [
            "contents": [["parts": [["text": prompt]]]],
            "generationConfig": [
                "responseModalities": ["IMAGE"],
                "imageConfig": ["aspectRatio": "1:1"],
            ],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
                .flatMap { ($0["error"] as? [String: Any])?["message"] as? String }
                ?? String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw Failure.http(status, String(message.prefix(300)))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let inline = parts.compactMap({ ($0["inlineData"] ?? $0["inline_data"]) as? [String: Any] }).first,
              let b64 = inline["data"] as? String,
              let image = Data(base64Encoded: b64), !image.isEmpty
        else { throw Failure.noImage }
        return image
    }
}
