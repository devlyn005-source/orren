import AppKit
import SwiftUI

struct Line: Identifiable, Equatable {
    let id = UUID()
    let mine: Bool
    var text: String
}

/// Holds the conversation and joins up Claude, the microphone and Orren himself. He has no voice: replies are text.
final class Chat: ObservableObject {
    enum Account { case checking, missing, signedOut, signingIn, ready }

    @Published var account = Account.checking
    @Published var lines: [Line] = []
    @Published var draft = ""
    @Published var code = ""
    @Published var busy = false
    @Published var listening = false
    @Published var problem: String?

    let claude = ClaudeClient()
    private let listener = Listener()
    weak var body: CharacterView?

    init() {
        if let d = UserDefaults.standard.array(forKey: "lines") as? [[String]] { lines = d.compactMap { $0.count == 2 ? Line(mine: $0[0] == "me", text: $0[1]) : nil } }
    }

#if SHARED
    static let firstModel = "haiku"        // the cheapest, since people pay for their own use
#else
    static let firstModel = "sonnet"
#endif
    var model: String {
        get { UserDefaults.standard.string(forKey: "model") ?? Self.firstModel }
        set { UserDefaults.standard.set(newValue, forKey: "model") }
    }

    /// The last part of the conversation stays on this Mac until you start a new one.
    private func save() { UserDefaults.standard.set(lines.suffix(40).map { [$0.mine ? "me" : "him", $0.text] }, forKey: "lines") }

    /// What his face and head should be doing.
    private func settle() {
        body?.mood = listening ? .listening : unsaid != nil ? .talking : busy ? .thinking : .idle
    }

    // His lips move silently, a word at a time, while a reply appears.
    private var unsaid: [Int]?
    private var lips: Timer?

    private func mouth(_ text: String) {
        let words = text.split(whereSeparator: \.isWhitespace).map(\.count)
        guard !words.isEmpty else { return }
        unsaid = Array(((unsaid ?? []) + words).prefix(24))        // never mouths on for long after the text is there
        guard lips == nil else { return }
        body?.talking = true
        settle()
        lips = Timer.scheduledTimer(withTimeInterval: 0.19, repeats: true) { [weak self] _ in
            guard let self else { return }
            if let n = self.unsaid?.first { self.unsaid?.removeFirst(); self.body?.say(letters: n) } else if !self.busy { self.hush(); self.settle() }
        }
    }

    private func hush() {
        lips?.invalidate()
        lips = nil
        unsaid = nil
        body?.talking = false
    }

    func refresh() {
        guard ClaudeClient.locate() != nil else { account = .missing; return }
        if account == .signingIn { return }
        if account != .ready { account = .checking }
        ClaudeClient.checkSignIn { [weak self] ok in
            guard let self, self.account != .signingIn else { return }
            self.account = ok ? .ready : .signedOut
        }
    }

    // MARK: Talking

    func send(_ text: String? = nil) {
        let words = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, !busy, account == .ready else { return }
        if text == nil { draft = "" }
        problem = nil
        hush()
        lines.append(Line(mine: true, text: words))
        busy = true
        settle()
        var reply: Int?
        claude.ask(words, model: model) { [weak self] event in
            guard let self else { return }
            switch event {
            case .text(let t):
                if let i = reply { self.lines[i].text += t } else { self.lines.append(Line(mine: false, text: t)); reply = self.lines.count - 1 }
                self.mouth(t)
            case .done(let full):
                if let i = reply { self.lines[i].text = full } else { self.lines.append(Line(mine: false, text: full)) }
                if reply == nil { self.mouth(full) }
                self.finish()
            case .needsSignIn:
                self.lines.removeAll { $0.mine && $0.text == words && $0.id == self.lines.last?.id }
                self.draft = words
                self.finish()
                self.account = .signedOut
#if SHARED
                self.problem = "Anthropic no longer accepts that key. Paste a new one."
#endif
            case .failed(let why):
                self.finish()
                self.problem = why
                self.draft = words
            }
        }
    }

