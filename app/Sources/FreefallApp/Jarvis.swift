import AVFoundation
import FreefallClient
import FreefallCore
import Foundation
import Speech

// freefall-intel: a spoken assistant on top of Freefall.
//
// - `SpokenStatus` says short lines in Spanish while Freefall works
//   ("Estoy pensando", "Abriendo Chrome", "Listo"), with the Mac's own voice:
//   nothing goes anywhere.
// - `WakeWordListener` keeps the microphone open and waits for "Jarvis". What
//   follows it ("Jarvis, abre Chrome y pon una canción de The Weeknd") is sent
//   as a request the moment you stop talking. Apple's speech recognizer
//   writes the words while you speak, so no separate transcription step runs
//   afterwards. It recognizes on this Mac when macOS can for the language;
//   otherwise each phrase (only while someone speaks, at most 15 s) goes to
//   Apple's speech service, as macOS dictation does.

/// Short spoken lines in Spanish.
final class SpokenStatus: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private(set) var speaking = false { didSet { if speaking != oldValue { onSpeakingChanged(speaking) } } }
    /// Told when the Mac starts or stops speaking (the wake word listener pauses).
    var onSpeakingChanged: (Bool) -> Void = { _ in }
    var language = "es-ES"
    var enabled = true

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Says `text`, cutting off a line still being said.
    func say(_ text: String) {
        guard enabled, !text.isEmpty else { return }
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: language) ?? AVSpeechSynthesisVoice(language: "es-ES")
        u.rate = 0.53
        speaking = true
        synth.speak(u)
    }

    func stop() { synth.stopSpeaking(at: .immediate) }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { speaking = false }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { speaking = false }
}

/// What to say for a command line Freefall just ran.
enum StatusPhrase {
    static func forLine(_ line: String) -> String? {
        let l = line.trimmingCharacters(in: .whitespaces)
        if l.hasPrefix("open ") {
            var name = String(l.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("\""), name.hasSuffix("\""), name.count >= 2 { name = String(name.dropFirst().dropLast()) }
            let low = name.lowercased()
            if low.contains("youtube.com/watch") { return "Poniéndolo en YouTube" }
            if low.contains("youtube.com/results") { return "Buscando en YouTube" }
            if low.contains("google.com/search") { return "Buscando en Google" }
            if low.hasPrefix("http"), let host = URL(string: name)?.host {
                let site = host.replacingOccurrences(of: "www.", with: "").split(separator: ".").first.map(String.init) ?? host
                return "Abriendo \(site)"
            }
            return "Abriendo \(spanishAppName(name))"
        }
        if l.hasPrefix("type ") { return "Escribiendo" }
        return nil
    }

    static func spanishAppName(_ name: String) -> String {
        let names = ["System Settings": "Ajustes", "Calculator": "la calculadora", "Notes": "Notas",
                     "Calendar": "el calendario", "Mail": "el correo", "Messages": "Mensajes", "Photos": "Fotos",
                     "Music": "Música", "Google Chrome": "Chrome", "Reminders": "Recordatorios", "Maps": "Mapas"]
        return names[name] ?? name
    }

    static let thinking = "Estoy pensando"
    static let done = "Listo"
    static let failed = "No he podido hacerlo"
    static let listening = "Dime"
}

/// Listens for "Jarvis" and sends what follows as a request.
final class WakeWordListener {
    /// Called on the main queue with the request said after the wake word.
    var onRequest: (String) -> Void = { _ in }
    /// Called on the main queue when only "Jarvis" was heard.
    var onWake: () -> Void = {}
    /// Called on the main queue with a short note (permission missing, ...).
    var onProblem: (String) -> Void = { _ in }
    /// Set from the main queue: push to talk is held / the Mac is speaking.
    /// The listener takes no audio while either is set.
    var talkPaused: Bool {
        get { lock.withLock { _talkPaused } }
        set { lock.withLock { _talkPaused = newValue } }
    }
    var speechPaused: Bool {
        get { lock.withLock { _speechPaused } }
        set { lock.withLock { _speechPaused = newValue } }
    }
    private let lock = NSLock()
    private var _talkPaused = false
    private var _speechPaused = false
    private func paused() -> Bool { lock.withLock { _talkPaused || _speechPaused } }

