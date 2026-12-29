import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Rebuild a deliberately small, static subset instead of sending raw model output to WebKit.
enum StaticSnippet {
    enum Kind: String { case html, css, svg }

    static func kind(language: String, text: String) -> Kind? {
        let label = language.split(whereSeparator: { $0.isWhitespace }).first?.lowercased() ?? ""
        switch label {
        case "html", "htm", "html5": return .html
        case "css": return .css
        case "svg": return .svg
        case "", "xml":
            let prefix = String(text.prefix(160)).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if prefix.hasPrefix("<svg") { return .svg }
            if prefix.hasPrefix("<!doctype html") || prefix.hasPrefix("<html") { return .html }
            return nil
        default: return nil
        }
    }

    private static let tags: Set<String> = [
        "article", "aside", "section", "nav", "main", "header", "footer", "address",
        "figure", "figcaption", "div", "p", "span", "b", "i", "s", "u", "strong", "em",
        "small", "mark", "sub", "sup", "del", "ins", "blockquote", "pre", "code", "br",
        "h1", "h2", "h3", "h4", "h5", "h6", "hr", "dl", "dt", "dd", "ul", "ol",
        "li", "table", "thead", "tbody", "tfoot", "tr", "td", "th", "caption",
        "button", "svg", "path", "g", "rect", "circle", "ellipse", "line",
        "polygon", "polyline", "text", "tspan", "defs", "lineargradient",
        "radialgradient", "stop", "clippath"
    ]

    private static let attributes: Set<String> = [
        "class", "id", "style", "width", "height", "colspan", "rowspan", "dir",
        "viewbox", "preserveaspectratio", "fill", "fill-opacity", "fill-rule", "opacity",
        "stroke", "stroke-width", "stroke-opacity", "stroke-dasharray", "stroke-dashoffset",
        "stroke-linecap", "stroke-linejoin", "clip-path", "d", "points", "transform",
        "cx", "cy", "rx", "ry", "r", "x", "y", "x1", "y1", "x2", "y2", "dx", "dy",
        "text-anchor", "font-size", "font-weight", "font-family", "gradientunits",
        "gradienttransform", "offset", "stop-color", "stop-opacity"
    ]