    private func finish() { busy = false; settle(); save() }

    func stop() {
        claude.cancel()
        hush()
        if busy { finish() } else { settle() }
    }

    func forget() {
        stop()
        lines = []
        problem = nil
        save()
        claude.sessionID = nil
    }

    func toggleMic() {
        if listening { listener.stop(); return }
        guard account == .ready, !busy else { return }
        hush()
        problem = nil
        listening = true
        settle()
        NSSound(named: "listen")?.play()
        let before = draft
        listener.start(partial: { [weak self] in self?.draft = $0 }) { [weak self] result in
            guard let self else { return }
            self.listening = false
            self.settle()
            switch result {
            case .success(let heard) where !heard.isEmpty:
                NSSound(named: "done")?.play()
                self.draft = ""
                self.send(heard)
            case .success: self.draft = before; self.problem = "I heard naught but the wind. Speak again, friend."
            case .failure(let e): self.draft = before; self.problem = e.message
            }
        }
    }

    // MARK: Signing in

#if SHARED
    func signIn() {
        let k = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        account = .signingIn
        problem = nil
        ClaudeClient.adopt(k) { [weak self] why in
            guard let self, self.account == .signingIn else { return }
            self.problem = why
            if why == nil { self.code = "" }
            self.account = why == nil ? .ready : .signedOut
        }
    }

    func removeKey() { stop(); ClaudeClient.key = nil; code = ""; problem = nil; account = .signedOut }
#elseif !LOCAL

    func signIn() {
        account = .signingIn
        problem = nil
        code = ""
        claude.signIn { [weak self] ok in
            guard let self, self.account == .signingIn else { return }
            self.account = ok ? .ready : .signedOut
            self.problem = ok ? nil : "The gate stayed shut: that sign-in didn't finish. Try again."
        }
    }

    func submitCode() {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return }
        claude.submitCode(c)
        code = ""
    }

    func cancelSignIn() { account = .signedOut; claude.stopSignIn() }
#endif
}

// MARK: - Window

final class ChatPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }

    /// Copy and paste have to work even when another app owns the menu bar.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, let k = e.charactersIgnoringModifiers {
            let map: [String: Selector] = ["v": #selector(NSText.paste(_:)), "c": #selector(NSText.copy(_:)), "x": #selector(NSText.cut(_:)), "a": #selector(NSText.selectAll(_:)), "z": Selector(("undo:"))]
            if let s = map[k], NSApp.sendAction(s, to: nil, from: self) { return true }
            if k == "w" { onEscape?(); return true }
        }
        return super.performKeyEquivalent(with: e)
    }
}

private enum Ink {
    static let ground = Color(red: 0.125, green: 0.122, blue: 0.145)
    static let raised = Color(red: 0.190, green: 0.187, blue: 0.220)
    static let line = Color(red: 0.330, green: 0.325, blue: 0.370)
    static let text = Color(red: 0.935, green: 0.930, blue: 0.920)
    static let quiet = Color(red: 0.690, green: 0.685, blue: 0.720)
    static let red = Color(red: 0.560, green: 0.170, blue: 0.205)
    static let amber = Color(red: 0.950, green: 0.690, blue: 0.300)
}