    private(set) var running = false
    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let queue = DispatchQueue(label: "freefall.jarvis")

    // Audio state, on `queue`.
    private var preroll: [AVAudioPCMBuffer] = []
    private var noiseFloor: Float = 0.004
    private var inUtterance = false
    private var lastVoice: TimeInterval = 0
    private var utteranceStart: TimeInterval = 0
    private var latestText = ""
    private var awaitingUntil: TimeInterval = 0

    static let silenceToEnd: TimeInterval = 0.9
    static let maxUtterance: TimeInterval = 15
    static let followUpWindow: TimeInterval = 7

    func start(locale: Locale) {
        guard !running else { return }
        Task { @MainActor in
            guard await Self.authorize() else {
                self.onProblem("Jarvis necesita permiso de Reconocimiento de voz y Micrófono (Ajustes del Sistema > Privacidad y seguridad).")
                return
            }
            self.begin(locale: locale)
        }
    }

    static func authorize() async -> Bool {
        let speech: Bool
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speech = true
        case .notDetermined:
            speech = await withCheckedContinuation { c in
                SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
            }
        default: speech = false
        }
        guard speech else { return false }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    private func begin(locale: Locale) {
        guard let r = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "es-ES")) else {
            onProblem("Este Mac no reconoce voz en ese idioma.")
            return
        }
        recognizer = r
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            onProblem("No hay micrófono disponible para Jarvis.")
            return
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buf, _ in
            guard let self else { return }
            self.queue.async { self.handle(buf) }
        }
        do {
            engine.prepare()
            try engine.start()
            running = true
        } catch {
            input.removeTap(onBus: 0)
            onProblem("No se pudo abrir el micrófono para Jarvis.")
        }
    }

    func stop() {
        guard running else { return }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        queue.async { self.finishUtterance(send: false) }
    }

    // MARK: audio, on `queue`

    private static func level(_ buf: AVAudioPCMBuffer) -> Float {
        guard let ch = buf.floatChannelData?[0], buf.frameLength > 0 else { return 0 }
        var sum: Float = 0
        let n = Int(buf.frameLength)
        for i in 0..<n { sum += ch[i] * ch[i] }
        return (sum / Float(n)).squareRoot()
    }

    private func handle(_ buf: AVAudioPCMBuffer) {
        let now = ProcessInfo.processInfo.systemUptime
        if paused() {
            if inUtterance { finishUtterance(send: false) }
            preroll.removeAll()
            return
        }
        let lvl = Self.level(buf)
        let speech = lvl > max(noiseFloor * 3, 0.012)
        if !inUtterance {
            // Track the room's noise while nobody speaks.
            if !speech { noiseFloor = noiseFloor * 0.95 + lvl * 0.05 }
            preroll.append(buf)
            if preroll.count > 8 { preroll.removeFirst() }  // about 0.4 s at 44.1 kHz
            if speech { startUtterance(now: now) }
            return
        }
        request?.append(buf)
        if speech { lastVoice = now }
        if now - lastVoice > Self.silenceToEnd || now - utteranceStart > Self.maxUtterance {
            finishUtterance(send: true)
        }
    }

    private func startUtterance(now: TimeInterval) {
        guard let recognizer, recognizer.isAvailable else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.taskHint = .search
        req.contextualStrings = ["Jarvis", "YouTube", "Chrome", "Safari", "Spotify"]
        request = req
        latestText = ""
        inUtterance = true
        utteranceStart = now
        lastVoice = now
        preroll.forEach { req.append($0) }
        preroll.removeAll()
        task = recognizer.recognitionTask(with: req) { [weak self] result, _ in
            guard let self, let result else { return }
            let text = result.bestTranscription.formattedString
            self.queue.async { if self.request === req { self.latestText = text } }
        }
    }

    private func finishUtterance(send: Bool) {
        guard inUtterance else { return }
        inUtterance = false
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        let text = latestText
        latestText = ""
        guard send else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let command = Self.command(after: text) {
            if command.isEmpty {
                awaitingUntil = now + Self.followUpWindow
                DispatchQueue.main.async { self.onWake() }
            } else {
                awaitingUntil = 0
                DispatchQueue.main.async { self.onRequest(command) }
            }
        } else if now < awaitingUntil, !text.trimmingCharacters(in: .whitespaces).isEmpty {
            awaitingUntil = 0
            DispatchQueue.main.async { self.onRequest(text) }
        }
    }

    // MARK: the wake word

    static let wakeWords = ["jarvis", "yarvis", "jarbis", "yarbis", "harvis", "charvis", "llarvis", "jarvi", "javis"]

    /// The request after the wake word in `text` ("" when only the wake word
    /// was said), or nil when it was not said.
    static func command(after text: String) -> String? {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var best: Range<String.Index>?
        for w in wakeWords {
            var search = folded.startIndex..<folded.endIndex
            while let r = folded.range(of: w, options: [], range: search) {
                let before = r.lowerBound == folded.startIndex || !folded[folded.index(before: r.lowerBound)].isLetter
                let after = r.upperBound == folded.endIndex || !folded[r.upperBound].isLetter
                if before && after, best == nil || r.lowerBound < best!.lowerBound { best = r; break }
                search = r.upperBound..<folded.endIndex
            }
        }
        guard let r = best else { return nil }
        // The folded string has the same characters as `text` here, but keep
        // the original's accents: take the same offset in `text`.
        let offset = folded.distance(from: folded.startIndex, to: r.upperBound)
        guard offset <= text.count else { return "" }
        let rest = text[text.index(text.startIndex, offsetBy: offset)...]
        return rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!?¡¿").union(.whitespacesAndNewlines))
    }
}

