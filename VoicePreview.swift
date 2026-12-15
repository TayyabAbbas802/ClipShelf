import SwiftUI
import AVFoundation

func voiceTime(_ seconds:Int) -> String {
    String(format:"%d:%02d",seconds/60,seconds%60)
}

// Keep only peak levels for visible rows. Opus playback is decoded into
// memory for a single player, never exported to Downloads or history.
enum VoicePreview {
    static func available(_ file:URL) -> Bool {
        guard file.isFileURL, VoiceSource.accepts(file),
              let info = try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink == false, (info.fileSize ?? 0) > 0 else { return false }
        return FileManager.default.isReadableFile(atPath:file.path)
    }
    static func isOgg(_ url:URL) -> Bool {
        ["ogg","opus","oga"].contains(url.pathExtension.lowercased())
    }
    private static func decode(_ url:URL,consume:(Data)throws->Void) throws {
        guard let binary = ["/opt/homebrew/bin/ffmpeg","/usr/local/bin/ffmpeg"].first(where:FileManager.default.isExecutableFile(atPath:)) else {
            throw VoiceError("Opus playback needs FFmpeg.")
        }
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath:binary)
        task.arguments = ["-nostdin","-v","error","-protocol_whitelist","file","-f","ogg","-i",url.path,"-vn","-ac","1","-ar","16000","-f","s16le","pipe:1"]
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.standardOutput = pipe
        try task.run()
        defer {
            try? pipe.fileHandleForReading.close()
            if task.isRunning { task.terminate() }
        }
        while let chunk = try pipe.fileHandleForReading.read(upToCount:32768), !chunk.isEmpty {
            try Task.checkCancellation()
            try consume(chunk)
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw VoiceError("Couldn’t decode this voice note.") }
    }
    static func player(_ url:URL) throws -> AVAudioPlayer {
        guard available(url) else { throw VoiceError("Original audio unavailable.") }
        if !isOgg(url) { return try AVAudioPlayer(contentsOf:url) }
        var wav = Data(count:44)
        try decode(url) { data in
            guard wav.count + data.count <= 96_000_044 else { throw VoiceError("Voice note too long for inline playback.") }
            wav.append(data)
        }
        guard wav.count > 44 else { throw VoiceError("Empty voice note.") }
        let header:[UInt32] = [0x46464952,UInt32(wav.count-8),0x45564157,0x20746d66,16,0x00010001,16000,32000,0x00100002,0x61746164,UInt32(wav.count-44)]
        header.withUnsafeBytes { wav.replaceSubrange(0..<44,with:$0) }
        return try AVAudioPlayer(data:wav)
    }
    static func peaks(_ url:URL) throws -> [CGFloat] {
        guard available(url) else { throw VoiceError("Original audio unavailable.") }
        var values = [Float]()
        if isOgg(url) {
            var odd:UInt8?
            try decode(url) { bytes in
                var data = bytes
                if let byte = odd { data.insert(byte,at:data.startIndex) }
                odd = data.count.isMultiple(of:2) ? nil : data.removeLast()
                data.withUnsafeBytes { raw in
                    for start in stride(from:0,to:raw.count,by:320) {
                        var peak:Float = 0
                        for i in stride(from:start,to:min(start+320,raw.count),by:2) {
                            peak = max(peak,abs(Float(raw.loadUnaligned(fromByteOffset:i,as:Int16.self))))
                        }
                        values.append(peak)
                    }
                }
            }
        } else {
            let file = try AVAudioFile(forReading:url)
            let capacity = AVAudioFrameCount(max(1,file.processingFormat.sampleRate/100))
            guard let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:capacity),
                  let channel = buffer.floatChannelData?[0] else { throw VoiceError("No waveform available.") }
            while file.framePosition < file.length {
                try Task.checkCancellation()
                try file.read(into:buffer)
                if buffer.frameLength == 0 { break }
                var peak:Float = 0
                for i in 0..<Int(buffer.frameLength) { peak = max(peak,abs(channel[i])) }
                values.append(peak)
            }
        }
        guard !values.isEmpty else { throw VoiceError("Empty audio.") }
        let maximum = max(values.max() ?? 0,0.0001)
        return (0..<120).map { i in
            let a = i*values.count/120
            let b = max(a+1,(i+1)*values.count/120)
            return CGFloat(sqrt((values[a..<b].max() ?? 0)/maximum))
        }
    }
}

