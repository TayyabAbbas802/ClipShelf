import AppKit
import ImageIO

// Watch the save directory, without recording the display or intercepting keys.
final class ScreenshotFolder: @unchecked Sendable {
    static let tag = "com.apple.metadata:kMDItemIsScreenCapture"
    private let folder:URL
    private let queue = DispatchQueue(label:"local.clipshelf.screenshots",qos:.userInitiated)
    private var source:DispatchSourceFileSystemObject?
    private var known = Set<String>()
    private var generation = 0
    private let deliver:(Data)->Void

    init(_ folder:URL,deliver:@escaping (Data)->Void) {
        self.folder = folder
        self.deliver = deliver
    }
    func start(ready:@escaping (Bool)->Void) {
        queue.async { [self] in
            let fd = open(folder.path,O_EVTONLY | O_CLOEXEC)
            guard fd >= 0 else { ready(false); return }
            let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.rename,.delete,.revoke],queue:queue)
            source = s
            s.setCancelHandler { close(fd) }
            s.setEventHandler { [weak self] in
                guard let self, let active = self.source else { return }
                if !active.data.intersection([.rename,.delete,.revoke]).isEmpty {
                    active.cancel()
                    self.source = nil
                    ready(false)
                } else { self.scan() }
            }
            s.resume()
            guard let initial = names() else {
                s.cancel()
                source = nil
                ready(false)
                return
            }
            known = initial
            ready(true)
        }
    }
    func stop() {
        queue.async { [self] in source?.cancel(); source = nil }
    }
    private func names() -> Set<String>? {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath:folder.path) else { return nil }
        return Set(files.filter { !$0.hasPrefix(".") && ["png","jpg","jpeg","heic","heif","tif","tiff","gif"].contains(($0 as NSString).pathExtension.lowercased()) })
    }
    private func scan() {
        guard let current = names() else { return }
        let added = current.subtracting(known)
        known = current
        guard !added.isEmpty else { return }
        generation += 1
        let token = generation
        inspect(added.map { folder.appendingPathComponent($0) },token:token,attempt:0)
    }
    private func inspect(_ urls:[URL],token:Int,attempt:Int) {
        // Finder can announce the file before the image and metadata are complete.
        let delays = [60,120,250,500,1000]
        guard attempt < delays.count else { return }
        queue.asyncAfter(deadline:.now() + .milliseconds(delays[attempt])) { [weak self] in
            guard let self, self.source != nil, token == self.generation else { return }
            var latest:(Date,Data)?
            for url in urls {
                guard getxattr(url.path,Self.tag,nil,0,0,XATTR_NOFOLLOW) > 0,
                      let info = try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.creationDateKey,.fileSizeKey]),
                      info.isRegularFile == true, info.isSymbolicLink == false,
                      let created = info.creationDate, abs(created.timeIntervalSinceNow) < 90,
                      let size = info.fileSize, size > 0, size <= 128_000_000,
                      let bytes = try? Data(contentsOf:url),
                      let image = CGImageSourceCreateWithData(bytes as CFData,nil),
                      CGImageSourceGetStatus(image) == .statusComplete,
                      let frame = CGImageSourceCreateImageAtIndex(image,0,nil),
                      CGImageSourceGetStatusAtIndex(image,0) == .statusComplete else { continue }
                let png:Data
                if CGImageSourceGetType(image) as String? == "public.png" { png = bytes }
                else if let encoded = NSBitmapImageRep(cgImage:frame).representation(using:.png,properties:[:]) { png = encoded }
                else { continue }
                if latest == nil || created >= latest!.0 { latest = (created,png) }
            }
            if let latest { self.deliver(latest.1) }
            else { self.inspect(urls,token:token,attempt:attempt+1) }
        }
    }
}

@MainActor final class ScreenshotCopy {
    private weak var history:History?
    private var watcher:ScreenshotFolder?
    private var location:URL?
    private var timer:Timer?
    private var session = 0
    private var enabled:Bool { UserDefaults.standard.bool(forKey:"autoCopyScreenshots") }

    func start(_ history:History) {
        self.history = history
        UserDefaults.standard.register(defaults:["autoCopyScreenshots":true])
        NotificationCenter.default.addObserver(self,selector:#selector(refresh),name:.screenshotSettingChanged,object:nil)
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval:5,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }
    @objc private func refresh() {
        let folder = ScreenshotSettings.system.watchedFolder
        guard folder != location else { return }
        location = folder
        session += 1
        watcher?.stop()
        watcher = nil
        guard let folder else { return }
        let token = session
        let next = ScreenshotFolder(folder) { [weak self] data in
            DispatchQueue.main.async {
                guard let self, self.enabled, self.session == token, let history = self.history else { return }
                let app = NSWorkspace.shared.frontmostApplication
                history.copyScreenshot(data,to:.general,source:app?.localizedName ?? "Screenshot",bundleID:app?.bundleIdentifier)
            }
        }
        watcher = next
        next.start { [weak self] ok in
            DispatchQueue.main.async {
                guard let self, self.session == token else { return }
                UserDefaults.standard.set(!ok,forKey:"screenshotFolderUnavailable")
                if !ok { self.location = nil }
            }
        }
    }
}

extension Notification.Name {
    static let screenshotSettingChanged = Notification.Name("ClipShelf.screenshotSettingChanged")
}
