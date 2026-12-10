# KhmerDub AI (iOS)

កម្មវិធី iOS សម្រាប់បកប្រែសំឡេងពីវីដេអូគ្រប់ភាសា និងបញ្ចូលសំឡេងខ្មែរ (Khmer AI Voice Dubbing) ដោយស្វ័យប្រវត្តិ។

## មុខងារសំខាន់ៗ
- **ជ្រើសរើសវីដេអូ**: ពី Photos Library ឬ Files (`.mp4`, `.mov`)។
- **ស្គាល់សំឡេងគ្រប់ភាសា**:
  - **Free Mode (មិនបាច់ប្រើ API Key)**: ប្រើ Apple `SFSpeechRecognizer` + Google Translate ឥតគិតថ្លៃ។
  - **AI Pro Mode (ស្រេចចិត្ត)**: ប្រើ Groq Whisper (`whisper-large-v3-turbo`) ដើម្បីស្គាល់គ្រប់ភាសាដោយស្វ័យប្រវត្តិ + Gemini Flash សម្រាប់បកប្រែភាសាខ្មែរធម្មជាតិ។
- **បង្កើតសំឡេងខ្មែរ (Khmer TTS)** និងកែសម្រួលអត្ថបទខ្មែរមុននឹងបញ្ចូលទៅក្នុងវីដេអូ។
- **លាយសំឡេង និង Export MP4**: អាចបិទ ឬបន្ថយសំឡេងដើមវីដេអូ (Audio Ducking) និងរក្សាទុកចូល Photos។

## របៀប Build `.ipa` លើ GitHub Actions
1. បង្កើត Repository ថ្មីនៅលើ GitHub ហើយ Upload ឯកសារទាំងអស់ក្នុង Folder នេះចូល។
2. ចូលទៅកាន់ផ្ទាំង **Actions** -> ជ្រើសរើស **Build Unsigned IPA** -> ចុច **Run workflow** (ឬ Push កូដទៅ branch `main`)។
3. រង់ចាំប្រមាណ ២–៤ នាទី រួចទាញយក Artifact ឈ្មោះ `KhmerDub-unsigned-ipa` (`KhmerDub-unsigned.ipa`) យកទៅ Sign ដោយ ESign នៅលើ iPhone របស់អ្នក។
