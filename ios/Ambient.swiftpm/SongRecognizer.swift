import AVFoundation
import QuartzCore
import ShazamKit

struct RecognizedSong: Equatable {
    let id: String
    let title: String
    let artist: String
    let genres: [String]
    let artworkURL: URL?
}

/// Streams microphone audio to ShazamKit. After a match it rests for a while,
/// then listens again so the next song is picked up.
///
/// ShazamKit only answers apps whose App ID has the ShazamKit App Service enabled
/// (a paid Apple Developer account). Without it every attempt fails with code 202;
/// we report that once and stop asking, and the visuals carry on from audio alone.
final class SongRecognizer: NSObject, SHSessionDelegate {
    var onMatch: ((RecognizedSong) -> Void)?
    var onUnavailable: ((String) -> Void)?

    private var session = SHSession()
    private let lock = NSLock()
    private var enabled = true
    private var unavailable = false
    private var pausedUntil: CFTimeInterval = 0
    private var needsNewSession = false

    override init() {
        super.init()
        session.delegate = self
    }

    func setEnabled(_ on: Bool) {
        lock.lock(); enabled = on; lock.unlock()
    }

    /// Called from the audio tap thread with every microphone buffer.
    func feed(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime, silent: Bool) {
        lock.lock()
        let active = enabled && !unavailable && !silent && CACurrentMediaTime() >= pausedUntil
        guard active else {
            // A gap in the stream: start a fresh session when we resume.
            needsNewSession = true
            lock.unlock()
            return
        }
        if needsNewSession {
            session = SHSession()
            session.delegate = self
            needsNewSession = false
        }
        let current = session
        lock.unlock()
        current.matchStreamingBuffer(buffer, at: time)
    }

    // MARK: SHSessionDelegate

    func session(_ session: SHSession, didFind match: SHMatch) {
        guard let item = match.mediaItems.first else { return }
        let title = item.title ?? "Nieznany utwór"
        let artist = item.artist ?? ""
        let song = RecognizedSong(
            id: item.shazamID ?? "\(title)|\(artist)",
            title: title,
            artist: artist,
            genres: item.genres,
            artworkURL: item.artworkURL
        )
        lock.lock()
        pausedUntil = CACurrentMediaTime() + 20
        needsNewSession = true
        lock.unlock()
        DispatchQueue.main.async { self.onMatch?(song) }
    }

    func session(_ session: SHSession, didNotFindMatchFor signature: SHSignature, error: Error?) {
        // No error = simply no match yet; keep listening.
        guard let error = error as NSError? else { return }
        let detail = (error.userInfo[NSDebugDescriptionErrorKey] as? String) ?? error.localizedDescription
        lock.lock()
        if error.code == 202 && detail.localizedCaseInsensitiveContains("app service") {
            unavailable = true
        } else {
            // Network trouble or similar: back off and retry.
            pausedUntil = CACurrentMediaTime() + 15
            needsNewSession = true
        }
        let isUnavailable = unavailable
        lock.unlock()
        if isUnavailable {
            DispatchQueue.main.async { self.onUnavailable?(detail) }
        }
    }
}