    private static func escaped(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
             .replacingOccurrences(of: "<", with: "&lt;")
             .replacingOccurrences(of: ">", with: "&gt;")
             .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func safeStyle(_ value: String) -> Bool {
        let lower = value.lowercased().replacingOccurrences(of: "@media ", with: "media ")
        // Reject CSS imports, escapes, resource functions, comments and HTML parser changes.
        let blocked = ["@", "\\", "/*", "<", ">", "&", "url", "image-set", "src(", "expression(",
                       "javascript:", "file:", "data:", "http:", "https:", "://", "behavior:", "binding:"]
        return !lower.unicodeScalars.contains(where: { $0.value < 32 && ![9,10,13].contains($0.value) })
            && !blocked.contains(where: { lower.contains($0) })
    }

    private static func markup(_ source: String) -> String? {
        guard let pattern = try? NSRegularExpression(
            pattern: #"(?is)<!--.*?-->|<!doctype\s[^<>]*>|<\?xml\s[^<>]*\?>|<(script|style|title)\b[^<>]*>(.*?)</\1\s*>|<(/?)([a-z][a-z0-9-]*)([^<>]*)>"#),
              let pair = try? NSRegularExpression(
                pattern: #"(?i)\s+([a-z][a-z0-9-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'<>]+))"#)
        else { return nil }
        let input = source as NSString
        let matches = pattern.matches(in: source, range: NSRange(location: 0, length: input.length))
        guard matches.count <= 2500 else { return nil }
        var result = ""
        var offset = 0
        for match in matches {
            result += escaped(input.substring(with: NSRange(location: offset, length: match.range.location - offset)))
            offset = NSMaxRange(match.range)
            if match.range(at: 1).location != NSNotFound {
                if input.substring(with: match.range(at: 1)).lowercased() == "style" {
                    let css = input.substring(with: match.range(at: 2))
                    if safeStyle(css) { result += "<style>" + css + "</style>" }
                }
                continue
            }
            guard match.range(at: 4).location != NSNotFound else { continue }
            let name = input.substring(with: match.range(at: 4)).lowercased()
            guard tags.contains(name) else { continue }
            if match.range(at: 3).length > 0 {
                result += "</" + name + ">"
                continue
            }
            var tag = "<" + name
            if name == "button" { tag += " disabled" }
            let raw = input.substring(with: match.range(at: 5))
            let values = raw as NSString
            for field in pair.matches(in: raw, range: NSRange(location: 0, length: values.length)) {
                let key = values.substring(with: field.range(at: 1)).lowercased()
                guard attributes.contains(key),
                      let index = (2...4).first(where: { field.range(at: $0).location != NSNotFound })
                else { continue }
                let value = values.substring(with: field.range(at: index))
                let fragment = value.range(of: #"^url\(#[A-Za-z0-9_-]+\)$"#, options: .regularExpression) != nil
                guard fragment || safeStyle(value) else { continue }
                tag += " " + key + "=\"" + escaped(value) + "\""
            }
            tag += raw.hasSuffix("/") ? " />" : ">"
            result += tag
        }
        result += escaped(input.substring(from: offset))
        return result
    }

    static func document(for source: String, kind: Kind) -> String? {
        guard source.utf8.count <= 98_304 else { return nil }
        let body: String
        if kind == .css {
            guard safeStyle(source) else { return nil }
            body = """
            <style>\(source)</style>
            <main class="container"><article class="card">
            <h1>TensorFold</h1><p>Beispiel für Überschrift, Text und Schaltfläche.</p>
            <button type="button" class="button btn" disabled>Weiter</button>
            </article></main>
            """
        } else {
            guard let rendered = markup(source), !rendered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            body = rendered
        }
        let policy = "default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; connect-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'"
        let page = """
        <!doctype html><html lang="de"><head>
        <meta http-equiv="Content-Security-Policy" content="\(policy); frame-src 'none'">
        <meta name="referrer" content="no-referrer">
        <style>body{font:16px -apple-system,sans-serif;overflow-wrap:anywhere}svg{max-width:100%}button{opacity:1}*{animation:none!important;transition:none!important}</style>
        </head><body>\(body)</body></html>
        """
        return """
        <!doctype html><html lang="de"><head>
        <meta http-equiv="Content-Security-Policy" content="\(policy); frame-src about: 'self'">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html,body,iframe{width:100%;height:100%;border:0;margin:0;display:block;background:white}</style>
        </head><body><iframe title="Statische Vorschau" sandbox="" referrerpolicy="no-referrer" srcdoc="\(escaped(page))"></iframe></body></html>
        """
    }
}

private struct OfflineMarkupView: UIViewRepresentable {
    let html: String
    @Binding var failed: Bool

    final class Guard: NSObject, WKNavigationDelegate {
        var failure: () -> Void
        init(failure: @escaping () -> Void) { self.failure = failure }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url?.absoluteString ?? ""
            let allowed = action.navigationType == .other && action.targetFrame != nil
                && (url == "about:blank" || url == "about:srcdoc")
            decisionHandler(allowed ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) { failure() }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                     withError error: Error) { failure() }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failure() }
    }

    func makeCoordinator() -> Guard { Guard { failed = true } }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.dataDetectorTypes = []
        config.allowsAirPlayForMediaPlayback = false
        let browser = WKWebView(frame: .zero, configuration: config)
        browser.navigationDelegate = context.coordinator
        browser.allowsBackForwardNavigationGestures = false
        browser.allowsLinkPreview = false
        // This fixed rule contains no snippet data. No content is loaded if compilation fails.
        let rules = #"""
        [
          {"trigger":{"url-filter":".*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^about:blank$"},"action":{"type":"ignore-previous-rules"}},
          {"trigger":{"url-filter":"^about:srcdoc$"},"action":{"type":"ignore-previous-rules"}}
        ]
        """#
        let document = html
        let delegate = context.coordinator
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "TensorFold.StaticPreview.v1", encodedContentRuleList: rules
        ) { [weak browser, weak delegate] ruleset, _ in
            guard let browser, let delegate, browser.navigationDelegate != nil else { return }
            guard let ruleset else { delegate.failure(); return }
            browser.configuration.userContentController.add(ruleset)
            browser.loadHTMLString(document, baseURL: nil)
        }
        return browser
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ browser: WKWebView, coordinator: Guard) {
        browser.navigationDelegate = nil
        browser.stopLoading()
    }
}

struct CodePreview: View {
    @Environment(\.dismiss) private var dismiss
    let source: String
    let kind: StaticSnippet.Kind
    @State private var document: String?
    @State private var failure = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Label(kind == .css ? "CSS auf Beispieltext · offline" : "Statische Vorschau · offline",
                      systemImage: "lock.shield")
                    .font(.subheadline.bold()).padding(.top, 8)
                Text("Skripte, externe Inhalte und interaktive Elemente sind deaktiviert. Die Darstellung kann abweichen.")
                    .multilineTextAlignment(.center).font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal).padding(.bottom, 12)
                Divider()
                if failure {
                    ContentUnavailableView("Vorschau nicht verfügbar", systemImage: "eye.slash",
                        description: Text("Die Vorschau benötigt statischen Code bis 96 KiB und die lokalen WebKit-Schutzregeln."))
                } else if let document {
                    OfflineMarkupView(html: document, failed: $failure)
                } else {
                    ProgressView("Vorschau wird vorbereitet …").frame(maxHeight: .infinity)
                }
            }
            .navigationTitle("\(kind.rawValue.uppercased())-Vorschau")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .task {
                let input = source
                let style = kind
                let result = await Task.detached(priority: .userInitiated) {
                    StaticSnippet.document(for: input, kind: style)
                }.value
                guard !Task.isCancelled else { return }
                if let result { document = result } else { failure = true }
            }
        }
    }
}

struct CodeTextFile: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    private let text: String
    init(_ text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnknown) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
