import Foundation
import FoundationModels

/// Puts the advice for a finding into a teacher's words with the model on the device. The measured sentence itself is never given
/// away: a small model turns "close by 3°" into something else with the same words. What it writes is checked, and the plain
/// advice is used when the model is missing, slow or careless.
public enum Coach {
    public static var isAvailable: Bool { SystemLanguageModel.default.isAvailable && SystemLanguageModel.default.supportsLocale(Locale(identifier: "en_US")) }

    /// Advice in other words, or nil to use the finding's own.
    @concurrent public static func advice(for f: Finding) async -> String? {
        guard isAvailable else { return nil }
        let session = LanguageModelSession(instructions: """
            You are a friendly drawing teacher. A pupil's drawing was measured. You get the result and the advice that belongs to it. \
            Reply with the advice only, in one or two short plain sentences that speak to the pupil as "you". \
            Keep its meaning and its steps. Do not repeat the result. Add no numbers, praise, scores or other advice.
            """)
        do {
            let r = try await session.respond(to: "Result: \(f.statement)\nAdvice: \(f.advice)", options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 110))
            let text = r.content.trimmingCharacters(in: .whitespacesAndNewlines)
            return isFaithful(text, to: f.advice) ? text : nil
        } catch { return nil }
    }

    /// Words that carry the advice.
    private static func core(_ s: String) -> Set<String> { Set(s.lowercased().split { !$0.isLetter }.filter { $0.count > 3 }.map { String($0.prefix(5)) }) }
    /// Words that would say something about the drawing that was not measured, or judge it.
    private static let telling: Set<String> = ["left", "right", "clockwise", "anticlockwise", "counterclockwise", "wide", "wider", "narrow", "narrower", "large", "larger", "small", "smaller", "higher", "lower", "lighter", "darker", "score", "perfect", "excellent", "great", "good", "grade", "points", "percent", "degrees", "result", "advice", "not", "never", "avoid"]

    static func isFaithful(_ text: String, to source: String) -> Bool {
        func words(_ s: String) -> Set<String> { Set(s.lowercased().split { !$0.isLetter }.map(String.init)) }
        guard text.count > 20, text.count < source.count * 8 / 5 + 40, !text.contains(where: \.isNumber), !text.contains("*"), !text.contains("\n") else { return false }
        let said = core(text), given = core(source)
        guard words(text).intersection(telling).isSubset(of: words(source)) else { return false }
        for w in ["not", "never", "only", "without"] where words(source).contains(w) && !words(text).contains(w) { return false }
        // Most of what was asked is still there, and little is new.
        let kept = said.intersection(given).count
        return Double(kept) >= Double(given.count) * 0.65 && Double(said.count - kept) <= Double(given.count) * 0.5 + 1
    }
}
