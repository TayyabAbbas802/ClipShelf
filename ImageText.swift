import SwiftUI
import Vision
import VisionKit

struct ImageClip: Identifiable {
    let id: String
    let pixels: CGImage

    init?(_ image:NSImage, id:String) {
        guard let pixels = image.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return nil }
        self.id = id
        self.pixels = pixels
    }

    // Both SwiftUI drag locations and CGImage crops start at the top left.
    func crop(_ unit:CGRect) -> CGImage? {
        let rect = unit.intersection(CGRect(x:0,y:0,width:1,height:1))
        guard !rect.isEmpty else { return nil }
        let pixelsRect = rect.applying(CGAffineTransform(scaleX:CGFloat(pixels.width),y:CGFloat(pixels.height))).integral
        return pixels.cropping(to:pixelsRect)
    }

    static func recognize(_ pixels:CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage:pixels).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator:"\n")
    }
}

private struct LiveImage: NSViewRepresentable {
    let pixels: CGImage
    let analysis: ImageAnalysis?
    @Binding var selection: String

    final class Coordinator: NSObject, ImageAnalysisOverlayViewDelegate {
        let overlay = ImageAnalysisOverlayView(frame:.zero)
        var selection: Binding<String>
        init(_ selection:Binding<String>) { self.selection = selection }
        func textSelectionDidChange(_ overlayView:ImageAnalysisOverlayView) {
            if #available(macOS 14, *) { selection.wrappedValue = overlayView.selectedText }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator($selection) }
    func makeNSView(context:Context) -> NSImageView {
        let view = NSImageView()
        view.image = NSImage(cgImage:pixels,size:.zero)
        view.imageScaling = .scaleAxesIndependently
        view.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        view.setContentCompressionResistancePriority(.defaultLow,for:.vertical)
        let overlay = context.coordinator.overlay
        overlay.delegate = context.coordinator
        overlay.preferredInteractionTypes = .textSelection
        overlay.trackingImageView = view
        overlay.autoresizingMask = [.width,.height]
        overlay.frame = view.bounds
        view.addSubview(overlay)
        return view
    }
    func sizeThatFits(_ proposal:ProposedViewSize,nsView:NSImageView,context:Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
    func updateNSView(_ view:NSImageView,context:Context) {
        let overlay = context.coordinator.overlay
        if overlay.analysis !== analysis { overlay.analysis = analysis }
    }
}

struct ImageTextView: View {
    let clip: ImageClip
    @Environment(\.dismiss) private var dismiss
    @State private var area = !ImageAnalyzer.isSupported
    @State private var zoom: CGFloat = 1
    @State private var region: CGRect?
    @State private var selection = ""
    @State private var analysis: ImageAnalysis?
    @State private var transcript = ""
    @State private var busy = true
    @State private var failed = false
    @State private var copied = false
    @State private var dragging = false
    @State private var revision = 0

    private func scan() async {
        busy = true
        failed = false
        transcript = ""
        selection = ""
        copied = false
        let current = revision
        defer { if current == revision { busy = false } }
        if !area && ImageAnalyzer.isSupported {
            do {
                let result: ImageAnalysis
                if let analysis { result = analysis }
                else {
                    result = try await ImageAnalyzer().analyze(clip.pixels,orientation:.up,configuration:.init(.text))
                }
                guard !Task.isCancelled, current == revision else { return }
                if result.hasResults(for:.text) {
                    analysis = result
                    transcript = result.transcript
                    return
                }
            } catch { if Task.isCancelled { return } }
            area = true
        }
        let input = region.flatMap(clip.crop) ?? clip.pixels
        do {
            let result = try await Task.detached(priority:.userInitiated) {
                try ImageClip.recognize(input)
            }.value
            guard !Task.isCancelled, current == revision else { return }
            transcript = result
        } catch { if current == revision { failed = true } }
    }

    @ViewBuilder private func canvas(_ size:CGSize) -> some View {
        if area {
            Image(decorative:clip.pixels,scale:1).resizable()
                .overlay(alignment:.topLeading) {
                    if let region {
                        Rectangle().fill(Color.accentColor.opacity(0.16))
                            .overlay(Rectangle().strokeBorder(Color.accentColor,lineWidth:2))
                            .frame(width:region.width*size.width,height:region.height*size.height)
                            .offset(x:region.minX*size.width,y:region.minY*size.height)
                    }
                }
                .overlay {
                    AreaInput { rect, done in
                        dragging = !done
                        region = rect
                        if done { revision += 1 }
                    }
                }
        } else {
            LiveImage(pixels:clip.pixels,analysis:analysis,selection:$selection)
        }
    }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                Label("Select Text",systemImage:"text.viewfinder").font(.headline)
                if ImageAnalyzer.isSupported {
                    Picker("Mode",selection:Binding(get:{ area },set:{ value in
                        area = value; region = nil; revision += 1
                    })) {
                        Text("Live Text").tag(false)
                        Text("Select Area").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                Spacer()
                Button { zoom = max(1,zoom / 1.5) } label: { Image(systemName:"minus.magnifyingglass") }
                    .disabled(zoom <= 1).help("Zoom out")
                Button("Fit") { zoom = 1 }
                Button { zoom = min(12,zoom * 1.5) } label: { Image(systemName:"plus.magnifyingglass") }
                    .disabled(zoom >= 12).help("Zoom in")
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(14)
            Divider()
            GeometryReader { proxy in
                let width = CGFloat(clip.pixels.width), height = CGFloat(clip.pixels.height)
                let scale = min(proxy.size.width / width,proxy.size.height / height)*zoom
                let size = CGSize(width:width*scale,height:height*scale)
                ScrollView([.vertical,.horizontal]) {
                    canvas(size).frame(width:size.width,height:size.height)
                        .frame(minWidth:proxy.size.width,minHeight:proxy.size.height)
                }
            }.padding(12).background(Color(nsColor:.underPageBackgroundColor))
            Divider()
            if area {
                ScrollView {
                    Text(verbatim:dragging ? "" : transcript).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(12)
                }.frame(height:92).background(Color(nsColor:.textBackgroundColor))
                Divider()
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(status).foregroundStyle(.secondary).font(.callout)
                Spacer()
                if area && region != nil {
                    Button("Clear Area") { region = nil; revision += 1 }
                }
                Button(copied ? "Copied" : !selection.isEmpty ? "Copy Selection" : region != nil ? "Copy Area Text" : "Copy All Text") {
                    let board = NSPasteboard.general
                    board.clearContents()
                    copied = board.setString(selection.isEmpty ? transcript : selection,forType:.string)
                }.buttonStyle(.borderedProminent).disabled(busy || dragging || transcript.isEmpty)
            }.padding(14)
        }.frame(width:740,height:520).background(Color(nsColor:.windowBackgroundColor))
        .task(id:revision) { await scan() }
        .onChange(of:selection) { _ in copied = false }
    }
    private var status:String {
        if dragging { return "Release to read this area." }
        if busy { return "Recognizing text…" }
        if failed { return "Couldn’t read this image. Try a smaller area." }
        if transcript.isEmpty { return "No text found. Drag around another area." }
        return area ? "Drag around text in the image to read it." : "Drag over text in the image, then press ⌘C."
    }
}

private struct AreaInput: NSViewRepresentable {
    let change: (CGRect?,Bool) -> Void
    final class Surface: NSView {
        var change: ((CGRect?,Bool) -> Void)?
        private var start: CGPoint?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(visibleRect,cursor:.crosshair) }
        override func mouseDown(with event:NSEvent) {
            start = convert(event.locationInWindow,from:nil)
        }
        override func mouseDragged(with event:NSEvent) { update(event,done:false) }
        override func mouseUp(with event:NSEvent) {
            update(event,done:true)
            start = nil
        }
        private func update(_ event:NSEvent,done:Bool) {
            guard let a = start, bounds.width > 0, bounds.height > 0 else { return }
            let b = convert(event.locationInWindow,from:nil)
            let rect = CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y)).intersection(bounds)
            let normalized = rect.applying(CGAffineTransform(scaleX:1/bounds.width,y:1/bounds.height))
            change?(rect.width >= 3 && rect.height >= 3 ? normalized : nil,done)
        }
    }
    func makeNSView(context:Context) -> Surface { Surface() }
    func updateNSView(_ view:Surface,context:Context) { view.change = change }
}
