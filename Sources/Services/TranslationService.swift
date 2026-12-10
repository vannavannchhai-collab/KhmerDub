import Foundation

enum TranslationError: LocalizedError {
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .failed(let msg):
            return "មិនអាចបកប្រែទៅជាភាសាខ្មែរបានទេ៖ \(msg)"
        }
    }
}

final class TranslationService {
    /// Translates all segments into Khmer using batched Gemini API (20 per batch)
    /// or rate-limit-safe Google Free Translate with automatic retries.
    static func translateSegments(
        _ segments: [DubSegment],
        sourceLanguage: SourceLanguage,
        geminiAPIKey: String,
        onProgress: ((Int, Int) -> Void)? = nil
    ) async throws -> [DubSegment] {
        let cleanGeminiKey = geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var updated = segments
        let batchSize = 20

        var start = 0
        while start < updated.count {
            let end = min(start + batchSize, updated.count)
            let slice = Array(updated[start..<end])
            onProgress?(end, updated.count)

            var translatedSlice: [String]?
            if !cleanGeminiKey.isEmpty {
                translatedSlice = try? await translateBatchWithGemini(segments: slice, apiKey: cleanGeminiKey)
            }

            if let valid = translatedSlice, valid.count == slice.count {
                for offset in slice.indices {
                    updated[start + offset].khmerText = valid[offset]
                }
            } else {
                for offset in slice.indices {
                    let text = slice[offset].originalText
                    let translated = (try? await translateWithGoogleFree(text: text, sourceLang: sourceLanguage.shortCode)) ?? text
                    updated[start + offset].khmerText = translated
                    try? await Task.sleep(nanoseconds: 80_000_000)
                }
            }

            start = end
        }

        return updated
    }

    // MARK: - Free Google Translate with Retry
    private static func translateWithGoogleFree(text: String, sourceLang: String) async throws -> String {
        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        components.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: sourceLang == "auto" ? "auto" : sourceLang),
            URLQueryItem(name: "tl", value: "km"),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text)
        ]

        guard let url = components.url else {
            throw TranslationError.failed("Invalid URL")
        }

        for attempt in 0..<2 {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 30

            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    if attempt == 0 {
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        continue
                    }
                    throw TranslationError.failed("Google Translate HTTP error")
                }

                guard let json = try JSONSerialization.jsonObject(with: data) as? [Any],
                      let sentences = json.first as? [Any] else {
                    throw TranslationError.failed("Unexpected translation format")
                }

                var result = ""
                for item in sentences {
                    if let pair = item as? [Any], let translatedPart = pair.first as? String {
                        result += translatedPart
                    }
                }
                let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? text : trimmed
            } catch {
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    continue
                }
                throw error
            }
        }

        return text
    }

    // MARK: - Gemini API (20-line batches)
    private static func translateBatchWithGemini(segments: [DubSegment], apiKey: String) async throws -> [String] {
        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=\(apiKey)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 60

        let numberedLines = segments.enumerated().map { "\($0.offset + 1). \($0.element.originalText)" }.joined(separator: "\n")
        let prompt = """
        Translate each numbered line below from its original language into natural, spoken Khmer suitable for video voiceover dubbing.
        Keep each translation concise so it fits the video timing.
        Return ONLY a valid JSON array of strings with the exact same count (\(segments.count)), no markdown fences or extra text.

        Lines:
        \(numberedLines)
        """

        let payload: [String: Any] = [
            "contents": [
                ["parts": [["text": prompt]]]
            ],
            "generationConfig": [
                "temperature": 0.3,
                "responseMimeType": "application/json"
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw TranslationError.failed("Gemini API error")
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String,
              let jsonData = text.data(using: .utf8),
              let translatedArray = try JSONSerialization.jsonObject(with: jsonData) as? [String] else {
            throw TranslationError.failed("Invalid Gemini JSON output")
        }

        return translatedArray
    }
}
