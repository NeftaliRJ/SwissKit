import Foundation
import PDFKit
import Testing
@testable import SwissKit

@Test func gfmFeatures() {
    let html = MarkdownRenderer.html(from: """
    # Título
    | a | b |
    |---|---|
    | 1 | 2 |

    - [x] hecho
    ~~tachado~~ y https://example.com
    """)
    #expect(html.contains("<h1>Título</h1>"))
    #expect(html.contains("<table>"))
    #expect(html.contains("checkbox"))
    #expect(html.contains("<del>tachado</del>"))
    #expect(html.contains(#"<a href="https://example.com""#))
}

@Test func unsafeContentIsDropped() {
    let html = MarkdownRenderer.html(from: """
    <script>alert(1)</script>
    [click](javascript:alert(1))
    <img src=x onerror=alert(1)>
    """)
    #expect(!html.contains("<script"))
    #expect(!html.contains("javascript:"))
    #expect(!html.contains("onerror"))
}

@Test func remoteImagesBlockedByDefault() {
    let page = MarkdownRenderer.page("![x](https://example.com/a.png)", style: .clean, baseURL: nil, allowRemote: false, forPrint: true)
    #expect(!page.contains("example.com/a.png"))
    #expect(page.contains("default-src 'none'"))
    let allowed = MarkdownRenderer.page("![x](https://example.com/a.png)", style: .clean, baseURL: nil, allowRemote: true, forPrint: true)
    #expect(allowed.contains("https://example.com/a.png"))
}

@Test func localImagesAreInlined() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("md-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let png = dir.appendingPathComponent("pic.png")
    let ctx = ImageWriter.makeContext(width: 4, height: 4)!
    try ImageWriter.write(ctx.makeImage()!, to: png, format: .png)
    let page = MarkdownRenderer.page("![x](pic.png)", style: .github, baseURL: dir.appendingPathComponent("doc.md"),
                                     allowRemote: false, forPrint: true)
    #expect(page.contains("data:image/png;base64,"))
}

@Test @MainActor func exportsPaginatedPDF() async throws {
    let long = (1...120).map { "## Sección \($0)\n\nTexto de prueba con *énfasis* y `código`.\n" }.joined(separator: "\n")
    let html = MarkdownRenderer.page("# Informe\n\n" + long, style: .clean, baseURL: nil, allowRemote: false, forPrint: true)
    let data = try await PDFExporter.pdf(html: html, paper: .a4, allowRemote: false)
    let doc = try #require(PDFDocument(data: data))
    #expect(doc.pageCount > 3)
    let bounds = try #require(doc.page(at: 0)?.bounds(for: .mediaBox))
    #expect(abs(bounds.width - 595.28) < 1 && abs(bounds.height - 841.89) < 1)
    #expect(doc.string?.contains("Sección 120") == true)
    print("PDF pages:", doc.pageCount, "bytes:", data.count)
}
