import AVKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct VideoFileTransferable: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copyURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("picked_\(UUID().uuidString).mp4")
            if FileManager.default.fileExists(atPath: copyURL.path) {
                try FileManager.default.removeItem(at: copyURL)
            }
            try FileManager.default.copyItem(at: received.file, to: copyURL)
            return Self(url: copyURL)
        }
    }
}

struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 20

    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial)
            .background(Color.white.opacity(0.32))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.85),
                                Color.cyan.opacity(0.35),
                                Color.white.opacity(0.45)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.2
                    )
            )
            .shadow(color: Color.cyan.opacity(0.12), radius: 14, x: 0, y: 6)
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 20) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius))
    }
}

struct ContentView: View {
    @AppStorage("groq_api_key") private var groqAPIKey: String = ""
    @AppStorage("gemini_api_key") private var geminiAPIKey: String = ""

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var showSettings = false

    @State private var sourceVideoURL: URL?
    @State private var videoThumbnail: UIImage?
    @State private var videoDuration: Double = 0

    @State private var selectedLanguage: SourceLanguage = .auto
    @State private var selectedVoice: KhmerVoiceOption = .sreymom
    @State private var originalVolume: Double = 0.12
    @State private var speechSpeed: Double = 1.05

    @State private var segments: [DubSegment] = []
    @State private var step: DubbingStep = .idle
    @State private var exportedVideoURL: URL?

    @State private var alertMessage: String?
    @State private var showAlert = false
    @State private var savedToPhotos = false

    private let inkPrimary = Color(red: 0.05, green: 0.12, blue: 0.22)
    private let inkSecondary = Color(red: 0.22, green: 0.34, blue: 0.46)
    private let glassAccent = Color(red: 0.0, green: 0.48, blue: 0.78)

