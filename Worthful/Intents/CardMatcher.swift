import Foundation

/// Value snapshot of an account, so matching is pure and testable without SwiftData.
struct CardCandidate: Hashable, Sendable {
    let index: Int
    let name: String
    let last4: String
    let aliases: [String]
    let isPaymentCard: Bool
}

struct CardMatch: Hashable, Sendable {
    let index: Int
    let score: Int
}

/// Matches the "Card or Pass" text Wallet reports (e.g. "Rewards Visa", "Mada •••• 4821", "4821")
/// to an account.
///
/// Scores: last-4 digits 100 · exact name 90 · exact alias 85 · name containment 70 ·
/// alias containment 65 · shared words up to 50. Minimum 30. Ties prefer payment cards,
/// then the lower index (account sort order).
enum CardMatcher {
    static let minimumScore = 30

    /// Words too generic to tell cards apart.
    private static let stopWords: Set<String> = [
        "card", "visa", "mastercard", "master", "amex", "debit", "credit", "mada", "the", "my", "pay", "apple"
    ]

    static func bestMatch(for input: String, among candidates: [CardCandidate]) -> CardMatch? {
        let normalizedInput = normalize(input)
        guard !normalizedInput.isEmpty else { return nil }

        let digitRuns = Self.digitRuns(in: input)
        let inputIsOnlyDigits = normalizedInput.allSatisfy { $0.isNumber || $0 == " " }

        var best: (match: CardMatch, isPaymentCard: Bool)?
        for candidate in candidates {
            let score: Int
            if !candidate.last4.isEmpty, digitRuns.contains(where: { $0.hasSuffix(candidate.last4) }) {
                score = 100
            } else if inputIsOnlyDigits {
                continue // A number that doesn't match last-4 shouldn't fuzzy-match names.
            } else {
                score = textScore(normalizedInput, candidate: candidate)
            }
            guard score >= minimumScore else { continue }

            let match = CardMatch(index: candidate.index, score: score)
            if let current = best {
                let better = score > current.match.score
                    || (score == current.match.score && candidate.isPaymentCard && !current.isPaymentCard)
                if better { best = (match, candidate.isPaymentCard) }
            } else {
                best = (match, candidate.isPaymentCard)
            }
        }
        return best?.match
    }

    /// Lower-cased, diacritic-free, punctuation collapsed to single spaces.
    static func normalize(_ text: String) -> String {
        let folded = AmountTextParser.westernizeDigits(text)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let mapped = String(folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " })
        return mapped.split(separator: " ").joined(separator: " ")
    }

    /// Runs of 4+ ASCII digits (Arabic-Indic digits are converted first).
    static func digitRuns(in text: String) -> [String] {
        var runs: [String] = []
        var current = ""
        for character in AmountTextParser.westernizeDigits(text) {
            if character.isASCII && character.isNumber {
                current.append(character)
            } else {
                if current.count >= 4 { runs.append(current) }
                current = ""
            }
        }
        if current.count >= 4 { runs.append(current) }
        return runs
    }

    private static func textScore(_ input: String, candidate: CardCandidate) -> Int {
        let name = normalize(candidate.name)
        let aliases = candidate.aliases.map(normalize).filter { !$0.isEmpty }

        if !name.isEmpty && input == name { return 90 }
        if aliases.contains(input) { return 85 }
        if contains(name, input) { return 70 }
        if aliases.contains(where: { contains($0, input) }) { return 65 }

        let inputTokens = tokens(input)
        var bestOverlap = 0
        for text in [name] + aliases {
            let candidateTokens = tokens(text)
            let union = inputTokens.union(candidateTokens)
            guard !union.isEmpty else { continue }
            let shared = inputTokens.intersection(candidateTokens).count
            bestOverlap = max(bestOverlap, shared * 50 / union.count)
        }
        return bestOverlap
    }

    /// Either string contains the other (minimum 3 characters to avoid noise).
    private static func contains(_ a: String, _ b: String) -> Bool {
        guard a.count >= 3, b.count >= 3 else { return false }
        return a.contains(b) || b.contains(a)
    }

    private static func tokens(_ text: String) -> Set<String> {
        Set(text.split(separator: " ").map(String.init).filter { $0.count >= 2 && !stopWords.contains($0) })
    }
}
