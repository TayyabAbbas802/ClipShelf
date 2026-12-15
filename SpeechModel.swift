import SwiftUI
import CryptoKit

enum ModelFile {
    static let name = "ggml-small-q5_1.bin"
    static let remote = URL(string:"https://huggingface.co/ggerganov/whisper.cpp/resolve/main/"+name)!
    static let destination = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("ClipShelf/Models/"+name)
    static func valid(_ url:URL) -> Bool {
        guard (try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) == 190085487,
              let data = try? Data(contentsOf:url,options:.mappedIfSafe) else { return false }
        return SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() == "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb"
    }
    static func install(_ source:URL, at destination:URL) throws {
        guard valid(source) else { throw VoiceError("Model verification failed. Check the connection and retry.") }
        try installVerified(source,at:destination)
    }
    fileprivate static func installVerified(_ source:URL, at destination:URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at:destination.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        if fm.fileExists(atPath:destination.path) { _ = try fm.replaceItemAt(destination,withItemAt:source) }
        else { try fm.moveItem(at:source,to:destination) }
    }
}

@MainActor final class SpeechModel:ObservableObject {
    static let shared = SpeechModel()
    @Published private(set) var installed = FileManager.default.fileExists(atPath:ModelFile.destination.path)
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey:"voiceEnabled") {
        didSet { UserDefaults.standard.set(enabled,forKey:"voiceEnabled") }
    }
    @Published var status = ""
    @Published var progress:Double?
    private var task:URLSessionDownloadTask?
    private var watch:NSKeyValueObservation?
    private var token = UUID()
    private var verified = false
    var ready:Bool { installed && enabled && progress == nil }
    func disable() {
        token = UUID()
        enabled = false
        task?.cancel()
        task = nil
        watch = nil
        progress = nil
        status = ""
    }
    func remove() {
        disable()
        do { try FileManager.default.removeItem(at:ModelFile.destination); installed = false; verified = false }
        catch { status = error.localizedDescription }
    }
    func enable() {
        guard progress == nil else { return }
        status = ""
        if installed && verified { enabled = true; return }
        let id = UUID()
        token = id
        progress = 0
        if installed {
            status = "Checking model…"
            Task {
                let ok = await Task.detached { ModelFile.valid(ModelFile.destination) }.value
                guard token == id else { return }
                progress = nil
                verified = ok
                enabled = ok
                installed = ok
                status = ok ? "" : "Model missing or damaged. Download it again."
            }
            return
        }
        status = "Downloading Whisper…"
        let download = URLSession.shared.downloadTask(with:ModelFile.remote) { url,response,error in
            DispatchQueue.main.async {
                guard self.token == id else { return }
                self.watch = nil
                self.task = nil
                self.status = "Checking model…"
            }
            do {
                if let error { throw error }
                guard let url, (response as? HTTPURLResponse)?.statusCode == 200,
                      response?.url?.scheme == "https" else { throw VoiceError("Download failed. Please try again.") }
                guard ModelFile.valid(url) else { throw VoiceError("Incomplete or invalid download. Please retry.") }
                let staging = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.moveItem(at:url,to:staging)
                DispatchQueue.main.async {
                    defer { try? FileManager.default.removeItem(at:staging) }
                    guard self.token == id else { return }
                    do {
                        try ModelFile.installVerified(staging,at:ModelFile.destination)
                        self.installed = true
                        self.verified = true
                        self.enabled = true
                        self.status = ""
                    } catch { self.status = error.localizedDescription }
                    self.progress = nil
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.token == id else { return }
                    self.status = error.localizedDescription
                    self.progress = nil
                }
            }
        }
        task = download
        watch = download.progress.observe(\.completedUnitCount,options:[.new]) { p,_ in
            let value = min(1,Double(p.completedUnitCount)/190085487)
            DispatchQueue.main.async { if self.token == id && self.task != nil && value - (self.progress ?? 0) >= 0.005 { self.progress = value } }
        }
        download.resume()
    }
    func file() async throws -> URL {
        guard ready else { throw VoiceError("Enable voice transcription in Settings.") }
        if !verified {
            let id = token
            let ok = await Task.detached { ModelFile.valid(ModelFile.destination) }.value
            guard token == id else { throw CancellationError() }
            guard ok else {
                installed = false
                disable()
                status = "Whisper needs to be downloaded again."
                throw VoiceError(status)
            }
            verified = true
        }
        return ModelFile.destination
    }
}

struct SpeechOptions:View {
    @ObservedObject var model = SpeechModel.shared
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Label("Voice transcription",systemImage:"waveform").font(.headline)
            Text(model.installed ? "Whisper Small is stored on this Mac. Disabling keeps the model for later." : "Enable to download Whisper Small once (190 MB). Transcription runs on this Mac. Copying voice notes works without it.")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if let progress = model.progress {
                HStack {
                    ProgressView(value:progress)
                    Text(progress,format:.percent).monospacedDigit()
                    Button("Cancel") { model.disable() }
                }
            } else {
                HStack {
                    if model.ready { Button("Disable Transcription") { model.disable() } }
                    else { Button(model.installed ? "Enable Transcription" : "Enable & Download Whisper") { model.enable() }.buttonStyle(.borderedProminent) }
                    if model.installed { Button("Remove Model",role:.destructive) { model.remove() } }
                }
            }
            if !model.status.isEmpty { Text(model.status).font(.callout).foregroundStyle(.secondary) }
        }
    }
}
struct VoiceGate:View {
    let source:VoiceSource
    @ObservedObject var model = SpeechModel.shared
    @Environment(\.dismiss) var dismiss
    var body:some View {
        if model.ready { VoiceView(source:source) }
        else {
            VStack(alignment:.leading,spacing:20) {
                SpeechOptions()
                HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
            }.padding(24).frame(width:440)
        }
    }
}
