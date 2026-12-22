import SwiftUI

let shelfSize = NSSize(width:906,height:586)
func shelfWindow() -> NSWindow {
    let window = NSWindow(contentRect:NSRect(origin:.zero,size:shelfSize),
                          styleMask:[.titled,.closable,.resizable,.miniaturizable,.fullSizeContentView],
                          backing:.buffered,defer:false)
    window.title = "Mac Clip"
    window.titleVisibility = .hidden
    window.titlebarSeparatorStyle = .none
    window.titlebarAppearsTransparent = true
    window.contentMinSize = NSSize(width:706,height:442)
    for kind in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton] {
        window.standardWindowButton(kind)?.isHidden = true
    }
    return window
}

// Use AppKit buttons inside the inset header so the controls and title share
// a centerline without a toolbar covering SwiftUI actions in the detail pane.
struct ShelfWindowControls:NSViewRepresentable {
    final class Controls:NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for case let button as NSButton in subviews { button.target = window }
        }
    }
    func makeNSView(context:Context) -> NSView {
        let host = Controls()
        let kinds:[NSWindow.ButtonType] = [.closeButton,.miniaturizeButton,.zoomButton]
        for (i,kind) in kinds.enumerated() {
            guard let button = NSWindow.standardWindowButton(kind,for:[.titled,.closable,.resizable,.miniaturizable]) else { continue }
            button.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(button)
            NSLayoutConstraint.activate([
                button.centerXAnchor.constraint(equalTo:host.leadingAnchor,constant:7 + CGFloat(i)*20),
                button.centerYAnchor.constraint(equalTo:host.centerYAnchor)
            ])
        }
        return host
    }
    func updateNSView(_ view:NSView,context:Context) {}
}

struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context:Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.state = .active
        view.blendingMode = .behindWindow
        return view
    }
    func updateNSView(_ view:NSVisualEffectView,context:Context) {}
}