struct ChatView: View {
    @ObservedObject var chat: Chat
    var close: () -> Void
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text("Orren").font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.text)
                Spacer()
                icon("xmark", "Close") { close() }
            }
            .padding(.leading, 16).padding(.trailing, 8).padding(.top, 8)
            switch chat.account {
            case .ready: conversation
            case .checking: Spacer(); ProgressView().controlSize(.small); Spacer()
#if LOCAL
            case .missing, .signedOut, .signingIn: notice("My voice fails me", ClaudeClient.trouble ?? "Try again.", "Check Again") { chat.account = .checking; chat.refresh() }
#else
            case .missing: notice("The road ends here", "I can't find Claude. Orren talks through the Claude app. Open Claude on this Mac once, then check again.", "Check Again") { chat.refresh() }
#endif
#if SHARED
            case .signedOut: keyEntry
            case .signingIn: Spacer(); ProgressView().controlSize(.small); Text("Checking your key").font(.system(size: 13)).foregroundStyle(Ink.quiet).padding(.top, 8); Spacer()
#elseif !LOCAL
            case .signedOut: notice("Well met, traveller", "Sign in and we can talk. Orren answers using your own Claude account. Your browser will open so you can sign in. This also signs in Claude Code on this Mac.", "Sign In to Claude") { chat.signIn() }
            case .signingIn: signingIn
#endif
            }
        }
        .frame(width: 320, height: 380)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Ink.ground))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Ink.line, lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .tint(Ink.amber)
        .onAppear { typing = true }
        .onChange(of: chat.account) { _, now in if now == .ready { typing = true } }
    }

    private func icon(_ name: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: name).font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(Ink.quiet).help(label).accessibilityLabel(label)
    }

    private func problemText(_ t: String) -> some View {
        Text(t).font(.system(size: 12)).foregroundStyle(Ink.amber).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }

    private func notice(_ title: String, _ text: String, _ button: String, _ act: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer()
            Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(Ink.text)
            Text(text).font(.system(size: 13)).foregroundStyle(Ink.quiet).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            if let p = chat.problem { problemText(p) }
            wide(button, act)
            Spacer()
        }.padding(20)
    }

    private func wide(_ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(title).font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Ink.red)).foregroundStyle(.white)
        }.buttonStyle(.plain)
    }

#if SHARED
    private var keyEntry: some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer()
            Text("Well met, traveller").font(.system(size: 20, weight: .semibold)).foregroundStyle(Ink.text)
            Text("My company is free. To talk with me, paste your own Anthropic API key. Anthropic charges you for what you use.")
                .font(.system(size: 13)).foregroundStyle(Ink.quiet).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            SecureField("API key", text: $chat.code).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Ink.text).padding(9)
                .background(RoundedRectangle(cornerRadius: 9).fill(Ink.raised)).onSubmit { chat.signIn() }
            if let p = chat.problem { problemText(p) }
            wide("Save Key") { chat.signIn() }
            Link("Get a key from Anthropic", destination: URL(string: "https://platform.claude.com/settings/keys")!).font(.system(size: 13)).foregroundStyle(Ink.amber)
            Text("Kept in your Mac's keychain, sent only to Anthropic.").font(.system(size: 12)).foregroundStyle(Ink.quiet).fixedSize(horizontal: false, vertical: true)
            Spacer()
        }.padding(.horizontal, 20)
    }
#elseif !LOCAL
    private var signingIn: some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer()
            HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Finish in your browser").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.text) }
            Text("If Claude shows you a code, paste it here.").font(.system(size: 13)).foregroundStyle(Ink.quiet)
            HStack(spacing: 8) {
                SecureField("Code", text: $chat.code).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Ink.text).padding(9)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Ink.raised)).onSubmit { chat.submitCode() }
                Button("Submit") { chat.submitCode() }.disabled(chat.code.isEmpty)
            }
            Button("Cancel") { chat.cancelSignIn() }.buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Ink.quiet)
            Spacer()
        }.padding(20)
    }

