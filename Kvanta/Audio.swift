import AVFoundation
import PencilKit
import SwiftUI

/// Records lecture audio into the notebook folder. Strokes carry their own
/// creation date, so replay can show exactly what you wrote when.
@MainActor
final class AudioRecorder: ObservableObject {
    @Published var isRecording = false
    @Published var elapsed: TimeInterval = 0
    private var recorder: AVAudioRecorder?
    private var started = Date()
    private var file = ""
    private var timer: Timer?

    func start(in dir: URL) async -> Bool {
        let ok = await AVAudioApplication.requestRecordPermission()
        guard ok else { return false }
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try? s.setActive(true)
        file = "rec-\(UUID().uuidString).m4a"
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 22050, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48000]
        guard let r = try? AVAudioRecorder(url: dir.appendingPathComponent(file), settings: settings), r.record() else { return false }
        recorder = r
        started = Date()
        isRecording = true
        elapsed = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in if let self { self.elapsed = Date().timeIntervalSince(self.started) } }
        }
        return true
    }

    func stop() -> Recording? {
        guard let r = recorder else { return nil }
        let d = r.currentTime
        r.stop()
        timer?.invalidate()
        recorder = nil
        isRecording = false
        return Recording(file: file, start: started, duration: max(d, Date().timeIntervalSince(started)))
    }
}

@MainActor
final class AudioPlayer: ObservableObject {
    @Published var recording: Recording? = nil
    @Published var time: TimeInterval = 0
    @Published var isPlaying = false
    private var player: AVAudioPlayer?
    private var timer: Timer?

    /// The moment in "writing time" that playback has reached.
    var replayDate: Date? { recording.map { $0.start.addingTimeInterval(time) } }

    func load(_ r: Recording, dir: URL) {
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(contentsOf: dir.appendingPathComponent(r.file))
        player?.prepareToPlay()
        recording = r
        time = 0
        play()
    }

    func play() {
        player?.play(); isPlaying = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let p = self.player else { return }
                self.time = p.currentTime
                if !p.isPlaying { self.isPlaying = false }
            }
        }
    }

    func pause() { player?.pause(); isPlaying = false }
    func toggle() { isPlaying ? pause() : play() }
    func seek(_ t: TimeInterval) { player?.currentTime = max(0, t); time = max(0, t) }
    func stop() { player?.stop(); player = nil; timer?.invalidate(); isPlaying = false; recording = nil; time = 0 }
}

/// Ink as it looked at `date`: strokes written later are shown faint.
struct ReplayInk: View {
    let drawing: PKDrawing
    let date: Date
    let size: CGSize
    let fit: CGFloat

    var body: some View {
        let past = PKDrawing(strokes: drawing.strokes.filter { $0.path.creationDate <= date })
        let future = PKDrawing(strokes: drawing.strokes.filter { $0.path.creationDate > date })
        let rect = CGRect(origin: .zero, size: size)
        ZStack {
            Image(uiImage: lightImage(future, rect)).resizable().opacity(0.14)
            Image(uiImage: lightImage(past, rect)).resizable()
        }
        .frame(width: size.width * fit, height: size.height * fit)
        .allowsHitTesting(false)
    }

    private func lightImage(_ d: PKDrawing, _ r: CGRect) -> UIImage {
        var img = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent { img = d.image(from: r, scale: max(1, fit * 2)) }
        return img
    }
}

struct PlaybackBar: View {
    @ObservedObject var player: AudioPlayer
    var body: some View {
        if let r = player.recording {
            HStack(spacing: 12) {
                Button { player.toggle(); Haptic.select() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 17)).frame(width: 36, height: 36)
                }.buttonStyle(.plain)
                Text(fmt(player.time)).font(.caption.monospacedDigit())
                Slider(value: Binding(get: { player.time }, set: { player.seek($0) }), in: 0...max(r.duration, 1))
                    .tint(.primary).frame(minWidth: 120)
                Text(fmt(r.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button { player.stop() } label: { Image(systemName: "xmark").frame(width: 30, height: 30) }.buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .glass(Capsule())
            .frame(maxWidth: 520)
        }
    }
}

func fmt(_ t: TimeInterval) -> String {
    let s = Int(t.rounded()); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
