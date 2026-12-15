import SwiftUI
import Speech
import AVFoundation
import UniformTypeIdentifiers

struct VoiceSource: Identifiable {
    let id = UUID()
    let file: URL?
    static func accepts(_ url:URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return url.isFileURL && (UTType(filenameExtension:ext)?.conforms(to:.audio) == true ||
            ["opus","ogg","oga","m4a","wav","mp3","flac","aac","aiff","caf"].contains(ext))
    }
}

@MainActor final class VoiceSession: ObservableObject {
    @Published var file:URL? {
        didSet { if oldValue != file { online = false } }
    }
    @Published var recording = false
    @Published var working = false
    @Published var fast = !UserDefaults.standard.bool(forKey:"whisperDetailed") {
        didSet { UserDefaults.standard.set(!fast,forKey:"whisperDetailed") }
    }
    @Published var jobStart = Date()
    @Published var message = ""
    @Published var text = ""
    @Published private(set) var hasUrdu = false
    @Published private(set) var roman = false
    private var originalDraft = ""
    private var romanDraft = ""
    private var convertedSource = ""

    func resetDrafts() {
        hasUrdu = false
        roman = false
        originalDraft = ""
        romanDraft = ""
        convertedSource = ""
        text = ""
    }
    func receiveWhisper(_ transcript:String, language:String) {
        resetDrafts()
        text = transcript
        hasUrdu = language == "ur" || language == "ur-Latn"
        if hasUrdu && !transcript.isEmpty {
            if transcript.unicodeScalars.contains(where:{ (0x0900...0x097f).contains($0.value) }) {
                message = "Whisper returned Hindi script. Try again with Fast mode off."
            } else if language == "ur-Latn" { changeScript(true) }
        }
    }
    func changeScript(_ toRoman: Bool) {
        guard hasUrdu, roman != toRoman else { return }
        if toRoman {
            originalDraft = text
            if convertedSource != text {
                romanDraft = RomanUrdu.convert(text)
                convertedSource = text
            }
            text = romanDraft
        } else {
            romanDraft = text
            text = originalDraft
        }
        roman = toRoman
    }
    @Published var useWhisper = !UserDefaults.standard.bool(forKey:"useAppleSpeech") {
        didSet {
            UserDefaults.standard.set(!useWhisper,forKey:"useAppleSpeech")
            online = false
            message = ""
        }
    }
    @Published var whisperLanguage = UserDefaults.standard.string(forKey:"whisperLanguage") ?? "auto" {
        didSet { UserDefaults.standard.set(whisperLanguage,forKey:"whisperLanguage") }
    }
    private var whisperJob:WhisperJob?
    @Published var language = "en-US"
    @Published var online = false
    @Published var started = Date()
    @Published var local = false
    private var recognizer:SFSpeechRecognizer?
    private var recognition:SFSpeechRecognitionTask?
    private var generation = UUID()
    private var stopCapture:(() -> Bool)?
    private var limit:Timer?
    private var recordingURL:URL?
    var isCapture:Bool { recordingURL != nil }
    private var player:AVAudioPlayer?
    @Published var playing = false
    private var playbackEnd:Timer?

