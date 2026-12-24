import Foundation
import SwiftUI
import UIKit
import WebKit

// --- moteur ---

// Moteur de nombres aléatoires, d'expressions et de formules, porté du site
// (tirerVariables, evaluer, substituer) pour que l'app affiche exactement les
// mêmes exercices, avec les mêmes règles de calcul et de vérification.

enum MathExpression {
    enum Token { case number(Double); case letter(Character); case function; case op(Character) }
    typealias Eval = ([String: Double]) throws -> Double

    static func normalize(_ source: String) -> String {
        var s = source
            .replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "·", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
        let exposants = Array("⁻⁰¹²³⁴⁵⁶⁷⁸⁹")
        let chiffres = Array("-0123456789")
        if let regex = try? NSRegularExpression(pattern: "[⁻⁰¹²³⁴⁵⁶⁷⁸⁹]+") {
            let ns = s as NSString
            let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed()
            for match in matches {
                let run = ns.substring(with: match.range)
                let mapped = run.map { c in String(chiffres[exposants.firstIndex(of: c) ?? 0]) }.joined()
                s = ns.replacingCharacters(in: match.range, with: "^(" + mapped + ")")
            }
        }
        return s
    }

    static func compile(_ source: String) throws -> (evaluate: Eval, letters: [String]) {
        let chars = Array(normalize(source))
        var tokens: [Token] = []
        var letters: [String] = []
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == " " || c == "\t" || c == "\n" || c == "\r" { i += 1; continue }
            if c.isNumber || c == "." || c == "," {
                var raw = ""; var j = i
                while j < chars.count && (chars[j].isNumber || chars[j] == "." || chars[j] == ",") {
                    raw.append(chars[j] == "," ? "." : chars[j]); j += 1
                }
                guard let value = Double(raw) else { throw ParseError() }
                tokens.append(.number(value)); i = j; continue
            }
            if c.isLetter {
                var word = ""; var j = i
                while j < chars.count && chars[j].isLetter { word.append(chars[j]); j += 1 }
                let lower = word.lowercased()
                if lower == "sqrt" || lower == "racine" { tokens.append(.function) }
                else { for l in word { tokens.append(.letter(l)) } }
                i = j; continue
            }
            if c == "√" { tokens.append(.function); i += 1; continue }
            if "+-*/^()".contains(c) { tokens.append(.op(c)); i += 1; continue }
            throw ParseError()
        }
        for token in tokens {
            if case .letter(let l) = token, !letters.contains(String(l)) { letters.append(String(l)) }
        }

        var pos = 0
        func peek() -> Token? { pos < tokens.count ? tokens[pos] : nil }
        func peekOp() -> Character? {
            if case .op(let v)? = peek() { return v }
            return nil
        }
        func startsFactor(_ t: Token) -> Bool {
            if case .op(let v) = t { return v == "(" }
            return true
        }
        func bin(_ op: Character, _ a: @escaping Eval, _ b: @escaping Eval) -> Eval {
            switch op {
            case "+": return { try a($0) + b($0) }
            case "-": return { try a($0) - b($0) }
            case "*": return { try a($0) * b($0) }
            case "/": return { try a($0) / b($0) }
            default: return { try Foundation.pow(a($0), b($0)) }
            }
        }
        func expr() throws -> Eval {
            var g = try terme()
            while let op = peekOp(), op == "+" || op == "-" {
                pos += 1; g = bin(op, g, try terme())
            }
            return g
        }
        func terme() throws -> Eval {
            var g = try unaire()
            while true {
                if let op = peekOp(), op == "*" || op == "/" { pos += 1; g = bin(op, g, try unaire()) }
                else if let t = peek(), startsFactor(t) { g = bin("*", g, try puissance()) }
                else { return g }
            }
        }
        func unaire() throws -> Eval {
            if let op = peekOp(), op == "-" || op == "+" {
                pos += 1
                let u = try unaire()
                if op == "-" { return { env in -(try u(env)) } }
                return u
            }
            return try puissance()
        }
        func puissance() throws -> Eval {
            let b = try primaire()
            if peekOp() == "^" {
                pos += 1
                let e = try unaire()
                return { env in try Foundation.pow(b(env), e(env)) }
            }
            return b
        }
        func primaire() throws -> Eval {
            guard pos < tokens.count else { throw ParseError() }
            let t = tokens[pos]; pos += 1
            switch t {
            case .number(let v): return { _ in v }
            case .letter(let l): return { env in
                guard let v = env[String(l)] else { throw ParseError() }
                return v
            }
            case .function:
                let arg = try puissance()
                return { env in (try arg(env)).squareRoot() }
            case .op("("):
                let g = try expr()
                guard peekOp() == ")" else { throw ParseError() }
                pos += 1
                return g
            case .op: throw ParseError()
            }
        }

