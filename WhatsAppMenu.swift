import AppKit
import ApplicationServices
import Carbon

extension Notification.Name {
    static let browseWhatsAppNotes = Notification.Name("ClipShelf.browseWhatsAppNotes")
    static let whatsAppMenuSettings = Notification.Name("ClipShelf.whatsAppMenuSettings")
}

private enum AX {
    static func attr(_ e:AXUIElement,_ key:String) -> CFTypeRef? {
        var result:CFTypeRef?
        guard AXUIElementCopyAttributeValue(e,key as CFString,&result) == .success else { return nil }
        return result
    }
    static func string(_ e:AXUIElement,_ key:String) -> String {
        (attr(e,key) as? String ?? "").replacingOccurrences(of:"\u{200e}",with:"").replacingOccurrences(of:"\u{200f}",with:"")
    }
    static func element(_ e:AXUIElement,_ key:String) -> AXUIElement? {
        guard let ref = attr(e,key), CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }
    static func children(_ e:AXUIElement,_ key:String = "AXChildren") -> [AXUIElement] {
        attr(e,key) as? [AXUIElement] ?? []
    }
    static func frame(_ e:AXUIElement) -> CGRect? {
        var point = CGPoint.zero, size = CGSize.zero
        guard let p = attr(e,"AXPosition"), let s = attr(e,"AXSize"),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
              AXValueGetValue(p as! AXValue,.cgPoint,&point),AXValueGetValue(s as! AXValue,.cgSize,&size),
              size.width > 0 && size.height > 0 else { return nil }
        return CGRect(origin:point,size:size)
    }
    static func hit(_ app:AXUIElement,_ point:CGPoint) -> AXUIElement? {
        var result:AXUIElement?
        AXUIElementCopyElementAtPosition(app,Float(point.x),Float(point.y),&result)
        return result
    }
    // WhatsApp's pop-up can win hit testing. Locate the message in the
    // underlying chat window without reading labels from neighboring rows.
    static func voice(at point:CGPoint, in app:AXUIElement) -> VoiceHint? {
        func parse(_ row:AXUIElement) -> VoiceHint? {
            let help = string(row,"AXHelp").lowercased()
            let label = string(row,"AXDescription")
            guard help.contains("tap to play") || label.lowercased().contains("voice message") else { return nil }
            var hint = VoiceHint()
            hint.read(label)
            if hint.minute == nil || hint.seconds == nil { hint.read(string(row,"AXValue")) }
            return hint
        }
        var current = hit(app,point)
        for _ in 0..<6 {
            guard let row = current else { break }
            if string(row,"AXIdentifier") == "WAMessageBubbleTableViewCell",
               let rect = frame(row), rect.contains(point), let result = parse(row) { return result }
            current = element(row,"AXParent")
        }
        func search(_ node:AXUIElement, depth:Int) -> VoiceHint? {
            guard depth < 10 else { return nil }
            let id = string(node,"AXIdentifier")
            if id == "ChatMessagesTableView" {
                let rows = children(node).filter { row in
                    guard let rect = frame(row), rect.contains(point) else { return false }
                    return string(row,"AXIdentifier") == "WAMessageBubbleTableViewCell"
                }
                return rows.count == 1 ? parse(rows[0]) : nil
            }
            guard id != "WAMessageBubbleTableViewCell",
                  ["AXWindow","AXGroup","AXSplitGroup","AXScrollArea","AXUnknown","AXLayoutArea","AXTable","AXList"].contains(string(node,"AXRole")) else { return nil }
            for child in children(node).prefix(60) {
                if let rect = frame(child), !rect.contains(point) { continue }
                if let found = search(child,depth:depth+1) { return found }
            }
            return nil
        }
        let windows = children(app,"AXWindows")
        for window in windows where frame(window)?.contains(point) == true {
            if let found = search(window,depth:0) { return found }
        }
        return nil
    }
    static func ancestor(_ element:AXUIElement?,role:String) -> AXUIElement? {
        var item = element
        for _ in 0..<6 {
            guard let e = item else { break }
            if string(e,"AXRole") == role { return e }
            item = self.element(e,"AXParent")
        }
        return nil
    }
}

private final class CopyNoteButton: NSButton {
    var choose:(()->Void)?
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func mouseDown(with event:NSEvent) { choose?() }
    override func accessibilityPerformPress() -> Bool { choose?(); return true }
}

