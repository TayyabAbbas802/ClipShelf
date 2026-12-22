import SwiftUI
import Carbon
import Combine
import LocalAuthentication

@MainActor final class Controller: NSObject, NSApplicationDelegate {
    var status: NSStatusItem!
    var window: NSWindow!
    var key: EventHotKeyRef?
    var noteMenu:WhatsAppMenu!
    let screenshots = ScreenshotCopy()
    let preview = ScreenshotPreview()
    var previous: NSRunningApplication?
    var queueKey:EventHotKeyRef?
    var history:History!
    var observers = Set<AnyCancellable>()
    var authenticating = false
    private var commandV:EventHotKeyRef?
    private var sending = false
    private var undoMonitor:Any?
    private func releasePaste() {
        if let commandV { UnregisterEventHotKey(commandV); self.commandV = nil }
    }
    func refreshPaste() {
        let needed = !history.queue.isEmpty && !sending && !NSApp.isActive
        guard needed, AXIsProcessTrusted() else {
            releasePaste()
            history.pasteWarning = !history.queue.isEmpty && !AXIsProcessTrusted()
            return
        }
        if commandV == nil {
            let result = RegisterEventHotKey(UInt32(kVK_ANSI_V),UInt32(cmdKey),EventHotKeyID(signature:0x43534846,id:4),GetApplicationEventTarget(),0,&commandV)
            history.pasteWarning = result != noErr
        }
    }
    func observePaste() {
        history.$queue.map { !$0.isEmpty }.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.refreshPaste() }
        }.store(in:&observers)
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.publisher(for:name).sink { [weak self] _ in
                DispatchQueue.main.async { self?.refreshPaste() }
            }.store(in:&observers)
        }
        undoMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self, event.window === self.window, self.window.attachedSheet == nil,
                  event.modifierFlags.intersection([.command,.control,.option,.shift]) == .command,
                  event.charactersIgnoringModifiers == "z" else { return event }
            if let text = self.window.firstResponder as? NSTextView,
               !text.isFieldEditor || !text.string.isEmpty && text.undoManager?.canUndo == true {
                return event
            }
            guard !self.history.deleted.isEmpty else { return event }
            self.history.undoDeletion()
            return nil
        }
    }
    func queueShortcut(_ on:Bool) {
        if !on, let queueKey { UnregisterEventHotKey(queueKey); self.queueKey = nil }
        if on && queueKey == nil {
            if RegisterEventHotKey(UInt32(kVK_ANSI_V),UInt32(controlKey | optionKey),EventHotKeyID(signature:0x43534846,id:3),GetApplicationEventTarget(),0,&queueKey) != noErr {
                history.error = "⌃⌥V is in use. Choose Copy Next in the queue."
            }
        }
    }
    @MainActor func authorize(_ action:@escaping ()->Void) {
        guard history.prefs.lock else { action(); return }
        guard !authenticating else { return }
        authenticating = true
        let context = LAContext()
        Task {
            let ok = try? await context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Access Mac Clip history")
            authenticating = false
            if ok == true { action() }
        }
    }
    @MainActor func pasteNext() {
        guard !sending, let first = history.queued.first, let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        authorize { [weak self] in
            guard let self, self.history.queue.first == first.id else { return }
            guard AXIsProcessTrusted() else {
                self.history.error = "Paste Queue needs Accessibility for ⌃⌥V. You can also use Copy Next and paste manually."
                self.toggle()
                return
            }
            self.sending = true
            DispatchQueue.main.asyncAfter(deadline:.now()+0.025) {
                defer {
                    self.sending = false
                    self.refreshPaste()
                }
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                      self.history.queue.first == first.id,
                      let down = CGEvent(keyboardEventSource:nil,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:true),
                      let up = CGEvent(keyboardEventSource:nil,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:false),
                      self.history.advance() else { NSSound.beep(); return }
                self.releasePaste()
                down.flags = .maskCommand
                up.flags = .maskCommand
                down.postToPid(app.processIdentifier)
                up.postToPid(app.processIdentifier)

            }
        }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        noteMenu = WhatsAppMenu()
        let folder = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("ClipShelf")
        do { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700]) }
        catch { NSAlert(error:error).runModal(); NSApp.terminate(nil); return }
        let history = History(path:folder.appendingPathComponent("history.sqlite").path)
        self.history = history
        let menu = NSMenu()
        let edit = NSMenu(title:"Edit")
        menu.addItem(withTitle:"Edit",action:nil,keyEquivalent:"").submenu = edit
        for (title,key) in [("Cut","x"),("Copy","c"),("Paste","v"),("Select All","a")] {
            let action = title == "Select All" ? "selectAll" : title.lowercased()
            edit.addItem(withTitle:title,action:NSSelectorFromString(action + ":"),keyEquivalent:key)
        }
        edit.addItem(withTitle:"Undo",action:Selector(("undo:")),keyEquivalent:"z")
        edit.addItem(withTitle:"Redo",action:Selector(("redo:")),keyEquivalent:"Z")
        NSApp.mainMenu = menu
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName:"doc.on.clipboard",accessibilityDescription:"Mac Clip")
        NotificationCenter.default.addObserver(self,selector:#selector(recordingChanged(_:)),name:.voiceRecording,object:nil)
        status.button?.target = self
        status.button?.action = #selector(toggle)
        status.button?.toolTip = "Mac Clip  ⇧⌘V"
        window = shelfWindow()
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary]
        mountShelf(window,Shelf(history:history,close:{ [weak self] in self?.hide() }))
        observePaste()
        history.$queue.map { !$0.isEmpty }.removeDuplicates().sink { [weak self] in self?.queueShortcut($0) }.store(in:&observers)
        history.$prefs.map(\.mask).removeDuplicates().sink { [weak self] mask in
            self?.window.sharingType = mask ? .none : .readOnly
        }.store(in:&observers)
        NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification).sink { [weak self] _ in
            guard let self, history.prefs.lock, self.window.attachedSheet == nil else { return }
            self.window.orderOut(nil)
        }.store(in:&observers)
        window.center()
        window.setFrameAutosaveName("Shelf")
        var spec = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _,event,_ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var keyID = EventHotKeyID()
            guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&keyID) == noErr,
                  keyID.signature == 0x43534846 else { return OSStatus(eventNotHandledErr) }
            let id = keyID.id
            DispatchQueue.main.async {
                guard let controller = NSApp.delegate as? Controller else { return }
                if id == 3 || id == 4 { controller.pasteNext() }
                else if id == 2 { controller.authorize { controller.noteMenu.copyNote() } }
                else if id == 1 { controller.toggle() }
            }
            return noErr
        },1,&spec,nil,nil)
        if RegisterEventHotKey(UInt32(kVK_ANSI_V),UInt32(cmdKey | shiftKey),EventHotKeyID(signature:0x43534846,id:1),GetApplicationEventTarget(),0,&key) != noErr {
            history.error = "⇧⌘V is unavailable. Open Mac Clip from the menu bar."
        }
        noteMenu.report = { [weak self] message in
            guard let self else { return }
            if !self.window.isKeyWindow { self.toggle() }
            history.error = message
        }
        NotificationCenter.default.publisher(for:.browseWhatsAppNotes).sink { [weak self] _ in
            self?.noteMenu.browse()
        }.store(in:&observers)
        noteMenu.canPasteStar = { [weak history] in history?.queue.isEmpty == true }
        noteMenu.didCopyVoice = { [weak history] file, seconds in
            history?.recordVoice(file,seconds:seconds)
        }
        noteMenu.start()
        history.start()
        screenshots.start(history)
        history.onClipboardImage = { [weak self] data in
            guard ScreenshotSettings.system.showPreview, ScreenshotTag.matches(data),
                  let image = NSImage(data:data) else { return }
            self?.preview.show(image)
        }
        preview.open = { [weak self] image in
            guard let self, !history.prefs.lock else { return }
            if !self.window.isKeyWindow { self.toggle() }
            guard self.window.attachedSheet == nil else { return }
            NotificationCenter.default.post(name:.openScreenshot,object:image)
        }
        if !history.prefs.lock { toggle() }
    }
    @objc func recordingChanged(_ event:Notification) {
        let active = event.object as? Bool == true
        status.button?.image = NSImage(systemSymbolName:active ? "record.circle.fill" : "doc.on.clipboard",accessibilityDescription:active ? "Recording WhatsApp audio" : "Mac Clip")
        status.button?.contentTintColor = active ? .systemRed : nil
        status.button?.toolTip = active ? "Recording WhatsApp audio • Click to return" : "Mac Clip  ⇧⌘V"
    }
    func hide() {
        NotePlayer.shared.stop()
        window.orderOut(nil)
        previous?.activate(options:[])
    }
    @MainActor @objc func toggle() {
        if let sheet = window.attachedSheet {
            NSApp.activate(ignoringOtherApps:true)
            window.orderFront(nil)
            sheet.makeKeyAndOrderFront(nil)
            return
        }
        if window.isKeyWindow { hide(); return }
        if !NSApp.isActive { previous = NSWorkspace.shared.frontmostApplication }
        authorize { [weak self] in
            NSApp.activate(ignoringOtherApps:true)
            self?.window.makeKeyAndOrderFront(nil)
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        if !flag { toggle() }
        return true
    }
}