// MARK: - AppState: wiring

extension AppState {
    func setUpJarvis() {
        spokenStatus.enabled = statusVoiceOn
        spokenStatus.language = jarvisLocale.identifier.replacingOccurrences(of: "_", with: "-")
        spokenStatus.onSpeakingChanged = { [weak self] on in self?.jarvis.speechPaused = on }
        jarvis.onRequest = { [weak self] text in self?.jarvisHeard(text) }
        jarvis.onWake = { [weak self] in
            guard let self else { return }
            self.overlay.model.set(state: .listening)
            self.spokenStatus.say(StatusPhrase.listening)
        }
        jarvis.onProblem = { [weak self] note in
            self?.jarvisNote = note
            self?.overlay.model.showError(note)
        }
        DispatchQueue.main.async { [weak self] in self?.applyJarvis() }
    }

    /// Spanish unless Settings > Voice names another language.
    var jarvisLocale: Locale {
        voiceLanguage.isEmpty ? Locale(identifier: "es-ES") : Locale(identifier: voiceLanguage)
    }

    func applyJarvis() {
        if jarvisOn && onboarded {
            jarvisNote = nil
            jarvis.start(locale: jarvisLocale)
        } else {
            jarvis.stop()
        }
    }

    func jarvisHeard(_ text: String) {
        overlay.model.transcript(text)
        spokenStatus.say("Vale")
        ask(text)
    }

    /// "Estoy pensando" when a request waits on the model, "No he podido
    /// hacerlo" when it stops, "Listo" when it ends without having said anything.
    func speakStatus(for t: TaskUpdated) {
        guard t.origin != "model" else { return }
        switch t.state {
        case "active":
            guard !spokenTaskIDs.contains(t.task_id) else { return }
            spokenTaskIDs.insert(t.task_id)
            thinkingWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.spokenStatus.say(StatusPhrase.thinking) }
            thinkingWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
        case "done":
            thinkingWork?.cancel()
            if spokenTaskIDs.remove(t.task_id) != nil, !saidLineForTask { spokenStatus.say(StatusPhrase.done) }
            saidLineForTask = false
        case "stopped":
            thinkingWork?.cancel()
            if spokenTaskIDs.remove(t.task_id) != nil { spokenStatus.say(StatusPhrase.failed) }
            saidLineForTask = false
        default:
            break
        }
    }

    func speakStatus(forLine line: String) {
        guard let phrase = StatusPhrase.forLine(line) else { return }
        thinkingWork?.cancel()
        saidLineForTask = true
        spokenStatus.say(phrase)
    }
}
