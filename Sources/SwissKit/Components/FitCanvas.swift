import SwiftUI

/// Lays out content authored in image pixel coordinates, scaled to fit the available space.
/// Drag locations are reported in image coordinates. `overlay` is drawn in display
/// coordinates on top of the gesture layer, so it can host buttons at a constant size.
struct FitCanvas<Content: View, Overlay: View>: View {
    let size: CGSize
    var checkerboard = false
    var padding: CGFloat = 32
    var onDrag: ((_ start: CGPoint, _ current: CGPoint) -> Void)?
    var onDragEnd: ((_ start: CGPoint, _ end: CGPoint) -> Void)?
    var onHover: ((CGPoint?) -> Void)?
    @ViewBuilder var content: () -> Content
    @ViewBuilder var overlay: (_ scale: CGFloat) -> Overlay

    var body: some View {
        GeometryReader { geo in
            let available = CGSize(width: max(geo.size.width - padding * 2, 1),
                                   height: max(geo.size.height - padding * 2, 1))
            let scale = min(available.width / max(size.width, 1), available.height / max(size.height, 1), 2)
            let display = CGSize(width: size.width * scale, height: size.height * scale)

            ZStack(alignment: .topLeading) {
                if checkerboard { Checkerboard() }

                content()
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: display.width, height: display.height, alignment: .topLeading)

                Color.clear
                    .contentShape(Rectangle())
                    .gesture(drag(scale: scale), including: onDrag == nil && onDragEnd == nil ? .none : .all)
                    .onContinuousHover { phase in
                        guard let onHover else { return }
                        switch phase {
                        case .active(let p): onHover(CGPoint(x: p.x / scale, y: p.y / scale))
                        case .ended: onHover(nil)
                        }
                    }

                overlay(scale)
            }
            .frame(width: display.width, height: display.height)
            .clipped()
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }

    private func drag(scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                onDrag?(clamp(value.startLocation, scale), clamp(value.location, scale))
            }
            .onEnded { value in
                onDragEnd?(clamp(value.startLocation, scale), clamp(value.location, scale))
            }
    }

    private func clamp(_ p: CGPoint, _ scale: CGFloat) -> CGPoint {
        CGPoint(x: min(max(p.x / scale, 0), size.width), y: min(max(p.y / scale, 0), size.height))
    }
}

extension FitCanvas where Overlay == EmptyView {
    init(size: CGSize, checkerboard: Bool = false, padding: CGFloat = 32,
         onDrag: ((CGPoint, CGPoint) -> Void)? = nil,
         onDragEnd: ((CGPoint, CGPoint) -> Void)? = nil,
         onHover: ((CGPoint?) -> Void)? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(size: size, checkerboard: checkerboard, padding: padding, onDrag: onDrag, onDragEnd: onDragEnd,
                  onHover: onHover, content: content, overlay: { _ in EmptyView() })
    }
}

extension CGRect {
    init(from a: CGPoint, to b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

extension CGPoint {
    func distance(to p: CGPoint) -> CGFloat { hypot(x - p.x, y - p.y) }
}
