import AppKit
import SQLite3

@MainActor func testFeatures() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at:dir,withIntermediateDirectories:false)
    defer { try? fm.removeItem(at:dir) }
    let path = dir.appendingPathComponent("test.sqlite").path
    let h = History(path:path)
    let b = NSPasteboard.withUniqueName()
    defer { b.releaseGlobally() }
    try testLocalVoiceNotes(dir,board:b)
    func put(_ value:String,_ source:String = "Notes") {
        b.clearContents()
        b.setString(value,forType:.string)
        h.capture(b,source:source)
    }
    h.exclude("Bank")
    put("example","Bank")
    put("123456")
    put("api_key=sample")
    precondition(h.items.isEmpty)
    put("Hello")
    put("World")
    h.collect(h.items[1],"Project")
    h.enqueue(h.items[1])
    h.enqueue(h.items[0])
    precondition(h.queued.map(\.text) == ["Hello","World"])
    h.queue.reverse()
    precondition(h.queued.map(\.text) == ["World","Hello"])
    h.remove(h.items[0])
    precondition(h.queue.count == 1 && h.deleted.count == 1)
    h.recover(h.deleted[0])
    precondition(h.items.count == 2 && h.deleted.isEmpty)
    let reopened = History(path:path)
    precondition(reopened.prefs.excluded.contains("Bank") && reopened.collections == ["Project"])
    let encrypted = try Archive.encrypt(h.entries(pinsOnly:false),pass:"test secure password")
    let wrong = try? Archive.decrypt(encrypted,pass:"wrong password")
    precondition(wrong == nil)
    let entries = try Archive.decrypt(encrypted,pass:"test secure password")
    h.clear()
    let restored = try h.merge(entries)
    let duplicate = try h.merge(entries)
    precondition(restored == 1 && duplicate == 0 && h.items.count == 2)
    h.prefs.limit = 1
    put("new")
    precondition(h.items.count == 2 && h.items.contains(where:{$0.pinned}))
    h.pause(5)
    put("skipped")
    precondition(h.items[0].text == "new")
    h.pause(0)
    let clean = try TextTool.clean.apply("https://example.com/?x=1&utm_campaign=a")
    precondition(clean == "https://example.com/?x=1")
    let plain = try TextTool.decode.apply(TextTool.encode.apply("کیسے"))
    precondition(plain == "کیسے")
    print("Exclusions, privacy, collection, queue, undo, encrypted merge, limits and text tools passed")
    let invalid = dir.appendingPathComponent("bad")
    let target = dir.appendingPathComponent("Models/test")
    try Data("invalid".utf8).write(to:invalid)
    do { try ModelFile.install(invalid,at:target); fatalError("Accepted invalid model") } catch {}
    precondition(!fm.fileExists(atPath:target.path))
    let fixture = URL(fileURLWithPath:".build/speech/"+ModelFile.name)
    if fm.fileExists(atPath:fixture.path) {
        let local = dir.appendingPathComponent("download")
        try fm.copyItem(at:fixture,to:local)
        try ModelFile.install(local,at:target)
        do { try ModelFile.install(invalid,at:target); fatalError("Accepted invalid replacement") } catch {}
        precondition(ModelFile.valid(target))
        print("Temporary model install and corrupted replacement rejection passed")
    }
    precondition(Bundle.main.url(forResource:"ggml-small-q5_1",withExtension:"bin") == nil)
    let picture = NSImage(size:NSSize(width:640,height:100))
    picture.lockFocus()
    NSColor.white.setFill()
    NSRect(x:0,y:0,width:640,height:100).fill()
    ("TEST MAC CLIP 2026" as NSString).draw(at:NSPoint(x:30,y:25),withAttributes:[.font:NSFont.systemFont(ofSize:40),.foregroundColor:NSColor.black])
    picture.unlockFocus()
    let scanned = ImageIndex.read(picture.tiffRepresentation!)
    precondition(scanned.contains("2026"))
    let png = NSBitmapImageRep(data:picture.tiffRepresentation!)!.representation(using:.png,properties:[:])!
    try testScreenshots(dir,png:png,board:b)
    print("Screenshot OCR and lean bundle passed")
}

