import AVFoundation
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
    /// Generates a Khmer speech audio file (.mp3 or merged .m4a) for the given Khmer text.
    static func synthesize(text: String) async throws -> URL {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw KhmerTTSError.emptyText
        }

        let chunks = splitTextIntoChunks(cleaned, maxLength: 170)
        if chunks.count == 1 {
            return try await fetchTTSChunkWithRetry(chunks[0])
        }

        var chunkURLs: [URL] = []
        for chunk in chunks {
            let url = try await fetchTTSChunkWithRetry(chunk)
            chunkURLs.append(url)
        }
        return try await mergeAudioChunks(chunkURLs)
    }

    private static func fetchTTSChunkWithRetry(_ text: String) async throws -> URL {
        var lastError: Error?
        for attempt in 0..<2 {
            do {
                return try await fetchTTSChunk(text)
            } catch {
                lastError = error
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 450_000_000)
                }
            }
        }
        throw lastError ?? KhmerTTSError.downloadFailed("TTS retry failed")
    }

    private static func fetchTTSChunk(_ text: String) async throws -> URL {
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
