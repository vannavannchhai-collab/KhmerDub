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
            return "មិនអាចប្រើ Speech Recognition សម្រាប់ភាសា \(lang) បានទេ។ សូមសាកល្បងបញ្ចូល Groq API Key ក្នុង Settings ដើម្បីស្គាល់គ្រប់ភាសា"
        case .apiError(let msg):
            return "កំហុសក្នុងការស្តាប់សំឡេង៖ \(msg)"
        case .emptyResult:
            return "រកមិនឃើញពាក្យនិយាយនៅក្នុងវីដេអូនេះទេ"
        }
    }
}

final class TranscriptionService {
    /// Transcribes audio using Groq Whisper (auto-detects any language) if API key is provided,
    /// otherwise falls back to Apple SFSpeechRecognizer.
    static func transcribe(
        audioURL: URL,
        language: SourceLanguage,
        groqAPIKey: String
    ) async throws -> [DubSegment] {
        let cleanKey = groqAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty {
            return try await transcribeWithGroqWhisper(audioURL: audioURL, language: language, apiKey: cleanKey)
        } else {
            return try await transcribeWithAppleSpeech(audioURL: audioURL, language: language)
        }
    }

    // MARK: - Groq Whisper (Auto-detect any language + accurate timestamps)
    private static func transcribeWithGroqWhisper(
        audioURL: URL,
        language: SourceLanguage,
        apiKey: String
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
        guard let http = response as? HTTPURLResponse else {
            throw TranscriptionError.apiError("Invalid server response")
        }
        guard (200...299).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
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
            let mapped = segments
                .map {
                    DubSegment(
                        startTime: max(0, $0.start),
                        endTime: max($0.start + 0.5, $0.end),
                        originalText: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                }
                .filter { !$0.originalText.isEmpty }
            if !mapped.isEmpty {
                return mapped
            }
        }

        if let fullText = decoded.text?.trimmingCharacters(in: .whitespacesAndNewlines), !fullText.isEmpty {
            return [DubSegment(startTime: 0, endTime: 5.0, originalText: fullText)]
        }

        throw TranscriptionError.emptyResult
    }

    // MARK: - Apple On-Device / Built-in SFSpeechRecognizer (Zero API Key)
    private static func transcribeWithAppleSpeech(
        audioURL: URL,
        language: SourceLanguage
    ) async throws -> [DubSegment] {
        let authStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }

        guard authStatus == .authorized else {
            throw TranscriptionError.permissionDenied
        }

        let localeID = (language == .auto) ? "en-US" : language.rawValue
        let locale = Locale(identifier: localeID)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw TranscriptionError.recognizerUnavailable(language.displayName)
        }

        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true

        let result: SFSpeechRecognitionResult = try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            recognizer.recognitionTask(with: request) { result, error in
                if resumed { return }
                if let error = error {
                    resumed = true
                    continuation.resume(throwing: TranscriptionError.apiError(error.localizedDescription))
                    return
                }
                if let result = result, result.isFinal {
                    resumed = true
                    continuation.resume(returning: result)
                }
            }
        }

        let sfSegments = result.bestTranscription.segments
        guard !sfSegments.isEmpty else {
            let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { throw TranscriptionError.emptyResult }
            return [DubSegment(startTime: 0, endTime: 5.0, originalText: text)]
        }

        // Group word-level SFTranscriptionSegments into natural sentence/phrase chunks (~3-6s or pause > 0.7s)
        var grouped: [DubSegment] = []
        var currentWords: [String] = []
        var chunkStart: Double = sfSegments.first!.timestamp
        var prevEnd: Double = sfSegments.first!.timestamp

        for seg in sfSegments {
            let gap = seg.timestamp - prevEnd
            let elapsed = (seg.timestamp + seg.duration) - chunkStart

            if !currentWords.isEmpty && (gap > 0.75 || elapsed > 6.0 || currentWords.count >= 14) {
                grouped.append(
                    DubSegment(
                        startTime: chunkStart,
                        endTime: max(chunkStart + 0.5, prevEnd),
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
                    startTime: chunkStart,
                    endTime: max(chunkStart + 0.5, prevEnd),
                    originalText: currentWords.joined(separator: " ")
                )
            )
        }

        return grouped
    }
}