        let root = try expr()
        guard pos == tokens.count else { throw ParseError() }
        return (root, letters)
    }

    struct ParseError: Error {}
}

// true si les deux expressions sont égales, false sinon, nil si la saisie est illisible.
func expressionsMathEgales(_ saisie: String, _ attendue: String) -> Bool? {
    let a: (evaluate: MathExpression.Eval, letters: [String])
    let b: (evaluate: MathExpression.Eval, letters: [String])
    do { b = try MathExpression.compile(attendue) } catch { return false }
    do { a = try MathExpression.compile(saisie) } catch { return nil }
    var lettres = a.letters
    for l in b.letters where !a.letters.contains(l) { lettres.append(l) }
    var succes = 0
    for _ in 0..<10 {
        var env: [String: Double] = [:]
        for l in lettres { env[l] = 0.37 + Double.random(in: 0..<3) }
        guard let va = try? a.evaluate(env), let vb = try? b.evaluate(env), va.isFinite, vb.isFinite else { continue }
        succes += 1
        if abs(va - vb) > 1e-7 * max(1, abs(va)) { return false }
    }
    // Il faut au moins 4 tirages concluants : si l'attendue n'est jamais évaluable
    // (domaine vide, division par zéro…), on ne valide plus n'importe quelle saisie.
    return succes >= 4
}

func evaluerExpression(_ source: String, env: [String: Double]) -> Double? {
    guard let compiled = try? MathExpression.compile(source) else { return nil }
    guard let value = try? compiled.evaluate(env), value.isFinite else { return nil }
    return value
}

// « a=2..9 ; b=10|20|50 ; c=a*b » : tirage identique au site.
func tirerVariables(_ definition: String) -> [String: Double] {
    var env: [String: Double] = [:]
    let parts = definition.split(whereSeparator: { $0 == ";" || $0 == "\n" || $0 == "\r" })
    for partie in parts {
        guard let m = firstRegexMatch("^\\s*([a-zA-Z]|forme)\\s*=\\s*(.+?)\\s*$", in: String(partie)), m.count == 3 else { continue }
        let name = m[1], val = m[2]
        if let borne = firstRegexMatch("^(-?\\d+)\\s*\\.\\.\\s*(-?\\d+)$", in: val), borne.count == 3,
           let bas = Int(borne[1]), let haut = Int(borne[2]), bas <= haut {
            env[name] = Double(Int.random(in: bas...haut))
        } else if val.contains("|") {
            let liste = val.split(separator: "|").compactMap { plainNumber(String($0)) }
            if let value = liste.randomElement() { env[name] = value }
        } else if let value = evaluerExpression(val, env: env) {
            env[name] = value
        }
    }
    return env
}

func formaterNombreMath(_ v: Double, enFormule: Bool) -> String {
    let rounded = (v * 1_000_000_000).rounded() / 1_000_000_000
    var s: String
    if rounded == 0 { s = "0" }
    else {
        s = String(format: "%.9f", rounded)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
    }
    if enFormule { return s.replacingOccurrences(of: ".", with: "{,}") }
    return s.replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: "^-", with: "−", options: .regularExpression)
}

