import Foundation
import AVFoundation

@MainActor final class WhisperJob {
    static let languages: [(String,String)] = {
        let codes = "en zh de es ru ko fr ja pt tr pl ca nl ar sv it id hi fi vi he uk el ms cs ro da hu ta no th ur hr bg lt la mi ml cy sk te fa lv bn sr az sl kn et mk br eu is hy ne mn bs kk sq sw gl mr pa si km sn yo so af oc ka be tg sd gu am yi lo uz fo ht ps tk nn mt sa lb my bo tl mg as tt haw ln ha ba jw su".split(separator:" ").map(String.init)
        let names = codes.map { code in (code, Locale.current.localizedString(forLanguageCode:code) ?? code) }
        return [("auto","Auto-detect"),("ur","Urdu · اردو"),("ur-Latn","Roman Urdu")] + names.filter { $0.0 != "ur" }.sorted { $0.1 < $1.1 }
    }()
    private var child:Process?
    private var cancelled = false
    func cancel() {
        cancelled = true
        if let child, child.isRunning { child.terminate() }
    }

    private func launch(_ executable:URL,_ arguments:[String],failure:String) async throws {
        guard !cancelled else { throw CancellationError() }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.qualityOfService = .userInitiated
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        child = process
        defer { child = nil }
        let code:Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { task in continuation.resume(returning:task.terminationStatus) }
            do { try process.run() }
            catch { continuation.resume(throwing:error) }
        }
        guard !cancelled else { throw CancellationError() }
        guard code == 0 else { throw VoiceError(failure) }
    }

    // 50 encoder positions per second. Allow two extra seconds around speech
    // and round up to a multiple of 64. Never truncate a longer recording.
    static func context(seconds:Double) -> Int {
        guard seconds > 0, seconds < 28 else { return 0 }
        let padded = max(384,Int(ceil((seconds+2)*50/64))*64)
        return padded < 1500 ? padded : 0
    }

    func run(file:URL,language:String,fast:Bool = true) async throws -> String {
        let activity = ProcessInfo.processInfo.beginActivity(
            options:.userInitiatedAllowingIdleSystemSleep,reason:"Transcribing selected audio")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let fm = FileManager.default
        let tools = Bundle.main.executableURL!.deletingLastPathComponent()
        let model:URL
        if ["--test-whisper","--test-note","--test-urdu"].contains(CommandLine.arguments.dropFirst().first ?? "") {
            model = URL(fileURLWithPath:".build/speech/"+ModelFile.name)
            guard ModelFile.valid(model) else { throw VoiceError("Missing test fixture.") }
        } else { model = try await SpeechModel.shared.file() }
        let folder = fm.temporaryDirectory.appendingPathComponent("ClipShelf-" + UUID().uuidString)
        try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:folder) }
        let audio = folder.appendingPathComponent("input.wav")
        let output = folder.appendingPathComponent("result")
        if ["opus","ogg","oga"].contains(file.pathExtension.lowercased()),
           let binary = ["/opt/homebrew/bin/ffmpeg","/usr/local/bin/ffmpeg"].first(where:fm.isExecutableFile(atPath:)) {
            try await launch(URL(fileURLWithPath:binary),
                ["-nostdin","-v","error","-n","-protocol_whitelist","file","-f","ogg","-i",file.path,"-vn","-ac","1","-ar","16000",audio.path],
                failure:"Couldn’t decode this voice note.")
        } else {
            try await launch(URL(fileURLWithPath:"/usr/bin/afconvert"),
                             ["-f","WAVE","-d","LEI16@16000","-c","1",file.path,audio.path],
                             failure:"Couldn’t convert this audio. Try a WAV, M4A or MP3 file.")
        }
        var tuning = ["-bs","3"]
        if fast {
            let wav = try AVAudioFile(forReading:audio)
            let seconds = Double(wav.length) / wav.processingFormat.sampleRate
            // Greedy search with at most one retry on low-confidence audio.
            tuning = ["-bs","1","-bo","1","-tpi","0.6","-ac",String(Self.context(seconds:seconds))]
        }
        try await launch(tools.appendingPathComponent("whisper-cli"),
                         ["-m",model.path,"-f",audio.path,"-l",language,"-t","4","-ng","-otxt","-of",output.path] + tuning,
                         failure:"Whisper couldn’t transcribe the audio. Try a different recording or Apple Speech.")
        return try String(contentsOf:output.appendingPathExtension("txt"),encoding:.utf8)
            .trimmingCharacters(in:.whitespacesAndNewlines)
    }
}