func testSequence() {
    let path = NSTemporaryDirectory()+UUID().uuidString
    defer { try? FileManager.default.removeItem(atPath:path) }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let h = History(path:path)
    for text in ["One","Two","Three"] {
        board.clearContents()
        board.setString(text,forType:.string)
        h.capture(board,source:"Notes")
        h.enqueue(h.items[0])
    }
    precondition(h.saveSequence("Form"))
    h.queue.reverse()
    precondition(h.saveSequence("Reverse"))
    let saved = History(path:path)
    saved.loadSequence("Form")
    precondition(saved.queued.map(\.text) == ["One","Two","Three"])
    precondition(saved.editText(saved.queued[1],"Updated") == nil)
    precondition(saved.editText(saved.queued[1],"123456") != nil)
    saved.remove(saved.queued[0])
    saved.undoDeletion()
    saved.loadSequence("Form")
    precondition(saved.queued.map(\.text) == ["One","Updated","Three"])
    board.clearContents()
    board.setString("Two",forType:.string)
    saved.capture(board,source:"Notes")
    for text in ["One","Updated","Three"] {
        precondition(saved.advance(board,clearAfter:0.05))
        precondition(board.string(forType:.string) == text)
    }
    precondition(saved.queue.isEmpty && !saved.advance(board))
    RunLoop.main.run(until:Date().addingTimeInterval(0.12))
    precondition(board.string(forType:.string) == nil)
    saved.loadSequence("Reverse")
    precondition(saved.queued.map(\.text) == ["Three","Updated","One"])
    saved.queue.removeLast()
    precondition(saved.saveSequence("Reverse"))
    while !saved.queue.isEmpty { precondition(saved.advance(board,clearAfter:0.05)) }
    board.clearContents()
    board.setString("Fresh copy",forType:.string)
    RunLoop.main.run(until:Date().addingTimeInterval(0.12))
    precondition(board.string(forType:.string) == "Fresh copy")
    let again = History(path:path)
    precondition(again.ordered("Reverse").map(\.text) == ["Three","Updated"])
    precondition(again.saveSequence("Reverse",remove:true))
    precondition(again.ordered("Form").count == 3 && again.sequences == ["Form"])
    print("Saved order, reload, edit, deletion undo, queue advancement and conditional clipboard clearing passed")
}