@MainActor final class WhatsAppMenu: NSObject {
    static let bundle = "net.whatsapp.WhatsApp"
    static let setting = "whatsAppCopyEnabled"
    private var observer:AXObserver?
    private var pid:pid_t = 0
    private var monitor:Any?
    private var timer:Timer?
    private var menu:AXUIElement?
    private var busy = false
    private var shortcut:EventHotKeyRef?
    private var panel:NSPanel?
    private var clickedVoice = false
    private var generation = 0
    private var origin:CGPoint?
    private var hint = VoiceHint()
    private var toast:NSPanel?
    let stars = StarCopy()
    var canPasteStar:(()->Bool)?
    var didCopyVoice:((URL,Int)->Void)?
    var report:((String)->Void)?
    private var enabled:Bool { UserDefaults.standard.bool(forKey:Self.setting) }
    private var automatic:Bool {
        enabled && UserDefaults.standard.bool(forKey:"whatsAppBubbleDetection") && AXIsProcessTrusted()
    }
    private var active:Bool {
        pid != 0 && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && automatic
    }
    func start() {
        stars.onCopy = { [weak self] note in
            guard let self, !self.busy else { return }
            guard self.canPasteStar?() == true else {
                self.report?("Finish or clear your paste queue before using Star to Copy.")
                return
            }
            self.copy(note)
        }
        stars.onError = { [weak self] in self?.report?($0) }
        NotificationCenter.default.addObserver(self,selector:#selector(refresh),name:.whatsAppMenuSettings,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(refresh),name:NSWorkspace.didActivateApplicationNotification,object:nil)
        refresh()
    }
    @objc private func refresh() {
        stars.refresh()
        guard enabled, let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == Self.bundle else {
            disconnect()
            return
        }
        if shortcut == nil {
            RegisterEventHotKey(UInt32(kVK_ANSI_C),UInt32(cmdKey|optionKey),EventHotKeyID(signature:0x43534846,id:2),GetApplicationEventTarget(),0,&shortcut)
        }
        guard automatic else { stopObserving(); return }
        guard pid != app.processIdentifier else { return }
        stopObserving()
        pid = app.processIdentifier
        var axObserver:AXObserver?
        if AXObserverCreate(pid,{ _,element,notification,context in
            guard let context else { return }
            let helper = Unmanaged<WhatsAppMenu>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                if notification as String == "AXMenuOpened" { helper.show(element) }
                else if let old = helper.menu, CFEqual(old,element) { helper.hide() }
            }
        },&axObserver) == .success, let axObserver {
            observer = axObserver
            let appElement = AXUIElementCreateApplication(pid)
            for event in ["AXMenuOpened","AXMenuClosed"] {
                AXObserverAddNotification(axObserver,appElement,event as CFString,Unmanaged.passUnretained(self).toOpaque())
            }
            CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(axObserver),.commonModes)
        }
        monitor = NSEvent.addGlobalMonitorForEvents(matching:[.rightMouseDown,.leftMouseDown]) { [weak self] event in
            guard let self, self.active, !self.busy else { return }
            if event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
                self.inspectClick(event.cgEvent?.location)
            } else { self.hide() }
        }
    }
    private func disconnect() {
        if let shortcut { UnregisterEventHotKey(shortcut) }
        shortcut = nil
        stopObserving()
    }
    private func stopObserving() {
        hide()
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes) }
        observer = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        pid = 0
    }
    private func inspectClick(_ click:CGPoint?) {
        hide()
        guard let point = click ?? CGEvent(source:nil)?.location else { return }
        origin = point
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.15)
        if let found = AX.voice(at:point,in:app) {
            hint = found
            clickedVoice = true
        }
        let token = generation
        for delay in [0.09,0.24,0.48,0.8] {
            DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
                guard let self, self.generation == token, self.active, self.menu == nil, !self.busy else { return }
                let roots = AX.children(app) + AX.children(app,"AXWindows")
                for root in roots {
                    if AX.string(root,"AXRole") == "AXMenu" { self.show(root); return }
                    if let menu = AX.children(root).first(where:{ AX.string($0,"AXRole") == "AXMenu" }) { self.show(menu); return }
                }
                for (x,y) in [(10.0,12.0),(-12,12),(12,-12),(-12,-12)] {
                    if let m = AX.ancestor(AX.hit(app,CGPoint(x:point.x+x,y:point.y+y)),role:"AXMenu") {
                        self.show(m); return
                    }
                }
            }
        }
    }
    private func voiceItem(_ root:AXUIElement) -> AXUIElement? {
        let items = AX.children(root)
        func item(_ id:String) -> AXUIElement? { items.first { AX.string($0,"AXIdentifier") == id } }
        guard item("save_to_downloads") != nil, item("reply") != nil,
              clickedVoice || item("copy").map({ AX.attr($0,"AXEnabled") as? Bool == false }) == true else { return nil }
        return item("save_as...") ?? item("save_as…")
    }
    private func show(_ root:AXUIElement) {
        guard active, !busy, AX.string(root,"AXRole") == "AXMenu", let entry = voiceItem(root),
              let rect = AX.frame(root) ?? AX.frame(entry), let main = NSScreen.screens.first else { return }
        if origin == nil { origin = CGEvent(source:nil)?.location }
        let cocoa = NSRect(x:rect.minX,y:main.frame.maxY-rect.maxY,width:rect.width,height:rect.height)
        let bounds = NSScreen.screens.first(where:{$0.frame.intersects(cocoa)})?.visibleFrame ?? main.visibleFrame
        let width:CGFloat = 218, height:CGFloat = 38
        let x = cocoa.maxX + width + 5 <= bounds.maxX ? cocoa.maxX+5 : cocoa.minX-width-5
        let y = AX.frame(entry).map { main.frame.maxY-$0.midY-height/2 } ?? cocoa.midY-height/2
        let frame = NSRect(x:max(bounds.minX,min(x,bounds.maxX-width)),y:max(bounds.minY,min(y,bounds.maxY-height)),width:width,height:height)
        let window = NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        window.isFloatingPanel = true
        window.level = NSWindow.Level(rawValue:NSWindow.Level.popUpMenu.rawValue+2)
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        let background = NSVisualEffectView(frame:NSRect(origin:.zero,size:frame.size))
        background.material = .menu
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 9
        background.layer?.masksToBounds = true
        let button = CopyNoteButton(frame:background.bounds)
        button.title = " Copy through ClipShelf"
        button.image = NSImage(systemSymbolName:"doc.on.clipboard",accessibilityDescription:nil)
        button.imagePosition = .imageLeading
        button.isBordered = false
        button.font = .menuFont(ofSize:14)
        button.toolTip = "Copy through ClipShelf (⌥⌘C)"
        button.choose = { [weak self] in self?.copyNote() }
        background.addSubview(button)
        window.contentView = background
        panel?.orderOut(nil)
        panel = window
        menu = root
        window.orderFrontRegardless()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval:0.35,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let menu = self.menu else { return }
                if !self.active || AX.frame(menu) == nil || AX.children(menu).isEmpty { self.hide() }
            }
        }
    }
    private func hide() {
        generation += 1
        origin = nil
        clickedVoice = false
        hint = VoiceHint()
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
        menu = nil
    }
    func browse() {
        guard !busy, enabled, let source = NSWorkspace.shared.frontmostApplication,
              source.bundleIdentifier == Self.bundle || source.processIdentifier == ProcessInfo.processInfo.processIdentifier else { return }
        busy = true
        let point = NSEvent.mouseLocation
        Task {
            defer { busy = false }
            do {
                let notes = try await Task.detached(priority:.userInitiated) {
                    try NoteIndex.read().filter { NoteIndex.available($0) != nil }
                }.value
                guard enabled, NSWorkspace.shared.frontmostApplication?.processIdentifier == source.processIdentifier else { return }
                guard !notes.isEmpty else { report?("No local voice notes. Load a voice note in WhatsApp and try again."); return }
                choose(notes,suggestions:[],at:point)
            } catch { report?(error.localizedDescription) }
        }
    }
    func copyNote() {
        if menu == nil { browse(); return }
        guard active, !busy, let menu, voiceItem(menu) != nil else { return }
        busy = true
        var selected = hint
        let location = origin
        let point = NSEvent.mouseLocation
        let target = pid
        AXUIElementPerformAction(menu,kAXCancelAction as CFString)
        hide()
        Task {
            defer { busy = false }
            do {
                if let location, selected.minute == nil || selected.seconds == nil {
                    let app = AXUIElementCreateApplication(target)
                    AXUIElementSetMessagingTimeout(app,0.2)
                    for delay in [80,160] {
                        try await Task.sleep(nanoseconds:UInt64(delay)*1_000_000)
                        guard active, target == pid else { return }
                        if let found = AX.voice(at:location,in:app) {
                            selected = found
                            if found.minute != nil && found.seconds != nil { break }
                        }
                    }
                }
                let notes = try await Task.detached(priority:.userInitiated) { try NoteIndex.read() }.value
                guard active, target == pid else { return }
                let matches = notes.filter { $0.matches(selected) }
                if selected.seconds != nil, selected.minute != nil, matches.count == 1, let note = matches.first {
                    copy(note)
                } else {
                    choose(notes, suggestions:selected.minute == nil && selected.seconds == nil ? [] : matches, at:point)
                }
            } catch { report?(error.localizedDescription) }
        }
    }
    private func choose(_ notes:[LocalNote],suggestions:[LocalNote],at point:NSPoint) {
        guard !notes.isEmpty else { report?("No voice notes found in WhatsApp’s local media index."); return }
        let picker = NSMenu()
        picker.autoenablesItems = false
        func add(_ note:LocalNote, to list:NSMenu) {
            let option = list.addItem(withTitle:note.label,action:#selector(selectNote(_:)),keyEquivalent:"")
            option.target = self
            option.representedObject = note
            option.isEnabled = note.file != nil
        }
        let title = suggestions.isEmpty ? "Choose by time and duration · Recent" : "Choose by time and duration · Possible matches"
        picker.addItem(withTitle:title,action:nil,keyEquivalent:"").isEnabled = false
        for note in (suggestions.isEmpty ? notes : suggestions).prefix(12) { add(note,to:picker) }
        picker.addItem(.separator())
        let more = NSMenu()
        picker.addItem(withTitle:"Browse by month",action:nil,keyEquivalent:"").submenu = more
        var month = ""
        var list = NSMenu()
        for note in notes {
            let key = note.date.formatted(.dateTime.month(.wide).year())
            if key != month {
                month = key
                list = NSMenu()
                list.autoenablesItems = false
                more.addItem(withTitle:key,action:nil,keyEquivalent:"").submenu = list
            }
            add(note,to:list)
        }
        picker.popUp(positioning:nil,at:point,in:nil)
    }
    @objc private func selectNote(_ item:NSMenuItem) {
        if let note = item.representedObject as? LocalNote { copy(note) }
    }
    private func copy(_ note:LocalNote) {
        guard let file = NoteIndex.available(note) else {
            report?("This voice note isn’t available locally. Load it in WhatsApp, then try again.")
            return
        }
        do {
            try VoiceClipboard.copy(file)
            didCopyVoice?(file,note.duration)
            let point = NSEvent.mouseLocation
            let bounds = (NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main)?.visibleFrame ?? .zero
            let frame = NSRect(x:max(bounds.minX,min(point.x-100,bounds.maxX-210)),y:max(bounds.minY,min(point.y,bounds.maxY-42)),width:210,height:42)
            let banner = NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            banner.isOpaque = false
            banner.backgroundColor = .clear
            banner.ignoresMouseEvents = true
            banner.level = .popUpMenu
            banner.hidesOnDeactivate = false
            banner.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
            let surface = NSVisualEffectView(frame:NSRect(origin:.zero,size:frame.size))
            surface.material = .popover
            surface.state = .active
            surface.wantsLayer = true
            surface.layer?.cornerRadius = 12
            surface.layer?.masksToBounds = true
            let label = NSTextField(labelWithString:"✓  Copied    ⌘V to paste")
            label.font = .systemFont(ofSize:14,weight:.medium)
            label.alignment = .center
            label.frame = surface.bounds.insetBy(dx:4,dy:11)
            surface.addSubview(label)
            banner.contentView = surface
            toast?.orderOut(nil)
            toast = banner
            banner.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline:.now()+1.5) { [weak banner] in banner?.orderOut(nil) }
        } catch { report?(error.localizedDescription) }
    }
}
