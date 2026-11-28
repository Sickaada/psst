import AVFoundation
import Speech
import AppKit

/// One short, on-device command session for a single visible, linked banner.
final class BannerVoice: ObservableObject {
    @Published private(set) var listeningBanner: UUID?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = UUID()
    private var tapped = false
    private var pending: DispatchWorkItem?
    private var expiry: DispatchWorkItem?
    private var requestingPermission = false
    var banner: UUID?
    var status: (String) -> Void = { _ in }

    func listen(to id: UUID, open: @escaping () -> Void) {
        stop()
        banner = id
        let token = generation
        let timeout = DispatchWorkItem { [weak self] in self?.stop() }
        expiry = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: timeout)
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined ||
            SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            guard !requestingPermission else { return }
            requestingPermission = true
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                func finish() {
                    DispatchQueue.main.async {
                        self.requestingPermission = false
                        if self.generation == token { self.start(token, open: open) }
                    }
                }
                if granted { SFSpeechRecognizer.requestAuthorization { _ in finish() } }
                else { finish() }
            }
        } else { start(token, open: open) }
    }

    private func start(_ token: UUID, open: @escaping () -> Void) {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              SFSpeechRecognizer.authorizationStatus() == .authorized else {
            status("Enable Microphone and Speech Recognition for Psst in System Settings."); stop(); return
        }
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            status("On-device English speech recognition is unavailable."); stop(); return
        }
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { stop(); return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .confirmation
        request.contextualStrings = ["open"]
        self.request = request
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        tapped = true
        do { try engine.start() } catch { status("Psst couldn’t start the microphone."); stop(); return }
        listeningBanner = banner
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.pending?.cancel()
                let words = result?.bestTranscription.segments.map { $0.substring.lowercased() }
                if words == ["open"] {
                    let command = DispatchWorkItem { [weak self] in
                        guard let self, self.generation == token else { return }
                        self.stop()
                        open()
                    }
                    self.pending = command
                    DispatchQueue.main.asyncAfter(deadline: .now() + (result?.isFinal == true ? 0 : 0.7), execute: command)
                } else if error != nil || result?.isFinal == true { self.stop() }
            }
        }
    }

    func stop() {
        generation = UUID()
        listeningBanner = nil
        banner = nil
        pending?.cancel(); pending = nil
        expiry?.cancel(); expiry = nil
        if engine.isRunning { engine.stop() }
        if tapped { engine.inputNode.removeTap(onBus: 0); tapped = false }
        request?.endAudio()
        task?.cancel()
        task = nil; request = nil
    }
}
