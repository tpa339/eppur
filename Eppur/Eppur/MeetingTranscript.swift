//
//  MeetingTranscript.swift
//  Eppur
//
//  Reine Funktionen für Meeting-Mitschriften: Echo entfernen, Sprecher verzahnen, Text bauen.
//  Ohne App-Abhängigkeiten, damit `scripts/test-meeting-transcript.sh` sie einzeln prüft.
//

import Foundation

nonisolated enum Speaker: String, Codable, Sendable {
    /// Mikrofon
    case me = "Ich"
    /// Systemton (Meeting-App)
    case others = "Gegenüber"
}

nonisolated struct MeetingSegment: Codable, Equatable, Sendable {
    var speaker: Speaker
    /// Sekunden ab Meeting-Beginn
    var start: TimeInterval
    var end: TimeInterval
    var text: String
}

nonisolated enum MeetingTranscript {
    /// Mit Lautsprechern statt Kopfhörern hört das Mikrofon das Gegenüber mit.
    /// Ein Satz im Mikrofon-Abschnitt gilt als Echo, wenn der Abschnitt zeitlich auf
    /// Gegenüber-Abschnitte fällt und die meisten Wörter des Satzes dort (ähnlich) vorkommen.
    /// Satzweise, weil Echo und eigene Rede oft im selben Abschnitt landen. Am entfernten
    /// Echo wird der Abschnitt geteilt; die Zeit der Teile wird nach Textlänge geschätzt.
    static func removeEcho(_ segments: [MeetingSegment], tolerance: TimeInterval = 1.5, threshold: Double = 0.5) -> [MeetingSegment] {
        let others = segments.filter { $0.speaker == .others }
        return segments.flatMap { segment -> [MeetingSegment] in
            guard segment.speaker == .me else { return [segment] }
            let overlapping = others.filter {
                $0.start < segment.end + tolerance && $0.end > segment.start - tolerance
            }
            guard !overlapping.isEmpty else { return [segment] }
            let theirs = overlapping.flatMap { words($0.text) }
            let parts = sentences(segment.text)
            let total = Double(max(1, parts.reduce(0) { $0 + $1.count }))
            let duration = segment.end - segment.start
            var result: [MeetingSegment] = []
            var run: MeetingSegment?
            var position = 0
            for sentence in parts {
                let start = segment.start + duration * Double(position) / total
                position += sentence.count
                let end = segment.start + duration * Double(position) / total
                let mine = words(sentence)
                let shared = mine.filter { word in theirs.contains { similar(word, $0) } }.count
                let isEcho = mine.isEmpty || Double(shared) / Double(mine.count) >= threshold
                if isEcho {
                    if let finished = run { result.append(finished) }
                    run = nil
                } else if var current = run {
                    current.text += " " + sentence
                    current.end = end
                    run = current
                } else {
                    run = MeetingSegment(speaker: .me, start: start, end: end, text: sentence)
                }
            }
            if let finished = run { result.append(finished) }
            return result
        }
    }

    private static func sentences(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if ".?!".contains(character) {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { result.append(rest) }
        return result.filter { !$0.isEmpty }
    }

    /// Gleich, oder bei längeren Wörtern höchstens ein Drittel der Buchstaben anders
    /// (Echo kommt leiser an und wird etwas anders erkannt).
    private static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard a.count >= 4, b.count >= 4 else { return false }
        return distance(Array(a), Array(b)) * 3 <= max(a.count, b.count)
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var previous = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...max(b.count, 1) where !b.isEmpty {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }

    /// Zeitlich sortiert; direkt aufeinanderfolgende Abschnitte desselben Sprechers werden ein Absatz.
    static func compose(_ segments: [MeetingSegment], mergeGap: TimeInterval = 2) -> String {
        var turns: [MeetingSegment] = []
        for segment in segments.sorted(by: { $0.start < $1.start }) {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if var last = turns.last, last.speaker == segment.speaker, segment.start - last.end <= mergeGap {
                last.text += " " + text
                last.end = max(last.end, segment.end)
                turns[turns.count - 1] = last
            } else {
                turns.append(MeetingSegment(speaker: segment.speaker, start: segment.start, end: segment.end, text: text))
            }
        }
        return turns.map { "[\(timestamp($0.start))] \($0.speaker.rawValue): \($0.text)" }.joined(separator: "\n")
    }

    static func timestamp(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 1 }
    }
}
