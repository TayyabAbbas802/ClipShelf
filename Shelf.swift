import SwiftUI

struct Shelf: View {
    @ObservedObject var history: History
    let close: () -> Void
    @State private var query = ""
    @State private var filter = "All"
    @State private var appID: String? = AppGroup.allID
    @State private var selected: String?
    @State private var voice:VoiceSource?
    @State private var imageClip: ImageClip?
    @State private var settings = false
    @State private var queueOpen = false
    @State private var snippet = false
    @State private var trash = false
    @State private var collection:String?
    @State private var range = 0
    @State private var retentionApp = ""
    @State private var retentionDays = 0
    @State private var similar = Set<String>()
    @State private var meaningUnavailable = false
    @State private var clearing = false
    @FocusState private var searching: Bool
    private var results: [Clip] {
        let words = normalized(query.trimmingCharacters(in:.whitespacesAndNewlines))
        let cutoff = Date().addingTimeInterval(-86400*Double(range))
        let filtered = history.items.filter { item in
            (collection == nil || item.collection == collection) && (range == 0 || item.date >= cutoff) &&
            (filter == "All" || (filter == "Pinned" && item.pinned) || item.kind.rawValue == filter)
        }
        if words.isEmpty { return filtered }
        return filtered.filter { $0.score(words) >= 0 || (history.prefs.semantic && similar.contains($0.id)) }
    }
    func restore(_ item: Clip) {
        if history.copy(item,to:.general) { close() }
        else { history.error = item.voiceURL == nil ? "Couldn’t copy this item." : "The original voice note is unavailable. Load it in WhatsApp and copy it again." }
    }
    @ViewBuilder private func appSection(_ groups:[AppGroup], pinned:Bool) -> some View {
        if !groups.isEmpty {
            Section(pinned ? "Pinned" : "Apps") {
                ForEach(groups) { group in
                    AppRow(group:group,pinned:pinned).tag(group.id)
                        .contextMenu {
                            Button("Exclude Future Copies") { history.exclude(group.id) }
                            Menu("Keep Unpinned Clips") {
                                Button("Use Global Settings") { history.prefs.days[group.id] = nil }
                                ForEach([1,7,30],id:\.self) { d in
                                    Button("Up to \(d) days") { retentionApp = group.id; retentionDays = d }
                                }
                            }
                            Divider()
                            Button(pinned ? "Unpin App" : "Pin App") {
                                history.updateSidebar { $0.toggle(group.id) }
                            }
                        }
                }.onMove { offsets, target in
                    let all = AppGroup.grouped(history.items).map(\.id)
                    history.updateSidebar {
                        $0.move(groups.map(\.id), pinned:pinned, from:offsets, to:target, all:all)
                    }
                }
            }
        }
    }
    private let folderPrefix = "folder:"
    private let orderPrefix = "sequence:"
    private var librarySelection:Binding<String?> {
        Binding(get:{ appID },set:{ id in
            guard let id else { return }
            appID = id
            selected = nil
            if id.hasPrefix(folderPrefix) || id.hasPrefix(orderPrefix) { query = ""; range = 0; filter = "All"; collection = nil }
            if id.hasPrefix(orderPrefix) {
                history.loadSequence(String(id.dropFirst(orderPrefix.count)))
            }
        })
    }
    private func libraryGroup(_ clips:[Clip]) -> AppGroup? {
        guard let id = appID else { return nil }
        if id.hasPrefix(orderPrefix) {
            let visible = Set(clips.map(\.id))
            let name = String(id.dropFirst(orderPrefix.count))
            return AppGroup(id:id,clips:history.ordered(name).filter { visible.contains($0.id) })
        }
        if id.hasPrefix(folderPrefix) {
            let name = String(id.dropFirst(folderPrefix.count))
            return AppGroup(id:id,clips:clips.filter{$0.collection == name})
        }
        return nil
    }
    @ViewBuilder private var library:some View {
        if !history.sequences.isEmpty {
            Section("Saved Sequences") {
                ForEach(history.sequences,id:\.self) { name in
                    Label(name,systemImage:"list.number").foregroundStyle(.primary).lineLimit(1).padding(.vertical,4).tag(orderPrefix+name)
                        .contextMenu {
                            Button("Use Sequence") { librarySelection.wrappedValue = orderPrefix+name }
                            Button("Edit Sequence…") { librarySelection.wrappedValue = orderPrefix+name; queueOpen = true }
                            Button("Remove Sequence…",role:.destructive) { removing = name }
                        }
                }
            }
        }
        if !history.collections.isEmpty {
            Section("Collections") {
                ForEach(history.collections,id:\.self) { name in
                    Label(name,systemImage:name == "Snippets" ? "text.quote" : "folder")
                        .foregroundStyle(.primary).lineLimit(1).padding(.vertical,4).tag(folderPrefix+name)
                }
            }
        }
    }
    @State private var removing:String?
    @AppStorage("whatsAppCopyEnabled") private var showNotes = false
    @AppStorage("sidebarWidth") private var sideWidth = 244.0
    @State private var resizeAnchor:Double?
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    private var resizeHandle:some View {
        Color.clear.frame(width:9).contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged { action in
                if resizeAnchor == nil { resizeAnchor = sideWidth }
                sideWidth = min(300,max(220,(resizeAnchor ?? 244)+action.translation.width))
            }.onEnded { _ in resizeAnchor = nil })
            .onTapGesture(count:2) { sideWidth = 244 }
            .accessibilityLabel("Resize sidebar")
    }
    private var mainTools:some View {
        HStack(spacing:2) {
            Button { snippet = true } label: { ShelfSymbol(symbol:"square.and.pencil",size:32) }
                .keyboardShortcut("n").help("New Snippet (⌘N)").accessibilityLabel("New Snippet")
            Button { voice = VoiceSource(file:nil) } label: { ShelfSymbol(symbol:"waveform",size:32) }
                .keyboardShortcut("t",modifiers:[.command,.shift]).help("Transcribe Audio (⇧⌘T)").accessibilityLabel("Transcribe Audio")
            Divider().frame(height:16).padding(.horizontal,3)
            Button { queueOpen = true } label: {
                HStack(spacing:4) {
                    Image(systemName:"list.number").font(.system(size:14,weight:.medium))
                    if !history.queue.isEmpty { Text(history.queue.count.formatted()).font(.body.bold()).monospacedDigit() }
                }.padding(.horizontal,9).frame(height:32)
                .foregroundStyle(history.queue.isEmpty ? Color.primary : Color.accentColor)
                .contentShape(Capsule())
            }.accessibilityLabel("Paste Queue").help("Paste Queue")
        }.buttonStyle(.plain).padding(3).shelfSurface(18).fixedSize()
    }
    private func groupHeader(_ group:AppGroup) -> some View {
        let sequence = group.id.hasPrefix(orderPrefix)
        let folder = group.id.hasPrefix(folderPrefix)
        let name = group.id == AppGroup.allID ? "All" : sequence ? String(group.id.dropFirst(orderPrefix.count)) : folder ? String(group.id.dropFirst(folderPrefix.count)) : group.id
        let pinned = history.sidebar.pins.contains(group.id)
        return HStack(spacing:10) {
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:7) {
                    Text(name).font(.system(size:23,weight:.bold)).lineLimit(1).help(name)
                    if group.id != AppGroup.allID && !folder && !sequence {
                        Button { history.updateSidebar { $0.toggle(group.id) } } label: {
                            ShelfSymbol(symbol:pinned ? "pin.fill" : "pin",size:25,tint:pinned ? Color.accentColor : Color.secondary)
                        }.buttonStyle(.plain).help(pinned ? "Unpin App" : "Pin App")
                         .accessibilityLabel(pinned ? "Unpin App" : "Pin App")
                    }
                }
                Text(group.clips.count == 1 ? "1 clip" : "\(group.clips.count) clips")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
            if sequence {
                Button("Use Sequence") { history.loadSequence(name) }.buttonStyle(.borderedProminent)
                Button("Edit…") { history.loadSequence(name); queueOpen = true }
            } else { mainTools }
        }.padding(.leading,19).padding(.trailing,18).frame(height:80)
          .background(DragRegion())
    }
    private var queueBanner:some View {
        HStack(spacing:8) {
            Button { queueOpen = true } label: {
                HStack(spacing:9) {
                    Image(systemName:history.pasteWarning ? "exclamationmark.triangle.fill" : "list.number")
                        .foregroundStyle(history.pasteWarning ? Color.orange : Color.accentColor)
                    Text("\(history.queue.count) queued").fontWeight(.semibold)
                    Text(history.pasteWarning ? "Enable Accessibility" : "⌘V to paste next")
                        .foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength:0)
                    Image(systemName:"chevron.up").font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.help("Open Paste Queue")
            Divider().frame(height:16)
            Button { history.clearQueue() } label: { ShelfSymbol(symbol:"xmark",size:28,tint:.secondary) }
                .help("Clear queue and return to normal paste").accessibilityLabel("Clear queue")
        }.buttonStyle(.plain).padding(.leading,16).padding(.trailing,7).padding(.vertical,7)
            .shelfSurface(20).padding(.horizontal,16).padding(.bottom,14).padding(.top,6)
    }
    private func sidebar(_ apps:[AppGroup],_ rows:[Clip],_ active:Clip?) -> some View {
        return VStack(spacing:0) {
            HStack {
                Spacer()
                Text("Mac Clip").font(.system(size:13,weight:.semibold)).foregroundStyle(.primary)
                Spacer()
            }.padding(.leading,52).frame(height:34).background(DragRegion())
             .overlay(alignment:.leading) {
                 ShelfWindowControls().frame(width:54,height:22).padding(.leading,10)
             }
            HStack(spacing:7) {
                HStack(spacing:6) {
                    Image(systemName:"magnifyingglass").foregroundStyle(searching ? Color.accentColor : Color.secondary)
                    TextField(filter == "All" ? "Search clips" : "Search " + filter,text:$query)
                        .textFieldStyle(.plain).focused($searching)
                        .onSubmit { if let active { restore(active) } }
                        .onMoveCommand { direction in
                            guard let active, let i = rows.firstIndex(where: {$0.id == active.id}) else { return }
                            if direction == .down || direction == .up {
                                selected = rows[max(0,min(rows.count-1,i + (direction == .down ? 1 : -1)))].id
                            }
                        }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }.padding(.horizontal,11).frame(height:32).background(Color(nsColor:.textBackgroundColor).opacity(0.68),in:Capsule()).overlay(Capsule().strokeBorder(Color.primary.opacity(0.09),lineWidth:0.7)).foregroundStyle(.primary)
                Menu {
                    Picker("Show",selection:$filter) {
                        ForEach(["All","Pinned","Text","Link","Image","Files"],id:\.self) { Text($0) }
                    }.pickerStyle(.inline)
                    Divider()
                    Picker("When",selection:$range) {
                        Text("Any time").tag(0)
                        Text("Last 24 hours").tag(1)
                        Text("Last week").tag(7)
                        Text("Last 30 days").tag(30)
                    }
                    if !history.collections.isEmpty {
                        Menu("Collections") {
                            Button("All Collections") { collection = nil }
                            ForEach(history.collections,id:\.self) { n in Button(n) { collection = n } }
                        }
                    }
                } label: {
                    Image(systemName:filter == "All" ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        .foregroundStyle(filter == "All" ? Color.secondary : Color.accentColor)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Filter clips").accessibilityLabel("Filter clips")
            }.padding(.horizontal,13).frame(height:49)
            if collection != nil || range > 0 || filter != "All" {
                HStack {
                    Text([collection,range > 0 ? "Last \(range)d" : nil,filter == "All" ? nil : filter].compactMap{$0}.joined(separator:" · ")).lineLimit(1)
                    Spacer()
                    Button { collection = nil; range = 0; filter = "All" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
                }.font(.callout).padding(.horizontal,16).padding(.bottom,8)
            }
            if meaningUnavailable { Text("Using keyword search").font(.caption).foregroundStyle(.secondary) }
            ScrollViewReader { proxy in
                List(selection:librarySelection) {
                    HStack(spacing:9) {
                        Image(systemName:"tray.full").font(.system(size:17)).frame(width:26,height:26)
                        Text("All").font(.system(size:13,weight:.medium))
                        Spacer()
                        Text(apps.reduce(0) { $0 + $1.clips.count }.formatted())
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }.padding(.vertical,3).contentShape(Rectangle()).tag(AppGroup.allID)
                     .help("Clips from every app, newest first")
                    appSection(apps.filter { history.sidebar.pins.contains($0.id) },pinned:true)
                    library
                    appSection(apps.filter { !history.sidebar.pins.contains($0.id) },pinned:false)
                }.listStyle(.sidebar).scrollContentBackground(.hidden)
                 .onChange(of:appID) { id in if let id { proxy.scrollTo(id) } }
            }
            Divider().padding(.horizontal,16)
            HStack(spacing:4) {
                Button { history.pause(history.paused ? 0 : -1) } label: {
                    HStack(spacing:7) {
                        Image(systemName:history.paused ? "play.circle.fill" : "pause.circle")
                            .font(.system(size:16)).foregroundStyle(history.paused ? Color.orange : Color.secondary)
                        Text(history.paused ? "Paused" : "Capturing").font(.callout.weight(.medium))
                    }.frame(height:30).contentShape(Rectangle())
                }.help(history.paused ? "Resume capture" : "Pause capture").accessibilityLabel(history.paused ? "Resume capture" : "Pause capture")
                Spacer()
                Button { settings = true } label: {
                    ShelfSymbol(symbol:"gearshape")
                }.keyboardShortcut(",").help("Settings…").accessibilityLabel("Settings")
                Menu {
                    Button("New Snippet…") { snippet = true }
                    Button("Transcribe Audio…") { voice = VoiceSource(file:nil) }
                    if showNotes {
                        Button("Copy WhatsApp Voice Note…") {
                            NotificationCenter.default.post(name:.browseWhatsAppNotes,object:nil)
                        }
                    }
                    Button("Paste Queue…") { queueOpen = true }
                    Menu("Pause Capture") {
                        ForEach([5,15,60],id:\.self) { n in Button("\(n) minutes") { history.pause(n) } }
                    }
                    Button("Recently Deleted…") { trash = true }
                    if let d = history.deleted.first { Button("Undo Delete") { history.recover(d) } }
                    Divider()
                    if !history.sidebar.manual.isEmpty {
                        Button("Sort Unpinned Apps by Recent Activity") {
                            history.updateSidebar { $0.manual = [] }
                        }
                        Divider()
                    }
                    Button("Clear Unpinned Clips…") { clearing = true }
                    Divider()
                    Button("Quit Mac Clip") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: { ShelfSymbol(symbol:"ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More actions")
            }.foregroundStyle(.secondary).buttonStyle(.plain).padding(.leading,16).padding(.trailing,10).frame(height:47)
        }.shelfSurface(22,sidebar:true)
    }
    private func detail(_ group:AppGroup,_ active:Clip) -> some View {
        VStack(spacing:0) {
            groupHeader(group)
            Divider().padding(.horizontal,18)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing:2) {
                        ForEach(group.clips) { clip in
                            MessageRow(clip:clip,history:history,selected:clip.id == active.id,showSource:group.id == AppGroup.allID,
                                       transcribe:{ voice = VoiceSource(file:$0) },
                                       readText:{ image in
                                           selected = clip.id
                                           imageClip = ImageClip(image,id:clip.id)
                                           if imageClip == nil { history.error = "Couldn’t open the image." }
                                       },copy:{ restore(clip) },select:{ selected = clip.id })
                                .id(clip.id)
                            if clip.id != group.clips.last?.id { Divider().padding(.leading,58).padding(.trailing,12) }
                        }
                    }.padding(.horizontal,8).padding(.vertical,10)
                }.onChange(of:active.id) { id in proxy.scrollTo(id) }
                 .onChange(of:group.clips.first?.id) { id in
                     if let id { proxy.scrollTo(id,anchor:.top) }
                 }
            }
        }.id(group.id)
        .background {
            Group {
                Button("Copy") { restore(active) }.keyboardShortcut(.defaultAction)
                Button("Queue") { history.enqueue(active) }.keyboardShortcut("j")
                Button("Pin") { history.pin(active) }.keyboardShortcut("p")
                Button("Delete") { history.remove(active) }.keyboardShortcut(.delete,modifiers:.command)
            }.opacity(0).accessibilityHidden(true)
        }
    }
    private func layout(_ apps:[AppGroup], _ group:AppGroup?, _ rows:[Clip], _ active:Clip?) -> some View {
        HStack(spacing:0) {
            sidebar(apps,rows,active).frame(width:sideWidth).padding(.leading,9).padding(.vertical,9)
            resizeHandle
            VStack(spacing:0) {
            Group {
                if let group, let active { detail(group,active) }
                else {
                    VStack(spacing:10) {
                        HStack {
                            Text(appID == AppGroup.allID ? "All" : "Clipboard").font(.system(size:23,weight:.bold))
                            Spacer()
                            mainTools
                        }.padding(.horizontal,18).frame(height:80).background(DragRegion())
                        Spacer()
                        Image(systemName:history.items.isEmpty ? "doc.on.clipboard" : "magnifyingglass")
                            .font(.system(size:46,weight:.light)).foregroundStyle(.secondary).padding(.bottom,4)
                        Text(history.items.isEmpty ? "No Clips Yet" : "No Results").font(.title2.bold())
                        Text(history.items.isEmpty ? "Copy text, links, images or files to see them here." : "Try another search or change the filter.")
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                        if !history.items.isEmpty { Button("Show All Clips") { appID = AppGroup.allID; filter = "All"; range = 0; collection = nil; query = "" }.padding(.top,4) }
                        Spacer()
                    }
                }
            }.frame(minWidth:375,maxWidth:.infinity,maxHeight:.infinity)
            VStack(spacing:0) {
                if !history.queue.isEmpty { queueBanner.transition(.opacity) }
            }.animation(reducedMotion ? nil : .easeOut(duration:0.16),value:history.queue.isEmpty)
            }.padding(.trailing,7)
        }.frame(minWidth:706,minHeight:442)
        .background(Color(nsColor:.textBackgroundColor))
        .ignoresSafeArea(.container,edges:.top)

        .background {
            Button("Find Clips") { searching = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true)
        }
    }

    private var searchTaskID:String {
        [query, String(history.prefs.semantic), String(history.prefs.scan), String(history.items.count), String(history.indexing)].joined(separator:"|")
    }

    var body: some View {
        let clips = results
        let apps = history.sidebar.sorted(AppGroup.grouped(clips))
        let group:AppGroup? = libraryGroup(clips) ?? apps.first { $0.id == appID } ?? AppGroup.all(clips)
        let rows = group?.clips ?? []
        let active = rows.first(where: { $0.id == selected }) ?? rows.first
        layout(apps,group,rows,active)
        .onAppear { searching = true; appID = group?.id; selected = active?.id }
        .onChange(of:group?.id) { id in appID = id; selected = rows.first?.id }
        .onChange(of:rows.first?.id) { selected = $0 }
        .task(id:searchTaskID) {
            similar = []; meaningUnavailable = false
            guard history.prefs.semantic, query.count >= 3 else { return }
            do { try await Task.sleep(nanoseconds:320_000_000) } catch { return }
            let matches = await history.related.find(query,clips:history.items)
            guard !Task.isCancelled else { return }
            similar = matches ?? []
            meaningUnavailable = matches == nil
        }
        .onChange(of:query) { _ in selected = rows.first?.id }
        .onChange(of:filter) { _ in selected = rows.first?.id }
        .onChange(of:active?.id) { selected = $0 }
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didBecomeKeyNotification)) { event in
            guard (event.object as? NSWindow)?.title == "Mac Clip" else { return }
            if libraryGroup(history.items) == nil {
                query = ""; filter = "All"; range = 0; collection = nil
                appID = AppGroup.allID; selected = history.items.first?.id; searching = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:.openScreenshot)) { event in
            if let image = event.object as? NSImage { imageClip = ImageClip(image,id:UUID().uuidString) }
        }
        .dropDestination(for:URL.self) { urls,_ in
            guard voice == nil, let file = urls.first(where:VoiceSource.accepts) else { return false }
            voice = VoiceSource(file:file)
            return true
        }
        .sheet(isPresented:$queueOpen) { QueueView(history:history) }
        .sheet(isPresented:$trash) { RecentlyDeleted(history:history) }
        .sheet(isPresented:$snippet) { ClipEditor(history:history,original:"") }
        .sheet(item:$voice) { VoiceGate(source:$0) }
        .sheet(isPresented:$settings) { CleanupSettings(history:history) }
        .sheet(item:$imageClip) { ImageTextView(clip:$0) }
        .onExitCommand { close() }
        .alert("Remove saved sequence?",isPresented:Binding(get:{removing != nil},set:{if !$0 { removing = nil }})) {
            Button("Cancel",role:.cancel) {}
            Button("Remove",role:.destructive) {
                if let name = removing, history.saveSequence(name,remove:true) { appID = AppGroup.allID }
            }
        } message: { Text("The clips will stay in your history and keep their pins.") }
        .alert("Limit history for " + retentionApp + "?",isPresented:Binding(get:{retentionDays > 0},set:{ if !$0 { retentionDays = 0 } })) {
            Button("Cancel",role:.cancel) {}
            Button("Apply Limit",role:.destructive) { history.prefs.days[retentionApp] = retentionDays }
        } message: { Text("Unpinned clips older than \(retentionDays) days will be permanently removed, including existing clips.") }
        .alert("Clear unpinned clips from all apps?",isPresented:$clearing) {
            Button("Cancel",role:.cancel) {}
            Button("Clear",role:.destructive) { history.clear() }
        }
        .alert("Mac Clip",isPresented:Binding(get:{ history.error != nil },set:{ if !$0 { history.error = nil } })) { Button("OK") {} } message: { Text(history.error ?? "") }
    }
}
