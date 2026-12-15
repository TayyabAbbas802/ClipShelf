import SwiftUI

// System glass on Tahoe, native vibrancy on Monterey-style macOS releases.
struct ShelfSurface: ViewModifier {
    let radius:CGFloat
    let sidebar:Bool
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder func body(content:Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        if solid {
            content.background(Color(nsColor:.windowBackgroundColor),in:shape)
                .overlay(shape.strokeBorder(.secondary.opacity(0.25)))
        } else if #available(macOS 26.0,*) {
            content.glassEffect(.regular,in:shape)
        } else {
            content.background {
                if sidebar {
                    SidebarMaterial().overlay(Color.accentColor.opacity(scheme == .dark ? 0.055 : 0.045))
                        .clipShape(shape)
                } else {
                    shape.fill(.thinMaterial)
                }
            }
            .overlay(shape.strokeBorder(Color.primary.opacity(scheme == .dark ? 0.12 : 0.09),lineWidth:0.75))
            .shadow(color:.black.opacity(scheme == .dark ? 0.14 : 0.05),radius:5,y:2)
        }
    }
}
extension View {
    func shelfSurface(_ radius:CGFloat = 22, sidebar:Bool = false) -> some View {
        modifier(ShelfSurface(radius:radius,sidebar:sidebar))
    }
}

struct ShelfSymbol: View {
    var symbol:String
    var size:CGFloat = 30
    var tint:Color = .primary
    @State private var over = false
    var body:some View {
        Image(systemName:symbol).font(.system(size:14,weight:.medium))
            .foregroundStyle(tint).frame(width:size,height:size)
            .background(Color.primary.opacity(over ? 0.09 : 0),in:Circle())
            .contentShape(Circle()).onHover { over = $0 }
    }
}

struct DragRegion:NSViewRepresentable {
    final class Handle:NSView {
        override func mouseDown(with event:NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) }
            else { window?.performDrag(with:event) }
        }
    }
    func makeNSView(context:Context) -> NSView { Handle() }
    func updateNSView(_ nsView:NSView,context:Context) {}
}