// « [[forme 1]] … [[forme 2]] … [[/forme]] » : seul le morceau de la forme tirée est gardé.
func appliquerFormes(_ chaine: String, env: [String: Double]) -> String {
    guard chaine.contains("[[forme") else { return chaine }
    let forme = env["forme"].map { Int($0.rounded()) } ?? 1
    let blockRegex = try! NSRegularExpression(pattern: "\\[\\[forme\\s+\\d+\\]\\][\\s\\S]*?\\[\\[/forme\\]\\]")
    let markerRegex = try! NSRegularExpression(pattern: "\\[\\[forme\\s+(\\d+)\\]\\]")
    let ns = chaine as NSString
    var out = ""
    var cursor = 0
    for block in blockRegex.matches(in: chaine, range: NSRange(location: 0, length: ns.length)) {
        out += ns.substring(with: NSRange(location: cursor, length: block.range.location - cursor))
        cursor = block.range.location + block.range.length
        let content = ns.substring(with: NSRange(location: block.range.location, length: block.range.length))
        let inner = (content as NSString).replacingOccurrences(of: "\\[\\[/forme\\]\\]$", with: "", options: .regularExpression, range: NSRange(location: 0, length: ((content as NSString).length)))
        let ic = inner as NSString
        let markers = markerRegex.matches(in: inner, range: NSRange(location: 0, length: ic.length))
        for (index, marker) in markers.enumerated() {
            let numero = Int(ic.substring(with: marker.range(at: 1)))
            let start = marker.range.location + marker.range.length
            let end = index + 1 < markers.count ? markers[index + 1].range.location : ic.length
            if numero == forme {
                var piece = ic.substring(with: NSRange(location: start, length: max(0, end - start)))
                if piece.hasPrefix("\n") { piece.removeFirst() }
                if piece.hasSuffix("\n") { piece.removeLast() }
                out += piece
                break
            }
        }
    }
    out += ns.substring(from: cursor)
    return out
}

// Remplace {a}, {a*b}… par leur valeur ; dans une formule $…$, garde les accolades KaTeX.
func substituerMath(_ chaine: String, env: [String: Double]) -> String {
    guard !env.isEmpty else { return chaine }
    let prepared = appliquerFormes(chaine, env: env)
    let parts = prepared.components(separatedBy: "$")
    return parts.enumerated().map { index, morceau in
        remplacerAccolades(morceau, env: env, enFormule: index % 2 == 1)
    }.joined(separator: "$")
}

private func remplacerAccolades(_ s: String, env: [String: Double], enFormule: Bool) -> String {
    guard let regex = try? NSRegularExpression(pattern: "\\{([^{}]+)\\}") else { return s }
    let ns = s as NSString
    var out = ""
    var cursor = 0
    for match in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
        out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
        cursor = match.range.location + match.range.length
        let inner = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
        if inner == "forme", let f = env["forme"] { out += String(Int(f.rounded())); continue }
        guard let v = evaluerExpression(inner, env: env) else { out += ns.substring(with: match.range); continue }
        out += enFormule ? "{" + formaterNombreMath(v, enFormule: true) + "}" : formaterNombreMath(v, enFormule: false)
    }
    out += ns.substring(from: cursor)
    return out
}

func firstRegexMatch(_ pattern: String, in text: String) -> [String]? {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    let ns = text as NSString
    guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
    var captures: [String] = []
    for i in 0..<match.numberOfRanges {
        let range = match.range(at: i)
        captures.append(range.location == NSNotFound ? "" : ns.substring(with: range))
    }
    return captures
}

// Crochets littéraux : le stockage écrit \[ et \] pour ne pas être confondu avec le balisage.
// Même effet que le site : chaque échappement devient un placeholder, le reste est intact.
func protegerMath(_ s: String) -> String {
    guard s.contains("\\") else { return s }
    return s.replacingOccurrences(of: "\\[", with: "\u{E000}")
        .replacingOccurrences(of: "\\]", with: "\u{E001}")
}

func deprotegerMath(_ s: String) -> String {
    guard s.contains("\u{E000}") || s.contains("\\") else { return s }
    return s.replacingOccurrences(of: "\u{E000}", with: "[")
        .replacingOccurrences(of: "\u{E001}", with: "]")
        .replacingOccurrences(of: "\\[", with: "[")
        .replacingOccurrences(of: "\\]", with: "]")
}

// --- interface math ---

// Texte avec formules : rendu KaTeX identique au site (les $…$ deviennent des formules).
struct MathText: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    @State private var height: CGFloat = 40
    var body: some View {
        MathWebView(text: deprotegerMath(text), isDark: scheme == .dark, height: $height)
            .frame(height: max(28, height))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }
}

