import AVFoundation
import UIKit

enum AudioExtractorError: LocalizedError {
    case noAudioTrack
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .noAudioTrack:
            return "វីដេអូនេះមិនមានសំឡេងទេ (No audio track found)"
        case .exportFailed(let reason):
            return "មិនអាចទាញយកសំឡេងបានទេ៖ \(reason)"
        }
    }
}

struct AudioChunk {
    let url: URL
    let startOffset: Double
    let duration: Double
}

final class AudioExtractor {
    static func extractAudio(from videoURL: URL) async throws -> URL {
        let asset = AVURLAsset(url: videoURL)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else {
            throw AudioExtractorError.noAudioTrack
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("extracted_\(UUID().uuidString).m4a")

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }

        guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw AudioExtractorError.exportFailed("Cannot initialize AVAssetExportSession")
        }

        exportSession.outputURL = outputURL
        exportSession.outputFileType = .m4a

        await exportSession.export()

        if exportSession.status == .completed {
            return outputURL
        } else {
            throw AudioExtractorError.exportFailed(exportSession.error?.localizedDescription ?? "Unknown error")
        }
    }

    /// Splits a long M4A audio file into fixed-duration chunks so Apple Speech (60s limit)
    /// and Whisper API can transcribe every single minute of long videos.
    static func splitAudioIntoChunks(audioURL: URL, chunkSeconds: Double) async throws -> [AudioChunk] {
        let asset = AVURLAsset(url: audioURL)
        let totalDuration = CMTimeGetSeconds(try await asset.load(.duration))
        guard totalDuration > 0 else { return [] }

        if totalDuration <= chunkSeconds {
            return [AudioChunk(url: audioURL, startOffset: 0, duration: totalDuration)]
        }

        var chunks: [AudioChunk] = []
        var cursor: Double = 0
        var index = 0

        while cursor < totalDuration - 0.2 {
            let remaining = totalDuration - cursor
            let thisDuration = min(chunkSeconds, remaining)

            let chunkURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("chunk_\(index)_\(UUID().uuidString).m4a")
            if FileManager.default.fileExists(atPath: chunkURL.path) {
                try? FileManager.default.removeItem(at: chunkURL)
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                throw AudioExtractorError.exportFailed("Cannot create chunk exporter")
            }

            exporter.outputURL = chunkURL
            exporter.outputFileType = .m4a
            exporter.timeRange = CMTimeRange(
                start: CMTime(seconds: cursor, preferredTimescale: 600),
                duration: CMTime(seconds: thisDuration, preferredTimescale: 600)
            )

            await exporter.export()

            if exporter.status == .completed {
                chunks.append(AudioChunk(url: chunkURL, startOffset: cursor, duration: thisDuration))
            }

            cursor += thisDuration
            index += 1
        }

        return chunks
    }

    static func generateThumbnail(for videoURL: URL) async -> UIImage? {
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let time = CMTime(seconds: 0.5, preferredTimescale: 600)
        do {
            let (cgImage, _) = try await generator.image(at: time)
            return UIImage(cgImage: cgImage)
        } catch {
            return nil
        }
    }

    static func getDuration(for videoURL: URL) async -> Double {
        let asset = AVURLAsset(url: videoURL)
        do {
            let duration = try await asset.load(.duration)
            return CMTimeGetSeconds(duration)
        } catch {
            return 0
        }
    }
}