@MainActor final class NotePlayer:ObservableObject {
    static let shared = NotePlayer()
    @Published var file:URL?
    @Published var playing = false
    @Published var loading = false
    @Published var progress = 0.0
    @Published var problem:String?
    private var player:AVAudioPlayer?
    private var timer:Timer?
    private var job:Task<AVAudioPlayer,Error>?
    func stop() {
        timer?.invalidate()
        timer = nil
        job?.cancel()
        job = nil
        player?.stop()
        player = nil
        file = nil
        playing = false
        loading = false
        progress = 0
        problem = nil
    }
    func toggle(_ url:URL) {
        if file == url, let player {
            if playing { player.pause(); playing = false; timer?.invalidate() }
            else { resume(player) }
            return
        }
        stop()
        file = url
        loading = true
        let next = Task.detached(priority:.userInitiated) { try VoicePreview.player(url) }
        job = next
        Task {
            let result = await next.result
            guard !next.isCancelled, file == url else { return }
            job = nil
            loading = false
            switch result {
            case .success(let audio): player = audio; resume(audio)
            case .failure(let error): problem = error.localizedDescription
            }
        }
    }
    private func resume(_ audio:AVAudioPlayer) {
        guard audio.play() else { problem = "Playback unavailable."; return }
        playing = true
        timer = Timer.scheduledTimer(withTimeInterval:0.1,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let audio = self.player else { return }
                if !audio.isPlaying { self.stop(); return }
                self.progress = audio.currentTime/max(0.01,audio.duration)
            }
        }
    }
}

struct VoiceNoteRow:View {
    let file:URL
    let seconds:Int
    let pinned:Bool
    let pin:()->Void
    let transcribe:()->Void
    @ObservedObject private var player = NotePlayer.shared
    @State private var levels:[CGFloat] = []
    @State private var missing = false
    @State private var unavailable = false
    private var current:Bool { player.file == file }
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:9) {
                Button { player.toggle(file) } label: {
                    Image(systemName:current && player.playing ? "pause.fill" : "play.fill")
                        .font(.system(size:12,weight:.bold)).foregroundStyle(Color.accentColor)
                        .frame(width:30,height:30).background(Color.accentColor.opacity(0.14),in:Circle())
                }.buttonStyle(.plain).disabled(missing || (current && player.loading))
                    .accessibilityLabel(current && player.playing ? "Pause voice note" : "Play voice note")
                if missing { Text("Original unavailable").font(.callout).foregroundStyle(.secondary) }
                else if unavailable { Text("Voice Note").font(.callout).foregroundStyle(.secondary) }
                else {
                    let fraction = current ? player.progress : 0
                    Canvas { context, size in
                        let count = max(1,Int(size.width/5))
                        for i in 0..<count {
                            let value = levels.isEmpty ? 0 : levels[i*levels.count/count]
                            let h = max(3,size.height*value)
                            let rect = CGRect(x:CGFloat(i)*5,y:(size.height-h)/2,width:3,height:h)
                            context.fill(Path(roundedRect:rect,cornerRadius:1.5),with:.color(Double(i)/Double(count)<fraction ? .accentColor : .secondary.opacity(0.55)))
                        }
                    }.frame(height:26).accessibilityHidden(true)
                }
                Text(voiceTime(current && player.progress > 0 ? Int(player.progress * Double(seconds)) : seconds))
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            }
            HStack(spacing:9) {
                Button {
                    if current { player.stop() }
                    transcribe()
                } label: { Label("Transcribe",systemImage:"waveform") }.disabled(missing)
                Button(action:pin) { Image(systemName:pinned ? "pin.fill" : "pin") }
                    .help(pinned ? "Unpin" : "Pin").accessibilityLabel(pinned ? "Unpin" : "Pin")
            }.controlSize(.small)
            if current, let problem = player.problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
        }
        .task(id:file) {
            missing = !VoicePreview.available(file)
            guard !missing else { return }
            let worker = Task.detached(priority:.utility) { try VoicePreview.peaks(file) }
            let result = await withTaskCancellationHandler(operation:{ await worker.result },onCancel:{ worker.cancel() })
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let peaks): levels = peaks
            case .failure: unavailable = true
            }
        }
        .onDisappear { if current { player.stop() } }
    }
}
