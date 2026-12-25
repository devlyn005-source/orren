import AVFoundation
import Speech

/// Turns speech into text and stops by itself after a short silence.
final class Listener: NSObject {
    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en_US"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silence: Timer?
    private var heard = ""
    private var began = Date()
    private var offline = true
    private var finish: ((Result<String, VoiceError>) -> Void)?

    struct VoiceError: Error { let message: String }
    private(set) var active = false

    func start(partial: @escaping (String) -> Void, finished: @escaping (Result<String, VoiceError>) -> Void) {
        guard !active else { return }
        active = true
        heard = ""
        finish = finished
        SFSpeechRecognizer.requestAuthorization { @Sendable status in
            AVCaptureDevice.requestAccess(for: .audio) { @Sendable mic in
                DispatchQueue.main.async {
                    guard self.active else { return }
                    guard status == .authorized, mic else {
                        self.end(.failure(VoiceError(message: "I cannot hear you, friend. I need the microphone and speech recognition. Turn them on for Orren in System Settings, under Privacy & Security.")))
                        return
                    }
                    self.begin(partial)
                }
            }
        }
    }

    private func begin(_ partial: @escaping (String) -> Void) {
        guard let recognizer, recognizer.isAvailable else {
            end(.failure(VoiceError(message: "My ears fail me: speech recognition isn't available right now. You can type instead.")))
            return
        }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true
        r.addsPunctuation = true
        r.requiresOnDeviceRecognition = offline && recognizer.supportsOnDeviceRecognition
        began = Date()
        request = r
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            end(.failure(VoiceError(message: "I can find no microphone on this Mac.")))
            return
        }
        node.removeTap(onBus: 0)
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in r.append(buffer) }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            end(.failure(VoiceError(message: "The microphone would not stir. Try again.")))
            return
        }
        wait(6)
        task = recognizer.recognitionTask(with: r) { @Sendable result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            DispatchQueue.main.async {
                guard self.active, self.request === r else { return }
                if let text, !text.isEmpty {
                    self.heard = text
                    partial(text)
                    self.wait(1.5)
                }
                if error != nil, self.heard.isEmpty, r.requiresOnDeviceRecognition, Date().timeIntervalSince(self.began) < 1 {
                    // This Mac has no offline speech model yet, so let Apple's service do it.
                    self.offline = false
                    self.quiet()
                    self.begin(partial)
                    return
                }
                if isFinal || error != nil { self.stop() }
            }
        }
    }

    private func wait(_ seconds: TimeInterval) {
        silence?.invalidate()
        silence = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in self.stop() }
    }

    func stop() { if active { end(.success(heard)) } }

    private func quiet() {
        silence?.invalidate()
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
    }

    private func end(_ result: Result<String, VoiceError>) {
        quiet()
        active = false
        let f = finish
        finish = nil
        f?(result)
    }
}
