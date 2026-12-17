import AVFoundation
import Speech

/// Listens to the default microphone and transcribes on this Mac with Apple's speech model. Nothing leaves the Mac,
/// and no audio is kept: finished utterances go to `onText`, the words still being recognized to `onPending`.
/// Transcribing while listening is what makes Quick Answer fast; 20 minutes of audio would take about 17 s to transcribe
/// after the fact on an M3 Pro.
///
/// The same audio also goes to Apple's dictation model, which shows words the moment they are said, as dictation
/// does. Its text is for the screen only (`onLive`): it covers what the speech model hasn't finished yet, and words
/// leave it as soon as the speech model's final line for them arrives. The transcript and Claude get only the speech
/// model's text.
@MainActor
final class Listener {
    var onText: ((String) -> Void)?
    var onPending: ((String) -> Void)?
    /// What was said and isn't in a finished line yet, as dictation writes it.
    var onLive: ((String) -> Void)?
    /// Progress and problems for the status line.
    var onStatus: ((String) -> Void)?

    private var analyzer: SpeechAnalyzer?
    private var session: AVCaptureSession?
    private var analysis: Task<Void, Never>?
    /// Audio time, in seconds, up to which the speech model has finished lines.
    private var finishedUntil = 0.0
    /// Audio time, in seconds, of the newest speech either model has heard: the middle of the newest word dictation
    /// wrote, or the end of the speech model's guess. Quick Answer waits until the finished lines reach it.
    private var heardUntil = 0.0
    /// Dictation's final phrases not yet covered by a finished line, and its guess at the current one.
    private var dictated: [DictationTranscriber.Result] = []
    private var dictating: DictationTranscriber.Result?

    func start(locale: Locale, languageName: String) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw Problem("Sprout may not use the microphone. Allow it in System Settings > Privacy & Security > Microphone.")
        }
        guard let microphone = AVCaptureDevice.default(.microphone, for: .audio, position: .unspecified) else {
            throw Problem("No microphone found.")
        }
        // Volatile results: the words of the current sentence are there before the recognizer is sure of them,
        // so Quick Answer never misses the question that was just asked.
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults],
                                            attributeOptions: [])
        // Dictation for the live text, with the time of each word, so words leave it once a finished line has them.
        // Without dictation for this language, the speech model's own guess is the live text.
        let dictation = await DictationTranscriber.supportedLocale(equivalentTo: locale).map {
            DictationTranscriber(locale: $0, contentHints: [], transcriptionOptions: [.punctuation],
                                 reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.audioTimeRange])
        }
        var modules: [any SpeechModule] = [transcriber]
        if let dictation { modules.append(dictation) }
        try await AssetInventory.reserve(locale: locale)
        if let download = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            onStatus?("Downloading the \(languageName) speech model …")
            try await download.downloadAndInstall()
        }
        let provider = try await CaptureInputSequenceProvider.providerWithSession(from: microphone, compatibleWith: modules)
        let analyzer = SpeechAnalyzer(modules: modules)
        let session = provider.captureSession
        let inputs = provider.analyzerInputs
        finishedUntil = 0
        heardUntil = 0
        dictated = []
        dictating = nil

        // Not cancelled on stop, so it also gets the results of the final pass.
        Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    self?.noteFinalized(until: result.resultsFinalizationTime.seconds)
                    if result.isFinal {
                        self?.onText?(text)
                        self?.finished(until: result.resultsFinalizationTime.seconds, hasDictation: dictation != nil)
                    } else {
                        self?.noteHeard(until: result.range.end.seconds)
                        self?.onPending?(text)
                        if dictation == nil { self?.show(text) }
                    }
                }
            } catch {
                self?.onStatus?("Speech recognition stopped: \(error.localizedDescription)")
            }
        }
        if let dictation {
            Task { [weak self] in
                // The live text only; if dictation stops, the transcript goes on.
                for try await result in dictation.results { self?.heard(dictation: result) }
            }
        }
        // Cancelling this task ends the analysis: analyzeSequence returns, then the rest is finalized.
        analysis = Task { [weak self] in
            do {
                if let end = try await analyzer.analyzeSequence(inputs) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            } catch {
                await analyzer.cancelAndFinishNow()
                if !(error is CancellationError) { self?.onStatus?("Speech recognition stopped: \(error.localizedDescription)") }
            }
        }
        self.analyzer = analyzer
        self.session = session
        // startRunning blocks until the microphone runs.
        await Task.detached { session.startRunning() }.value
    }

    private func finished(until time: Double, hasDictation: Bool) {
        noteFinalized(until: time)
        if hasDictation { showLive() } else { show("") }
    }

    private func noteFinalized(until time: Double) {
        if time.isFinite { finishedUntil = max(finishedUntil, time) }
    }

    private func noteHeard(until time: Double) {
        if time.isFinite { heardUntil = max(heardUntil, time) }
    }

    private func heard(dictation result: DictationTranscriber.Result) {
        if let word = result.text.runs.compactMap({ $0.audioTimeRange }).last {
            noteHeard(until: (word.start.seconds + word.end.seconds) / 2)
        }
        if result.isFinal {
            dictated.append(result)
            dictating = nil
        } else {
            dictating = result
        }
        showLive()
    }

    /// Dictation's words that come after the last finished line.
    private func showLive() {
        dictated.removeAll { $0.range.end.seconds <= finishedUntil }
        var live = ""
        for result in dictated + (dictating.map { [$0] } ?? []) {
            let timed = result.text.runs.contains { $0.audioTimeRange != nil }
            // Without times, the phrase stays until a finished line reaches its end.
            guard timed else {
                if result.range.end.seconds > finishedUntil { live += String(result.text.characters) + " " }
                continue
            }
            // A word stays while most of it comes after the finished lines; spaces and punctuation go with the word
            // before them.
            var keep = false
            for run in result.text.runs {
                if let range = run.audioTimeRange { keep = (range.start.seconds + range.end.seconds) / 2 > finishedUntil }
                if keep { live += String(result.text[run.range].characters) }
            }
            live += " "
        }
        show(live.split(whereSeparator: \.isWhitespace).joined(separator: " "))
    }

    /// Results that come in after Stop don't bring the live text back.
    private func show(_ live: String) {
        if analyzer != nil { onLive?(live) }
    }

    /// Makes the speech model commit to everything heard so far and waits until its finished lines reach the newest
    /// word either model heard, so an answer gets the latest words in the speech model's final form, even those only
    /// dictation had shown yet. False when they didn't arrive within `timeout`.
    func catchUp(timeout: Duration = .seconds(4)) async -> Bool {
        guard let analyzer else { return true }
        let target = heardUntil
        let deadline = ContinuousClock.now + timeout
        try? await analyzer.finalize(through: nil)
        while finishedUntil < target, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        return finishedUntil >= target
    }

    func stop() async {
        analysis?.cancel()
        await analysis?.value
        session?.stopRunning()
        analysis = nil
        analyzer = nil
        session = nil
        dictated = []
        dictating = nil
        onLive?("")
    }
}

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
