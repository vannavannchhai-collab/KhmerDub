import Foundation
import Speech

enum TranscriptionError: LocalizedError {
    case permissionDenied
    case recognizerUnavailable(String)
    case apiError(String)
    case emptyResult

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "សូមអនុញ្ញាតការប្រើប្រាស់ Speech Recognition នៅក្នុង Settings"
        case .recognizerUnavailable(let lang):
            return "មិនអាចប្រើ Speech Recognition សម្រាប់ភាសា \(lang) បានទេ។"
        case .apiError(let msg):
            return "កំហុសក្នុងការស្តាប់សំឡេង៖ \(msg)"
        case .emptyResult:
            return "រកមិនឃើញពាក្យនិយាយនៅក្នុងវីដេអូនេះទេ (សូមពិនិត្យថាភាសាដើមត្រឹមត្រូវ)"
        }
    }
}

final class TranscriptionService {
    /// Free-first transcription across all minutes of a video:
    /// - Zero-Key Free Mode: On-device Apple SFSpeechRecognizer (30s chunks, no server rate limit)
    /// - Optional AI Mode: Groq Whisper or Gemini Audio if user added keys in Settings
    static func transcribe(
        audioURL: URL,
        language: SourceLanguage,
        groqAPIKey: String,
        geminiAPIKey: String = "",
        onProgress: ((Int, Int) -> Void)? = nil
    ) async throws -> [DubSegment] {
        let cleanGroq = groqAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanGemini = geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)

