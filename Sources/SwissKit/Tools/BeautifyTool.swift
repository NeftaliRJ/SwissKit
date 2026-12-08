import SwiftUI

struct Backdrop: Identifiable, Equatable {
    let id: String
    let colors: [Color]

    static let none = Backdrop(id: "none", colors: [])

    static let presets: [Backdrop] = [
        Backdrop(id: "sunset", colors: [Color(hex: 0xFF9A8B), Color(hex: 0xFF6A88), Color(hex: 0xFF99AC)]),
        Backdrop(id: "ocean", colors: [Color(hex: 0x4FACFE), Color(hex: 0x00F2FE)]),
        Backdrop(id: "lavender", colors: [Color(hex: 0xA18CD1), Color(hex: 0xFBC2EB)]),
        Backdrop(id: "mint", colors: [Color(hex: 0x43E97B), Color(hex: 0x38F9D7)]),
        Backdrop(id: "peach", colors: [Color(hex: 0xFFECD2), Color(hex: 0xFCB69F)]),
        Backdrop(id: "indigo", colors: [Color(hex: 0x667EEA), Color(hex: 0x764BA2)]),
        Backdrop(id: "night", colors: [Color(hex: 0x232526), Color(hex: 0x414345)]),
        Backdrop(id: "light", colors: [Color(hex: 0xF5F5F7), Color(hex: 0xE8E8ED)]),
        .none,
    ]

    @ViewBuilder var fill: some View {
        if colors.isEmpty {
            Color.clear
        } else {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

enum AspectPreset: String, CaseIterable, Identifiable {
    case auto, square, fourThree, sixteenNine, portrait, story
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: "Auto"
        case .square: "1:1"
        case .fourThree: "4:3"
        case .sixteenNine: "16:9"
        case .portrait: "4:5"
        case .story: "9:16"
        }
    }
    var ratio: CGFloat? {
        switch self {
        case .auto: nil
        case .square: 1
        case .fourThree: 4 / 3
        case .sixteenNine: 16 / 9
        case .portrait: 4 / 5
        case .story: 9 / 16
        }
    }
}

struct BeautifySettings: Equatable {
    var backdrop = Backdrop.presets[1]
    var padding: Double = 80   // relative to a 1000 px image
    var radius: Double = 14
    var shadow: Double = 30
    var aspect = AspectPreset.auto

    func layout(for size: CGSize) -> (canvas: CGSize, unit: CGFloat) {
        let unit = max(size.width, size.height) / 1000
        let pad = padding * unit
        var canvas = CGSize(width: size.width + pad * 2, height: size.height + pad * 2)
        if let ratio = aspect.ratio {
            if canvas.width / canvas.height < ratio { canvas.width = canvas.height * ratio }
            else { canvas.height = canvas.width / ratio }
        }
        return (CGSize(width: canvas.width.rounded(), height: canvas.height.rounded()), unit)
    }
}

/// Rendered both on screen and, at 1:1, for export — so preview and output always match.
struct BeautifiedImage: View {
    let image: CGImage
    let settings: BeautifySettings

    var body: some View {
        let (canvas, unit) = settings.layout(for: image.size)
        ZStack {
            settings.backdrop.fill
            Image(decorative: image, scale: 1)
                .interpolation(.high)
                .clipShape(RoundedRectangle(cornerRadius: settings.radius * unit, style: .continuous))
                .shadow(color: .black.opacity(settings.shadow > 0 ? 0.35 : 0),
                        radius: settings.shadow * unit, y: settings.shadow * unit * 0.4)
        }
        .frame(width: canvas.width, height: canvas.height)
    }
}

struct BeautifyTool: View {
    @Environment(AppModel.self) private var model
    @State private var settings = BeautifySettings()
    @State private var customColor = Color(hex: 0x2C2C2E)

    var body: some View {
        EditorScaffold(tool: .beautify, emptySymbol: Tool.beautify.symbol, suffix: String(localized: "beautified"), render: render) { source in
            FitCanvas(size: settings.layout(for: source.size).canvas, checkerboard: settings.backdrop == .none) {
                BeautifiedImage(image: source.cgImage, settings: settings)
            }
        } options: {
            Section("Background") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                    ForEach(Backdrop.presets) { backdrop in
                        Button { settings.backdrop = backdrop } label: {
                            ZStack {
                                if backdrop == .none { Checkerboard(cell: 5) }
                                backdrop.fill
                            }
                            .frame(width: 34, height: 34)
                            .clipShape(Circle())
                            .overlay(Circle().strokeBorder(.primary.opacity(0.1)))
                            .padding(3)
                            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: settings.backdrop == backdrop ? 2 : 0))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
                ColorPicker("Custom Color", selection: $customColor, supportsOpacity: false)
                    .onChange(of: customColor) { settings.backdrop = Backdrop(id: "custom", colors: [customColor, customColor]) }
            }
            Section {
                slider("Padding", $settings.padding, 0...250)
                slider("Corners", $settings.radius, 0...60)
                slider("Shadow", $settings.shadow, 0...80)
                Picker("Aspect Ratio", selection: $settings.aspect) {
                    ForEach(AspectPreset.allCases) { Text($0.label).tag($0) }
                }
            }
        }
    }

    private func slider(_ title: LocalizedStringKey, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        LabeledContent(title) { Slider(value: value, in: range) }
    }

    @MainActor
    private func render() -> CGImage? {
        guard let source = model.editorImage else { return nil }
        let renderer = ImageRenderer(content: BeautifiedImage(image: source.cgImage, settings: settings))
        renderer.scale = 1
        renderer.isOpaque = settings.backdrop != .none
        return renderer.cgImage
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