    var body: some View {
        NavigationStack {
            ZStack {
                crystalGlassBackground

                ScrollView {
                    VStack(spacing: 16) {
                        headerBanner
                        videoPickerCard
                        if sourceVideoURL != nil {
                            configurationCard
                            actionButton
                        }
                        if step != .idle {
                            statusCard
                        }
                        if !segments.isEmpty {
                            segmentsCard
                        }
                        if let exportedVideoURL {
                            exportedResultCard(url: exportedVideoURL)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .navigationTitle("KhmerDub AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .foregroundColor(glassAccent)
                            .padding(8)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1))
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    Task { await loadPickedFile(url: url) }
                }
            }
            .onChange(of: selectedPhotoItem) { newItem in
                guard let newItem else { return }
                Task { await loadPhotoPickerVideo(newItem) }
            }
            .alert("ព័ត៌មាន", isPresented: $showAlert) {
                Button("យល់ព្រម", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    // MARK: - Full-Screen Crystal Clear Glass Background
    private var crystalGlassBackground: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.88, green: 0.95, blue: 0.99),
                    Color(red: 0.93, green: 0.97, blue: 1.00),
                    Color(red: 0.84, green: 0.93, blue: 0.98)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(Color.cyan.opacity(0.28))
                .frame(width: 280, height: 280)
                .blur(radius: 75)
                .offset(x: -110, y: -230)

            Circle()
                .fill(Color.blue.opacity(0.18))
                .frame(width: 300, height: 300)
                .blur(radius: 85)
                .offset(x: 130, y: 40)

            Circle()
                .fill(Color.mint.opacity(0.24))
                .frame(width: 260, height: 260)
                .blur(radius: 75)
                .offset(x: -70, y: 310)

            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(0.85)
        }
        .ignoresSafeArea()
    }

    // MARK: - Subviews
    private var headerBanner: some View {
        HStack(spacing: 12) {
            Image("AppLogo")
                .resizable()
                .scaledToFill()
                .frame(width: 50, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(Color.white.opacity(0.8), lineWidth: 1.2)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text("បកប្រែ និងបញ្ចូលសំឡេងខ្មែរ")
                    .font(.headline)
                    .foregroundColor(inkPrimary)
                HStack(spacing: 6) {
                    Text((groqAPIKey.isEmpty && geminiAPIKey.isEmpty) ? "Free Mode" : "AI Pro Mode")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background((groqAPIKey.isEmpty && geminiAPIKey.isEmpty) ? glassAccent.opacity(0.15) : Color.green.opacity(0.2))
                        .foregroundColor((groqAPIKey.isEmpty && geminiAPIKey.isEmpty) ? glassAccent : Color(red: 0.05, green: 0.5, blue: 0.22))
                        .clipShape(Capsule())

                    Text("Unlimited Devices")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.55))
                        .foregroundColor(inkPrimary)
                        .clipShape(Capsule())
                }
            }
            Spacer()
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private var videoPickerCard: some View {
        VStack(spacing: 12) {
            if let thumb = videoThumbnail {
                ZStack(alignment: .bottomTrailing) {
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 190)
                        .clipped()
                        .cornerRadius(14)

                    Text(formatDuration(videoDuration))
                        .font(.caption.monospacedDigit().bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial)
                        .foregroundColor(inkPrimary)
                        .cornerRadius(8)
                        .padding(8)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 36))
                        .foregroundColor(glassAccent)
                    Text("ជ្រើសរើសវីដេអូដើម្បីបកប្រែ")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(inkPrimary)
                    Text("គាំទ្រគ្រប់ភាសា • បញ្ចូលសំឡេងខ្មែរស្វ័យប្រវត្តិ")
                        .font(.caption)
                        .foregroundColor(inkSecondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 135)
                .background(Color.white.opacity(0.28))
                .cornerRadius(14)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(style: StrokeStyle(lineWidth: 1.2, dash: [6]))
                        .foregroundColor(glassAccent.opacity(0.45))
                )
            }

            HStack(spacing: 10) {
                PhotosPicker(selection: $selectedPhotoItem, matching: .videos) {
                    Label("ពី Photos", systemImage: "photo.on.rectangle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(glassAccent.opacity(0.16))
                        .foregroundColor(glassAccent)
                        .cornerRadius(12)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color.white.opacity(0.7), lineWidth: 1)
                        )
                }

                Button {
                    showFileImporter = true
                } label: {
                    Label("ពី Files", systemImage: "folder")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.white.opacity(0.45))
                        .foregroundColor(inkPrimary)
                        .cornerRadius(12)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color.white.opacity(0.75), lineWidth: 1)
                        )
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private var configurationCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("ភាសាដើមក្នុងវីដេអូ")
                    .font(.subheadline)
                    .foregroundColor(inkSecondary)
                Spacer()
                Picker("ភាសាដើម", selection: $selectedLanguage) {
                    ForEach(SourceLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .tint(glassAccent)
            }

            Divider().background(Color.white.opacity(0.6))

            HStack {
                Text("សំឡេងខ្មែរ (Khmer AI)")
                    .font(.subheadline)
                    .foregroundColor(inkSecondary)
                Spacer()
                Picker("សំឡេងខ្មែរ", selection: $selectedVoice) {
                    ForEach(KhmerVoiceOption.allCases) { voice in
                        Text(voice.displayName).tag(voice)
                    }
                }
                .tint(glassAccent)
            }

            Divider().background(Color.white.opacity(0.6))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("សំឡេងដើមវីដេអូ (Background)")
                        .font(.subheadline)
                        .foregroundColor(inkSecondary)
                    Spacer()
                    Text("\(Int(originalVolume * 100))%")
                        .font(.subheadline.monospacedDigit().bold())
                        .foregroundColor(glassAccent)
                }
                Slider(value: $originalVolume, in: 0...0.5, step: 0.05)
                    .tint(glassAccent)
                Text("0% = បិទសំឡេងដើមទាំងស្រុង • 10–15% = ទុកភ្លេងតិចៗ")
                    .font(.caption2)
                    .foregroundColor(inkSecondary)
            }

            Divider().background(Color.white.opacity(0.6))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("ល្បឿនសំឡេងខ្មែរ (Voice Speed)")
                        .font(.subheadline)
                        .foregroundColor(inkSecondary)
                    Spacer()
                    Text(String(format: "%.2fx", speechSpeed))
                        .font(.subheadline.monospacedDigit().bold())
                        .foregroundColor(glassAccent)
                }
                Slider(value: $speechSpeed, in: 0.8...1.5, step: 0.05)
                    .tint(glassAccent)
                Text("1.00x = ធម្មតា • 1.10x–1.30x = និយាយលឿនសមតាមវីដេអូ")
                    .font(.caption2)
                    .foregroundColor(inkSecondary)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private var actionButton: some View {
        Button {
            Task { await runFullDubbingPipeline() }
        } label: {
            HStack(spacing: 10) {
                if step.isProcessing {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: "wand.and.stars")
                }
                Text(step.isProcessing ? "កំពុងដំណើរការ..." : "បកប្រែ និងបញ្ចូលសំឡេងខ្មែរ")
                    .fontWeight(.bold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.0, green: 0.62, blue: 0.90), Color(red: 0.05, green: 0.42, blue: 0.85)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.75), lineWidth: 1.2)
            )
            .shadow(color: glassAccent.opacity(0.28), radius: 12, x: 0, y: 6)
        }
        .disabled(step.isProcessing)
    }

    private var statusCard: some View {
        HStack(spacing: 12) {
            if step.isProcessing {
                ProgressView()
                    .tint(glassAccent)
            } else if case .completed = step {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .font(.title3)
            } else if case .failed = step {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.red)
                    .font(.title3)
            }

            Text(step.statusText)
                .font(.subheadline)
                .foregroundColor(inkPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .glassCard(cornerRadius: 16)
    }

    private var segmentsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("អត្ថបទបកប្រែ (\(segments.count) ឃ្លា)")
                    .font(.headline)
                    .foregroundColor(inkPrimary)
                Spacer()
                Button {
                    Task { await reDubFromEditedSegments() }
                } label: {
                    Label("បញ្ចូលសំឡេងម្តងទៀត", systemImage: "arrow.clockwise")
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(glassAccent.opacity(0.15))
                        .foregroundColor(glassAccent)
                        .cornerRadius(8)
                }
                .disabled(step.isProcessing)
            }

            ForEach($segments) { $segment in
                VStack(alignment: .leading, spacing: 6) {
                    Text(segment.formattedTimeRange)
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(glassAccent)
                    Text(segment.originalText)
                        .font(.caption)
                        .foregroundColor(inkSecondary)
                    TextField("អត្ថបទខ្មែរ", text: $segment.khmerText, axis: .vertical)
                        .font(.subheadline)
                        .foregroundColor(inkPrimary)
                        .padding(9)
                        .background(Color.white.opacity(0.55))
                        .cornerRadius(10)
                }
                .padding(10)
                .background(Color.white.opacity(0.35))
                .cornerRadius(12)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private func exportedResultCard(url: URL) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("វីដេអូសំឡេងខ្មែររួចរាល់")
                .font(.headline)
                .foregroundColor(inkPrimary)

            VideoPlayer(player: AVPlayer(url: url))
                .frame(height: 240)
                .cornerRadius(14)

            HStack(spacing: 10) {
                Button {
                    Task { await saveExportedVideo(url) }
                } label: {
                    Label(savedToPhotos ? "បានរក្សាទុក" : "រក្សាទុកក្នុង Photos", systemImage: savedToPhotos ? "checkmark" : "square.and.arrow.down")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(savedToPhotos ? Color.green : glassAccent)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                }

                ShareLink(item: url) {
                    Label("ចែករំលែក", systemImage: "square.and.arrow.up")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.white.opacity(0.55))
                        .foregroundColor(inkPrimary)
                        .cornerRadius(12)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color.white.opacity(0.8), lineWidth: 1)
                        )
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    // MARK: - Logic
    private func loadPhotoPickerVideo(_ item: PhotosPickerItem) async {
        do {
            if let movie = try await item.loadTransferable(type: VideoFileTransferable.self) {
                await setSourceVideo(movie.url)
            }
        } catch {
            showError("មិនអាចបើកវីដេអូបានទេ៖ \(error.localizedDescription)")
        }
    }

    private func loadPickedFile(url: URL) async {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        do {
            let copyURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("imported_\(UUID().uuidString)_\(url.lastPathComponent)")
            if FileManager.default.fileExists(atPath: copyURL.path) {
                try FileManager.default.removeItem(at: copyURL)
            }
            try FileManager.default.copyItem(at: url, to: copyURL)
            await setSourceVideo(copyURL)
        } catch {
            showError("មិនអាចអានឯកសារវីដេអូបានទេ៖ \(error.localizedDescription)")
        }
    }

    @MainActor
    private func setSourceVideo(_ url: URL) async {
        self.sourceVideoURL = url
        self.exportedVideoURL = nil
        self.segments = []
        self.step = .idle
        self.savedToPhotos = false
        self.videoThumbnail = await AudioExtractor.generateThumbnail(for: url)
        self.videoDuration = await AudioExtractor.getDuration(for: url)
    }

    private func runFullDubbingPipeline() async {
        guard let videoURL = sourceVideoURL else { return }
        savedToPhotos = false
        exportedVideoURL = nil

        do {
            step = .extractingAudio
            let audioURL = try await AudioExtractor.extractAudio(from: videoURL)

            step = .transcribing(chunk: 1, total: 1)
            let rawSegments = try await TranscriptionService.transcribe(
                audioURL: audioURL,
                language: selectedLanguage,
                groqAPIKey: groqAPIKey,
                geminiAPIKey: geminiAPIKey
            ) { chunk, total in
                Task { @MainActor in
                    step = .transcribing(chunk: chunk, total: total)
                }
            }

            step = .translating(done: 0, total: rawSegments.count)
            let translatedSegments = try await TranslationService.translateSegments(
                rawSegments,
                sourceLanguage: selectedLanguage,
                geminiAPIKey: geminiAPIKey
            ) { done, total in
                Task { @MainActor in
                    step = .translating(done: done, total: total)
                }
            }
            segments = translatedSegments

            try await synthesizeAndMix(videoURL: videoURL)
        } catch {
            step = .failed(error.localizedDescription)
        }
    }

    private func reDubFromEditedSegments() async {
        guard let videoURL = sourceVideoURL, !segments.isEmpty else { return }
        savedToPhotos = false
        exportedVideoURL = nil
        do {
            try await synthesizeAndMix(videoURL: videoURL)
        } catch {
            step = .failed(error.localizedDescription)
        }
    }

    private func synthesizeAndMix(videoURL: URL) async throws {
        for index in segments.indices {
            step = .generatingVoice(current: index + 1, total: segments.count)
            let ttsURL = try await KhmerTTSService.synthesize(text: segments[index].khmerText, voice: selectedVoice, speechSpeed: speechSpeed)
            segments[index].audioURL = ttsURL
        }

        step = .mixingVideo
        let finalURL = try await VideoDubberService.exportDubbedVideo(
            sourceVideoURL: videoURL,
            segments: segments,
            originalAudioVolume: Float(originalVolume)
        )
        exportedVideoURL = finalURL
        step = .completed
    }

    private func saveExportedVideo(_ url: URL) async {
        do {
            try await VideoDubberService.saveToPhotos(videoURL: url)
            savedToPhotos = true
            alertMessage = "បានរក្សាទុកវីដេអូសំឡេងខ្មែរទៅក្នុង Photos រួចរាល់!"
            showAlert = true
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func showError(_ msg: String) {
        alertMessage = msg
        showAlert = true
    }

    private func formatDuration(_ seconds: Double) -> String {
        let mins = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
