import SwiftUI

enum AnnotationKind: String, CaseIterable, Identifiable {
    case arrow, rectangle, ellipse, line, pen, highlight, pixelate, text, step
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .ellipse: "oval"
        case .line: "line.diagonal"
        case .pen: "scribble"
        case .pixelate: "checkerboard.rectangle"
        case .highlight: "highlighter"
        case .text: "textformat"
        case .step: "1.circle"
        }
    }

    var title: String {
        switch self {
        case .arrow: String(localized: "Arrow")
        case .rectangle: String(localized: "Rectangle")
        case .ellipse: String(localized: "Ellipse")
        case .line: String(localized: "Line")
        case .pen: String(localized: "Pen")
        case .pixelate: String(localized: "Pixelate")
        case .highlight: String(localized: "Highlight")
        case .text: String(localized: "Text")
        case .step: String(localized: "Numbered Step")
        }
    }

    var isPlaced: Bool { self == .text || self == .step }

    /// Single-key shortcut, as in the original app.
    var key: KeyEquivalent {
        switch self {
        case .arrow: "a"
        case .rectangle: "r"
        case .ellipse: "o"
        case .line: "l"
        case .pen: "p"
        case .highlight: "h"
        case .pixelate: "b"
        case .text: "t"
        case .step: "n"
        }
    }
}

struct Annotation: Identifiable {
    let id = UUID()
    var kind: AnnotationKind
    var color: Color
    var weight: CGFloat
    var start: CGPoint
    var end: CGPoint
    var text = ""
    var number = 0
    /// Freehand points (pen).
    var points: [CGPoint] = []
}

private let palette: [Color] = [.red, .orange, .yellow, .green, .blue, .purple, .black, .white]

/// Draws annotations in image coordinates; `unit` keeps sizes proportional to the image.
struct AnnotationLayer: View {
    let annotations: [Annotation]
    let unit: CGFloat
    var pixelated: CGImage? = nil

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(annotations) { a in
                shape(for: a)
            }
        }
    }

    @ViewBuilder
    private func shape(for a: Annotation) -> some View {
        let line = unit * a.weight
        switch a.kind {
        case .arrow:
            ArrowShape(start: a.start, end: a.end, width: line)
                .fill(a.color)
                .shadow(color: .black.opacity(0.25), radius: line * 0.6, y: line * 0.2)
        case .ellipse:
            let r = CGRect(from: a.start, to: a.end)
            Ellipse()
                .stroke(a.color, lineWidth: line)
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
        case .line:
            Path { p in p.move(to: a.start); p.addLine(to: a.end) }
                .stroke(a.color, style: StrokeStyle(lineWidth: line, lineCap: .round))
        case .pen:
            Path { p in p.addLines(a.points) }
                .stroke(a.color, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
        case .pixelate:
            let r = CGRect(from: a.start, to: a.end)
            if let pixelated {
                Image(decorative: pixelated, scale: 1)
                    .mask(alignment: .topLeading) {
                        Rectangle().frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                    }
            }
        case .rectangle:
            let r = CGRect(from: a.start, to: a.end)
            RoundedRectangle(cornerRadius: line * 1.2, style: .continuous)
                .stroke(a.color, lineWidth: line)
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
        case .highlight:
            let r = CGRect(from: a.start, to: a.end)
            Rectangle()
                .fill(a.color.opacity(0.35))
                .blendMode(.multiply)
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
        case .text:
            Text(a.text)
                .font(.system(size: line * 5, weight: .bold, design: .rounded))
                .foregroundStyle(a.color)
                .shadow(color: a.color == .white ? .black.opacity(0.5) : .white.opacity(0.6), radius: line * 0.5)
                .fixedSize()
                .offset(x: a.start.x, y: a.start.y - line * 3)
        case .step:
            let d = line * 7
            Circle()
                .fill(a.color)
                .overlay(Circle().strokeBorder(.white, lineWidth: line * 0.6))
                .overlay(
                    Text("\(a.number)")
                        .font(.system(size: d * 0.55, weight: .bold, design: .rounded))
                        .foregroundStyle(a.color == .white || a.color == .yellow ? .black : .white)
                )
                .shadow(color: .black.opacity(0.25), radius: line * 0.8, y: line * 0.3)
                .frame(width: d, height: d)
                .offset(x: a.start.x - d / 2, y: a.start.y - d / 2)
        }
    }
}

struct ArrowShape: Shape {
    var start: CGPoint
    var end: CGPoint
    var width: CGFloat

    func path(in _: CGRect) -> Path {
        let length = start.distance(to: end)
        guard length > 1 else { return Path() }
        let angle = atan2(end.y - start.y, end.x - start.x)
        let head = min(width * 4.5, length * 0.6)
        let headWidth = head * 0.9

        var p = Path()
        // Shaft tapers slightly from tail to head, like macOS Markup.
        p.move(to: CGPoint(x: 0, y: -width * 0.25))
        p.addLine(to: CGPoint(x: length - head * 0.8, y: -width / 2))
        p.addLine(to: CGPoint(x: length - head, y: -headWidth / 2))
        p.addLine(to: CGPoint(x: length, y: 0))
        p.addLine(to: CGPoint(x: length - head, y: headWidth / 2))
        p.addLine(to: CGPoint(x: length - head * 0.8, y: width / 2))
        p.addLine(to: CGPoint(x: 0, y: width * 0.25))
        p.closeSubpath()
        return p.applying(CGAffineTransform(translationX: start.x, y: start.y).rotated(by: angle))
    }
}

