import SwiftUI
import Vision
import NaturalLanguage

struct Preferences:Codable {
    var limit = 500
    var excluded = Set<String>()
    var days = [String:Int]()
    var protect = true
    var scan = false
    var lock = false
    var trash = true
    var mask = false
    var semantic = false
    var pauseUntil:Date?
    var secretSeconds = 0
}

enum PrivacyFilter {
    static let rules = try! NSRegularExpression(pattern:#"(?im)(?:^\s*\d{4,8}\s*$|\b(?:otp|verification code|security code|passcode)\b[^\d\n]{0,25}\d{4,8}\b|\b(?:password|passwd|api[_ -]?key|access[_ -]?token|secret|authorization)\s*["']?\s*[:=]\s*\S+|-----BEGIN [A-Z ]*PRIVATE KEY-----|(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-|AKIA|AIza)[\w-]{12,}|\beyJ[\w-]{6,}\.[\w-]+\.[\w-]+|\b(?:\d[ -]?){13,19}\b)"#)
    static func sensitive(_ value:String)->Bool {
        rules.firstMatch(in:value,range:NSRange(value.startIndex...,in:value)) != nil
    }
}

enum ImageIndex {
    static func read(_ data:Data) -> String {
        let words = VNRecognizeTextRequest()
        words.recognitionLevel = .accurate
        words.usesLanguageCorrection = false
        words.automaticallyDetectsLanguage = true
        let codes = VNDetectBarcodesRequest()
        let request = VNImageRequestHandler(data:data)
        do { try request.perform([words,codes]) } catch { return "" }
        let lines = words.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
        let links = codes.results?.compactMap { $0.payloadStringValue } ?? []
        return String((lines+links).joined(separator:"\n").prefix(32000))
    }
}

actor RelatedSearch {
    private lazy var model = NLEmbedding.sentenceEmbedding(for:.english)
    private var vectors = [String:[Double]]()
    func find(_ query:String, clips:[Clip]) -> Set<String>? {
        guard let model, let q = model.vector(for:query) else { return nil }
        let ids = Set(clips.map(\.id))
        vectors = vectors.filter { ids.contains($0.key) }
        let magnitude = sqrt(q.reduce(0){$0+$1*$1})
        var ranks = [(String,Double)]()
        for c in clips {
            if Task.isCancelled { return [] }
            guard c.kind != .files else { continue }
            let input = c.ocr ?? c.text
            guard !input.isEmpty, let v = vectors[c.id] ?? model.vector(for:String(input.prefix(512))) else { continue }
            vectors[c.id] = v
            let sim = zip(q,v).reduce(0.0){$0+$1.0*$1.1} / (magnitude * sqrt(v.reduce(0){$0+$1*$1}))
            if sim > 0.55 { ranks.append((c.id,sim)) }
        }
        return Set(ranks.sorted{$0.1>$1.1}.prefix(10).map{$0.0})
    }
    func reset() { vectors.removeAll() }
}

struct DeletedClip: Identifiable {
    let clip:Clip
    let data:Data
    let expires:Date
    var id:String { clip.id }
}

extension Clip {
    var readable:String? {
        if kind == .image { return ocr?.isEmpty == false ? ocr : nil }
        return text
    }
}

enum TextTool:String,CaseIterable {
    case trim = "Trim whitespace",lines = "Remove duplicate lines",sort = "Sort lines",clean = "Remove tracking parameters",upper = "UPPERCASE",lower = "lowercase",json = "Format JSON",compact = "Minify JSON",encode = "Encode Base64",decode = "Decode Base64",date = "Expand {{date}} and {{time}}"
    func apply(_ text:String) throws -> String {
        switch self {
        case .trim:return text.trimmingCharacters(in:.whitespacesAndNewlines)
        case .lines:var seen = Set<String>(); return text.components(separatedBy:"\n").filter{seen.insert($0).inserted}.joined(separator:"\n")
        case .sort:return text.components(separatedBy:"\n").sorted().joined(separator:"\n")
        case .clean:
            if var url = URLComponents(string:text), url.host != nil, let items = url.queryItems {
                let kept = items.filter { !$0.name.lowercased().hasPrefix("utm_") && !["gclid","fbclid","msclkid","mc_cid","mc_eid"].contains($0.name.lowercased()) }
                url.queryItems = kept.isEmpty ? nil : kept
                if let result = url.string { return result }
            }
            return text
        case .upper:return text.uppercased()
        case .lower:return text.lowercased()
        case .json,.compact:
            let obj = try JSONSerialization.jsonObject(with:Data(text.utf8))
            return String(decoding:try JSONSerialization.data(withJSONObject:obj,options:self == .json ? [.prettyPrinted,.sortedKeys] : []),as:UTF8.self)
        case .encode:return Data(text.utf8).base64EncodedString()
        case .decode:
            guard let d = Data(base64Encoded:text.trimmingCharacters(in:.whitespacesAndNewlines)),let result = String(data:d,encoding:.utf8) else { throw VoiceError("This isn’t Base64 text.") }
            return result
        case .date:return text.replacingOccurrences(of:"{{date}}",with:Date().formatted(date:.abbreviated,time:.omitted)).replacingOccurrences(of:"{{time}}",with:Date().formatted(date:.omitted,time:.shortened))
        }
    }
}