@MainActor private func testLocalVoiceNotes(_ root:URL,board:NSPasteboard) throws {
    let folder = root.appendingPathComponent("Message/Media")
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    let file = folder.appendingPathComponent("sample.opus")
    try Data("OggS".utf8).write(to:file)
    var db:OpaquePointer?
    precondition(sqlite3_open(root.appendingPathComponent("ChatStorage.sqlite").path,&db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    let fixture = """
    PRAGMA journal_mode=WAL;
    CREATE TABLE ZWAMESSAGE(Z_PK INTEGER,ZMESSAGEDATE REAL,ZMESSAGETYPE INTEGER);
    CREATE TABLE ZWAMEDIAITEM(ZMESSAGE INTEGER,ZMOVIEDURATION INTEGER,ZMEDIALOCALPATH TEXT);
    INSERT INTO ZWAMESSAGE VALUES(1,100,3),(2,200,3),(3,300,3),(4,400,1);
    INSERT INTO ZWAMEDIAITEM VALUES(1,23,'Media/sample.opus'),(2,22,'Media/missing.opus'),
      (3,17,'Media/../sample.opus'),(4,42,'Media/sample.opus');
    """
    precondition(sqlite3_exec(db,fixture,nil,nil,nil) == SQLITE_OK)
    func run(_ sql:String) { precondition(sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK) }
    run("ALTER TABLE ZWAMESSAGE ADD COLUMN ZSTARRED INTEGER DEFAULT 0; UPDATE ZWAMESSAGE SET ZSTARRED=1 WHERE Z_PK=2;")
    let baseline = try StarSnapshot.read(from:root)
    precondition(baseline.ids == [2])
    run("UPDATE ZWAMESSAGE SET ZSTARRED=1 WHERE Z_PK=4")
    let ignored = try StarSnapshot.read(from:root).added(since:baseline)
    precondition(ignored == nil)
    run("UPDATE ZWAMESSAGE SET ZSTARRED=1 WHERE Z_PK=1")
    let changed = try StarSnapshot.read(from:root)
    let selected = try changed.added(since:baseline)
    precondition(selected == 1)
    let found = try NoteIndex.read(from:root,starredID:selected)
    precondition(found.count == 1 && found.first?.file == file)
    run("UPDATE ZWAMESSAGE SET ZSTARRED=1 WHERE Z_PK=3")
    do { _ = try StarSnapshot.read(from:root).added(since:baseline); preconditionFailure() }
    catch is VoiceError {}
    run("UPDATE ZWAMESSAGE SET ZSTARRED=0 WHERE Z_PK IN (1,3)")
    let cleared = try StarSnapshot.read(from:root).added(since:changed)
    let stale = try NoteIndex.read(from:root,starredID:1)
    precondition(cleared == nil && stale.isEmpty)
    print("Star to Copy passed for an existing star, non-audio, single, ambiguous and removed stars")
    let ready = DispatchSemaphore(value:0)
    let copied = DispatchSemaphore(value:0)
    let observer = StarObserver(root:root) { result in
        guard case .success(let note) = result, note.file == file else { preconditionFailure("Unexpected star event") }
        copied.signal()
    }
    observer.start { ready.signal() }
    defer { observer.stop() }
    precondition(ready.wait(timeout:.now()+3) == .success)
    precondition(copied.wait(timeout:.now()+0.08) == .timedOut)
    let start = ContinuousClock.now
    run("UPDATE ZWAMESSAGE SET ZSTARRED=1 WHERE Z_PK=1")
    precondition(copied.wait(timeout:.now()+3) == .success)
    print("WAL star detection:",start.duration(to:.now))
    precondition(copied.wait(timeout:.now()+0.12) == .timedOut)
    let local = try NoteIndex.read(from:root).filter { NoteIndex.available($0,from:root) != nil }
    precondition(local.count == 1 && local[0].duration == 23)
    try VoiceClipboard.copy(local[0].file!,to:board)
    precondition(board.string(forType:.fileURL) == file.absoluteString)
    precondition(board.types?.contains(VoiceClipboard.marker) == true)
    let path = root.appendingPathComponent("voice-history.sqlite").path
    let h = History(path:path)
    h.paused = true
    h.recordVoice(file,seconds:23)
    precondition(h.items.isEmpty)
    h.paused = false
    h.recordVoice(file,seconds:23)
    h.capture(board,source:"Finder")
    precondition(h.items.count == 1 && h.items[0].source == "WhatsApp")
    h.pin(h.items[0])
    h.recordVoice(file,seconds:23)
    let restored = History(path:path)
    precondition(restored.items.count == 1 && restored.items[0].pinned)
    let c = restored.items[0]
    let links = try JSONDecoder().decode([URL].self,from:restored.payload(c)!)
    precondition(links == [file] && c.voiceDuration == 23 && c.title.contains("0:23"))
    precondition(restored.copy(c,to:board))
    restored.remove(c)
    precondition(restored.items.isEmpty && FileManager.default.fileExists(atPath:file.path))
    restored.recover(restored.deleted[0])
    precondition(restored.items.first?.voiceDuration == 23)
    let hidden = History(path:":memory:")
    hidden.exclude("WhatsApp")
    hidden.recordVoice(file,seconds:23)
    precondition(hidden.items.isEmpty)
    try FileManager.default.moveItem(at:file,to:folder.appendingPathComponent("moved.opus"))
    let count = board.changeCount
    precondition(!restored.copy(c,to:board) && board.changeCount == count)
    print("Voice history, original URL, pin, deduplication, privacy, delete, undo and missing source passed")
}

private func testScreenshots(_ root:URL,png:Data,board:NSPasteboard) throws {
    let domain = "local.clipshelf.test." + UUID().uuidString
    let settings = UserDefaults(suiteName:domain)!
    defer { settings.removePersistentDomain(forName:domain) }
    let modes = ScreenshotSettings(domain:domain,defaults:settings)
    settings.set("png",forKey:"type")
    settings.set(true,forKey:"show-thumbnail")
    precondition(modes.apply(.clipboard) && modes.mode == .clipboard && modes.watchedFolder == nil)
    precondition(settings.bool(forKey:"show-thumbnail") && modes.showPreview)
    precondition(modes.apply(.desktop) && modes.mode == .desktop)
    precondition(settings.bool(forKey:"show-thumbnail"))
    settings.set(false,forKey:"show-thumbnail")
    precondition(!modes.showPreview)
    precondition(modes.watchedFolder?.path == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path)
    precondition(modes.apply(.clipboard) && modes.watchedFolder == nil)
    precondition(settings.object(forKey:"show-thumbnail") as? Bool == false)
    precondition(!modes.showPreview && !ScreenshotTag.matches(png))
    precondition(settings.string(forKey:"type") == "png")
    print("Screenshot switching preserves the macOS floating thumbnail preference")
    let folder = root.appendingPathComponent("captures")
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    func tag(_ file:URL) {
        var byte:UInt8 = 1
        precondition(setxattr(file.path,ScreenshotFolder.tag,&byte,1,0,0) == 0)
    }
    let old = folder.appendingPathComponent("old.png")
    try png.write(to:old)
    tag(old)
    let ready = DispatchSemaphore(value:0), copied = DispatchSemaphore(value:0)
    let watcher = ScreenshotFolder(folder) { data in
        precondition(data == png)
        copied.signal()
    }
    defer { watcher.stop() }
    watcher.start { ok in precondition(ok); ready.signal() }
    precondition(ready.wait(timeout:.now()+3) == .success)
    try png.write(to:folder.appendingPathComponent("ordinary.png"))
    precondition(copied.wait(timeout:.now()+0.25) == .timedOut)
    let file = folder.appendingPathComponent("regional name.png")
    try png.write(to:file,options:.atomic)
    Thread.sleep(forTimeInterval:0.11)
    tag(file)
    precondition(copied.wait(timeout:.now()+3) == .success)
    let h = History(path:":memory:")
    func copy() { h.copyScreenshot(png,to:board,source:"Sample",bundleID:"test.sample") }
    copy()
    precondition(board.data(forType:.png) == png && board.string(forType:.fileURL) == nil)
    precondition(h.items.count == 1 && h.items.first?.kind == .image && h.items.first?.source == "Sample")
    let revision = board.changeCount
    h.paused = true
    copy()
    h.paused = false
    h.enqueue(h.items[0])
    copy()
    h.clearQueue()
    h.exclude("test.sample")
    copy()
    precondition(board.changeCount == revision && FileManager.default.fileExists(atPath:file.path))
    print("Automatic screenshot copy, late metadata, history and privacy checks passed")
}