struct SourceIcon: View {
    let clip: Clip
    let size: CGFloat
    private static let cache = NSCache<NSString,NSImage>()
    private var icon: NSImage? {
        guard let id = clip.bundleID else { return nil }
        if let cached = Self.cache.object(forKey:id as NSString) { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) else { return nil }
        let image = NSWorkspace.shared.icon(forFile:url.path)
        Self.cache.setObject(image,forKey:id as NSString)
        return image
    }
    var body: some View {
        Group {
            if let icon { Image(nsImage:icon).resizable() }
            else { Image(systemName:clip.kind.symbol).font(.system(size:size*0.6)).foregroundStyle(clip.kind.color) }
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}

struct AppGroup: Identifiable {
    let id: String
    let clips: [Clip]
    static let allID = "library:all"
    static func all(_ clips:[Clip]) -> AppGroup {
        AppGroup(id:allID, clips:clips)
    }
    // History arrives in capture order, including after reopening SQLite.
    static func grouped(_ rows: [Clip]) -> [AppGroup] {
        let grouped = Dictionary(grouping:rows,by: \.source)
        var seen = Set<String>()
        return rows.compactMap { clip in
            guard seen.insert(clip.source).inserted, let clips = grouped[clip.source] else { return nil }
            return AppGroup(id:clip.source,clips:clips)
        }
    }
}

struct AppRow: View {
    let group: AppGroup
    let pinned: Bool
    var body: some View {
        HStack(spacing:9) {
            if let clip = group.clips.first(where: { $0.bundleID != nil }) ?? group.clips.first {
                SourceIcon(clip:clip,size:26)
            }
            Text(group.id).font(.system(size:13,weight:.medium)).foregroundStyle(.primary).lineLimit(1)
            Spacer(minLength:4)
            if pinned { Image(systemName:"pin.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Pinned app") }
            Text(group.clips.count.formatted()).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
        }.padding(.vertical,3).contentShape(Rectangle())
    }
}

struct MessageRow: View {
    let clip: Clip
    let history: History
    let selected: Bool
    let showSource: Bool
    let transcribe: (URL) -> Void
    let readText: (NSImage) -> Void
    let copy: () -> Void
    let select: () -> Void
    @State private var image: NSImage?
    @State private var inline = false
    @State private var draft = ""
    @State private var problem:String?
    @FocusState private var typing:Bool
    private func beginEdit() {
        select()
        draft = clip.text
        problem = nil
        inline = true
        DispatchQueue.main.async { typing = true }
    }
    @State private var editing = false
    @State private var collecting = false
    @State private var name = ""
    @State private var expanded = false
    @ViewBuilder private var actions: some View {
        Button("Copy",action:copy)
        if clip.kind == .text || clip.kind == .link { Button("Edit",action:beginEdit) }
        ClipActions(clip:clip,history:history,edit:{ editing = true },collect:{ name = ""; collecting = true })
        Button(clip.pinned ? "Unpin" : "Pin") { history.pin(clip) }
        Divider()
        Button("Delete",role:.destructive) { history.remove(clip) }
    }
    @State private var hovered = false
    private var number:Int? { history.queue.firstIndex(of:clip.id).map { $0+1 } }
    private var timestamp:String {
        let cal = Calendar.current
        if cal.isDateInToday(clip.date) { return clip.date.formatted(date:.omitted,time:.shortened) }
        if cal.isDateInYesterday(clip.date) { return "Yesterday, " + clip.date.formatted(date:.omitted,time:.shortened) }
        return clip.date.formatted(date:.abbreviated,time:.shortened)
    }
    private var copyButton:some View {
        Button(action:copy) {
            Image(systemName:"doc.on.doc").font(.system(size:15,weight:.medium))
                .foregroundStyle(selected ? Color.white : Color.accentColor)
                .frame(width:34,height:34)
                .background(selected ? Color.accentColor : Color.accentColor.opacity(hovered ? 0.16 : 0.09),in:Circle())
                .contentShape(Circle())
        }.buttonStyle(.plain).help("Copy").accessibilityLabel("Copy " + clip.title)
    }
    private var rowTools:some View {
        HStack(spacing:1) {
            Button { history.enqueue(clip) } label: {
                if let number {
                    Text(number.formatted()).font(.system(size:11,weight:.bold,design:.rounded))
                        .foregroundStyle(.white).padding(.horizontal,5).frame(minWidth:20,minHeight:20)
                        .background(Color.accentColor,in:Capsule()).frame(minWidth:28,minHeight:28)
                } else { ShelfSymbol(symbol:"text.badge.plus",size:28,tint:.secondary) }
            }.help(number == nil ? "Add to paste queue (⌘J)" : "Remove from paste queue")
                .accessibilityLabel("Toggle Paste Queue")
            Button(role:.destructive) { history.remove(clip) } label: {
                ShelfSymbol(symbol:"trash",size:28,tint:.secondary)
            }.help("Delete Clip (⌘⌫)").accessibilityLabel("Delete " + clip.title)
            Menu { actions } label: { ShelfSymbol(symbol:"ellipsis",size:28,tint:.secondary) }
                .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Clip actions")
        }.buttonStyle(.plain).fixedSize()
    }
    private var metadata:some View {
        HStack(spacing:7) {
            if clip.pinned { Image(systemName:"pin.fill").foregroundStyle(Color.accentColor).accessibilityLabel("Pinned") }
            if showSource {
                SourceIcon(clip:clip,size:16)
                Text(clip.source).lineLimit(1).help(clip.source)
            }
            Text(timestamp).help(clip.date.formatted()).lineLimit(1)
            if let name = clip.collection {
                Image(systemName:"folder").imageScale(.small)
                Text(name).lineLimit(1)
            }
            if clip.kind != .text {
                Text("·")
                Text(clip.voiceDuration == nil ? clip.kind.rawValue : "Voice Note")
            }
        }.font(.system(size:11.5)).foregroundStyle(.secondary)
    }
    var body: some View {
        HStack(alignment:.top,spacing:12) {
            copyButton.disabled(inline)
            VStack(alignment:.leading,spacing:7) {
                if inline {
                    TextEditor(text:$draft).font(.system(size:14)).focused($typing)
                        .frame(minHeight:66,maxHeight:168).padding(6)
                        .background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:7))
                        .overlay(RoundedRectangle(cornerRadius:7).stroke(Color.accentColor,lineWidth:1))
                        .onExitCommand { inline = false }
                    if let problem { Text(problem).foregroundStyle(.red).font(.callout) }
                    HStack {
                        Spacer()
                        Button("Cancel") { inline = false }
                        Button("Save") {
                            problem = history.editText(clip,draft)
                            if problem == nil { inline = false }
                        }.keyboardShortcut(.return,modifiers:.command).buttonStyle(.borderedProminent)
                    }
                } else if let file = clip.voiceURL {
                    VoiceNoteRow(file:file,seconds:clip.voiceDuration ?? 0,pinned:clip.pinned,
                        pin:{ history.pin(clip) },transcribe:{ transcribe(file) })
                } else if let image {
                    Image(nsImage:image).resizable().scaledToFit().frame(maxHeight:170).clipShape(RoundedRectangle(cornerRadius:10))
                        .onTapGesture { readText(image) }.help("Open image and select text")
                    Button { readText(image) } label: {
                        Label("Select Text",systemImage:"text.viewfinder")
                    }
                } else {
                    if clip.kind == .text || clip.kind == .link {
                        Text(verbatim:expanded ? clip.text : String(clip.text.prefix(480)))
                            .font(.system(size:14)).lineSpacing(3)
                            .foregroundStyle(clip.kind == .link ? Color.accentColor : Color.primary)
                            .fixedSize(horizontal:false,vertical:true)
                            .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                            .onTapGesture(perform:beginEdit).help("Click to edit")
                    } else {
                    Text(verbatim:expanded ? clip.text : String(clip.text.prefix(480)))
                        .font(.system(size:14)).lineSpacing(3)
                        .foregroundStyle(clip.kind == .link ? Color.accentColor : Color.primary)
                        .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    }
                    if clip.kind == .files {
                        ForEach(clip.text.components(separatedBy:"\n").map { URL(fileURLWithPath:$0) }.filter(VoiceSource.accepts),id:\.self) { file in
                            Button { transcribe(file) } label: {
                                Label(clip.text.contains("\n") ? "Transcribe " + file.lastPathComponent : "Transcribe",systemImage:"waveform")
                            }
                        }
                    }
                    if clip.text.prefix(481).count > 480 {
                        Button(expanded ? "Show Less" : "Show More") { expanded.toggle() }.buttonStyle(.link)
                    }
                }
                if !inline { metadata }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,1)
            if !inline { rowTools }
        }.padding(.horizontal,12).padding(.vertical,14)
        .background(selected ? Color.accentColor.opacity(0.105) : Color.primary.opacity(hovered ? 0.045 : 0),in:RoundedRectangle(cornerRadius:16,style:.continuous))
        .onHover { hovered = $0 }
        .contentShape(Rectangle()).onTapGesture(perform:select).contextMenu { actions }
        .sheet(isPresented:$editing) { ClipEditor(history:history,original:clip.readable ?? "") }
        .alert("New Collection",isPresented:$collecting) {
            TextField("Collection name",text:$name)
            Button("Cancel",role:.cancel) {}
            Button("Add & Pin") { history.collect(clip,name.trimmingCharacters(in:.whitespacesAndNewlines)) }
                .disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        } message: { Text("Clips added to a collection are pinned to protect them from cleanup.") }
        .onAppear {
            if clip.kind == .image, let data = history.payload(clip) { image = NSImage(data:data) }
        }
    }
}

func mountShelf(_ window:NSWindow, _ shelf:Shelf) {
    let host = NSHostingView(rootView:shelf)
    window.contentView = host
    window.setContentSize(shelfSize)
}