func testHistory() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let path = NSTemporaryDirectory() + UUID().uuidString
    defer { try? FileManager.default.removeItem(atPath:path) }
    let h = History(path:path)
    func put(_ value:String) {
        board.clearContents()
        board.setString(value,forType:.string)
        h.capture(board,source:"Notes")
    }
    put("Café sample")
    precondition(h.items.first?.score(normalized("cafe")) == 0)
    h.pin(h.items[0])
    put("https://example.org")
    precondition(h.items.first?.kind == .link)
    put("Café sample")
    precondition(h.items.count == 2 && h.items[0].pinned)
    h.paused = true
    put("ignored")
    h.paused = false
    board.setString("secret",forType:.init("org.nspasteboard.ConcealedType"))
    h.capture(board,source:"Private")
    precondition(h.items.count == 2)
    board.clearContents()
    board.writeObjects([URL(fileURLWithPath:path) as NSURL])
    h.capture(board,source:"Finder")
    precondition(h.items[0].kind == .files && h.copy(h.items[0],to:board))
    board.clearContents()
    board.setData(NSImage(systemSymbolName:"star",accessibilityDescription:nil)!.tiffRepresentation!,forType:.tiff)
    h.capture(board,source:"Preview")
    precondition(h.items[0].kind == .image && h.copy(h.items[0],to:board))
    board.clearContents()
    board.setString("Café sample",forType:.string)
    h.capture(board,source:"WhatsApp")
    board.clearContents()
    board.setString("Latest message",forType:.string)
    h.capture(board,source:"WhatsApp")
    let groups = AppGroup.grouped(h.items)
    precondition(groups.map(\.id) == ["WhatsApp","Preview","Finder","Notes"])
    precondition(groups[0].clips.map(\.text) == ["Latest message","Café sample"])
    precondition(h.copy(groups[0].clips[1],to:board))
    precondition(board.string(forType:.string) == "Café sample")
    h.capture(board,source:"WhatsApp")
    let reload = AppGroup.grouped(History(path:path).items)
    precondition(reload.first?.clips.map(\.text) == ["Café sample","Latest message"])
    h.updateSidebar {
        $0.toggle("Finder")
        $0.toggle("WhatsApp")
        $0.move(["Finder","WhatsApp"],pinned:true,from:IndexSet(integer:1),to:0,all:[])
        $0.move(["Preview","Notes"],pinned:false,from:IndexSet(integer:0),to:2,all:reload.map(\.id))
    }
    put("New note")
    let reopened = History(path:path)
    let recent = AppGroup.all(reopened.items)
    precondition(recent.clips.map(\.id) == reopened.items.map(\.id))
    precondition(recent.clips.first?.text == "New note")
    precondition(recent.clips.prefix(3).map(\.source) == ["Notes","WhatsApp","WhatsApp"])
    precondition(AppGroup.all([]).clips.isEmpty)
    let ordered = reopened.sidebar.sorted(AppGroup.grouped(reopened.items))
    precondition(ordered.map(\.id) == ["WhatsApp","Finder","Notes","Preview"])
    precondition(ordered[0].clips.map(\.text) == ["Café sample","Latest message"])
    precondition(ordered[2].clips.first?.text == "New note")
    var order = reopened.sidebar
    order.toggle("Finder")
    precondition(order.pins == ["WhatsApp"])
    order.move(["Finder","Preview"],pinned:false,from:IndexSet(integer:1),to:0,all:ordered.map(\.id))
    precondition(order.manual == ["Preview","Notes","Finder"])
    precondition(h.items.filter(\.pinned).map(\.source) == ["Notes"])
    print("App pinning, moves, filtering and persistence passed")
    h.clear()
    let saved = History(path:path)
    precondition(saved.items.count == 1 && saved.items[0].pinned && saved.copy(saved.items[0],to:board))
    precondition(board.string(forType:.string) == "Café sample")
    print("Private clipboard and SQLite tests passed")
    precondition(h.schedule.period == .never)
    put("Keep until deadline")
    let now = Date()
    h.cleanIfDue(now:now.addingTimeInterval(9999999))
    precondition(h.items.count == 2)
    h.setCleanup(.daily,now:now)
    let daily = History(path:path)
    precondition(daily.schedule.period == .daily)
    daily.cleanIfDue(now:now.addingTimeInterval(86399))
    precondition(daily.items.count == 2)
    daily.cleanIfDue(now:now.addingTimeInterval(86400))
    precondition(daily.items.count == 1 && daily.items[0].pinned)
    precondition(daily.schedule.next == now.addingTimeInterval(172800))
    daily.setCleanup(.weekly,now:now.addingTimeInterval(-15*86400))
    daily.capture(board,source:"Recent")
    daily.cleanIfDue(now:Date())
    precondition(daily.items.count == 2 && daily.schedule.completed == 2)
    precondition(daily.schedule.next == now.addingTimeInterval(6*86400))
    daily.setCleanup(.never)
    let off = History(path:path)
    precondition(off.schedule.next == nil && off.items.count == 2)
    off.remove(off.items[0])
    precondition(History(path:path).items.count == 1)
    let cal = Calendar(identifier:.gregorian)
    let jan = cal.date(from:DateComponents(year:2027,month:1,day:31,hour:12))!
    off.setCleanup(.monthly,now:jan)
    precondition(cal.component(.day,from:off.schedule.next!) == 28)
    off.cleanIfDue(now:off.schedule.next!)
    precondition(cal.component(.day,from:off.schedule.next!) == 31)
    precondition(off.items.count == 1 && off.items[0].pinned)
    print("Cleanup periods, missed deadlines, persistence and deletion passed")
    let audio = URL(fileURLWithPath:path + ".wav")
    board.clearContents()
    board.writeObjects([audio as NSURL])
    off.capture(board,source:"Finder")
    precondition(off.items.first?.kind == .files && off.items.first?.text == audio.path)
    precondition(VoiceSource.accepts(audio) && VoiceSource.accepts(audio.deletingPathExtension().appendingPathExtension("m4a")))
    precondition(!VoiceSource.accepts(URL(fileURLWithPath:"/tmp/test.txt")))
    print("Audio file pasteboard detection passed")
    precondition(RomanUrdu.convert("آپ کیسے ہیں؟ میں ٹھیک ہوں۔") == "aap kaisay hain? main theek hoon.")
    precondition(RomanUrdu.convert("جیسے ہم messages پہ بات کرتے ہیں ۱۲۳") == "jaisay hum messages pe baat kartay hain 123")
    precondition(RomanUrdu.convert("WhatsApp 123! Hi") == "WhatsApp 123! Hi")
}

