import AppKit

enum VoiceClipboard {
    static let marker = NSPasteboard.PasteboardType("local.clipshelf.whatsapp-audio")
    @MainActor static func copy(_ url:URL, to board:NSPasteboard = .general) throws {
        guard VoiceSource.accepts(url), FileManager.default.isReadableFile(atPath:url.path),
              let properties = try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey]),
              properties.isRegularFile == true, properties.isSymbolicLink == false, (properties.fileSize ?? 0) > 0
        else { throw VoiceError("Voice note unavailable. Load it in WhatsApp and try again.") }
        let item = NSPasteboardItem()
        guard item.setString(url.absoluteString, forType:.fileURL),
              item.setString("1",forType:marker) else { throw VoiceError("Couldn’t prepare this voice note.") }
        board.clearContents()
        guard board.writeObjects([item]) else { throw VoiceError("Couldn’t copy this voice note.") }
    }
}

