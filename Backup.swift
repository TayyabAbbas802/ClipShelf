import SwiftUI
import CryptoKit
import CommonCrypto

struct BackupEntry:Codable {
    var clip:Clip
    let payload:Data
}
enum Archive {
    private static func key(_ pass:String,_ salt:Data) throws -> SymmetricKey {
        var bytes = [UInt8](repeating:0,count:32)
        let status = pass.withCString { str in
            salt.withUnsafeBytes { raw in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),str,pass.utf8.count,raw.bindMemory(to:UInt8.self).baseAddress,salt.count,CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),600000,&bytes,32)
            }
        }
        guard status == kCCSuccess else { throw VoiceError("Couldn't derive encryption key.") }
        return SymmetricKey(data:bytes)
    }
    static func encrypt(_ entries:[BackupEntry],pass:String) throws -> Data {
        let salt = Data((0..<16).map{ _ in UInt8.random(in:0...255) })
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let box = try AES.GCM.seal(encoder.encode(entries),using:key(pass,salt))
        return Data("CS01".utf8) + salt + box.combined!
    }
    static func decrypt(_ data:Data,pass:String) throws -> [BackupEntry] {
        guard data.count > 48, data.starts(with:Data("CS01".utf8)) else { throw VoiceError("Select a ClipShelf backup.") }
        let box = try AES.GCM.SealedBox(combined:data.dropFirst(20))
        let plain = try AES.GCM.open(box,using:key(pass,data.subdata(in:4..<20)))
        return try PropertyListDecoder().decode([BackupEntry].self,from:plain)
    }
}

struct BackupView:View {
    @ObservedObject var history:History
    @State private var pass = ""
    @State private var message = ""
    @State private var busy = false
    @State private var pinsOnly = true
    private func run(importing:Bool) {
        let url:URL
        if importing {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let path = panel.url else { return }
            url = path
        } else {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "ClipShelf.clipshelf"
            guard panel.runModal() == .OK, let path = panel.url else { return }
            url = path
        }
        let secret = pass
        pass = ""
        busy = true
        message = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                if importing {
                    let entries = try await Task.detached { try Archive.decrypt(Data(contentsOf:url),pass:secret) }.value
                    let count = try history.merge(entries)
                    message = "Restored \(count) new clips."
                } else {
                    let entries = try history.entries(pinsOnly:pinsOnly)
                    try await Task.detached { try Archive.encrypt(entries,pass:secret).write(to:url,options:.atomic) }.value
                    message = "Saved \(entries.count) clips."
                }
            } catch { message = importing ? "Restore failed. Check the password and file." : error.localizedDescription }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Encrypted backup").font(.headline)
            Text("Includes images and file references. Keep your password safe. It can’t be recovered. Restore merges new clips and respects your current limits.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Toggle("Export pinned clips only",isOn:$pinsOnly)
            SecureField("Backup password • 10 or more characters",text:$pass)
            HStack {
                Button("Export…") { run(importing:false) }
                Button("Restore…") { run(importing:true) }
                if busy { ProgressView().controlSize(.small) }
            }.disabled(pass.count < 10 || busy)
            Text(message).font(.callout)
        }
    }
}
