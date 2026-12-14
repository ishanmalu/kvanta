import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Automatic backup of every notebook to a folder you choose once
/// (iCloud Drive, On My iPad, a USB drive…). Survives deleting the app.
@MainActor
final class Backup: ObservableObject {
    static let shared = Backup()
    @Published var folderName: String? = nil
    @Published var lastBackup: Date? = UserDefaults.standard.object(forKey: "lastBackup") as? Date
    @Published var status: String? = nil
    @Published var busy = false

    private var folderURL: URL? {
        guard let d = UserDefaults.standard.data(forKey: "backupBookmark") else { return nil }
        var stale = false
        let u = try? URL(resolvingBookmarkData: d, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale, let u, let fresh = try? u.bookmarkData() { UserDefaults.standard.set(fresh, forKey: "backupBookmark") }
        return u
    }

    init() { folderName = folderURL?.lastPathComponent }

    var enabled: Bool { folderURL != nil }

    func setFolder(_ url: URL) {
        let s = url.startAccessingSecurityScopedResource()
        defer { if s { url.stopAccessingSecurityScopedResource() } }
        if let d = try? url.bookmarkData() { UserDefaults.standard.set(d, forKey: "backupBookmark") }
        folderName = url.lastPathComponent
    }

    nonisolated static func today() -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func disable() { UserDefaults.standard.removeObject(forKey: "backupBookmark"); folderName = nil }

    private var local: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Notebooks") }

    /// Copies notebooks that changed since the last backup (cheap enough to run often).
    func run(force: Bool = false) {
        guard let folder = folderURL, !busy else { return }
        if !force, let l = lastBackup, Date().timeIntervalSince(l) < 20 { return }
        busy = true
        let last = force ? .distantPast : (lastBackup ?? .distantPast)
        let local = self.local
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            let s = folder.startAccessingSecurityScopedResource()
            defer { if s { folder.stopAccessingSecurityScopedResource() } }
            let dest = folder.appendingPathComponent("Kvanta Backup/Notebooks", isDirectory: true)
            var copied = 0
            var err: String? = nil
            do {
                try fm.createDirectory(at: dest, withIntermediateDirectories: true)
                let ids = try fm.contentsOfDirectory(atPath: local.path)
                for id in ids {
                    let src = local.appendingPathComponent(id)
                    let mod = (try? fm.attributesOfItem(atPath: src.appendingPathComponent("notebook.json").path)[.modificationDate] as? Date) ?? .distantFuture
                    let dst = dest.appendingPathComponent(id)
                    guard mod > last || !fm.fileExists(atPath: dst.path) else { continue }
                    let tmp = dest.appendingPathComponent(".\(id).tmp")
                    try? fm.removeItem(at: tmp)
                    try fm.copyItem(at: src, to: tmp)
                    // keep one dated copy per day as version history (newest 10 per notebook)
                    let hist = folder.appendingPathComponent("Kvanta Backup/History/\(id)", isDirectory: true)
                    let snap = hist.appendingPathComponent(Self.today())
                    if fm.fileExists(atPath: dst.path) && !fm.fileExists(atPath: snap.path) {
                        try? fm.createDirectory(at: hist, withIntermediateDirectories: true)
                        if (try? fm.moveItem(at: dst, to: snap)) == nil { try? fm.removeItem(at: dst) }
                        let old = ((try? fm.contentsOfDirectory(atPath: hist.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted(by: >)
                        for v in old.dropFirst(10) { try? fm.removeItem(at: hist.appendingPathComponent(v)) }
                    } else { try? fm.removeItem(at: dst) }
                    try fm.moveItem(at: tmp, to: dst)
                    copied += 1
                }
                // notebooks deleted in the app are kept, moved to "Deleted" (never destroyed)
                let trash = folder.appendingPathComponent("Kvanta Backup/Deleted", isDirectory: true)
                for id in (try? fm.contentsOfDirectory(atPath: dest.path)) ?? [] where !id.hasPrefix(".") && !ids.contains(id) {
                    try? fm.createDirectory(at: trash, withIntermediateDirectories: true)
                    try? fm.removeItem(at: trash.appendingPathComponent(id))
                    try? fm.moveItem(at: dest.appendingPathComponent(id), to: trash.appendingPathComponent(id))
                }
                if let todos = UserDefaults.standard.data(forKey: "todos") {
                    try? todos.write(to: folder.appendingPathComponent("Kvanta Backup/todos.json"))
                }
            } catch { err = error.localizedDescription }
            await MainActor.run {
                self.busy = false
                if let err { self.status = "Backup failed: \(err)" } else {
                    self.lastBackup = Date()
                    UserDefaults.standard.set(self.lastBackup, forKey: "lastBackup")
                    self.status = copied == 0 ? "Up to date" : "Backed up \(copied) notebook\(copied == 1 ? "" : "s")"
                }
            }
        }
    }

    /// Restores notebooks from a "Kvanta Backup" folder (adds missing, replaces older).
    func restore(from folder: URL, store: Store, includeDeleted: Bool = false) -> Int {
        let fm = FileManager.default
        let s = folder.startAccessingSecurityScopedResource()
        defer { if s { folder.stopAccessingSecurityScopedResource() } }
        var src = folder.appendingPathComponent("Kvanta Backup/Notebooks")
        if !fm.fileExists(atPath: src.path) { src = folder.appendingPathComponent("Notebooks") }
        if !fm.fileExists(atPath: src.path) { src = folder }
        var n = 0
        var sources = ((try? fm.contentsOfDirectory(atPath: src.path)) ?? []).map { src.appendingPathComponent($0) }
        if includeDeleted {
            let trash = folder.appendingPathComponent("Kvanta Backup/Deleted")
            sources += ((try? fm.contentsOfDirectory(atPath: trash.path)) ?? []).map { trash.appendingPathComponent($0) }
        }
        for from in sources where UUID(uuidString: from.lastPathComponent) != nil {
            let id = from.lastPathComponent
            let to = local.appendingPathComponent(id)
            let bm = (try? fm.attributesOfItem(atPath: from.appendingPathComponent("notebook.json").path)[.modificationDate] as? Date) ?? .distantPast
            let lm = (try? fm.attributesOfItem(atPath: to.appendingPathComponent("notebook.json").path)[.modificationDate] as? Date) ?? .distantPast
            guard bm > lm else { continue }
            try? fm.removeItem(at: to)
            if (try? fm.copyItem(at: from, to: to)) != nil { n += 1 }
        }
        if let d = try? Data(contentsOf: folder.appendingPathComponent("Kvanta Backup/todos.json")), store.todos.isEmpty,
           let t = try? JSONDecoder().decode([Todo].self, from: d) { store.todos = t; store.saveTodos() }
        store.load()
        return n
    }
}

/// App settings: backup + AI.
struct SettingsSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @ObservedObject private var backup = Backup.shared
    @State private var picking = false
    @State private var restoring = false
    @State private var restoreMsg: String? = nil
    @State private var restoreDeleted = false
    @ObservedObject private var sync = Sync.shared
    @State private var server = Sync.shared.server
    @State private var password = ""
    @State private var loggingIn = false
    @State private var key = AISettings.key ?? ""
    @State private var model = AISettings.model
    @State private var fallback = AISettings.fallback
    @State private var aiStatus: String? = nil
    @State private var testing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Server", text: $server).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    if sync.loggedIn {
                        LabeledContent("Last sync", value: sync.lastSync.map { $0.formatted(.relative(presentation: .named)) } ?? "Never")
                        Button { Sync.shared.server = server; sync.run(store, quiet: false) } label: {
                            HStack { Text("Sync now"); Spacer(); if sync.busy { ProgressView() } }
                        }
                        Button("Log out", role: .destructive) { sync.logout() }
                    } else {
                        SecureField("Website password", text: $password)
                        Button { loginSync() } label: { HStack { Text("Log in"); Spacer(); if loggingIn { ProgressView() } } }
                            .disabled(password.isEmpty)
                    }
                    if let s = sync.status { Text(s).font(.footnote).foregroundStyle(.secondary) }
                } header: { Text("Website sync") } footer: {
                    Text("See your notes at the website, send PDFs and images to this iPad, and edit Focus from anywhere. Only pages that changed are uploaded.")
                }
                Section {
                    if let name = backup.folderName {
                        LabeledContent("Folder", value: name)
                        LabeledContent("Last backup", value: backup.lastBackup.map { $0.formatted(.relative(presentation: .named)) } ?? "Never")
                        Button { backup.run(force: true) } label: {
                            HStack { Text("Back up now"); Spacer(); if backup.busy { ProgressView() } }
                        }
                        Button("Change folder") { picking = true }
                        Button("Turn off", role: .destructive) { backup.disable() }
                    } else {
                        Button { picking = true } label: { Label("Choose backup folder", systemImage: "externaldrive.badge.icloud") }
                    }
                    Button { restoreDeleted = false; restoring = true } label: { Label("Restore from backup…", systemImage: "arrow.counterclockwise") }
                    Button { restoreDeleted = true; restoring = true } label: { Label("Recover deleted notebooks…", systemImage: "trash.slash") }
                    if let s = backup.status ?? restoreMsg { Text(s).font(.footnote).foregroundStyle(.secondary) }
                } header: { Text("Backup") } footer: {
                    Text("Pick a folder in iCloud Drive and Kvanta copies changed notebooks there automatically (when you leave a notebook or the app). Your notes then survive deleting the app or an expired sideload. A dated copy per day (the last 10) is kept in Kvanta Backup › History, so you can go back to an older version.")
                }