let app = NSApplication.shared
if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--test-note" {
    Task { @MainActor in
        do {
            var hint = VoiceHint()
            hint.read("Voice message, 0:23, 5:22 PM")
            precondition(hint.minute == 1042 && hint.seconds == 23)
            var reply = VoiceHint()
            reply.read("Replying to 0:52, 5:24 PM.\n‎Your voice message, ‎Duration: 23 seconds, 5:26 PM, ‎Played.")
            precondition(reply.minute == 1046 && reply.seconds == 23)
            let example = Calendar.current.date(bySettingHour:17,minute:22,second:35,of:Date())!
            precondition(LocalNote(date:example,duration:22,file:nil).matches(hint))
            precondition(!LocalNote(date:example,duration:52,file:nil).matches(hint))
            let original = URL(fileURLWithPath:CommandLine.arguments[2]).standardizedFileURL
            let board = NSPasteboard.withUniqueName()
            try VoiceClipboard.copy(original,to:board)
            let urls = board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]
            precondition(urls?.first?.path == original.path)
            let history = History(path:":memory:")
            history.capture(board,source:"WhatsApp")
            precondition(history.items.isEmpty)
            history.recordVoice(original,seconds:23)
            precondition(history.items.first?.voiceURL?.path == original.path)
            board.releaseGlobally()
            let result = try await WhisperJob().run(file:original,language:"ur")
            precondition(result.contains("آپ"))
            print("Original file reference, private clipboard, voice history and optional transcription passed")
            exit(0)
        } catch { print(error); exit(1) }
    }
    RunLoop.main.run()
}
if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--test-urdu" {
    let file = URL(fileURLWithPath:CommandLine.arguments[2])
    Task { @MainActor in
        do {
            let result = try await WhisperJob().run(file:file,language:"ur")
            let voice = VoiceSession(file:file)
            voice.receiveWhisper(result,language:"ur-Latn")
            print(result,voice.text)
            guard voice.text.contains("aap kaisay hain"), voice.text.contains("jaisay hum baat kartay hain") else { exit(2) }
            let edited = voice.text + " OK"
            voice.text = edited
            voice.changeScript(false)
            precondition(voice.text == result)
            voice.changeScript(true)
            precondition(voice.text == edited)
            exit(0)
        } catch { print(error); exit(1) }
    }
    RunLoop.main.run()
}
if CommandLine.arguments.contains("--test") { testHistory(); testSequence(); do { try MainActor.assumeIsolated { try testFeatures() } } catch { print(error); exit(1) }; exit(0) }
if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--test-whisper" {
    let file = URL(fileURLWithPath:CommandLine.arguments[2])
    Task { @MainActor in
        do {
            let result = try await WhisperJob().run(file:file,language:"auto")
            guard result.lowercased().contains("country") else { exit(2) }
            print("Whisper auto-detection and transcription passed.")
            exit(0)
        } catch { print(error); exit(1) }
    }
    RunLoop.main.run()
}
let controller = MainActor.assumeIsolated { Controller() }
app.delegate = controller
app.run()
