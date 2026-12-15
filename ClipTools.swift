import SwiftUI

struct ClipEditor:View {
    @ObservedObject var history:History
    var original:String
    @State private var text = ""
    @State private var message = ""
    @State private var name = ""
    @Environment(\.dismiss) var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(original.isEmpty ? "New Snippet" : "Edit Before Copying").font(.title2.bold())
                Spacer()
                Menu("Tools") {
                    ForEach(TextTool.allCases,id:\.self) { t in
                        Button(t.rawValue) {
                            do { text = try t.apply(text); message = "" }
                            catch { message = error.localizedDescription }
                        }
                    }
                    Divider()
                    Button("Reset") { text = original; message = "" }
                }.fixedSize()
            }
            TextEditor(text:$text).font(.body).padding(8).background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:8))
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            HStack {
                Text("\(text.count) characters · \(text.split(whereSeparator: \.isWhitespace).count) words").foregroundStyle(.secondary)
                Spacer()
                TextField("Collection (optional)",text:$name).frame(width:170)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save as Snippet") {
                    history.storeText(text,source:"Snippets",collection:name.isEmpty ? "Snippets" : name)
                    if let error = history.error { message = error; history.error = nil } else { dismiss() }
                }.disabled(text.isEmpty)
                Button("Copy Plain Text") { history.writeText(text); dismiss() }.keyboardShortcut(.defaultAction).disabled(text.isEmpty)
            }
        }.padding(20).frame(width:540,height:365).background(Color(nsColor:.windowBackgroundColor)).onAppear { text = original }
    }
}

struct QueueView:View {
    @ObservedObject var history:History
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var saving = false
    @State private var failure = false
    @State private var separator = "\n"
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("Paste Queue",systemImage:"list.number").font(.title2.bold())
                Spacer()
                Button("Reverse") { history.queue.reverse() }.disabled(history.queue.count < 2)
                Button("Clear") { history.clearQueue() }.disabled(history.queue.isEmpty)
            }
            Text("Drag to reorder. Press ⌘V once per item in another app. The final paste clears the clipboard unless you’ve copied something new.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if history.pasteWarning || !AXIsProcessTrusted() {
                HStack {
                    Label("Allow Accessibility for ⌘V, or use Copy Next.",systemImage:"exclamationmark.triangle.fill").font(.callout).foregroundStyle(.primary,.orange)
                    Spacer()
                    Button("Open Settings…") {
                        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }.padding(10).background(Color.orange.opacity(0.10),in:RoundedRectangle(cornerRadius:12))
            }
            HStack {
                Text(history.sequenceName ?? "Unsaved queue").lineLimit(1).foregroundStyle(.secondary)
                Spacer()
                if let name = history.sequenceName {
                    Button("Update Sequence") {
                        if history.saveSequence(name) { dismiss() } else { failure = true }
                    }.disabled(history.queue.isEmpty)
                }
                Button("Save as Collection…") { name = ""; saving = true }.disabled(history.queue.isEmpty)
            }
            List {
                ForEach(history.queued) { clip in
                    HStack {
                        Text(String((history.queue.firstIndex(of:clip.id) ?? 0)+1)).font(.callout.bold()).monospacedDigit().foregroundColor(.white).frame(width:23,height:23).background(Color.accentColor,in:Circle())
                        SourceIcon(clip:clip,size:22)
                        Text(clip.title).lineLimit(1)
                        Spacer()
                        Image(systemName:"line.3.horizontal").foregroundStyle(.secondary)
                        Button { history.enqueue(clip) } label: { ShelfSymbol(symbol:"xmark.circle",tint:.secondary) }.buttonStyle(.plain).accessibilityLabel("Remove from queue")
                    }
                }.onMove { from,to in history.queue.move(fromOffsets:from,toOffset:to) }
            }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius:14))
              .overlay {
                if history.queue.isEmpty {
                    VStack(spacing:8) {
                        Image(systemName:"list.number").font(.title).foregroundStyle(.secondary)
                        Text("Queue is empty").font(.headline)
                        Text("Use ⌘J on a clip to add it here.").foregroundStyle(.secondary)
                    }
                }
              }
            HStack {
                Picker("Join",selection:$separator) {
                    Text("Lines").tag("\n")
                    Text("Commas").tag(", ")
                    Text("Tabs").tag("\t")
                    Text("Spaces").tag(" ")
                }.fixedSize()
                Button("Copy Combined") {
                    history.writeText(history.queued.compactMap(\.readable).joined(separator:separator)); history.clearQueue(); dismiss()
                }.disabled(history.queue.isEmpty || history.queued.contains{$0.readable == nil})
                Spacer()
                if history.pasteWarning || !AXIsProcessTrusted() {
                    Button("Copy Next") {
                        if let first = history.queued.first, history.copy(first,to:.general) { history.enqueue(first); dismiss() }
                    }.disabled(history.queue.isEmpty)
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width:600,height:456).background(Color(nsColor:.windowBackgroundColor))
        .alert("Save as Collection",isPresented:$saving) {
            TextField("Sequence name",text:$name)
            Button("Cancel",role:.cancel) {}
            Button("Save & Pin") {
                if history.saveSequence(name) { dismiss() } else { failure = true }
            }.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || history.sequences.contains(name.trimmingCharacters(in:.whitespacesAndNewlines)))
        } message: { Text("Choose a new name. Saving pins the clips and keeps their order in Saved Sequences.") }
        .alert("Couldn’t save this sequence.",isPresented:$failure) { Button("OK") {} }
    }
}

struct RecentlyDeleted:View {
    @ObservedObject var history:History
    @Environment(\.dismiss) var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Recently Deleted").font(.title2.bold())
            Text("Up to 10 individual deletions stay in memory for five minutes or until you quit.").foregroundStyle(.secondary)
            List(history.deleted) { d in
                HStack {
                    Text(d.clip.title).lineLimit(1)
                    Spacer()
                    Text(d.expires,style:.timer).foregroundStyle(.secondary)
                    Button("Restore") { history.recover(d) }
                }
            }
            HStack {
                Button("Forget All",role:.destructive) { history.deleted = [] }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width:510,height:315).background(Color(nsColor:.windowBackgroundColor))
    }
}

struct ClipActions:View {
    let clip:Clip
    @ObservedObject var history:History
    let edit:()->Void
    let collect:()->Void
    var body:some View {
        if let text = clip.readable {
            Button(clip.kind == .image ? "Copy Recognized Text" : "Copy Plain Text") { history.writeText(text) }
            Button("Edit Before Copying…",action:edit)
            if text.contains("{{date}}") || text.contains("{{time}}") {
                Button("Copy with Current Date & Time") { history.writeText((try? TextTool.date.apply(text)) ?? text) }
            }
        }
        Button(history.queue.contains(clip.id) ? "Remove from Queue" : "Add to Paste Queue") { history.enqueue(clip) }
        Menu("Collection") {
            ForEach(history.collections,id:\.self) { name in
                Button(name) { history.collect(clip,name) }
            }
            Button("New Collection…",action:collect)
            if clip.collection != nil { Button("Remove from Collection") { history.collect(clip,nil) } }
        }
        if clip.kind == .image, let data = history.payload(clip), let image = NSImage(data:data) {
            ShareLink(item:Image(nsImage:image),preview:SharePreview("Image",image:Image(nsImage:image)))
        } else if let text = clip.readable { ShareLink(item:text) }
    }
}
