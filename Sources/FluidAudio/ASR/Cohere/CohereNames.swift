import CoreML
import CoreVideo
import Foundation

/// Names the decoder leans towards. A window is written plain and, only where
/// a name would have changed a piece, once more from there on.
///
/// A piece that carries on a name gains two logits a letter. A name may begin
/// only with a piece the model found nearly likeliest itself; without that
/// "mit Jule" came back "YouTube". Where the likeliest piece is a whole word one
/// letter from a name ("notes" for "Nodes"), the name begins from further back.
struct CohereNames: Sendable {
    static let weight: Float = 2
    static let margin: Float = 4
    static let marginOfNearWord: Float = 9

    private let pieces: [Int: String]
    /// The names of one word, as the vocabulary marks a word's start.
    private let whole: [String]
    /// The pieces that carry a name on from what is written of it.
    private let next: [String: [(id: Int, letters: Int)]]

    init?(_ names: [String], vocabulary: [Int: String]) {
        let ids = Dictionary(vocabulary.map { ($1, $0) }, uniquingKeysWith: min)
        let longest = vocabulary.values.map(\.count).max() ?? 0
        var next: [String: [(id: Int, letters: Int)]] = [:]
        for name in Set(
            names.map { "\u{2581}" + $0.split(whereSeparator: \.isWhitespace).joined(separator: "\u{2581}") })
        where name.count > 1 {
            for at in name.indices {
                let done = String(name[..<at])
                var piece = ""
                for letter in name[at...].prefix(longest) {
                    piece.append(letter)
                    guard piece != "\u{2581}", let id = ids[piece], next[done]?.contains(where: { $0.id == id }) != true
                    else { continue }
                    next[done, default: []].append((id, piece.filter { $0 != "\u{2581}" }.count))
                }
            }
        }
        guard !next.isEmpty else { return nil }
        (self.pieces, self.next) = (vocabulary, next)
        whole = names.filter { $0.count >= 4 && !$0.contains(where: \.isWhitespace) }.map { "\u{2581}" + $0 }
    }

    /// The likeliest piece after `written`, the names leant towards.
    func likeliest(_ logits: [Float], plain: Int, after written: [Int]) -> Int {
        let top = logits[plain]
        let said = written.suffix(16).map { pieces[$0] ?? "" }.joined()
        var best = (id: plain, value: top)
        func weigh(_ state: String) {
            for (id, letters) in next[state] ?? [] where id < logits.count {
                guard !state.isEmpty || logits[id] >= top - Self.margin else { continue }
                let value = logits[id] + Self.weight * Float(letters)
                if value > best.value { best = (id, value) }
            }
        }
        weigh("")
        if best.id == plain, let begun = nearWord(plain, logits) { return begun }
        for at in said.indices where said[at] == "\u{2581}" { weigh(String(said[at...])) }
        return best.id
    }

    /// The likeliest start of a name one letter from the word `plain` is.
    private func nearWord(_ plain: Int, _ logits: [Float]) -> Int? {
        guard let word = pieces[plain]?.lowercased() else { return nil }
        for name in whole where Self.differByOneLetter(word, name.lowercased()) {
            let starts = (next[""] ?? []).filter { $0.id < logits.count && name.hasPrefix(pieces[$0.id] ?? "?") }
            guard let start = starts.max(by: { logits[$0.id] < logits[$1.id] }) else { continue }
            if logits[start.id] >= logits[plain] - Self.marginOfNearWord { return start.id }
        }
        return nil
    }

    /// One letter changed, added or missing.
    static func differByOneLetter(_ one: String, _ other: String) -> Bool {
        let a = Array(one)
        let b = Array(other)
        guard a != b, abs(a.count - b.count) <= 1 else { return false }
        let shorter = min(a.count, b.count)
        let head = zip(a, b).prefix { $0 == $1 }.count
        let tail = min(zip(a.reversed(), b.reversed()).prefix { $0 == $1 }.count, shorter - head)
        return max(a.count, b.count) - head - tail == 1
    }

    /// Where the plain writing of a window and the told one part, and what the
    /// decoder held then.
    struct Parting {
        let step: Int
        let consumed: [Int]
        let output: [Int]
        let caches: [MLMultiArray]

        /// The slots before `step` copied over, every later one zero. Through
        /// the pixel buffers: Core ML refuses an array whose data was opened.
        func seed(_ banks: [MLMultiArray]) -> Bool {
            banks.count == caches.count
                && zip(banks, caches).allSatisfy { to, from in
                    guard let target = to.pixelBuffer, let source = from.pixelBuffer else { return false }
                    guard CVPixelBufferLockBaseAddress(target, []) == kCVReturnSuccess else { return false }
                    defer { CVPixelBufferUnlockBaseAddress(target, []) }
                    guard CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else { return false }
                    defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
                    guard let write = CVPixelBufferGetBaseAddress(target),
                        let read = CVPixelBufferGetBaseAddress(source)
                    else { return false }
                    let heads = to.shape[1].intValue
                    let slots = to.shape[2].intValue
                    let wide = CVPixelBufferGetBytesPerRow(target)
                    let long = CVPixelBufferGetBytesPerRow(source)
                    memset(write, 0, wide * heads * slots)
                    for head in 0..<heads {
                        for slot in head * slots..<(head * slots + step) {
                            memcpy(write + slot * wide, read + slot * long, min(wide, long))
                        }
                    }
                    return true
                }
        }
    }
}
