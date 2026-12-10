import AVFoundation
import Photos

enum VideoDubberError: LocalizedError {
    case missingVideoTrack
    case exportFailed(String)
    case photoPermissionDenied

    var errorDescription: String? {
        switch self {
        case .missingVideoTrack:
            return "មិនអាចអានទិន្នន័យវីដេអូបានទេ"
        case .exportFailed(let reason):
            return "មិនអាចបង្កើតវីដេអូថ្មីបានទេ៖ \(reason)"
        case .photoPermissionDenied:
            return "សូមអនុញ្ញាតការរក្សាទុកទៅក្នុង Photos នៅក្នុង Settings"
        }
    }
}

final class VideoDubberService {
    /// Mixes the original video with ducked/muted original audio and timed Khmer TTS segments.
    static func exportDubbedVideo(
        sourceVideoURL: URL,
        segments: [DubSegment],
        originalAudioVolume: Float,
        khmerVoiceVolume: Float = 1.0
    ) async throws -> URL {
        let sourceAsset = AVURLAsset(url: sourceVideoURL)
        let composition = AVMutableComposition()

        let videoTracks = try await sourceAsset.loadTracks(withMediaType: .video)
        guard let sourceVideoTrack = videoTracks.first,
              let compVideoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw VideoDubberError.missingVideoTrack
        }

        let videoDuration = try await sourceAsset.load(.duration)
        let videoDurationSec = CMTimeGetSeconds(videoDuration)
        let fullRange = CMTimeRange(start: .zero, duration: videoDuration)
        try compVideoTrack.insertTimeRange(fullRange, of: sourceVideoTrack, at: .zero)

        let preferredTransform = try await sourceVideoTrack.load(.preferredTransform)
        compVideoTrack.preferredTransform = preferredTransform

        var audioMixParams: [AVMutableAudioMixInputParameters] = []

        // Keep original audio track (muted or ducked)
        let sourceAudioTracks = try await sourceAsset.loadTracks(withMediaType: .audio)
        if let sourceAudioTrack = sourceAudioTracks.first,
           let compOriginalAudioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try compOriginalAudioTrack.insertTimeRange(fullRange, of: sourceAudioTrack, at: .zero)
            let params = AVMutableAudioMixInputParameters(track: compOriginalAudioTrack)
            params.setVolume(originalAudioVolume, at: .zero)
            audioMixParams.append(params)
        }

        // Insert Khmer dubbed voice segments sequentially without overlap
        if let compKhmerTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            var nextAllowedStartSec: Double = 0

            for index in segments.indices {
                let seg = segments[index]
                guard let audioURL = seg.audioURL else { continue }

                let ttsAsset = AVURLAsset(url: audioURL)
                let ttsTracks = try await ttsAsset.loadTracks(withMediaType: .audio)
                let ttsDuration = try await ttsAsset.load(.duration)
                let ttsDurationSec = CMTimeGetSeconds(ttsDuration)

                guard let ttsTrack = ttsTracks.first, ttsDurationSec > 0.05 else { continue }

                let desiredStart = max(seg.startTime, nextAllowedStartSec)
                let nextSegmentStart = (index + 1 < segments.count) ? segments[index + 1].startTime : videoDurationSec
                let availableWindow = max(0.5, nextSegmentStart - desiredStart)

                let insertAt = CMTime(seconds: desiredStart, preferredTimescale: 600)
                let sourceRange = CMTimeRange(start: .zero, duration: ttsDuration)

                try compKhmerTrack.insertTimeRange(sourceRange, of: ttsTrack, at: insertAt)

                // If Khmer speech is slightly longer than slot, gently speed up (max 1.35x) to stay synced
                var finalSegmentDurationSec = ttsDurationSec
                if ttsDurationSec > availableWindow {
                    let targetDurationSec = max(ttsDurationSec / 1.35, availableWindow)
                    let insertedRange = CMTimeRange(start: insertAt, duration: ttsDuration)
                    let scaledDuration = CMTime(seconds: targetDurationSec, preferredTimescale: 600)
                    compKhmerTrack.scaleTimeRange(insertedRange, toDuration: scaledDuration)
                    finalSegmentDurationSec = targetDurationSec
                }

                nextAllowedStartSec = desiredStart + finalSegmentDurationSec + 0.08
            }

            let khmerParams = AVMutableAudioMixInputParameters(track: compKhmerTrack)
            khmerParams.setVolume(khmerVoiceVolume, at: .zero)
            audioMixParams.append(khmerParams)
        }

        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = audioMixParams

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("KhmerDub_\(UUID().uuidString).mp4")
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }

        guard let exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw VideoDubberError.exportFailed("Cannot initialize AVAssetExportSession")
        }
        exportSession.outputURL = outputURL
        exportSession.outputFileType = .mp4
        exportSession.audioMix = audioMix
        exportSession.shouldOptimizeForNetworkUse = true

        await exportSession.export()

        if exportSession.status == .completed {
            return outputURL
        } else {
            throw VideoDubberError.exportFailed(exportSession.error?.localizedDescription ?? "Unknown export error")
        }
    }

    static func saveToPhotos(videoURL: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw VideoDubberError.photoPermissionDenied
        }

        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: videoURL)
        }
    }
}