struct MathWebView: UIViewRepresentable {
    let text: String
    let isDark: Bool
    @Binding var height: CGFloat

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.navigationDelegate = context.coordinator
        return web
    }
    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }
    final class Coordinator: NSObject, WKNavigationDelegate {
        let height: Binding<CGFloat>
        var loadedKey = ""
        init(height: Binding<CGFloat>) { self.height = height }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                webView.evaluateJavaScript("document.body.scrollHeight") { result, _ in
                    if let value = result as? CGFloat { self.height.wrappedValue = value }
                    else if let value = result as? NSNumber { self.height.wrappedValue = CGFloat(value.doubleValue) }
                }
            }
        }
    }
    func updateUIView(_ web: WKWebView, context: Context) {
        let key = text + (isDark ? "|s" : "|c")
        guard context.coordinator.loadedKey != key else { return }
        context.coordinator.loadedKey = key
        let escaped = text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        let ink = isDark ? "#F2F2F7" : "#1B1B3A"
        // KaTeX embarqué d'abord (hors ligne, sans CDN ni suivi) ; repli CDN si absent.
        let dossierKatex = Bundle.main.url(forResource: "katex.min", withExtension: "js", subdirectory: "Content/KaTeX")?.deletingLastPathComponent()
        let cssHref = dossierKatex != nil ? "katex.min.css" : "https://cdn.jsdelivr.net/npm/katex@0.16.9/dist/katex.min.css"
        let jsSrc = dossierKatex != nil ? "katex.min.js" : "https://cdn.jsdelivr.net/npm/katex@0.16.9/dist/katex.min.js"
        let renduSrc = dossierKatex != nil ? "auto-render.min.js" : "https://cdn.jsdelivr.net/npm/katex@0.16.9/dist/contrib/auto-render.min.js"
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <link rel="stylesheet" href="\(cssHref)">
        <script src="\(jsSrc)"></script>
        <script src="\(renduSrc)"></script>
        <style>body{margin:0;padding:0;background:transparent;color:\(ink);font:400 17px/1.45 -apple-system,'Segoe UI',sans-serif;-webkit-text-size-adjust:100%}.katex{font-size:1.02em}</style>
        </head><body><div id="c">\(escaped)</div>
        <script>
        function rendu(){ try { renderMathInElement(document.getElementById('c'), {delimiters:[{left:'$$',right:'$$',display:true},{left:'$',right:'$',display:false}],throwOnError:false}); } catch(e) {} }
        function repli(){ if (typeof katex === 'undefined') {
        var l=document.createElement('link'); l.rel='stylesheet'; l.href='https://cdn.jsdelivr.net/npm/katex@0.16.9/dist/katex.min.css'; document.head.appendChild(l);
        var a=document.createElement('script'); a.src='https://cdn.jsdelivr.net/npm/katex@0.16.9/dist/katex.min.js'; a.onload=function(){ var b=document.createElement('script'); b.src='https://cdn.jsdelivr.net/npm/katex@0.16.9/dist/contrib/auto-render.min.js'; b.onload=rendu; document.head.appendChild(b); }; document.head.appendChild(a);
        } else { rendu(); } }
        repli();
        </script></body></html>
        """
        web.loadHTMLString(html, baseURL: dossierKatex)
    }
}

// Image du catalogue : embarquée d'abord, sinon chargée depuis le site.
func remoteImageURL(_ name: String) -> URL? {
    guard name.range(of: "^[A-Za-z0-9_.-]+\\.png$", options: .regularExpression) != nil else { return nil }
    return URL(string: "https://lequartheuremaths.fr/donnees/images/" + name)
}

struct CourseImageView: View {
    let name: String
    var body: some View {
        if let bundled = courseImage(name) {
            Image(uiImage: bundled).resizable().scaledToFit()
        } else if let url = remoteImageURL(name) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFit()
                case .failure: Image(systemName: "photo").foregroundStyle(.secondary)
                default: ProgressView()
                }
            }
        } else {
            EmptyView()
        }
    }
}

// Texte : formules KaTeX s'il y a des $, texte simple sinon.
struct MathOrTextView: View {
    let text: String
    var font: Font = .body
    var body: some View {
        if text.contains("$") { MathText(text: text) }
        else { Text(deprotegerMath(text)).font(font) }
    }
}