    init(file:URL?) {
        self.file = file
        updateLanguage()
    }
    func updateLanguage() {
        online = false
        recognizer = SFSpeechRecognizer(locale:Locale(identifier:language))
        local = recognizer?.supportsOnDeviceRecognition == true
    }
    func play() {
        stopPlaying()
        guard let file else { return }
        do {
            let player = try AVAudioPlayer(contentsOf:file)
            guard player.play() else { throw VoiceError("Playback unavailable.") }
            self.player = player
            playing = true
            playbackEnd = Timer.scheduledTimer(withTimeInterval:player.duration,repeats:false) { [weak self] _ in
                Task { @MainActor in self?.stopPlaying() }
            }
        } catch { message = "macOS couldn’t play this file. Try capturing playback from WhatsApp." }
    }
    func stopPlaying() {
        playbackEnd?.invalidate()
        player?.stop()
        player = nil
        playing = false
    }
    func start() {
        guard #available(macOS 14.2, *) else {
            message = "WhatsApp playback capture needs macOS 14.2 or later. Choose an audio file instead."
            return
        }
        guard !recording, !working else { return }
        stopPlaying()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        let source = WhatsAppAudio()
        do {
            try source.start(url:url)
            stopCapture = { source.stop() }
            recordingURL = url
            message = ""
            started = Date()
            recording = true
            NotificationCenter.default.post(name:.voiceRecording,object:true)
            limit = Timer.scheduledTimer(withTimeInterval:600,repeats:false) { [weak self] _ in
                Task { @MainActor in self?.finish() }
            }
        } catch {
            source.stop()
            try? FileManager.default.removeItem(at:url)
            message = error.localizedDescription
        }
    }
    func finish() {
        guard recording else { return }
        let success = stopCapture?() == true
        stopCapture = nil
        recording = false
        limit?.invalidate()
        NotificationCenter.default.post(name:.voiceRecording,object:false)
        guard success, let url = recordingURL, Self.hasSound(url) else {
            message = "No usable WhatsApp audio. Check System Audio Recording permission, then start capture before playing the note."
            discard()
            return
        }
        file = url
        resetDrafts()
        message = "Recording ready. Listen before transcribing or copying."
    }
    static func hasSound(_ url:URL) -> Bool {
        guard let input = try? AVAudioFile(forReading:url), input.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:8192) else { return false }
        while input.framePosition < input.length {
            do { try input.read(into:buffer) } catch { return false }
            guard buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] else { return false }
            if UnsafeBufferPointer(start:samples,count:Int(buffer.frameLength)).contains(where:{ abs($0) > 0.001 }) { return true }
        }
        return false
    }
    func discard() {
        stopPlaying()
        if let recordingURL {
            try? FileManager.default.removeItem(at:recordingURL)
            if file == recordingURL { file = nil }
            self.recordingURL = nil
        }
    }
    func close() {
        cancel()
        limit?.invalidate()
        _ = stopCapture?()
        stopCapture = nil
        if recording { NotificationCenter.default.post(name:.voiceRecording,object:false) }
        recording = false
        discard()
    }
    func cancel() {
        generation = UUID()
        whisperJob?.cancel()
        whisperJob = nil
        recognition?.cancel()
        recognition = nil
        working = false
    }
    func transcribe() {
        guard let file, !working, !recording, useWhisper || local || online else { return }
        guard FileManager.default.isReadableFile(atPath:file.path) else {
            message = "The audio file moved or is unavailable. Choose it again."
            return
        }
        guard useWhisper || (try? AVAudioFile(forReading:file)) != nil else {
            message = "macOS can’t decode this file. Try WAV, M4A or MP3, or capture the voice note as it plays in WhatsApp."
            return
        }
        stopPlaying()
        jobStart = Date()
        working = true
        resetDrafts()
        message = ""
        let token = UUID()
        generation = token
        if useWhisper {
            let job = WhisperJob()
            whisperJob = job
            let lang = whisperLanguage
            let quick = fast
            Task { [weak self] in
                do {
                    let result = try await job.run(file:file,language:lang == "ur-Latn" ? "ur" : lang,fast:quick)
                    guard let self, self.generation == token else { return }
                    self.receiveWhisper(result,language:lang)
                    if result.isEmpty { self.message = "No speech detected." }
                } catch {
                    guard let self, self.generation == token else { return }
                    self.message = error.localizedDescription
                }
                self?.working = false
                self?.whisperJob = nil
            }
            return
        }
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                guard status == .authorized else {
                    self.working = false
                    self.message = "Allow ClipShelf in System Settings → Privacy & Security → Speech Recognition."
                    return
                }
                self.beginRecognition(file,token:token)
            }
        }
    }
    private func beginRecognition(_ url:URL,token:UUID) {
        guard let recognizer, recognizer.isAvailable, local || online else {
            working = false
            message = "Apple Speech is unavailable for this language. Try another language."
            return
        }
        let request = SFSpeechURLRecognitionRequest(url:url)
        request.requiresOnDeviceRecognition = local
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        recognition = recognizer.recognitionTask(with:request) { [weak self] result,error in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                if let result { self.text = result.bestTranscription.formattedString }
                if result?.isFinal == true || error != nil {
                    self.generation = UUID()
                    self.working = false
                    self.recognition = nil
                    if let error { self.message = error.localizedDescription }
                    else if self.text.isEmpty { self.message = "No speech detected." }
                }
            }
        }
    }
    func copyAudio() {
        guard let file else { return }
        var target = file
        if file == recordingURL {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "WhatsApp Voice Note " + Date().formatted(.iso8601).replacingOccurrences(of:":",with:"-") + ".wav"
            panel.allowedContentTypes = [.wav]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do { try Data(contentsOf:file).write(to:url,options:.atomic); target = url }
            catch { message = error.localizedDescription; return }
        }
        let board = NSPasteboard.general
        board.clearContents()
        message = board.writeObjects([target as NSURL]) ? "Audio file copied." : "Couldn’t copy the audio file."
    }
}

extension Notification.Name {
    static let voiceRecording = Notification.Name("ClipShelf.recording")
}

