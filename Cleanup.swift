import UniformTypeIdentifiers
import SwiftUI

enum CleanupPeriod: String, CaseIterable, Codable {
    case never = "Never"
    case daily = "Every 24 hours"
    case weekly = "Every 7 days"
    case monthly = "Every month"
}

struct CleanupSchedule: Codable {
    let period: CleanupPeriod
    let anchor: Date
    var completed = 0

    func deadline(_ number:Int) -> Date? {
        switch period {
        case .never: return nil
        case .daily: return anchor.addingTimeInterval(Double(number) * 86400)
        case .weekly: return anchor.addingTimeInterval(Double(number) * 604800)
        case .monthly:
            return Calendar(identifier:.gregorian).date(byAdding:.month,value:number,to:anchor)
        }
    }
    var next: Date? { deadline(completed + 1) }
}

struct CleanupSettings: View {
    @ObservedObject var history: History
    @Environment(\.dismiss) private var dismiss
    @AppStorage("whatsAppCopyEnabled") private var enabled = false
    @AppStorage("whatsAppStarCopy") private var starCopy = false
    @AppStorage("whatsAppBubbleDetection") private var detectBubble = false
    @State private var section = 0
    @State private var pendingLimit:Int?
    private var general:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("Unpinned history"); Spacer()
                Picker("",selection:Binding(get:{history.prefs.limit},set:{ limit in
                    if limit < history.items.filter({!$0.pinned}).count { pendingLimit = limit }
                    else { history.prefs.limit = limit }
                })) {
                    ForEach([100,250,500,1000,2500,5000,10000],id:\.self) { n in Text("\(n) clips").tag(n) }
                }.labelsHidden().frame(width:144)
            }
            .alert("Remove older unpinned clips?",isPresented:Binding(get:{pendingLimit != nil},set:{if !$0 { pendingLimit = nil }})) {
                Button("Cancel",role:.cancel) {}
                Button("Reduce History",role:.destructive) { if let limit = pendingLimit { history.prefs.limit = limit; history.enforceLimits() } }
            }
            HStack {
                Text("Clear unpinned clips"); Spacer()
                Picker("",selection:Binding(get:{history.schedule.period},set:{history.setCleanup($0)})) {
                    ForEach(CleanupPeriod.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width:144)
            }
            if let date = history.schedule.next { Text("Next cleanup \(date.formatted())").foregroundStyle(.secondary) }
            Text("Cleanup keeps pinned items and the Mac clipboard. Right-click an app to set a shorter retention period.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            ForEach(history.prefs.days.keys.sorted(),id:\.self) { app in
                HStack { Text(app); Spacer(); Text("\(history.prefs.days[app] ?? 0) days"); Button("Reset") { history.prefs.days[app] = nil } }
            }
            Divider()
            Toggle("Keep deleted clips for 5 minutes",isOn:$history.prefs.trash)
            ScreenshotOptions()
            Toggle("Index screenshot text and QR codes",isOn:$history.prefs.scan)
            if history.indexing { ProgressView("Indexing images on this Mac…").controlSize(.small) }
            Toggle("Show related English search results",isOn:$history.prefs.semantic)
            Text("Related results use the English language model on your Mac.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
    private var privacy:some View {
        VStack(alignment:.leading,spacing:12) {
            Toggle("Skip likely codes, payment numbers and API keys",isOn:$history.prefs.protect)
            Text("Checks copied text before saving. Some secrets can still pass through. Use exclusions or pause for private work.").foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
            Picker("Clear detected text from the Mac clipboard",selection:$history.prefs.secretSeconds) {
                Text("Never").tag(0)
                Text("After 30s").tag(30)
                Text("After 1 min").tag(60)
            }.disabled(!history.prefs.protect)
            Toggle("Require Touch ID or Mac password when opening history",isOn:$history.prefs.lock)
            Toggle("Request window privacy during screen sharing",isOn:$history.prefs.mask)
            Text("Some capture tools can still show the window.").font(.caption).foregroundStyle(.secondary)
            Divider()
            HStack {
                Text("Excluded apps").font(.headline)
                Spacer()
                Button("Add Application…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.applicationBundle]
                    panel.directoryURL = URL(fileURLWithPath:"/Applications")
                    if panel.runModal() == .OK, let app = panel.url, let id = Bundle(url:app)?.bundleIdentifier { history.exclude(id) }
                }
            }
            Text("Exclusions apply to future captures. Source detection is an estimate.").font(.callout).foregroundStyle(.secondary)
            ForEach(history.prefs.excluded.sorted(),id:\.self) { id in
                HStack { Text(id); Spacer(); Button("Allow") { history.prefs.excluded.remove(id) } }
            }
        }
    }
    private var audio:some View {
        VStack(alignment:.leading,spacing:18) {
            SpeechOptions()
            Divider()
            VStack(alignment:.leading,spacing:10) {
                Toggle("Copy WhatsApp voice notes",isOn:$enabled)
                    .onChange(of:enabled) { _ in
                        NotificationCenter.default.post(name:.whatsAppMenuSettings,object:nil)
                    }
                Text("Press ⌥⌘C in WhatsApp or use Mac Clip’s More menu. Choose a local note by time and duration, then paste with ⌘V. No Accessibility access or extra audio file required.")
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
                Text("Uses local media paths, timestamps and durations across chats. No message text is queried.")
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
                if enabled {
                    Toggle("Star to Copy",isOn:$starCopy)
                        .onChange(of:starCopy) { _ in
                            NotificationCenter.default.post(name:.whatsAppMenuSettings,object:nil)
                        }
                    Text("While WhatsApp is in front, choose Star from a voice note’s menu to copy it. Unstar then star again to repeat. Stars from linked devices can also trigger a copy.")
                        .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
                    Toggle("Also detect right-clicked notes with Accessibility",isOn:$detectBubble)
                        .onChange(of:detectBubble) { _ in
                            NotificationCenter.default.post(name:.whatsAppMenuSettings,object:nil)
                        }
                    if detectBubble && !AXIsProcessTrusted() {
                        Text("Right-click detection needs Accessibility. The picker still works with ⌥⌘C.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    var body:some View {
        VStack(spacing:16) {
            HStack {
                Text("Settings").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
            Picker("Settings",selection:$section) {
                Text("History").tag(0)
                Text("Privacy").tag(1)
                Text("Audio").tag(2)
                Text("Backup").tag(3)
            }.labelsHidden().pickerStyle(.segmented)
            ScrollView {
                Group {
                    switch section {
                    case 0: general
                    case 1: privacy
                    case 2: audio
                    default: BackupView(history:history)
                    }
                }.toggleStyle(.switch).padding(18).frame(maxWidth:.infinity,alignment:.leading)
                    .background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:16))
            }
            HStack {
                Text("\(history.items.count) clips · " + ByteCountFormatter.string(fromByteCount:history.storage,countStyle:.file) + " on disk").foregroundStyle(.secondary)
                Spacer()
            }
        }.padding(20).frame(width:530,height:510).background(Color(nsColor:.windowBackgroundColor))
        .onExitCommand { dismiss() }
    }
}