struct AnnotatedImage: View {
    let image: CGImage
    let annotations: [Annotation]
    var pixelated: CGImage? = nil

    var body: some View {
        ZStack(alignment: .topLeading) {
            Image(decorative: image, scale: 1).interpolation(.high)
            AnnotationLayer(annotations: annotations, unit: max(image.size.width, image.size.height) / 320, pixelated: pixelated)
        }
        .frame(width: image.size.width, height: image.size.height, alignment: .topLeading)
    }
}

struct AnnotateTool: View {
    @Environment(AppModel.self) private var model
    @State private var annotations: [Annotation] = []
    @State private var draft: Annotation?
    @State private var kind = AnnotationKind.arrow
    @State private var color = Color.red
    @State private var weight: CGFloat = 1
    @State private var pendingText: CGPoint?
    @State private var textValue = ""
    @State private var pixelated: CGImage?

    var body: some View {
        EditorScaffold(tool: .annotate, emptySymbol: Tool.annotate.symbol, suffix: String(localized: "annotated"), render: render) { source in
            FitCanvas(size: source.size, onDrag: dragChanged, onDragEnd: dragEnded) {
                AnnotatedImage(image: source.cgImage, annotations: annotations + (draft.map { [$0] } ?? []), pixelated: pixelated)
            }
            .background { shortcuts }
        } options: {
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                    ForEach(AnnotationKind.allCases) { k in
                        Button { kind = k } label: {
                            Image(systemName: k.symbol)
                                .font(.system(size: 15))
                                .frame(maxWidth: .infinity, minHeight: 30)
                                .background(kind == k ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08),
                                            in: RoundedRectangle(cornerRadius: 7))
                                .foregroundStyle(kind == k ? Color.accentColor : Color.primary)
                        }
                        .buttonStyle(.plain)
                        .help("\(k.title) (\(String(k.key.character).uppercased()))")
                    }
                }

                HStack(spacing: 6) {
                    ForEach(palette, id: \.self) { c in
                        Button { color = c } label: {
                            Circle()
                                .fill(c)
                                .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
                                .frame(width: 20, height: 20)
                                .padding(2)
                                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: color == c ? 2 : 0))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)

                Picker("Thickness", selection: $weight) {
                    Text("S").tag(CGFloat(0.6))
                    Text("M").tag(CGFloat(1))
                    Text("L").tag(CGFloat(1.6))
                }
                .pickerStyle(.segmented)
            }
            Section {
                HStack {
                    Button("Undo", systemImage: "arrow.uturn.backward") { _ = annotations.popLast() }
                        .keyboardShortcut("z")
                    Spacer()
                    Button("Clear All", role: .destructive) { annotations.removeAll() }
                }
                .disabled(annotations.isEmpty)
            }
        }
        .onChange(of: model.editorImage?.id) { annotations.removeAll() }
        .task(id: model.editorImage?.id) {
            guard let image = model.editorImage?.cgImage else { pixelated = nil; return }
            pixelated = await Task.detached { Redactor.effected(image, style: .pixelate, intensity: 0.5) }.value
        }
        .alert("Text", isPresented: Binding(get: { pendingText != nil }, set: { if !$0 { pendingText = nil } })) {
            TextField("Type here", text: $textValue)
            Button("Add") { addText() }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// Invisible buttons so single keys switch tools while the canvas is in front.
    private var shortcuts: some View {
        ZStack {
            ForEach(AnnotationKind.allCases) { k in
                Button("") { kind = k }.keyboardShortcut(k.key, modifiers: [])
            }
        }
        .opacity(0)
        .allowsHitTesting(false)
    }

    private func dragChanged(_ start: CGPoint, _ current: CGPoint) {
        guard !kind.isPlaced else { return }
        if kind == .pen {
            var d = draft ?? Annotation(kind: .pen, color: color, weight: weight, start: start, end: start, points: [start])
            if let last = d.points.last, last.distance(to: current) > 1.5 { d.points.append(current) }
            d.end = current
            draft = d
            return
        }
        draft = Annotation(kind: kind, color: color, weight: weight, start: start, end: current)
    }

    private func dragEnded(_ start: CGPoint, _ end: CGPoint) {
        let finished = draft
        draft = nil
        switch kind {
        case .pen:
            if let finished, finished.points.count > 1 { annotations.append(finished) }
        case .text:
            textValue = ""
            pendingText = end
        case .step:
            let next = (annotations.filter { $0.kind == .step }.map(\.number).max() ?? 0) + 1
            annotations.append(Annotation(kind: .step, color: color, weight: weight, start: end, end: end, number: next))
        default:
            guard start.distance(to: end) > 4 else { return }
            annotations.append(Annotation(kind: kind, color: color, weight: weight, start: start, end: end))
        }
    }

    private func addText() {
        guard let point = pendingText, !textValue.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        annotations.append(Annotation(kind: .text, color: color, weight: weight, start: point, end: point, text: textValue))
    }

    @MainActor
    private func render() -> CGImage? {
        guard let source = model.editorImage else { return nil }
        let renderer = ImageRenderer(content: AnnotatedImage(image: source.cgImage, annotations: annotations, pixelated: pixelated))
        renderer.scale = 1
        return renderer.cgImage
    }
}
