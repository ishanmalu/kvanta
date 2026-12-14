import Foundation
import CryptoKit
import PencilKit
import UIKit
import Network

/// Syncs with the Kvanta website: pushes rendered pages (only changed ones),
/// pulls files sent from the web inbox, and keeps Focus to-dos in step.
@MainActor
final class Sync: ObservableObject {
    static let shared = Sync()

    /// Offline-first: everything is saved on the iPad; sync just catches up when a connection comes back.
    private let monitor = NWPathMonitor()
    private weak var lastStore: Store?
    private var wasOffline = false
    @Published var online = true
    func watchNetwork(_ store: Store) {
        lastStore = store
        guard monitor.pathUpdateHandler == nil else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self else { return }
                let up = path.status == .satisfied
                self.online = up
                if up && self.wasOffline, let s = self.lastStore { self.run(s) }   // back online → catch up
                self.wasOffline = !up
                if !up, self.loggedIn { self.status = "Offline · your notes are safe on this iPad and sync when you're back online" }
            }
        }
        monitor.start(queue: DispatchQueue(label: "kvanta.net"))
    }
    @Published var busy = false
    @Published var status: String? = nil
    @Published var lastSync: Date? = UserDefaults.standard.object(forKey: "lastSync") as? Date

    static let defaultServer = "https://kvanta.ishanmalu.dev"
    var server: String {
        get { UserDefaults.standard.string(forKey: "syncServer") ?? Self.defaultServer }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: CharacterSet(charactersIn: " /")), forKey: "syncServer") }
    }
    private let keyService = "dev.ishanmalu.kvanta.sync"
    var loggedIn: Bool { token != nil }

    /// pageID → uploaded hash, and notebookID → committed meta hash.
    private var pages: [String: String] { get { UserDefaults.standard.dictionary(forKey: "syncPages") as? [String: String] ?? [:] } set { UserDefaults.standard.set(newValue, forKey: "syncPages") } }
    private var metas: [String: String] { get { UserDefaults.standard.dictionary(forKey: "syncMetas") as? [String: String] ?? [:] } set { UserDefaults.standard.set(newValue, forKey: "syncMetas") } }

    // MARK: auth

    private var token: String? {
        get {
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keyService, kSecReturnData as String: true]
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
            return String(data: d, encoding: .utf8)
        }
        set {
            let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keyService]
            SecItemDelete(base as CFDictionary)
            guard let v = newValue else { return }
            var add = base; add[kSecValueData as String] = Data(v.utf8); add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    func login(password: String) async throws {
        let (data, code) = try await call("POST", "login", json: ["password": password, "app": true], auth: false)
        guard code == 200, let t = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["token"] as? String else {
            throw SyncError.msg(code == 401 ? "Wrong password" : "Server error \(code)")
        }
        token = t
        pages = [:]; metas = [:]
    }

    func logout() { token = nil; pages = [:]; metas = [:]; status = nil }

    enum SyncError: LocalizedError { case msg(String); var errorDescription: String? { if case .msg(let m) = self { return m }; return nil } }

    private func call(_ method: String, _ path: String, body: Data? = nil, json: Any? = nil, type: String? = nil, auth: Bool = true) async throws -> (Data, Int) {
        guard let url = URL(string: "\(server)/api/\(path)") else { throw SyncError.msg("Bad server address") }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = 60
        if auth { guard let token else { throw SyncError.msg("Not logged in") }; r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let json { r.httpBody = try JSONSerialization.data(withJSONObject: json); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let body { r.httpBody = body; r.setValue(type ?? "application/octet-stream", forHTTPHeaderField: "Content-Type") }
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 && auth { token = nil; throw SyncError.msg("Logged out. Log in again in Settings") }
        return (d, code)
    }

    // MARK: sync

    /// Full sync: inbox + todos pull, then push changed notebooks.
    func run(_ store: Store, quiet: Bool = true) {
        watchNetwork(store)
        guard loggedIn, !busy, online else { return }
        busy = true
        if !quiet { status = "Syncing…" }
        Task {
            do {
                let got = try await pullInbox(store)
                try await syncTodos(store)
                let pushed = try await push(store)
                lastSync = Date(); UserDefaults.standard.set(lastSync, forKey: "lastSync")
                status = [pushed > 0 ? "Uploaded \(pushed) page\(pushed == 1 ? "" : "s")" : nil, got > 0 ? "Received \(got) file\(got == 1 ? "" : "s")" : nil]
                    .compactMap { $0 }.joined(separator: " · ").nilIfEmpty ?? "Up to date"
                if got > 0 { Haptic.success() }
            } catch let e as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dataNotAllowed].contains(e.code) {
                wasOffline = true
                status = "Offline · your notes are safe on this iPad and sync when you're back online"
            } catch {
                status = error.localizedDescription
            }
            busy = false
        }
    }

    private func hash(_ d: Data) -> String { SHA256.hash(data: d).prefix(8).map { String(format: "%02x", $0) }.joined() }

    /// Page hashes already worked out this session, keyed by (file date + size + page JSON):
    /// unchanged pages are never decoded again.
    private var hashCache: [String: String] = [:]

    /// Fingerprint every page of a notebook OFF the main thread (decoding ink is slow;
    /// doing it for every page on the main thread is what froze the app on open/close).
    private func fingerprints(_ store: Store, _ nb: Notebook) async -> [String] {
        let inputs: [(key: String, url: URL, extra: Data)] = nb.pages.map { p in
            let url = store.dir(nb.id).appendingPathComponent("\(p.id).drawing")
            var extra = (try? JSONEncoder().encode(p)) ?? Data()
            extra.append(Data(nb.paper(for: p).rawValue.utf8))
            let a = try? FileManager.default.attributesOfItem(atPath: url.path)
            let stamp = "\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)-\(a?[.size] as? Int ?? 0)"
            return ("\(p.id)-\(stamp)-\(SHA256.hash(data: extra).prefix(6).map { String(format: "%02x", $0) }.joined())", url, extra)
        }
        let known = hashCache
        let out: [(String, String)] = await Task.detached(priority: .utility) {
            inputs.map { i in
                if let h = known[i.key] { return (i.key, h) }
                let ink = (try? Data(contentsOf: i.url)).flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
                var f = ink.dataRepresentation()
                f.append(i.extra)
                return (i.key, SHA256.hash(data: f).prefix(8).map { String(format: "%02x", $0) }.joined())
            }
        }.value
        for (k, h) in out { hashCache[k] = h }
        return out.map(\.1)
    }

    private func push(_ store: Store) async throws -> Int {
        HangWatch.shared.doing = "sync: uploading pages"
        defer { HangWatch.shared.doing = "idle" }
        store.flush()
        try? await Task.sleep(for: .milliseconds(200))      // let the flushed writes land on disk
        var uploaded = 0
        var pagesState = pages, metaState = metas
        for nb in store.notebooks {
            var pageInfo: [[String: Any]] = []
            let hashes = await fingerprints(store, nb)
            for (pi, p) in nb.pages.enumerated() where pi < hashes.count {
                let h = hashes[pi]
                if pagesState[p.id.uuidString] != h {
                    guard uploaded < 12 else { continue }      // the rest next time: keeps each sync short
                    await Task.yield()                          // let touches/drawing through between renders
                    let img = store.pageImage(nb, page: p, width: 1400)
                    guard let jpg = img.jpegData(compressionQuality: 0.78) else { continue }
                    let (_, code) = try await call("PUT", "page?nb=\(nb.id.uuidString)&page=\(p.id.uuidString)&hash=\(h)", body: jpg, type: "image/jpeg")
                    guard code == 200 else { throw SyncError.msg("Upload failed (\(code))") }
                    pagesState[p.id.uuidString] = h
                    uploaded += 1
                }
                let text = ((store.handwriting[nb.id]?[p.id.uuidString] ?? "") + " " + p.items.map(\.text).joined(separator: " ")).trimmingCharacters(in: .whitespaces)
                pageInfo.append(["id": p.id.uuidString, "hash": h, "aspect": p.aspect, "text": String(text.prefix(4000))])
            }
            let meta: [String: Any] = [
                "id": nb.id.uuidString, "title": nb.title, "folder": nb.folder, "subject": nb.subject.rawValue, "cover": nb.cover,
                "journal": nb.journal, "pinned": nb.pinned, "updated": ISO8601DateFormatter().string(from: nb.updated), "pages": pageInfo,
            ]
            let body = try JSONSerialization.data(withJSONObject: meta, options: .sortedKeys)
            let mh = hash(body)
            if metaState[nb.id.uuidString] != mh {
                let (_, code) = try await call("PUT", "notebooks?id=\(nb.id.uuidString)", body: body, type: "application/json")
                guard code == 200 else { throw SyncError.msg("Sync failed (\(code))") }
                metaState[nb.id.uuidString] = mh
            }
            pages = pagesState; metas = metaState     // save progress as we go
        }
        // notebooks deleted on this iPad (that we had synced) → delete on the web
        let local = Set(store.notebooks.map(\.id.uuidString))
        for id in metaState.keys where !local.contains(id) {
            _ = try await call("DELETE", "notebooks?id=\(id)")
            metaState[id] = nil
        }
        metas = metaState
        return uploaded
    }

    private func pullInbox(_ store: Store) async throws -> Int {
        let (d, code) = try await call("GET", "inbox")
        guard code == 200, let items = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["items"] as? [[String: Any]] else { return 0 }
        var n = 0
        for it in items {
            guard let id = it["id"] as? String, let name = it["name"] as? String, let type = it["type"] as? String else { continue }
            let (file, c) = try await call("GET", "inbox?id=\(id)")
            guard c == 200 else { continue }
            if type == "application/pdf" {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                try? file.write(to: tmp)
                if store.importPDF(from: tmp, folder: "Inbox") != nil { n += 1 }
                try? FileManager.default.removeItem(at: tmp)
            } else if let img = UIImage(data: file) {
                var inbox = store.notebooks.first { $0.title == "Inbox" && !$0.hasPDF } ?? store.create(title: "Inbox", folder: "Inbox", subject: .free, template: .blank)
                guard let f = store.addImage(img, nb: inbox) else { continue }
                var page = Page()
                page.items = [PageItem(kind: .text, text: name, x: 0.06, y: 0.03, width: 0.8), PageItem(kind: .image, imageFile: f, x: 0.06, y: 0.08, width: 0.88)]
                if inbox.pages.count == 1 && inbox.pages[0].items.isEmpty { inbox.pages = [page] } else { inbox.pages.append(page) }
                store.save(inbox)
                n += 1
            }
            _ = try await call("DELETE", "inbox?id=\(id)")
        }
        return n
    }

    private func syncTodos(_ store: Store) async throws {
        let (d, code) = try await call("GET", "todos")
        guard code == 200, let remote = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        let rUpdated = (remote["updated"] as? Double) ?? 0
        let lUpdated = store.todosUpdated
        if rUpdated > lUpdated, let items = remote["items"] as? [[String: Any]] {
            store.todos = items.compactMap { i in
                guard let t = i["text"] as? String else { return nil }
                return Todo(id: UUID(uuidString: i["id"] as? String ?? "") ?? UUID(), text: t, done: i["done"] as? Bool ?? false)
            }
            store.saveTodos(stamp: rUpdated)
        } else if lUpdated > rUpdated {
            let body: [String: Any] = ["updated": lUpdated, "items": store.todos.map { ["id": $0.id.uuidString, "text": $0.text, "done": $0.done] }]
            _ = try await call("PUT", "todos", json: body)
        }
    }
}

extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
