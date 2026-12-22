import SwiftUI
import ImageIO

enum ScreenshotTag {
    static func matches(_ data:Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any],
              let exif = properties[kCGImagePropertyExifDictionary as String] as? [String:Any],
              let comment = exif[kCGImagePropertyExifUserComment as String] as? String else { return false }
        return comment.trimmingCharacters(in:.whitespacesAndNewlines).lowercased().hasPrefix("screenshot")
    }
}

extension Notification.Name {
    static let openScreenshot = Notification.Name("ClipShelf.openScreenshot")
}

private struct Thumbnail:View {
    let image:NSImage
    let open:()->Void
    let dismiss:()->Void
    let hover:(Bool)->Void
    @State private var over = false

    var body:some View {
        Image(nsImage:image).resizable().scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius:4,style:.continuous))
            .padding(4).background(Color.white,in:RoundedRectangle(cornerRadius:8,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(.black.opacity(0.18)))
            .shadow(color:.black.opacity(0.36),radius:6,y:2)
            .contentShape(Rectangle())
            .onTapGesture(perform:open)
            .onDrag { NSItemProvider(object:image) }
            .accessibilityLabel("Open screenshot in Mac Clip")
            .overlay(alignment:.topLeading) {
                if over {
                    Button(action:dismiss) {
                        Image(systemName:"xmark.circle.fill").font(.system(size:18))
                            .symbolRenderingMode(.palette).foregroundStyle(.white,Color.black.opacity(0.8))
                    }.buttonStyle(.plain).offset(x:-6,y:-6).accessibilityLabel("Dismiss screenshot")
                }
            }
            .padding(12)
            .onHover { over = $0; hover($0) }
    }
}

@MainActor final class ScreenshotPreview {
    private(set) var panel:NSPanel?
    private var timeout:DispatchWorkItem?
    var open:((NSImage)->Void)?

    func show(_ image:NSImage) {
        let screens = NSScreen.screens
        guard let screen = screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)}) ?? NSScreen.main,
              image.size.width > 0, image.size.height > 0 else { return }
        dismiss(animated:false)
        let scale = min(188/image.size.width,126/image.size.height)
        let size = NSSize(width:ceil(image.size.width*scale)+32,height:ceil(image.size.height*scale)+32)
        let area = screen.visibleFrame
        let frame = NSRect(x:area.maxX-size.width-7,y:area.minY+6,width:size.width,height:size.height)
        let p = NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.isReleasedWhenClosed = false
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.sharingType = .none
        p.animationBehavior = .none
        let view = Thumbnail(image:image,open:{ [weak self] in
            self?.dismiss(animated:false)
            self?.open?(image)
        },dismiss:{ [weak self] in self?.dismiss() },hover:{ [weak self] inside in
            self?.timeout?.cancel()
            if !inside { self?.scheduleDismiss() }
        }).frame(width:size.width,height:size.height)
        p.contentView = NSHostingView(rootView:view)
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        p.setFrame(reduce ? frame : frame.offsetBy(dx:36,dy:-8),display:false)
        p.alphaValue = 0
        panel = p
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = reduce ? 0.08 : 0.2
            animation.timingFunction = CAMediaTimingFunction(name:.easeOut)
            p.animator().alphaValue = 1
            if !reduce { p.animator().setFrame(frame,display:true) }
        }
        scheduleDismiss()
    }

    private func scheduleDismiss() {
        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline:.now()+5,execute:work)
    }
    func dismiss(animated:Bool = true) {
        timeout?.cancel()
        timeout = nil
        guard let p = panel else { return }
        panel = nil
        guard animated else { p.orderOut(nil); return }
        p.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = 0.18
            animation.timingFunction = CAMediaTimingFunction(name:.easeIn)
            p.animator().alphaValue = 0
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                p.animator().setFrame(p.frame.offsetBy(dx:p.frame.width,dy:0),display:true)
            }
        } completionHandler: { p.orderOut(nil) }
    }
}
