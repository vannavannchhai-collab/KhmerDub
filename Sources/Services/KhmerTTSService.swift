import AVFoundation
import CryptoKit
import Foundation

enum KhmerTTSError: LocalizedError {
    case emptyText
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyText:
            return "មិនមានអក្សរខ្មែរសម្រាប់បង្កើតសំឡេងទេ"
        case .downloadFailed(let msg):
            return "មិនអាចបង្កើតសំឡេងខ្មែរបានទេ៖ \(msg)"
        }
    }
}

final class KhmerTTSService {
    private static let trustedClientToken = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
    private static let secMSGECVersion = "1-130.0.2849.68"

    /// Synthesizes Khmer speech using Edge Neural AI Voices (Sreymom / Piseth) like SomlengAI,
    /// with automatic fallback to Google Free Khmer TTS if needed.
    static func synthesize(text: String, voice: KhmerVoiceOption = .sreymom, speechSpeed: Double = 1.0) async throws -> URL {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw KhmerTTSError.emptyText
        }

        if voice != .google {
            if let neuralURL = try? await synthesizeWithEdgeNeural(text: cleaned, voiceName: voice.rawValue, speechSpeed: speechSpeed) {
                return neuralURL
            }
        }

        // Fallback to Google Free Khmer TTS
        let chunks = splitTextIntoChunks(cleaned, maxLength: 170)
        if chunks.count == 1 {
            return try await fetchGoogleTTSChunkWithRetry(chunks[0])
        }

