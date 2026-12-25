#if LOCAL
import Foundation
import FoundationModels

/// The free edition. Apple's on-device model answers, so there is no account, no key, no cost and no internet.
/// It keeps the name and shape of the other editions' client, so the rest of the app doesn't need to know.
final class ClaudeClient {
    enum Event {
        case text(String)
        case done(String)
        case needsSignIn
        case failed(String)
    }

    /// A stand-in used only by the self test. It gets the question and how many messages came before it.
    static var testReply: ((String, Int) -> AsyncThrowingStream<String, Error>)?

    // The conversation, which stays on this Mac.
    private var history: [[String]] {
        get { UserDefaults.standard.array(forKey: "history") as? [[String]] ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "history") }
    }
    var sessionID: String? {
        get { history.isEmpty ? nil : "local" }
        set { if newValue == nil { history = [] } }
    }

    /// Why he can't talk right now, or nil if he can.
    static var trouble: String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.appleIntelligenceNotEnabled): return "Orren talks through Apple Intelligence, which is free. Turn it on in System Settings, under Apple Intelligence & Siri, then check again."
        case .unavailable(.modelNotReady): return "Apple Intelligence is still getting ready on this Mac. Leave it a while, then check again."
        case .unavailable: return "This Mac can't run Apple Intelligence, which Orren needs in order to talk. Everything else still works."
        }
    }
    static func locate() -> URL? { trouble == nil ? Bundle.main.bundleURL : nil }
    static func checkSignIn(_ reply: @escaping (Bool) -> Void) { DispatchQueue.main.async { reply(true) } }

    private var turn = 0          // answers from an earlier, stopped question are ignored
    private var work: Task<Void, Never>?

    /// The model holds about 4,000 tokens in all, so only the latest part of a long conversation is sent.
    static func recent(_ history: [[String]], room: Int = 6000) -> [[String]] {
        var left = room, out: [[String]] = []
        for m in history.reversed() {
            left -= m[1].count
            if left < 0 { break }
            out.insert(m, at: 0)
        }
        while let f = out.first, f[0] != "user" { out.removeFirst() }
        return out
    }

    private static func stream(_ prompt: String, after past: [[String]]) -> AsyncThrowingStream<String, Error> {
        if let testReply { return testReply(prompt, past.count) }
        var entries: [Transcript.Entry] = [.instructions(.init(segments: [.text(.init(content: Orren.persona))], toolDefinitions: []))]
        for m in past {
            let words = [Transcript.Segment.text(.init(content: m[1]))]
            entries.append(m[0] == "user" ? .prompt(.init(segments: words)) : .response(.init(assetIDs: [], segments: words)))
        }
        let session = LanguageModelSession(transcript: Transcript(entries: entries))
        return AsyncThrowingStream { out in
            let t = Task {
                do {
                    for try await s in session.streamResponse(to: prompt, options: GenerationOptions(temperature: 0.3, maximumResponseTokens: 900)) { out.yield(s.content) }
                    out.finish()
                } catch { out.finish(throwing: error) }
            }
            out.onTermination = { _ in t.cancel() }
        }
    }

    /// The model argument is for the other editions; there is only one mind here.
    func ask(_ prompt: String, model: String, handler: @escaping (Event) -> Void) {
        turn += 1
        let mine = turn, past = Self.recent(history)
        work = Task { [weak self] in
            func tell(_ e: Event) async { await MainActor.run { if self?.turn == mine { handler(e) } } }
            func answer(_ past: [[String]]) async throws -> String {
                var full = ""
                for try await whole in Self.stream(prompt, after: past) {
                    if whole.count > full.count, whole.hasPrefix(full) { await tell(.text(String(whole.dropFirst(full.count)))) }
                    full = whole
                }
                return full
            }
            do {
                var full: String
                do { full = try await answer(past) }
                catch LanguageModelSession.GenerationError.exceededContextWindowSize where !past.isEmpty { full = try await answer([]) }
                // The window shows plain text, so *stage directions* and **bold** lose their stars. Sums keep theirs.
                full = full.replacingOccurrences(of: #"(?<!\w)\*+([^\s*](?:[^*\n]*[^\s*])?)\*+(?!\w)"#, with: "$1", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
                if Task.isCancelled { return }
                guard !full.isEmpty else { await tell(.failed("I have no answer to that one. Try asking another way.")); return }
                let said = full
                await MainActor.run {
                    guard let self, self.turn == mine else { return }
                    self.history = Array((self.history + [["user", prompt], ["assistant", said]]).suffix(40))
                    handler(.done(said))
                }
            } catch { await tell(.failed(Self.explain(error))) }
        }
    }

    private static func explain(_ e: Error) -> String {
        guard let g = e as? LanguageModelSession.GenerationError else { return trouble ?? "Something went wrong. Ask me once more." }
        switch g {
        case .exceededContextWindowSize: return "That is more than I can hold in my head. Try something shorter."
        case .guardrailViolation, .refusal: return "I can't speak of that one. Try asking another way."
        case .unsupportedLanguageOrLocale: return "I don't know that tongue. Try another language."
        case .assetsUnavailable: return trouble ?? "Apple Intelligence isn't ready right now. Ask me again shortly."
        case .rateLimited, .concurrentRequests: return "I need a moment's rest. Ask me again shortly."
        default: return "Something went wrong. Ask me once more."
        }
    }

    func cancel() { turn += 1; work?.cancel(); work = nil }
    func stopSignIn() {}
}
#endif
