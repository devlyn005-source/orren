#if SHARED
import Foundation
import Security

/// The edition for other people. Each person uses their own Anthropic API key, kept in their Mac's
/// keychain and sent only to Anthropic. Anthropic doesn't allow shared apps to use a claude.ai login.
final class ClaudeClient {
    enum Event {
        case text(String)
        case done(String)
        case needsSignIn
        case failed(String)
    }

    /// Stand-ins used only by the self test.
    static var testSession: URLSession?
    static var testKey: String?
    private static var session: URLSession { testSession ?? .shared }

    private static let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Orren desktop companion", kSecAttrAccount as String: "Anthropic API key"]
    private static var cached: String?
    static var key: String? {
        get {
            if let testKey { return testKey }
            if let cached { return cached }
            var q = item, out: CFTypeRef?
            q[kSecReturnData as String] = true
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
            cached = String(decoding: d, as: UTF8.self)
            return cached
        }
        set {
            if testKey != nil { return }
            SecItemDelete(item as CFDictionary)
            cached = newValue
            guard let newValue else { return }
            var q = item
            q[kSecValueData as String] = Data(newValue.utf8)
            SecItemAdd(q as CFDictionary, nil)
        }
    }

    private static func request(_ path: String, key: String) -> URLRequest {
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/" + path)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        return r
    }

    // The conversation, which stays on this Mac.
    private var history: [[String]] {
        get { UserDefaults.standard.array(forKey: "history") as? [[String]] ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "history") }
    }
    var sessionID: String? {
        get { history.isEmpty ? nil : "local" }
        set { if newValue == nil { history = [] } }
    }

    static func locate() -> URL? { URL(string: "https://api.anthropic.com") }
    static func checkSignIn(_ reply: @escaping (Bool) -> Void) { DispatchQueue.main.async { reply(key != nil) } }

    /// Tries a key by listing models, which costs nothing, and keeps it only if it works. Replies with a problem, or nil.
    static func adopt(_ new: String, _ reply: @escaping (String?) -> Void) {
        guard new.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else { reply("That doesn't look like a key. Copy it again, with no spaces."); return }
        session.dataTask(with: request("models?limit=1", key: new)) { _, r, e in
            let code = (r as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async {
                if code == 200 { key = new; reply(nil) }
                else if code == 401 || code == 403 { reply("The gate stayed shut: Anthropic didn't accept that key. Check it and try again.") }
                else { reply(e != nil ? "I can't reach Anthropic. Check your internet connection." : "Anthropic is having trouble right now. Try again shortly.") }
            }
        }.resume()
    }

    private var turn = 0          // answers from an earlier, stopped question are ignored
    private var work: Task<Void, Never>?
    private struct Trouble: Error { let status: Int; let text: String }
    private static let models = ["haiku": "claude-haiku-5-5", "sonnet": "claude-sonnet-5-6", "opus": "claude-opus-5-6"]

    func ask(_ prompt: String, model: String, handler: @escaping (Event) -> Void) {
        guard let key = Self.key else { handler(.needsSignIn); return }
        turn += 1
        let mine = turn
        var recent = Array(history.suffix(40))
        while let f = recent.first, f[0] != "user" { recent.removeFirst() }
        let body: [String: Any] = ["model": Self.models[model] ?? "claude-haiku-5-5", "max_tokens": 4096, "stream": true, "system": Orren.persona, "output_config": ["effort": "low"],
                                   "messages": (recent + [["user", prompt]]).map { ["role": $0[0], "content": $0[1]] }]
        var r = Self.request("messages", key: key)
        r.httpMethod = "POST"
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let request = r
        work = Task { [weak self] in
            func tell(_ e: Event) async { await MainActor.run { if self?.turn == mine { handler(e) } } }
            var full = "", ended = false
            do {
                let (bytes, response) = try await Self.session.bytes(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status != 200 {
                    var raw = ""
                    for try await l in bytes.lines { raw += l }
                    throw Trouble(status: status, text: Self.message(raw))
                }
                for try await line in bytes.lines where line.hasPrefix("data:") {
                    guard let j = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else { continue }
                    switch j["type"] as? String {
                    case "content_block_delta":
                        if let d = j["delta"] as? [String: Any], d["type"] as? String == "text_delta", let t = d["text"] as? String { full += t; await tell(.text(t)) }
                    case "message_stop": ended = true
                    case "error": throw Trouble(status: 529, text: "")
                    default: break
                    }
                }
                guard ended else { throw Trouble(status: 0, text: "") }
                guard !full.isEmpty else { throw Trouble(status: -1, text: "") }
                let answer = full
                await MainActor.run {
                    guard let self, self.turn == mine else { return }
                    self.history = Array((self.history + [["user", prompt], ["assistant", answer]]).suffix(40))
                    handler(.done(answer))
                }
            } catch let t as Trouble {
                if t.status == 401 { await tell(.needsSignIn) } else { await tell(.failed(Self.explain(t))) }
            } catch {
                await tell(.failed("I can't reach Anthropic. Check your internet connection, then ask me again."))
            }
        }
    }

    private static func message(_ raw: String) -> String {
        let j = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]
        return (j?["error"] as? [String: Any])?["message"] as? String ?? ""
    }

    private static func explain(_ t: Trouble) -> String {
        if t.status == 402 || t.text.lowercased().contains("credit balance") { return "The purse is empty: your Anthropic account needs credit. Add some at platform.claude.com, then ask me again." }
        switch t.status {
        case 429: return "Your Anthropic account has reached a limit. Wait a little, then ask me again."
        case 500...: return "Anthropic is busy right now. Ask me again shortly."
        case -1: return "I have no answer to that one. Try asking another way."
        case 0: return "The answer was cut short. Ask me once more."
        default: return t.text.isEmpty ? "Something went wrong (\(t.status)). Ask me once more." : String(t.text.prefix(300))
        }
    }

    func cancel() { turn += 1; work?.cancel(); work = nil }
    func stopSignIn() {}
}
#endif
