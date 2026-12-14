import SwiftUI

@main
struct KvantaApp: App {
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var phase
    @State private var splash = true

    var body: some Scene {
        WindowGroup {
            ZStack {
                HomeView()
                    .environmentObject(store)
                    .tint(.primary)
                    .scaleEffect(splash ? 0.96 : 1)
                    .animation(.spring(response: 0.5, dampingFraction: 0.85), value: splash)
                if splash { Splash { splash = false }.transition(.opacity).zIndex(1) }
            }
        }
        .onChange(of: phase) { _, p in
            if p == .active {
                HangWatch.shared.start()
                // let the app draw first, then catch up with the website
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Sync.shared.run(store) }
            } else { store.flush(); Backup.shared.run(); Sync.shared.run(store) }
        }
    }
}

extension View {
    /// Small monochrome capsule button style used across the app.
    func chip(_ on: Bool) -> some View {
        self.font(.subheadline.weight(.medium))
            .padding(.horizontal, 14).padding(.vertical, 7)
            .foregroundStyle(on ? Color.inkText : .primary)
            .background(on ? Color.ink : Color.primary.opacity(0.06), in: Capsule())
    }
}

enum Haptic {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    /// Firm click for undo/redo, so you feel each step (works with two-finger tap too).
    static func undo() { UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.85) }
    /// Shape snapped into place.
    static func snap() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func warn() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

/// The one accent colour (from the logo's quantum dot), used sparingly.
extension Color {
    /// Solid label colour (no vibrancy), so selected chips stay crisp on glass.
    static let ink = Color(uiColor: .label)
    static let inkText = Color(uiColor: .systemBackground)
}
extension Color { static let quanta = Color(red: 1.0, green: 0.42, blue: 0.21) }

// MARK: liquid glass

extension View {
    /// Liquid Glass on iOS 26+, frosted material before that. One layer only:
    /// don't stack another background under it.
    @ViewBuilder func glass<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26, *), !ProcessInfo.processInfo.isLowPowerModeEnabled {
            // (Low Power Mode: plain frosted material instead: the glass re-renders as the page moves under it)
            self.glassEffect(interactive ? Glass.regular.tint(tint).interactive() : Glass.regular.tint(tint), in: shape)
        } else {
            self.background(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.regularMaterial), in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.08)))
                .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
        }
    }
}

/// Notes any time the app stops responding for 2+ seconds, and what it was doing,
/// in Documents/hangs.txt (pulled off the iPad over the cable when something freezes).
// Main-thread stack capture: the watcher signals the frozen main thread, which
// records its own backtrace into this buffer (backtrace() only, no allocation).
private let hangBuf = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 96)
nonisolated(unsafe) private var hangDepth: Int32 = 0

final class HangWatch: @unchecked Sendable {
    static let shared = HangWatch()
    private let q = DispatchQueue(label: "kvanta.hangwatch", qos: .utility)
    private var started = false
    private var lastPong = Date()
    private let lock = NSLock()
    private var _doing = "idle"
    private var _paused = false
    private var mainThread: pthread_t?
    /// Set before slow work ("sync", "export", "reading page"…).
    var doing: String {
        get { lock.lock(); defer { lock.unlock() }; return _doing }
        set { lock.lock(); _doing = newValue; lock.unlock() }
    }
    private var paused: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _paused }
        set { lock.lock(); _paused = newValue; lock.unlock() }
    }

    func start() {
        guard !started else { return }
        started = true
        mainThread = pthread_self()
        signal(SIGUSR2) { _ in hangDepth = backtrace(hangBuf, 96) }
        pong = Date()
        let nc = NotificationCenter.default
        // time in the background is not a freeze
        nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [self] _ in paused = true }
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [self] _ in pong = Date(); paused = false }
        tick()
    }

    private var hangStart: Date?
    private var hangDoing = ""
    private var worst: TimeInterval = 0
    private var nextReport: TimeInterval = 2
    private var pong: Date { get { lock.lock(); defer { lock.unlock() }; return lastPong } set { lock.lock(); lastPong = newValue; lock.unlock() } }

    /// Every 0.5 s: ask the main thread to answer; if its last answer is 2+ s old, it's frozen.
    /// While frozen, writes the main thread's stack every few seconds (so it's saved even if the app is killed).
    private func tick() {
        q.asyncAfter(deadline: .now() + 0.5) { [self] in
            defer { tick() }
            if paused { hangStart = nil; worst = 0; nextReport = 2; return }
            DispatchQueue.main.async { self.pong = Date() }
            let age = Date().timeIntervalSince(pong)
            if age > 2 {
                if hangStart == nil { hangStart = Date().addingTimeInterval(-age); hangDoing = doing }
                worst = max(worst, age)
                if age >= nextReport && nextReport <= 30 {
                    nextReport = nextReport < 8 ? nextReport + 2 : nextReport * 2
                    log(String(format: "%@  FROZEN %.1fs so far while: %@\n%@\n", stamp(hangStart!), age, hangDoing, mainStack()))
                }
            } else if let start = hangStart {
                log(String(format: "%@  froze %.1fs while: %@ (recovered)\n", stamp(start), worst, hangDoing))
                hangStart = nil; worst = 0; nextReport = 2
            }
        }
    }

    private func stamp(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }

    private func mainStack() -> String {
        guard let t = mainThread else { return "" }
        hangDepth = 0
        pthread_kill(t, SIGUSR2)
        for _ in 0..<20 where hangDepth == 0 { usleep(10_000) }
        let n = hangDepth
        guard n > 0, let syms = backtrace_symbols(hangBuf, n) else { return "  (no stack)" }
        defer { free(syms) }
        return (0..<Int(n)).compactMap { syms[$0].map { "  " + String(cString: $0) } }.joined(separator: "\n")
    }

    private func log(_ line: String) {
        guard let doc = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let u = doc.appendingPathComponent("hangs.txt")
        if let h = try? FileHandle(forWritingTo: u) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.write(to: u, atomically: true, encoding: .utf8) }
    }
}