        let chunkLength: Double
        if !cleanGroq.isEmpty {
            chunkLength = 180.0
        } else if !cleanGemini.isEmpty {
            chunkLength = 120.0
        } else {
            chunkLength = 30.0
            let authStatus = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status)
                }
            }
            guard authStatus == .authorized else {
                throw TranscriptionError.permissionDenied
            }
        }

        let chunks = try await AudioExtractor.splitAudioIntoChunks(audioURL: audioURL, chunkSeconds: chunkLength)
        guard !chunks.isEmpty else {
            throw TranscriptionError.emptyResult
        }

        var allSegments: [DubSegment] = []

        for (idx, chunk) in chunks.enumerated() {
            onProgress?(idx + 1, chunks.count)

            let chunkSegments: [DubSegment]
            if !cleanGroq.isEmpty {
                chunkSegments = (try? await transcribeWithGroqWhisper(
                    audioURL: chunk.url,
                    language: language,
                    apiKey: cleanGroq,
                    timeOffset: chunk.startOffset
                )) ?? []
            } else if !cleanGemini.isEmpty {
                chunkSegments = (try? await transcribeWithGeminiAudio(
                    audioURL: chunk.url,
                    apiKey: cleanGemini,
                    timeOffset: chunk.startOffset
                )) ?? []
            } else {
                chunkSegments = await transcribeAppleChunkWithRetry(
                    audioURL: chunk.url,
                    language: language,
                    timeOffset: chunk.startOffset
                )
                // Brief cooldown between chunks to avoid Apple Speech throttling
                try? await Task.sleep(nanoseconds: 350_000_000)
            }

            allSegments.append(contentsOf: chunkSegments)
        }

        if allSegments.isEmpty {
            throw TranscriptionError.emptyResult
        }

        return allSegments.sorted { $0.startTime < $1.startTime }
    }

    private static func transcribeAppleChunkWithRetry(
        audioURL: URL,
        language: SourceLanguage,
        timeOffset: Double
    ) async -> [DubSegment] {
        for attempt in 0..<2 {
            if let segs = try? await transcribeWithAppleSpeech(
                audioURL: audioURL,
                language: language,
                timeOffset: timeOffset,
                preferOnDevice: attempt == 0
            ), !segs.isEmpty {
                return segs
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        return []
    }

    // MARK: - Groq Whisper
    private static func transcribeWithGroqWhisper(
        audioURL: URL,
        language: SourceLanguage,
        apiKey: String,
        timeOffset: Double
    ) async throws -> [DubSegment] {
        let url = URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")!
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120

        let audioData = try Data(contentsOf: audioURL)
        var body = Data()

        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        appendField("model", "whisper-large-v3-turbo")
        appendField("response_format", "verbose_json")
        appendField("temperature", "0")
        if language != .auto {
            appendField("language", language.shortCode.components(separatedBy: "-").first ?? "en")
        }

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"audio.m4a\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/mp4\r\n\r\n".data(using: .utf8)!)
        body.append(audioData)
        body.append("\r\n".data(using: .utf8)!)
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? "HTTP error"
            throw TranscriptionError.apiError(errText)
        }

        struct WhisperResponse: Decodable {
            struct Segment: Decodable {
                let start: Double
                let end: Double
                let text: String
            }
            let text: String?
            let segments: [Segment]?
        }

        let decoded = try JSONDecoder().decode(WhisperResponse.self, from: data)
        if let segments = decoded.segments, !segments.isEmpty {
            return segments
                .map {
                    DubSegment(
                        startTime: timeOffset + max(0, $0.start),
                        endTime: timeOffset + max($0.start + 0.5, $0.end),
                        originalText: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                }
                .filter { !$0.originalText.isEmpty }
        }

        if let fullText = decoded.text?.trimmingCharacters(in: .whitespacesAndNewlines), !fullText.isEmpty {
            return [DubSegment(startTime: timeOffset, endTime: timeOffset + 5.0, originalText: fullText)]
        }

        return []
    }

    // MARK: - Gemini Audio
    private static func transcribeWithGeminiAudio(
        audioURL: URL,
        apiKey: String,
        timeOffset: Double
    ) async throws -> [DubSegment] {
        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=\(apiKey)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120

        let audioB64 = try Data(contentsOf: audioURL).base64EncodedString()
        let prompt = """
        Listen carefully to all spoken dialogue in this audio clip (even if there is background music or sound effects).
        Transcribe every spoken sentence with start and end timestamps in seconds relative to the start of this clip.
        Return ONLY a valid JSON array of objects: [{"start": 0.0, "end": 3.5, "text": "spoken words"}].
        If there is no speech, return [].
        """

        let payload: [String: Any] = [
            "contents": [
                [
                    "parts": [
                        ["inlineData": ["mimeType": "audio/mp4", "data": audioB64]],
                        ["text": prompt]
                    ]
                ]
            ],
            "generationConfig": [
                "temperature": 0.1,
                "responseMimeType": "application/json"
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw TranscriptionError.apiError("Gemini audio error")
        }

        struct GeminiSeg: Decodable {
            let start: Double
            let end: Double
            let text: String
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String,
              let jsonData = text.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([GeminiSeg].self, from: jsonData) else {
            return []
        }

        return decoded
            .map {
                DubSegment(
                    startTime: timeOffset + max(0, $0.start),
                    endTime: timeOffset + max($0.start + 0.5, $0.end),
                    originalText: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
            .filter { !$0.originalText.isEmpty }
    }

    // MARK: - Apple SFSpeechRecognizer (On-Device First + Server Fallback)
    private static func transcribeWithAppleSpeech(
        audioURL: URL,
        language: SourceLanguage,
        timeOffset: Double,
        preferOnDevice: Bool
    ) async throws -> [DubSegment] {
        let localeID = (language == .auto) ? "en-US" : language.rawValue
        let locale = Locale(identifier: localeID)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw TranscriptionError.recognizerUnavailable(language.displayName)
        }

        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        if preferOnDevice && recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        let result: SFSpeechRecognitionResult? = try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            var latestPartial: SFSpeechRecognitionResult?

            recognizer.recognitionTask(with: request) { result, error in
                if resumed { return }
                if let result = result {
                    latestPartial = result
                    if result.isFinal {
                        resumed = true
                        continuation.resume(returning: result)
                        return
                    }
                }
                if let error = error {
                    resumed = true
                    if let partial = latestPartial, !partial.bestTranscription.formattedString.isEmpty {
                        continuation.resume(returning: partial)
                    } else {
                        continuation.resume(throwing: TranscriptionError.apiError(error.localizedDescription))
                    }
                }
            }
        }

        guard let result else { return [] }

        let sfSegments = result.bestTranscription.segments
        guard !sfSegments.isEmpty else {
            let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return [] }
            return [DubSegment(startTime: timeOffset, endTime: timeOffset + 5.0, originalText: text)]
        }

        var grouped: [DubSegment] = []
        var currentWords: [String] = []
        var chunkStart: Double = sfSegments.first!.timestamp
        var prevEnd: Double = sfSegments.first!.timestamp

        for seg in sfSegments {
            let gap = seg.timestamp - prevEnd
            let elapsed = (seg.timestamp + seg.duration) - chunkStart

            if !currentWords.isEmpty && (gap > 0.65 || elapsed > 5.0 || currentWords.count >= 12) {
                grouped.append(
                    DubSegment(
                        startTime: timeOffset + chunkStart,
                        endTime: timeOffset + max(chunkStart + 0.5, prevEnd),
                        originalText: currentWords.joined(separator: " ")
                    )
                )
                currentWords.removeAll()
                chunkStart = seg.timestamp
            }

            currentWords.append(seg.substring)
            prevEnd = seg.timestamp + seg.duration
        }

        if !currentWords.isEmpty {
            grouped.append(
                DubSegment(
                    startTime: timeOffset + chunkStart,
                    endTime: timeOffset + max(chunkStart + 0.5, prevEnd),
                    originalText: currentWords.joined(separator: " ")
                )
            )
        }

        return grouped
    }
}
