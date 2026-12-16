import Foundation
import NaturalLanguage

struct Caption: Identifiable, Equatable {
    let id = UUID()
    var start: Int
    var last: Int
    var text: String
    var isDraft = false
    var hasAudioEnd = false

    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var timestamp: String { ClockText.duration(start) }
}

enum ClockText {
    static func duration(_ ms: Int) -> String {
        let total = max(0, ms) / 1_000
        if total >= 3_600 { return String(format: "%02d:%02d:%02d", total / 3_600, total / 60 % 60, total % 60) }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    static func srt(_ ms: Int) -> String {
        let total = max(0, ms)
        return String(format: "%02d:%02d:%02d,%03d", total / 3_600_000, total / 60_000 % 60,
                      total / 1_000 % 60, total % 1_000)
    }
}

/// Independent tracks: source and translation do not arrive at identical
/// boundaries, and several deltas can legitimately have the same timestamp.
struct CaptionTrack {
    private(set) var lines: [Caption] = []
    private var newSegment = false
    var isEmpty: Bool { lines.isEmpty }
    var lastTime: Int { lines.last?.last ?? 0 }
    var latest: String { lines.last?.trimmed ?? "" }

    mutating func split() {
        if lines.last?.isDraft == true { lines[lines.count - 1].isDraft = false }
        newSegment = true
    }

    // Apple returns a complete revision of the current phrase, not a text delta.
    // Keep its identity for SwiftUI, then retain only the last revision for export.
    mutating func update(_ phrase: LocalPhrase, offset: Int) {
        guard !phrase.text.isEmpty else { return }
        if lines.last?.isDraft != true {
            lines.append(Caption(start: 0, last: 0, text: ""))
        }
        let i = lines.count - 1
        lines[i].start = max(i > 0 ? lines[i - 1].last : 0, offset + phrase.start)
        lines[i].last = max(lines[i].start, offset + phrase.end)
        lines[i].text = phrase.text
        lines[i].isDraft = !phrase.final
        lines[i].hasAudioEnd = phrase.final && lines[i].last > lines[i].start
        newSegment = true
    }

    mutating func append(_ text: String, at time: Int) {
        guard !text.isEmpty else { return }
        let pieces = text.components(separatedBy: .newlines)
        for (index, piece) in pieces.enumerated() {
            if index > 0 { newSegment = true }
            guard !piece.isEmpty else { continue }
            let previous = lines.last
            let stamp = max(time, lastTime)
            let isBlank = piece.trimmingCharacters(in: .whitespaces).isEmpty
            if isBlank && (newSegment || previous == nil) { continue }
            if previous == nil || newSegment || (!isBlank && needsBreak(before: piece, at: stamp)) {
                lines.append(Caption(start: stamp, last: stamp, text: piece))
                newSegment = false
            } else {
                let lastIndex = lines.count - 1
                lines[lastIndex].text.append(piece)
                lines[lastIndex].last = stamp
            }
        }
    }

    private func needsBreak(before piece: String, at time: Int) -> Bool {
        guard let tail = lines.last else { return true }
        let text = tail.trimmed
        if time - tail.last > 2_000 { return true }
        if let char = piece.first, "，。！？：、,.?!;:…」”’)]".contains(char) { return false }
        if let end = text.last, "。！？!?…".contains(end) { return true }
        let boundary = piece.first?.isWhitespace == true || tail.text.last?.isWhitespace == true
        if text.hasSuffix(".") && boundary { return true }
        let wide = piece.first?.unicodeScalars.first.map { $0.value > 0x2E7F } == true
        if wide || boundary {
            return text.count >= (wide ? 36 : 94) || time - tail.start >= 9_000
        }
        return text.count >= 150
    }

    var detectedLanguage: String? {
        let recent = String(lines.suffix(2).map(\.trimmed).joined(separator: " ").suffix(80))
        guard recent.count > 2, let code = NLLanguageRecognizer.dominantLanguage(for: recent) else { return nil }
        if code == .simplifiedChinese || code == .traditionalChinese { return Language.zh.name }
        return Language(rawValue: code.rawValue)?.name ??
            Locale(identifier: "zh-Hans").localizedString(forLanguageCode: code.rawValue)
    }

    var plainText: String { lines.map(\.trimmed).joined(separator: "\n") }

    var srt: String {
        var result: [String] = []
        var start = 0
        for (i, line) in lines.enumerated() {
            start = max(start, line.start)
            let next = i + 1 < lines.count ? lines[i+1].start : Int.max
            // The local recognizer gives the end of the audio range. A cloud
            // delta only marks when text arrived, so estimate its reading time.
            let until = line.hasAudioEnd ? line.last : max(start, line.last) + 1_200
            let end = max(start + 1, min(next, until))
            result.append("\(i+1)\n\(ClockText.srt(start)) --> \(ClockText.srt(end))\n\(line.trimmed)\n")
            start = end
        }
        return result.joined(separator: "\n")
    }
}

struct Captions {
    var original = CaptionTrack()
    var translated = CaptionTrack()
    var isEmpty: Bool { original.isEmpty && translated.isEmpty }
    var lastTime: Int { max(original.lastTime, translated.lastTime) }

    mutating func split() {
        original.split()
        translated.split()
    }

    var bilingual: String {
        let a = original.lines.map { ($0.start, 0, "[\($0.timestamp) 原文] \($0.trimmed)") }
        let b = translated.lines.map { ($0.start, 1, "[\($0.timestamp) 译文] \($0.trimmed)") }
        return (a + b).sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2).joined(separator: "\n")
    }
}
