import SwiftUI

enum ScreenshotMode:Hashable {
    case clipboard, desktop, other
}

struct ScreenshotSettings {
    static let system = ScreenshotSettings(domain:"com.apple.screencapture",defaults:.standard)
    let domain:String
    let defaults:UserDefaults
    private let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop",isDirectory:true)
    private var autoCopy:Bool { defaults.object(forKey:"autoCopyScreenshots") as? Bool ?? true }

    private func destination() -> (target:String,folder:URL) {
        let keys = ["target","location"] as CFArray
        let values = CFPreferencesCopyMultiple(keys,domain as CFString,kCFPreferencesCurrentUser,kCFPreferencesAnyHost) as? [String:Any]
        let path = (values?["location"] as? String ?? desktop.path) as NSString
        let folder = URL(fileURLWithPath:path.expandingTildeInPath,isDirectory:true).standardizedFileURL
        return (values?["target"] as? String ?? "file",folder)
    }
    var mode:ScreenshotMode {
        let current = destination()
        if current.target == "clipboard" { return .clipboard }
        if current.target == "file", autoCopy, current.folder.path == desktop.standardizedFileURL.path { return .desktop }
        return .other
    }
    var showPreview:Bool {
        guard mode == .clipboard, defaults.object(forKey:"copyOnlyPreview") as? Bool != false else { return false }
        return (CFPreferencesCopyValue("show-thumbnail" as CFString,domain as CFString,kCFPreferencesCurrentUser,kCFPreferencesAnyHost) as? Bool) ?? true
    }
    var watchedFolder:URL? {
        let current = destination()
        return autoCopy && current.target == "file" ? current.folder : nil
    }
    @discardableResult func apply(_ mode:ScreenshotMode) -> Bool {
        guard mode != .other else { return false }
        let desktopMode = mode == .desktop
        var changes:[String:Any] = ["target":desktopMode ? "file" : "clipboard"]
        if desktopMode { changes["location"] = desktop.path }
        // Update only these keys. Keep unrelated macOS capture preferences intact.
        CFPreferencesSetMultiple(changes as CFDictionary,nil,domain as CFString,kCFPreferencesCurrentUser,kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(domain as CFString,kCFPreferencesCurrentUser,kCFPreferencesAnyHost),
              destination().target == (desktopMode ? "file" : "clipboard"),
              !desktopMode || destination().folder.path == desktop.standardizedFileURL.path else { return false }
        defaults.set(desktopMode,forKey:"autoCopyScreenshots")
        defaults.set(false,forKey:"screenshotFolderUnavailable")
        return true
    }
}

struct ScreenshotOptions:View {
    @State private var mode = ScreenshotSettings.system.mode
    @AppStorage("copyOnlyPreview") private var preview = true
    @State private var failed = false
    @AppStorage("screenshotFolderUnavailable") private var unavailable = false

    private func select(_ newMode:ScreenshotMode) {
        failed = !ScreenshotSettings.system.apply(newMode)
        mode = ScreenshotSettings.system.mode
        NotificationCenter.default.post(name:.screenshotSettingChanged,object:nil)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Text("Screenshots").font(.headline)
            Picker("Screenshots",selection:Binding(get:{mode},set:select)) {
                Text("Copy Only").tag(ScreenshotMode.clipboard)
                Text("Copy and Save to Desktop").tag(ScreenshotMode.desktop)
            }.labelsHidden().pickerStyle(.segmented)
            if mode == .clipboard {
                Toggle("Show Mac Clip floating preview",isOn:$preview)
            }
            if failed {
                Text("Couldn’t update macOS screenshot settings. Check ⇧⌘5 → Options.").foregroundStyle(.orange)
            } else if mode == .desktop && unavailable {
                Text("Allow Mac Clip to access your Desktop in Privacy & Security → Files and Folders.").foregroundStyle(.orange)
            } else {
                Text(mode == .clipboard ? "macOS copies screenshots directly to the clipboard without saving a file." :
                     mode == .desktop ? "macOS saves a file on your Desktop. Keep Mac Clip running to copy it too." :
                     "Using a different Mac setting. Choose a mode to change where macOS sends screenshots.")
                    .foregroundStyle(.secondary)
            }
        }.font(.callout).fixedSize(horizontal:false,vertical:true)
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            mode = ScreenshotSettings.system.mode
        }
    }
}
