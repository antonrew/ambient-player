import AVFoundation
import QuartzCore
import SwiftUI
import UIKit

/// Owns the microphone, the analyzer and the recognizer, and decides the automatic style.
final class AmbientEngine: ObservableObject {
    enum MicState: Equatable { case idle, denied, running, failed(String) }
    enum RecognitionState: Equatable { case off, listening, unavailable }

    @Published private(set) var micState: MicState = .idle
    @Published private(set) var recognition: RecognitionState = .listening
    @Published private(set) var song: RecognizedSong?
    @Published private(set) var artwork: UIImage?
    @Published private(set) var artworkPalette: Palette?
    @Published private(set) var autoStyle: VisualStyle = .drift
    @Published private(set) var bpm: Int = 0

    let analyzer = AudioAnalyzer()
    private let recognizer = SongRecognizer()
    private let audioEngine = AVAudioEngine()
    private var running = false
    private var wantsRunning = false
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?

    private var energy: Float = 0
    private var candidate: VisualStyle = .drift
    private var candidateSince: CFTimeInterval = 0
    private var lastStyleChange: CFTimeInterval = 0
    private var recognitionUnavailable = false

    var recognitionEnabled = true {
        didSet {
            recognizer.setEnabled(recognitionEnabled)
            recognition = !recognitionEnabled ? .off : (recognitionUnavailable ? .unavailable : .listening)
        }
    }

    init() {
        recognizer.onMatch = { [weak self] song in self?.handle(song) }
        recognizer.onUnavailable = { [weak self] _ in
            guard let self else { return }
            self.recognitionUnavailable = true
            if self.recognitionEnabled { self.recognition = .unavailable }
        }

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let self,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .ended { self.restart() }
        })
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: audioEngine, queue: .main) { [weak self] _ in
            self?.restart()
        })
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    // MARK: lifecycle

    func start() {
        wantsRunning = true
        startTimer()
        guard !running else { return }
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            startAudio()
        case .denied:
            micState = .denied
        default:
            session.requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if granted { self.startAudio() } else { self.micState = .denied }
                }
            }
        }
    }

    func stop() {
        wantsRunning = false
        timer?.invalidate()
        timer = nil
        guard running else { return }
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        running = false
    }

    private func restart() {
        guard wantsRunning else { return }
        if running {
            audioEngine.inputNode.removeTap(onBus: 0)
            audioEngine.stop()
            running = false
        }
        startAudio()
    }

    private func startAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            // mixWithOthers: never pause YouTube Music or whatever else is playing.
            // measurement: no voice processing, so music isn't filtered out as "noise".
            try session.setCategory(.playAndRecord, mode: .measurement,
                                    options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)

            let input = audioEngine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                throw NSError(domain: "Ambient", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "brak wejścia audio"])
            }
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, time in
                guard let self else { return }
                self.analyzer.process(buffer)
                self.recognizer.feed(buffer, at: time, silent: self.analyzer.isSilent)
            }
            audioEngine.prepare()
            try audioEngine.start()
            running = true
            micState = .running
        } catch {
            micState = .failed(error.localizedDescription)
        }
    }

    // MARK: songs and styles

    private func handle(_ new: RecognizedSong) {
        guard new.id != song?.id else { return }
        song = new
        artwork = nil
        artworkPalette = nil

        let style = VisualStyle.pick(genres: new.genres, bpm: analyzer.snapshot().bpm, energy: energy)
        setStyle(style, now: CACurrentMediaTime())

        guard let url = new.artworkURL else { return }
        let id = new.id
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = UIImage(data: data) else { return }
            let palette = Palette.from(image: image)
            DispatchQueue.main.async {
                guard let self, self.song?.id == id else { return }
                self.artwork = image
                self.artworkPalette = palette
            }
        }.resume()
    }

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    private func tick() {
        let a = analyzer.snapshot()
        let now = CACurrentMediaTime()
        if a.silentSince == nil { energy += (a.level - energy) * 0.15 }

        let newBPM = Int(a.bpm.rounded())
        if newBPM != bpm { bpm = newBPM }

        // Music stopped for a while: forget the last song.
        if let since = a.silentSince, now - since > 25, song != nil {
            song = nil
            artwork = nil
            artworkPalette = nil
        }

        // Auto style with hysteresis: a new choice must hold for 6 s,
        // and styles change at most every 20 s.
        let wanted = VisualStyle.pick(genres: song?.genres ?? [], bpm: a.bpm, energy: energy)
        if wanted != candidate { candidate = wanted; candidateSince = now }
        if wanted != autoStyle, now - candidateSince > 6, now - lastStyleChange > 20 {
            setStyle(wanted, now: now)
        }
    }

    private func setStyle(_ style: VisualStyle, now: CFTimeInterval) {
        candidate = style
        candidateSince = now
        lastStyleChange = now
        if autoStyle != style { autoStyle = style }
    }
}