#endif

    private var conversation: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if chat.lines.isEmpty {
                            Text("Well met, traveller. Type your words, or tap the microphone and speak. I am listening.").font(.system(size: 13)).foregroundStyle(Ink.quiet).padding(.top, 6)
                        }
                        ForEach(chat.lines) { l in
                            Text(l.text).font(.system(size: 13.5)).lineSpacing(2.5).textSelection(.enabled).foregroundStyle(Ink.text)
                                .padding(.horizontal, l.mine ? 11 : 0).padding(.vertical, l.mine ? 7 : 0)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(l.mine ? Ink.raised : .clear))
                                .frame(maxWidth: .infinity, alignment: l.mine ? .trailing : .leading)
                                .padding(.leading, l.mine ? 36 : 0)
                                .accessibilityLabel((l.mine ? "You: " : "Orren: ") + l.text)
                        }
                        if chat.busy, chat.lines.last?.mine ?? false {
                            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Pondering").font(.system(size: 13)).foregroundStyle(Ink.quiet) }
                        }
                        if let p = chat.problem { problemText(p) }
                        Color.clear.frame(height: 1).id("end")
                    }.padding(.horizontal, 16).padding(.vertical, 10)
                }
                .onChange(of: chat.lines) { _, _ in scroll.scrollTo("end", anchor: .bottom) }
                .onChange(of: chat.problem) { _, _ in scroll.scrollTo("end", anchor: .bottom) }
                .onAppear { scroll.scrollTo("end", anchor: .bottom) }
            }
            HStack(alignment: .bottom, spacing: 6) {
                Button { chat.toggleMic() } label: {
                    Image(systemName: chat.listening ? "waveform" : "mic.fill").font(.system(size: 14, weight: .semibold)).frame(width: 34, height: 34)
                        .background(Circle().fill(chat.listening ? Ink.red : Ink.raised)).foregroundStyle(chat.listening ? .white : Ink.text)
                }.buttonStyle(.plain).disabled(chat.busy).opacity(chat.busy ? 0.45 : 1).help(chat.listening ? "Stop listening" : "Talk to Orren").accessibilityLabel(chat.listening ? "Stop listening" : "Talk to Orren")
                TextField(chat.listening ? "Listening" : "Message Orren", text: $chat.draft, axis: .vertical).textFieldStyle(.plain).lineLimit(1...4)
                    .font(.system(size: 13.5)).foregroundStyle(Ink.text).focused($typing).padding(.horizontal, 11).padding(.vertical, 8.5)
                    .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Ink.raised)).onSubmit { chat.send() }
                Button { chat.busy ? chat.stop() : chat.send() } label: {
                    Image(systemName: chat.busy ? "stop.fill" : "arrow.up").font(.system(size: 13, weight: .bold)).frame(width: 34, height: 34)
                        .background(Circle().fill(chat.busy || !chat.draft.isEmpty ? Ink.red : Ink.raised)).foregroundStyle(chat.busy || !chat.draft.isEmpty ? .white : Ink.quiet)
                }.buttonStyle(.plain).disabled(!chat.busy && chat.draft.isEmpty).help(chat.busy ? "Stop" : "Send").accessibilityLabel(chat.busy ? "Stop" : "Send")
            }.padding(10)
        }
    }
}

/// Keeps the chat window beside him.
final class ChatWindow {
    let panel: ChatPanel
    let chat: Chat
    private weak var figure: NSWindow?

    init(chat: Chat, figure: NSWindow) {
        self.chat = chat
        self.figure = figure
        panel = ChatPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 380), styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.title = "Chat with Orren"
        panel.contentView = NSHostingView(rootView: ChatView(chat: chat) { [weak self] in self?.hide() })
        panel.onEscape = { [weak self] in self?.hide() }
    }

    var shown: Bool { panel.isVisible }
    func toggle() { shown ? hide() : show() }

    func show() {
        chat.refresh()
        chat.body?.ledge?.noticed()
        follow()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func hide() {
        if chat.listening { chat.toggleMic() }
        panel.orderOut(nil)
    }

    /// Beside his head, on whichever side has room.
    func follow() {
        guard let f = (figure as? DesktopWindow)?.figure ?? figure?.frame, let s = (figure?.screen ?? NSScreen.main)?.visibleFrame else { return }
        let size = panel.frame.size, inset = -4.0
        var x = f.minX + inset - size.width
        if x < s.minX + 8 { x = f.maxX - inset }
        if x + size.width > s.maxX - 8 { x = s.maxX - 8 - size.width }
        let y = min(max(f.maxY - size.height - f.height * 0.02, s.minY + 8), s.maxY - size.height - 8)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}
