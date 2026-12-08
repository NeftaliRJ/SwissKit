import SwiftUI

/// Squoosh-style before/after viewer: drag the handle to compare, pinch or use the HUD to zoom,
/// drag the image to pan, double-click to toggle between fit and 1:1 pixels.
struct CompareView: View {
    let original: CGImage
    let processed: CGImage?
    let leftLabel: String
    let rightLabel: String
    var busy = false

    @State private var split: CGFloat = 0.5
    @State private var zoom: CGFloat = 1        // relative to "fit"
    @State private var pan: CGSize = .zero
    @State private var panStart: CGSize?
    @GestureState private var pinch: CGFloat = 1

    private var backing: CGFloat { NSScreen.main?.backingScaleFactor ?? 2 }

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: original.width, height: original.height)
            let fit = min(geo.size.width / size.width, geo.size.height / size.height, 1 / backing)
            let scale = fit * zoom * pinch
            let display = CGSize(width: size.width * scale, height: size.height * scale)
            let offset = clamp(pan, display: display, viewport: geo.size)
            let pixelated = scale * backing >= 2

            ZStack(alignment: .topLeading) {
                Checkerboard()
                    .frame(width: display.width, height: display.height)
                    .position(x: geo.size.width / 2 + offset.width, y: geo.size.height / 2 + offset.height)

                layer(original, display, offset, geo.size, pixelated)

                if let processed {
                    layer(processed, display, offset, geo.size, pixelated)
                        .mask(alignment: .leading) {
                            Rectangle()
                                .frame(width: geo.size.width * (1 - split))
                                .offset(x: geo.size.width * split)
                        }
                }

                divider(height: geo.size.height)
                    .position(x: geo.size.width * split, y: geo.size.height / 2)
                    .gesture(DragGesture().onChanged { v in split = min(max(v.location.x / geo.size.width, 0), 1) })

                labels
                hud(scale: scale, fit: fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 16)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .clipped()
            .gesture(
                DragGesture()
                    .onChanged { v in
                        let start = panStart ?? pan
                        panStart = start
                        pan = CGSize(width: start.width + v.translation.width, height: start.height + v.translation.height)
                    }
                    .onEnded { _ in pan = clamp(pan, display: display, viewport: geo.size); panStart = nil }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($pinch) { v, state, _ in state = v.magnification }
                    .onEnded { v in setZoom(zoom * v.magnification, fit: fit) }
            )
            .onTapGesture(count: 2) {
                withAnimation(.snappy) { setZoom(zoom > 1.01 ? 1 : 1 / (fit * backing), fit: fit) }
            }
        }
    }

    private func layer(_ image: CGImage, _ display: CGSize, _ offset: CGSize, _ viewport: CGSize, _ pixelated: Bool) -> some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(pixelated ? .none : .high)
            .frame(width: display.width, height: display.height)
            .position(x: viewport.width / 2 + offset.width, y: viewport.height / 2 + offset.height)
            .allowsHitTesting(false)
    }

    private func divider(height: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(.white).frame(width: 2, height: height)
                .shadow(color: .black.opacity(0.35), radius: 2)
            Circle()
                .fill(.regularMaterial)
                .frame(width: 34, height: 34)
                .overlay(Image(systemName: "arrow.left.and.right").font(.system(size: 13, weight: .semibold)))
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        }
        .frame(width: 34)
        .contentShape(Rectangle())
        .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
    }

    private var labels: some View {
        HStack {
            tag(leftLabel)
            Spacer()
            HStack(spacing: 6) {
                if busy { ProgressView().controlSize(.mini) }
                Text(rightLabel)
            }
            .modifier(TagStyle())
        }
        .padding(14)
        .allowsHitTesting(false)
    }

    private func tag(_ text: String) -> some View { Text(text).modifier(TagStyle()) }

    private func hud(scale: CGFloat, fit: CGFloat) -> some View {
        HStack(spacing: 2) {
            Button { setZoom(zoom / 1.5, fit: fit) } label: { Image(systemName: "minus") }
            Button { withAnimation(.snappy) { setZoom(1, fit: fit) } } label: {
                Text("\(Int((scale * backing * 100).rounded()))%").monospacedDigit().frame(minWidth: 48)
            }
            .help("Fit to Window")
            Button { setZoom(zoom * 1.5, fit: fit) } label: { Image(systemName: "plus") }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
    }

    private func setZoom(_ z: CGFloat, fit: CGFloat) {
        // Between "fit" and 8 screen pixels per image pixel.
        zoom = min(max(z, 1), max(1, 8 / (fit * backing)))
        if zoom == 1 { pan = .zero }
    }

    private func clamp(_ p: CGSize, display: CGSize, viewport: CGSize) -> CGSize {
        let mx = max(0, (display.width - viewport.width) / 2)
        let my = max(0, (display.height - viewport.height) / 2)
        return CGSize(width: min(max(p.width, -mx), mx), height: min(max(p.height, -my), my))
    }
}

private struct TagStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.callout.weight(.medium))
            .monospacedDigit()
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: Capsule())
    }
}