struct VoiceView: View {
    @StateObject private var session:VoiceSession
    @Environment(\.dismiss) private var dismiss
    private static let languages = SFSpeechRecognizer.supportedLocales().map {
        ($0.identifier,Locale.current.localizedString(forIdentifier:$0.identifier) ?? $0.identifier)
    }.sorted { $0.1 < $1.1 }
    init(source:VoiceSource) {
        _session = StateObject(wrappedValue:VoiceSession(file:source.file))
    }
    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        session.discard()
        session.file = url
        session.resetDrafts()
        session.message = ""
    }
    private var capture:some View {
        VStack(spacing:16) {
            if session.recording {
                Image(systemName:"record.circle.fill").font(.system(size:36)).foregroundStyle(.red)
                Text("Recording WhatsApp audio").font(.title2.bold())
                Text(session.started,style:.timer).font(.title.monospacedDigit())
                Text("Play the voice note in WhatsApp, then return here to stop.").foregroundStyle(.secondary)
                Button("Stop Capture") { session.finish() }.buttonStyle(.borderedProminent)
            } else {
                Image(systemName:"waveform.circle.fill").font(.system(size:48)).foregroundStyle(Color.accentColor)
                Text("WhatsApp Voice Note").font(.title2.bold())
                Text("Open WhatsApp on this Mac. Start capture here, then play the voice note. Stop when the message ends.")
                    .frame(maxWidth:390).multilineTextAlignment(.center)
                Text("You can also drop an audio file here.").foregroundStyle(.secondary)
                Button("Start WhatsApp Capture") { session.start() }.buttonStyle(.borderedProminent)
                Text("Captures all sounds from the WhatsApp desktop app for up to 10 minutes. The microphone stays off.")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth:380).multilineTextAlignment(.center)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private func editor(_ file:URL) -> some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Button { session.playing ? session.stopPlaying() : session.play() } label: {
                    Image(systemName:session.playing ? "stop.circle" : "play.circle").font(.title2)
                }.buttonStyle(.borderless).disabled(session.working)
                Text(session.isCapture ? "WhatsApp Voice Note" : file.lastPathComponent)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(session.isCapture ? "Save & Copy Audio…" : "Copy Audio") { session.copyAudio() }
            }
            Picker("Engine",selection:$session.useWhisper) {
                Text("Whisper Small Q5").tag(true)
                Text("Apple Speech").tag(false)
            }.pickerStyle(.segmented).disabled(session.working)
            HStack {
                if session.useWhisper {
                    Picker("Language",selection:$session.whisperLanguage) {
                        ForEach(WhisperJob.languages,id:\.0) { lang in Text(lang.1).tag(lang.0) }
                    }.frame(maxWidth:325).disabled(session.working)
                } else {
                    Picker("Language",selection:$session.language) {
                        ForEach(Self.languages,id:\.0) { lang in Text(lang.1).tag(lang.0) }
                    }.frame(maxWidth:325).disabled(session.working)
                     .onChange(of:session.language) { _ in session.updateLanguage() }
                }
                Spacer()
                if session.working {
                    Text(session.jobStart,style:.timer).monospacedDigit()
                    ProgressView().controlSize(.small)
                    Button("Cancel") { session.cancel() }
                } else {
                    Button("Transcribe") { session.transcribe() }.buttonStyle(.borderedProminent)
                        .disabled(!session.useWhisper && !session.local && !session.online)
                }
            }
            if session.useWhisper || session.local {
                HStack {
                    Label("On-device recognition",systemImage:"lock.fill").foregroundStyle(.secondary).font(.callout)
                    Spacer()
                    if session.useWhisper {
                        Toggle("Fast mode",isOn:$session.fast).disabled(session.working)
                            .help("Uses fewer decoding attempts. Turn off for a more thorough transcription.")
                    }
                }
            } else {
                Toggle("Allow sending this audio to Apple for this language",isOn:$session.online)
                    .disabled(session.working)
            }
            if session.hasUrdu && !session.text.isEmpty {
                HStack {
                    Picker("Script",selection:Binding(get:{session.roman},set:{session.changeScript($0)})) {
                        Text("اردو").tag(false)
                        Text("Roman Urdu").tag(true)
                    }.pickerStyle(.segmented).fixedSize()
                    Spacer()
                    if session.roman { Text("Check names and spelling").font(.caption).foregroundStyle(.secondary) }
                }
            }
            TextEditor(text:$session.text).font(.system(size:14)).padding(8)
                .background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:8))
                .disabled(session.working)
            HStack {
                Button("New WhatsApp Capture") {
                    session.discard(); session.file = nil; session.resetDrafts(); session.message = ""
                }.disabled(session.working)
                Spacer()
                Button("Copy Transcript") {
                    NSPasteboard.general.clearContents()
                    if NSPasteboard.general.setString(session.text,forType:.string) { session.message = "Transcript copied." }
                }.disabled(session.text.isEmpty)
            }
        }.padding(18)
    }
    var body:some View {
        VStack(spacing:0) {
            HStack {
                Label("Transcribe Audio",systemImage:"waveform").font(.headline)
                Spacer()
                Button("Choose File…",action:choose).disabled(session.recording || session.working)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).disabled(session.recording)
            }.padding(16)
            Divider()
            if let file = session.file { editor(file) } else { capture }
            if !session.message.isEmpty {
                Text(session.message).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    .padding(.horizontal).padding(.bottom,12)
            }
        }.frame(width:590,height:450).background(Color(nsColor:.windowBackgroundColor))
        .dropDestination(for:URL.self) { urls,_ in
            guard !session.recording, !session.working, session.file == nil,
                  let url = urls.first(where:VoiceSource.accepts) else { return false }
            session.file = url
            session.message = ""
            return true
        }
        .interactiveDismissDisabled(session.recording)
        .onDisappear { session.close() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in session.close() }
    }
}
