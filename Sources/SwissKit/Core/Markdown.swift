import AppKit
import cmark_gfm
import cmark_gfm_extensions
import UniformTypeIdentifiers
import WebKit

enum MarkdownStyle: String, CaseIterable, Identifiable {
    case clean, github
    var id: String { rawValue }
    var label: String { self == .clean ? String(localized: "Clean") : "GitHub" }
}

enum PaperSize: String, CaseIterable, Identifiable {
    case a4, letter
    var id: String { rawValue }
    var label: String { self == .a4 ? "A4" : String(localized: "Letter") }
    /// Points.
    var size: CGSize { self == .a4 ? CGSize(width: 595.28, height: 841.89) : CGSize(width: 612, height: 792) }
}

enum MarkdownRenderer {
    static let fileTypes: [UTType] = [UTType("net.daringfireball.markdown"), .plainText].compactMap { $0 }

    static func isMarkdown(_ url: URL) -> Bool {
        ["md", "markdown", "mdown", "mkd", "txt"].contains(url.pathExtension.lowercased())
    }

    /// GitHub-flavored Markdown → HTML. Safe mode: raw HTML and `javascript:` links are dropped.
    static func html(from markdown: String) -> String {
        cmark_gfm_core_extensions_ensure_registered()
        let options = CMARK_OPT_DEFAULT | CMARK_OPT_FOOTNOTES | CMARK_OPT_GITHUB_PRE_LANG | CMARK_OPT_STRIKETHROUGH_DOUBLE_TILDE
        guard let parser = cmark_parser_new(options) else { return "" }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "autolink", "tasklist"] {
            if let ext = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, ext) }
        }
        let bytes = Array(markdown.utf8)
        bytes.withUnsafeBufferPointer { p in
            p.baseAddress?.withMemoryRebound(to: CChar.self, capacity: p.count) { cmark_parser_feed(parser, $0, p.count) }
        }
        guard let doc = cmark_parser_finish(parser) else { return "" }
        defer { cmark_node_free(doc) }
        guard let out = cmark_render_html(doc, options, cmark_parser_get_syntax_extensions(parser)) else { return "" }
        defer { free(out) }
        return String(cString: out)
    }

    /// Complete HTML page. Local images are inlined as data URIs (so nothing reads from disk later);
    /// remote ones are dropped unless `allowRemote`.
    static func page(_ markdown: String, style: MarkdownStyle, baseURL: URL?, allowRemote: Bool, forPrint: Bool) -> String {
        let body = resolveImages(in: html(from: markdown), baseURL: baseURL, allowRemote: allowRemote)
        let title = markdown.split(separator: "\n").first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) } ?? String(localized: "Document")
        return """
        <!doctype html><html lang="\(Locale.current.language.languageCode?.identifier ?? "en")"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: \(allowRemote ? "https: http:" : ""); style-src 'unsafe-inline'">
        <title>\(escape(title))</title>
        <style>\(css(style, forPrint: forPrint))</style></head>
        <body><article class="md">\(body)</article></body></html>
        """
    }

    static func suggestedName(for markdown: String, url: URL?) -> String {
        if let url { return url.deletingPathExtension().lastPathComponent }
        let heading = markdown.split(separator: "\n").first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) }
        let cleaned = heading?.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.flatMap { $0.isEmpty ? nil : String($0.prefix(80)) } ?? String(localized: "Document")
    }

    // MARK: Images

    private static let imgPattern = try! NSRegularExpression(pattern: #"<img src="([^"]*)""#)

    private static func resolveImages(in html: String, baseURL: URL?, allowRemote: Bool) -> String {
        let ns = html as NSString
        var result = ""
        var last = 0
        for match in imgPattern.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let srcRange = match.range(at: 1)
            result += ns.substring(with: NSRange(location: last, length: srcRange.location - last))
            let src = ns.substring(with: srcRange).replacingOccurrences(of: "&amp;", with: "&")
            result += replacement(for: src, baseURL: baseURL, allowRemote: allowRemote)
            last = srcRange.location + srcRange.length
        }
        result += ns.substring(from: last)
        return result
    }

    private static func replacement(for src: String, baseURL: URL?, allowRemote: Bool) -> String {
        let lower = src.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return allowRemote ? src.replacingOccurrences(of: "\"", with: "%22") : "\" data-blocked=\""
        }
        if lower.hasPrefix("data:image/") { return src }
        let decoded = src.removingPercentEncoding ?? src
        let url: URL? = lower.hasPrefix("file://") ? URL(string: src)
            : decoded.hasPrefix("/") ? URL(fileURLWithPath: decoded)
            : baseURL.map { URL(fileURLWithPath: decoded, relativeTo: $0.deletingLastPathComponent()).standardizedFileURL }
        guard let url, ImageLoader.isImage(url),
              Output.fileSize(url) < 25_000_000,
              let data = try? Data(contentsOf: url),
              let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType else { return "\" data-blocked=\"" }
        return "data:\(mime);base64,\(data.base64EncodedString())"
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: Styles

    private static func css(_ style: MarkdownStyle, forPrint: Bool) -> String {
        let common = """
        * { box-sizing: border-box; }
        html { -webkit-print-color-adjust: exact; }
        body { margin: 0; background: #fff; color: #1d1d1f; }
        .md { word-wrap: break-word; }
        .md img { max-width: 100%; }
        .md img[data-blocked] { display: none; }
        .md pre { white-space: pre-wrap; overflow-wrap: anywhere; }
        .md table { border-collapse: collapse; width: auto; max-width: 100%; }
        .md h1, .md h2, .md h3, .md h4 { break-after: avoid; page-break-after: avoid; }
        .md pre, .md blockquote, .md tr, .md img { break-inside: avoid; page-break-inside: avoid; }
        .md li:has(> input[type=checkbox]) { list-style: none; }
        .md ul:has(> li > input[type=checkbox]) { padding-left: 1.4em; }
        .md input[type=checkbox] { -webkit-appearance: none; appearance: none; width: .95em; height: .95em; margin: 0 .45em 0 -1.4em;
            vertical-align: -.12em; border: 1.5px solid #a1a1a6; border-radius: .25em; background: #fff; }
        .md input[type=checkbox]:checked { background: #0a84ff center/75% no-repeat; border-color: #0a84ff;
            background-image: url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 12 12'%3E%3Cpath d='M2.5 6.3l2.3 2.3 4.7-5' fill='none' stroke='white' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E"); }
        .md li:has(> input:checked) { color: #6e6e73; }
        .md th:not([align]), .md td:not([align]) { text-align: left; }
        .md th[align=right], .md td[align=right] { text-align: right; }
        .md th[align=center], .md td[align=center] { text-align: center; }
        .md table { font-variant-numeric: tabular-nums; }
        .md .footnotes { font-size: .85em; color: #6e6e73; }
        """
        let screen = forPrint ? "" : """
        body { background: transparent; padding: 24px 20px; }
        .md { max-width: 760px; margin: 0 auto; background: #fff; padding: 52px 56px; border-radius: 4px;
              box-shadow: 0 0 0 .5px rgba(0,0,0,.08), 0 6px 20px rgba(0,0,0,.10); }
        @media (max-width: 620px) { body { padding: 16px 12px; } .md { padding: 28px 24px; } }
        """
        switch style {
        case .clean:
            return common + """
            .md { font: 11.5pt/1.6 -apple-system, "Helvetica Neue", sans-serif; }
            .md h1 { font-size: 2em; letter-spacing: -.02em; margin: 0 0 .6em; line-height: 1.15; }
            .md h2 { font-size: 1.45em; margin: 1.6em 0 .5em; letter-spacing: -.01em; }
            .md h3 { font-size: 1.15em; margin: 1.4em 0 .4em; }
            .md p, .md ul, .md ol, .md blockquote, .md pre, .md table { margin: 0 0 1em; }
            .md a { color: #0066cc; text-decoration: none; }
            .md code { font: .88em ui-monospace, "SF Mono", Menlo, monospace; background: #f2f2f4; padding: .1em .35em; border-radius: 4px; }
            .md pre { background: #f5f5f7; padding: 14px 16px; border-radius: 8px; }
            .md pre code { background: none; padding: 0; }
            .md blockquote { margin-left: 0; padding-left: 1em; border-left: 3px solid #d2d2d7; color: #515154; }
            .md th, .md td { border-bottom: 1px solid #e5e5ea; padding: 6px 12px; }
            .md th { font-weight: 600; border-bottom-width: 2px; }
            .md hr { border: 0; border-top: 1px solid #e5e5ea; margin: 2em 0; }
            """ + screen
        case .github:
            return common + """
            .md { font: 11pt/1.5 -apple-system, "Segoe UI", "Noto Sans", Helvetica, Arial, sans-serif; color: #1f2328; }
            .md h1, .md h2 { padding-bottom: .3em; border-bottom: 1px solid #d1d9e0; }
            .md h1 { font-size: 2em; margin: 0 0 16px; }
            .md h2 { font-size: 1.5em; margin: 24px 0 16px; }
            .md h3 { font-size: 1.25em; margin: 24px 0 16px; }
            .md p, .md ul, .md ol, .md blockquote, .md pre, .md table { margin: 0 0 16px; }
            .md a { color: #0969da; text-decoration: none; }
            .md code { font: 85% ui-monospace, SFMono-Regular, Menlo, monospace; background: rgba(129,139,152,.12); padding: .2em .4em; border-radius: 6px; }
            .md pre { background: #f6f8fa; padding: 16px; border-radius: 6px; font-size: 85%; line-height: 1.45; }
            .md pre code { background: none; padding: 0; font-size: 100%; }
            .md blockquote { margin-left: 0; padding: 0 1em; color: #59636e; border-left: .25em solid #d1d9e0; }
            .md th, .md td { border: 1px solid #d1d9e0; padding: 6px 13px; }
            .md th { font-weight: 600; background: #f6f8fa; }
            .md hr { height: .25em; padding: 0; margin: 24px 0; background: #d1d9e0; border: 0; }
            """ + screen
        }
    }
}