        var chunkURLs: [URL] = []
        for chunk in chunks {
            let url = try await fetchGoogleTTSChunkWithRetry(chunk)
            chunkURLs.append(url)
        }
        return try await mergeAudioChunks(chunkURLs)
    }

    // MARK: - Microsoft Edge Neural Khmer TTS (km-KH-SreymomNeural / km-KH-PisethNeural)
    private static func synthesizeWithEdgeNeural(text: String, voiceName: String, speechSpeed: Double) async throws -> URL {
        let requestID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let secMSGEC = generateSecMSGEC()
        let urlString = "wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1?TrustedClientToken=\(trustedClientToken)&Sec-MS-GEC=\(secMSGEC)&Sec-MS-GEC-Version=\(secMSGECVersion)&ConnectionId=\(requestID)"

        guard let url = URL(string: urlString) else {
            throw KhmerTTSError.downloadFailed("Invalid Edge TTS URL")
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold", forHTTPHeaderField: "Origin")
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36 Edg/130.0.0.0", forHTTPHeaderField: "User-Agent")

        let session = URLSession(configuration: .ephemeral)
        let wsTask = session.webSocketTask(with: request)
        wsTask.resume()
        defer {
            wsTask.cancel(with: .normalClosure, reason: nil)
            session.invalidateAndCancel()
        }

        let timestamp = edgeTimestamp()
        let configMessage = "X-Timestamp:\(timestamp)\r\nContent-Type:application/json; charset=utf-8\r\nPath:speech.config\r\n\r\n{\"context\":{\"synthesis\":{\"audio\":{\"metadataoptions\":{\"sentenceBoundaryEnabled\":\"false\",\"wordBoundaryEnabled\":\"false\"},\"outputFormat\":\"audio-24khz-48kbitrate-mono-mp3\"}}}}"
        try await wsTask.send(.string(configMessage))

        let escapedText = xmlEscape(text)
        let ratePct = Int(round((speechSpeed - 1.0) * 100))
        let rateStr = ratePct >= 0 ? "+\(ratePct)%" : "\(ratePct)%"
        let ssml = "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='km-KH'><voice name='\(voiceName)'><prosody pitch='+0Hz' rate='\(rateStr)' volume='+0%'>\(escapedText)</prosody></voice></speak>"
        let ssmlMessage = "X-RequestId:\(requestID)\r\nContent-Type:application/ssml+xml\r\nX-Timestamp:\(timestamp)Z\r\nPath:ssml\r\n\r\n\(ssml)"
        try await wsTask.send(.string(ssmlMessage))

        var audioData = Data()
        while true {
            let msg = try await wsTask.receive()
            switch msg {
            case .string(let textMsg):
                if textMsg.contains("Path:turn.end") {
                    guard !audioData.isEmpty else {
                        throw KhmerTTSError.downloadFailed("Empty Edge TTS audio")
                    }
                    let outURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent("km_neural_\(UUID().uuidString).mp3")
                    try audioData.write(to: outURL)
                    return outURL
                }
            case .data(let binData):
                if binData.count > 2 {
                    let headerLength = (Int(binData[0]) << 8) | Int(binData[1])
                    let audioStart = 2 + headerLength
                    if audioStart < binData.count {
                        audioData.append(binData.subdata(in: audioStart..<binData.count))
                    }
                }
            @unknown default:
                break
            }
        }
    }

    private static func generateSecMSGEC() -> String {
        let unixSeconds = Date().timeIntervalSince1970
        let winEpochSeconds = unixSeconds + 11_644_473_600.0
        let rounded = floor(winEpochSeconds / 300.0) * 300.0
        let ticks = Int64(rounded) * 10_000_000
        let raw = "\(ticks)\(trustedClientToken)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02X", $0) }.joined()
    }

    private static func edgeTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT+0000 (Coordinated Universal Time)'"
        return formatter.string(from: Date())
    }

    private static func xmlEscape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    // MARK: - Google Free Khmer TTS Fallback
    private static func fetchGoogleTTSChunkWithRetry(_ text: String) async throws -> URL {
        var lastError: Error?
        for attempt in 0..<2 {
            do {
                return try await fetchGoogleTTSChunk(text)
            } catch {
                lastError = error
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 450_000_000)
                }
            }
        }
        throw lastError ?? KhmerTTSError.downloadFailed("TTS retry failed")
    }

    private static func fetchGoogleTTSChunk(_ text: String) async throws -> URL {
        var components = URLComponents(string: "https://translate.google.com/translate_tts")!
        components.queryItems = [
            URLQueryItem(name: "ie", value: "UTF-8"),
            URLQueryItem(name: "tl", value: "km"),
            URLQueryItem(name: "client", value: "tw-ob"),
            URLQueryItem(name: "q", value: text)
        ]

        guard let url = components.url else {
            throw KhmerTTSError.downloadFailed("Invalid TTS URL")
        }

        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty else {
            throw KhmerTTSError.downloadFailed("TTS server returned empty or invalid response")
        }

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("km_tts_\(UUID().uuidString).mp3")
        try data.write(to: fileURL)
        return fileURL
    }

    private static func mergeAudioChunks(_ urls: [URL]) async throws -> URL {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw KhmerTTSError.downloadFailed("Cannot create audio track")
        }

        var cursor = CMTime.zero
        for url in urls {
            let asset = AVURLAsset(url: url)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let duration = try await asset.load(.duration)
            if let sourceTrack = audioTracks.first, CMTimeGetSeconds(duration) > 0 {
                let range = CMTimeRange(start: .zero, duration: duration)
                try track.insertTimeRange(range, of: sourceTrack, at: cursor)
                cursor = CMTimeAdd(cursor, duration)
            }
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("km_tts_merged_\(UUID().uuidString).m4a")
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw KhmerTTSError.downloadFailed("Cannot initialize audio merger")
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .m4a
        await exporter.export()

        if exporter.status == .completed {
            return outputURL
        }
        throw KhmerTTSError.downloadFailed(exporter.error?.localizedDescription ?? "Merge failed")
    }

    private static func splitTextIntoChunks(_ text: String, maxLength: Int) -> [String] {
        guard text.count > maxLength else { return [text] }
        var result: [String] = []
        var current = ""

        let words = text.split(separator: " ", omittingEmptySubsequences: true)
        if words.count <= 1 {
            var start = text.startIndex
            while start < text.endIndex {
                let end = text.index(start, offsetBy: maxLength, limitedBy: text.endIndex) ?? text.endIndex
                result.append(String(text[start..<end]))
                start = end
            }
            return result
        }

        for word in words {
            if current.count + word.count + 1 > maxLength {
                if !current.isEmpty { result.append(current) }
                current = String(word)
            } else {
                current = current.isEmpty ? String(word) : "\(current) \(word)"
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
