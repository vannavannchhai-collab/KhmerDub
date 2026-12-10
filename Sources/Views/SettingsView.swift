import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("groq_api_key") private var groqAPIKey: String = ""
    @AppStorage("gemini_api_key") private var geminiAPIKey: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.88, green: 0.95, blue: 0.99),
                        Color(red: 0.94, green: 0.98, blue: 1.00)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                Rectangle()
                    .fill(.ultraThinMaterial)
                    .ignoresSafeArea()

                Form {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Unlimited Devices • No Login", systemImage: "infinity")
                                .font(.subheadline.bold())
                                .foregroundColor(Color(red: 0.0, green: 0.48, blue: 0.78))
                            Text("កម្មវិធីនេះមិនកំណត់ចំនួនឧបករណ៍ទេ (iPhone & iPad) ហើយអាចដំណើរការដោយឥតគិតថ្លៃដោយមិនចាំបាច់មាន API Key។")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Section(header: Text("AI Auto-Detect Any Language (Optional)")) {
                        SecureField("Groq API Key (gsk_...)", text: $groqAPIKey)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Text("ប្រើ Groq Whisper (ឥតគិតថ្លៃ) ដើម្បីស្គាល់គ្រប់ភាសាដោយស្វ័យប្រវត្តិ និងកាត់ឃ្លាបានត្រឹមត្រូវបំផុត។")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Section(header: Text("Natural Khmer Translation (Optional)")) {
                        SecureField("Gemini API Key (AIza...)", text: $geminiAPIKey)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Text("ប្រើ Gemini Flash (ឥតគិតថ្លៃ) ដើម្បីបកប្រែភាសាខ្មែរឱ្យសមស្របតាមបរិបទនិយាយ។")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("ការកំណត់ AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("រួចរាល់") {
                        dismiss()
                    }
                    .bold()
                    .foregroundColor(Color(red: 0.0, green: 0.48, blue: 0.78))
                }
            }
        }
    }
}