// MARK: - Web view

enum SafeWebView {
    /// No JavaScript, no persistent cookies or cache, network blocked unless asked for.
    @MainActor
    static func make(allowRemote: Bool) async -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.suppressesIncrementalRendering = true
        if !allowRemote, let rules = await blockNetworkRules() {
            config.userContentController.add(rules)
        }
        return WKWebView(frame: .zero, configuration: config)
    }

    @MainActor
    private static func blockNetworkRules() async -> WKContentRuleList? {
        let json = #"[{"trigger":{"url-filter":"^(https?|wss?|ftp)://"},"action":{"type":"block"}}]"#
        return try? await WKContentRuleListStore.default()?.compileContentRuleList(forIdentifier: "swisskit.block-network",
                                                                                     encodedContentRuleList: json)
    }
}

// MARK: - PDF export

/// Paginates HTML into a PDF with WebKit's print engine (proper page breaks, unlike a single long page).
@MainActor
final class PDFExporter: NSObject, WKNavigationDelegate {
    private var loaded: CheckedContinuation<Void, Error>?
    private var printed: CheckedContinuation<Bool, Never>?

    static func pdf(html: String, paper: PaperSize, allowRemote: Bool) async throws -> Data {
        try await PDFExporter().render(html: html, paper: paper, allowRemote: allowRemote)
    }

