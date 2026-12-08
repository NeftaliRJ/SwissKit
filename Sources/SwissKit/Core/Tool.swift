import Foundation

/// Top-level groups shown as tabs above the sidebar. New categories (Video, Audio…) go here.
enum ToolCategory: String, CaseIterable, Identifiable {
    case images, documents

    var id: String { rawValue }

    var title: String {
        switch self {
        case .images: String(localized: "Images")
        case .documents: String(localized: "Documents")
        }
    }

    var symbol: String {
        switch self {
        case .images: "photo.on.rectangle.angled"
        case .documents: "doc.text"
        }
    }

    var sections: [ToolSection] {
        switch self {
        case .images: [.edit, .batch]
        case .documents: [.documents]
        }
    }

    var tools: [Tool] { sections.flatMap(\.tools) }
}

enum ToolSection: String, CaseIterable, Identifiable {
    case edit, batch, documents

    var id: String { rawValue }

    var title: String {
        switch self {
        case .edit: String(localized: "Edit")
        case .batch: String(localized: "Batch")
        case .documents: String(localized: "Documents")
        }
    }

    var tools: [Tool] { Tool.allCases.filter { $0.section == self } }
}

enum Tool: String, CaseIterable, Identifiable, Hashable {
    case optimize, beautify, annotate, redact, faces, removeBackground, colorPicker
    case convert, compress, resize, rotate, metadata
    case markdownPDF

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optimize: String(localized: "Optimize")
        case .beautify: String(localized: "Beautify Screenshot")
        case .annotate: String(localized: "Annotate")
        case .redact: String(localized: "Redact")
        case .faces: String(localized: "Blur Faces")
        case .removeBackground: String(localized: "Remove Background")
        case .colorPicker: String(localized: "Color Picker")
        case .convert: String(localized: "Convert")
        case .compress: String(localized: "Compress")
        case .resize: String(localized: "Resize")
        case .rotate: String(localized: "Rotate & Flip")
        case .metadata: String(localized: "Strip Metadata")
        case .markdownPDF: String(localized: "Markdown to PDF")
        }
    }

    var symbol: String {
        switch self {
        case .optimize: "dial.medium"
        case .beautify: "macwindow"
        case .annotate: "pencil.tip.crop.circle"
        case .redact: "square.dashed"
        case .faces: "face.dashed"
        case .removeBackground: "person.and.background.dotted"
        case .colorPicker: "eyedropper.halffull"
        case .convert: "arrow.triangle.2.circlepath"
        case .compress: "arrow.down.right.and.arrow.up.left"
        case .resize: "arrow.up.left.and.arrow.down.right"
        case .rotate: "rotate.right"
        case .metadata: "location.slash"
        case .markdownPDF: "doc.richtext"
        }
    }

    var section: ToolSection {
        switch self {
        case .optimize, .beautify, .annotate, .redact, .faces, .removeBackground, .colorPicker: .edit
        case .markdownPDF: .documents
        default: .batch
        }
    }

    var category: ToolCategory { section == .documents ? .documents : .images }

    /// Editor tools whose result can be sent to another editor tool.
    var acceptsHandoff: Bool { section == .edit && self != .colorPicker }

    /// Words that should also find this tool in search.
    var keywords: String {
        switch self {
        case .optimize: "squoosh size weight reduce compress avif webp png peso reducir"
        case .compress: "size weight reduce peso reducir"
        case .convert: "heic jpg png avif format formato"
        case .metadata: "exif gps location privacy ubicación privacidad"
        case .markdownPDF: "md document export documento exportar"
        case .colorPicker: "color hex rgb eyedropper cuentagotas"
        default: ""
        }
    }
}