                Section {
                    SecureField("sk-or-…", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Link("Get a key at openrouter.ai/keys", destination: URL(string: "https://openrouter.ai/keys")!)
                } header: { Text("OpenRouter API key") } footer: { Text("Stored in the iOS Keychain on this device only.") }
                Section {
                    TextField("Model", text: $model).textInputAutocapitalization(.never).autocorrectionDisabled().font(.callout.monospaced())
                    TextField("Fallback", text: $fallback).textInputAutocapitalization(.never).autocorrectionDisabled().font(.callout.monospaced())
                    Button("Reset to cheapest") { model = AISettings.defaultModel; fallback = AISettings.defaultFallback }
                    Button { testAI() } label: { HStack { Text("Test connection"); Spacer(); if testing { ProgressView() } } }
                    if let aiStatus { Text(aiStatus).font(.footnote).foregroundStyle(.secondary) }
                } header: { Text("AI models") } footer: {
                    Text("Default is free (rate-limited). If it's busy, OpenRouter falls back to the cheap model, about $0.0001 per solve. Convert to text never uses AI.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { saveAI(); dismiss() }.bold() }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { r in
                if case .success(let u) = r { backup.setFolder(u); backup.run(force: true); Haptic.success() }
            }
            .fileImporter(isPresented: $restoring, allowedContentTypes: [.folder]) { r in
                if case .success(let u) = r {
                    let n = backup.restore(from: u, store: store, includeDeleted: restoreDeleted)
                    restoreMsg = n == 0 ? "Nothing newer to restore" : "Restored \(n) notebook\(n == 1 ? "" : "s")"
                    Haptic.success()
                }
            }
        }
    }

    private func loginSync() {
        Sync.shared.server = server
        loggingIn = true
        Task {
            do { try await Sync.shared.login(password: password); password = ""; Haptic.success(); sync.run(store, quiet: false) }
            catch { sync.status = error.localizedDescription; Haptic.warn() }
            loggingIn = false
        }
    }

    private func saveAI() {
        AISettings.key = key
        AISettings.model = model.trimmingCharacters(in: .whitespaces)
        AISettings.fallback = fallback.trimmingCharacters(in: .whitespaces)
    }

    private func testAI() {
        saveAI(); testing = true; aiStatus = nil
        Task {
            do { let (a, m) = try await AIService.ask(mode: .solve, image: nil, text: "2 + 2"); aiStatus = "✓ \(m): " + a.prefix(60) }
            catch { aiStatus = error.localizedDescription }
            testing = false
        }
    }
}