    private func render(html: String, paper: PaperSize, allowRemote: Bool) async throws -> Data {
        let margin: CGFloat = 54 // 0.75 in
        let web = await SafeWebView.make(allowRemote: allowRemote)
        web.navigationDelegate = self
        web.frame = CGRect(x: 0, y: 0, width: paper.size.width - margin * 2, height: paper.size.height)
        // Printing needs the view inside a window; it is never shown.
        let window = NSWindow(contentRect: web.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web

        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            loaded = c
            web.loadHTMLString(html, baseURL: nil)
        }

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("swisskit-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }

        let info = NSPrintInfo()
        info.paperSize = paper.size
        info.topMargin = margin; info.bottomMargin = margin
        info.leftMargin = margin; info.rightMargin = margin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = file

        let op = web.printOperation(with: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        op.view?.frame = web.bounds

        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            printed = c
            op.runModal(for: window, delegate: self, didRun: #selector(printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
        }
        window.contentView = nil
        guard ok, let data = try? Data(contentsOf: file), !data.isEmpty else { throw ImageError.unwritable }
        return data
    }

    @objc private func printOperationDidRun(_ op: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        printed?.resume(returning: success)
        printed = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded?.resume(); loaded = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loaded?.resume(throwing: error); loaded = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loaded?.resume(throwing: error); loaded = nil
    }
}
