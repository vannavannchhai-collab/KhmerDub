import Foundation

struct DubSegment: Identifiable, Equatable {
    let id: UUID
    var startTime: Double
    var endTime: Double
    var originalText: String
    var khmerText: String
    var audioURL: URL?

    init(
        id: UUID = UUID(),
        startTime: Double,
        endTime: Double,
        originalText: String,
        khmerText: String = "",
        audioURL: URL? = nil
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.originalText = originalText
        self.khmerText = khmerText
        self.audioURL = audioURL
    }

    var duration: Double {
        max(0.2, endTime - startTime)
    }

    var formattedTimeRange: String {
        "\(formatSeconds(startTime)) - \(formatSeconds(endTime))"
    }

    private func formatSeconds(_ total: Double) -> String {
        let mins = Int(total) / 60
        let secs = Int(total) % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

enum KhmerVoiceOption: String, CaseIterable, Identifiable {
    case sreymom = "km-KH-SreymomNeural"
    case piseth = "km-KH-PisethNeural"
    case google = "google-km"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .sreymom: return "ស្រីមុំ AI (សំឡេងស្រី)"
        case .piseth: return "ពិសិដ្ឋ AI (សំឡេងប្រុស)"
        case .google: return "Google Khmer (ស្តង់ដារ)"
        }
    }
}

enum SourceLanguage: String, CaseIterable, Identifiable {
    case auto = "auto"
    case english = "en-US"
    case chinese = "zh-CN"
    case thai = "th-TH"
    case vietnamese = "vi-VN"
    case korean = "ko-KR"
    case japanese = "ja-JP"
    case french = "fr-FR"
    case spanish = "es-ES"
    case indonesian = "id-ID"
    case hindi = "hi-IN"
    case russian = "ru-RU"
    case arabic = "ar-SA"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "ស្វ័យប្រវត្តិ (Auto / AI)"
        case .english: return "អង់គ្លេស (English)"
        case .chinese: return "ចិន (Chinese)"
        case .thai: return "ថៃ (Thai)"
        case .vietnamese: return "វៀតណាម (Vietnamese)"
        case .korean: return "កូរ៉េ (Korean)"
        case .japanese: return "ជប៉ុន (Japanese)"
        case .french: return "បារាំង (French)"
        case .spanish: return "អេស្ប៉ាញ (Spanish)"
        case .indonesian: return "ឥណ្ឌូនេស៊ី (Indonesian)"
        case .hindi: return "ហិណ្ឌូ (Hindi)"
        case .russian: return "រុស្ស៊ី (Russian)"
        case .arabic: return "អារ៉ាប់ (Arabic)"
        }
    }

    var shortCode: String {
        switch self {
        case .auto: return "auto"
        case .chinese: return "zh-CN"
        default:
            return String(rawValue.prefix(2))
        }
    }
}

enum DubbingStep: Equatable {
    case idle
    case extractingAudio
    case transcribing(chunk: Int, total: Int)
    case translating(done: Int, total: Int)
    case generatingVoice(current: Int, total: Int)
    case mixingVideo
    case completed
    case failed(String)

    var statusText: String {
        switch self {
        case .idle:
            return "រួចរាល់សម្រាប់ចាប់ផ្តើម"
        case .extractingAudio:
            return "កំពុងទាញយកសំឡេងពីវីដេអូ..."
        case .transcribing(let chunk, let total):
            return "កំពុងស្តាប់សំឡេងវគ្គទី \(chunk)/\(total)..."
        case .translating(let done, let total):
            return "កំពុងបកប្រែភាសាខ្មែរ (\(done)/\(total) ឃ្លា)..."
        case .generatingVoice(let current, let total):
            return "កំពុងបង្កើតសំឡេងខ្មែរ AI (\(current)/\(total))..."
        case .mixingVideo:
            return "កំពុងបញ្ចូលសំឡេងខ្មែរទៅក្នុងវីដេអូ..."
        case .completed:
            return "បញ្ចូលសំឡេងខ្មែររួចរាល់!"
        case .failed(let message):
            return "មានបញ្ហា៖ \(message)"
        }
    }

    var isProcessing: Bool {
        switch self {
        case .extractingAudio, .transcribing, .translating, .generatingVoice, .mixingVideo:
            return true
        default:
            return false
        }
    }
}
