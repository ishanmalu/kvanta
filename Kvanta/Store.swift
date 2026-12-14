import Foundation
import PencilKit
import PDFKit
import UIKit
import Vision
import SwiftUI

/// All notes live on-device as plain files:
/// Documents/Notebooks/<id>/notebook.json, <pageID>.drawing, source.pdf, img-<uuid>.jpg
@MainActor
final class Store: ObservableObject {
    @Published var notebooks: [Notebook] = []
    @Published var customFormulas: [String] = []
    /// Recognised handwriting per notebook → page, used by search.
    @Published var handwriting: [UUID: [String: String]] = [:]
    @Published var todos: [Todo] = []
    private var ocrPending: [UUID: DispatchWorkItem] = [:]

    private let root: URL
    private var pending: [UUID: DispatchWorkItem] = [:]
    private var pdfCache: [UUID: PDFDocument] = [:]
    private let imageCache = NSCache<NSString, UIImage>()
    private let enc: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
    private let dec: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = docs.appendingPathComponent("Notebooks", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        load()
        loadOCR()
        if let d = UserDefaults.standard.data(forKey: "todos"), let t = try? JSONDecoder().decode([Todo].self, from: d) { todos = t }
        customFormulas = (UserDefaults.standard.array(forKey: "customFormulas") as? [String]) ?? []
    }

    // MARK: notebooks

    func dir(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    func load() {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        notebooks = ids.compactMap { name in
            guard let data = try? Data(contentsOf: root.appendingPathComponent(name).appendingPathComponent("notebook.json")) else { return nil }
            return try? dec.decode(Notebook.self, from: data)
        }.sorted { $0.updated > $1.updated }
    }

    /// Every folder path ("Uni/Physics" is a folder inside "Uni"), including empty ones you made.
    var folders: [String] {
        var all = Set(extraFolders)
        for f in notebooks.map(\.folder) where !f.isEmpty {
            var parts = f.split(separator: "/").map(String.init)
            while !parts.isEmpty { all.insert(parts.joined(separator: "/")); parts.removeLast() }
        }
        return all.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    /// Folders inside `parent` ("" = top level), one level down.
    func subfolders(of parent: String) -> [String] {
        folders.filter { f in
            parent.isEmpty ? !f.contains("/") : (f.hasPrefix(parent + "/") && !f.dropFirst(parent.count + 1).contains("/"))
        }
    }
    @Published var extraFolders: [String] = UserDefaults.standard.stringArray(forKey: "folders.extra") ?? []
    private func saveExtra() { UserDefaults.standard.set(extraFolders, forKey: "folders.extra") }
    static func cleanFolder(_ s: String) -> String {
        s.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "/")
    }
    func makeFolder(_ path: String) {
        let p = Self.cleanFolder(path)
        guard !p.isEmpty, !folders.contains(p) else { return }
        extraFolders.append(p); saveExtra()
    }
    /// Renames a folder and everything inside it (also works as "move folder").
    func renameFolder(_ old: String, to new: String) {
        let n = Self.cleanFolder(new)
        guard !n.isEmpty, n != old, !n.hasPrefix(old + "/") else { return }
        func moved(_ f: String) -> String? { f == old ? n : f.hasPrefix(old + "/") ? n + f.dropFirst(old.count) : nil }
        for nb in notebooks { if let f = moved(nb.folder) { var x = nb; x.folder = f; save(x) } }
        extraFolders = extraFolders.map { moved($0) ?? $0 }; saveExtra()
    }
    /// Deletes a folder; what was in it moves up one level (nothing is deleted).
    func deleteFolder(_ f: String) {
        let parent = f.split(separator: "/").dropLast().joined(separator: "/")
        func up(_ g: String) -> String { g == f ? parent : Self.cleanFolder(parent + "/" + g.dropFirst(f.count + 1)) }
        for nb in notebooks where nb.folder == f || nb.folder.hasPrefix(f + "/") { var x = nb; x.folder = up(nb.folder); save(x) }
        extraFolders = extraFolders.filter { $0 != f }.map { $0.hasPrefix(f + "/") ? up($0) : $0 }; saveExtra()
    }
    var tags: [String] {
        Array(Set(notebooks.flatMap(\.tags))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func save(_ nb: Notebook) {
        var nb = nb
        nb.updated = Date()
        try? FileManager.default.createDirectory(at: dir(nb.id), withIntermediateDirectories: true)
        if let data = try? enc.encode(nb) {
            try? data.write(to: dir(nb.id).appendingPathComponent("notebook.json"), options: .atomic)
        }
        if let i = notebooks.firstIndex(where: { $0.id == nb.id }) { notebooks[i] = nb } else { notebooks.insert(nb, at: 0) }
    }

    @discardableResult
    func create(title: String, folder: String, subject: Subject, template: PaperTemplate) -> Notebook {
        let nb = Notebook(title: title.isEmpty ? "Untitled" : title, folder: folder, subject: subject, template: template)
        save(nb)
        return nb
    }

    func delete(_ nb: Notebook) {
        try? FileManager.default.removeItem(at: dir(nb.id))
        notebooks.removeAll { $0.id == nb.id }
        pdfCache[nb.id] = nil
    }

    func duplicate(_ nb: Notebook) {
        var copy = nb
        copy.id = UUID()
        copy.title = nb.title + " copy"
        try? FileManager.default.copyItem(at: dir(nb.id), to: dir(copy.id))
        save(copy)
    }

    // MARK: PDF

    func importPDF(from url: URL, folder: String) -> Notebook? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else { return nil }
        var nb = Notebook(title: url.deletingPathExtension().lastPathComponent, folder: folder, template: .blank)
        nb.hasPDF = true
        nb.pages = (0..<doc.pageCount).map { i in
            let b = doc.page(at: i)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 1, height: 1.414)
            return Page(pdfIndex: i, aspect: Double(b.height / max(b.width, 1)))
        }
        try? FileManager.default.createDirectory(at: dir(nb.id), withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: url, to: dir(nb.id).appendingPathComponent("source.pdf"))
        save(nb)
        return nb
    }

    func pdf(_ nb: Notebook) -> PDFDocument? {
        if let d = pdfCache[nb.id] { return d }
        let d = PDFDocument(url: dir(nb.id).appendingPathComponent("source.pdf"))
        pdfCache[nb.id] = d
        return d
    }

    func pdfImage(_ nb: Notebook, index: Int) -> UIImage? {
        let key = "\(nb.id)-pdf-\(index)" as NSString
        if let img = imageCache.object(forKey: key) { return img }
        guard let page = pdf(nb)?.page(at: index) else { return nil }
        let b = page.bounds(for: .mediaBox)
        let w: CGFloat = 1400
        let img = page.thumbnail(of: CGSize(width: w, height: w * b.height / max(b.width, 1)), for: .mediaBox)
        imageCache.setObject(img, forKey: key)
        return img
    }

    // MARK: drawings

    func drawing(_ nb: Notebook, page: Page) -> PKDrawing {
        let url = dir(nb.id).appendingPathComponent("\(page.id).drawing")
        guard let data = try? Data(contentsOf: url) else { return PKDrawing() }
        return (try? PKDrawing(data: data)) ?? PKDrawing()
    }

    /// Debounced per page so fast strokes never stall the pencil.
    func saveDrawing(_ drawing: PKDrawing, nb: Notebook, page: Page) {
        pending[page.id]?.cancel()
        let url = dir(nb.id).appendingPathComponent("\(page.id).drawing")
        let pid = page.id
        let work = DispatchWorkItem { [weak self] in
            self?.pending[pid] = nil   // done: don't rewrite it again on every flush
            let data = drawing.dataRepresentation()
            DispatchQueue.global(qos: .utility).async { try? data.write(to: url, options: .atomic) }
        }
        pending[page.id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        invalidate(nb, page: page)
        // The sum/spell reader already reads the page and hands its text to search;
        // only run a separate (slow, full-page) OCR when both of those are switched off.
        let d = UserDefaults.standard
        let readerOn = (d.object(forKey: "spell.on") as? Bool ?? true) || (d.object(forKey: "math.on") as? Bool ?? true)
        if !readerOn { scheduleOCR(drawing, nb: nb, page: page) }
    }

    func flush() { pending.values.forEach { $0.perform() }; pending.removeAll() }

    func deletePageFiles(_ nb: Notebook, page: Page) {
        try? FileManager.default.removeItem(at: dir(nb.id).appendingPathComponent("\(page.id).drawing"))
    }

    func thumbnail(_ nb: Notebook) -> UIImage? {
        let key = "\(nb.id)-thumb" as NSString
        if let img = imageCache.object(forKey: key) { return img }
        guard let page = nb.pages.first else { return nil }
        let img = nb.isBoard ? boardImage(nb, width: 240) : pageImage(nb, page: page, width: 240)
        imageCache.setObject(img, forKey: key)
        return img
    }

    /// Whiteboard preview: everything drawn, fitted into a 4:3 card.
    func boardImage(_ nb: Notebook, width: CGFloat) -> UIImage {
        let size = CGSize(width: width, height: width * 0.75)
        guard let page = nb.pages.first else { return UIImage() }
        let d = drawing(nb, page: page)
        let r = d.bounds.isNull || d.bounds.isEmpty ? CGRect(x: 0, y: 0, width: 400, height: 300) : d.bounds.insetBy(dx: -40, dy: -40)
        let scale = min(size.width / r.width, size.height / r.height)
        var ink = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent { ink = d.image(from: r, scale: scale * UIScreen.main.scale) }
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.white.setFill(); UIRectFill(CGRect(origin: .zero, size: size))
            let w = r.width * scale, h = r.height * scale
            ink.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
        }
    }

    func pageThumbnail(_ nb: Notebook, page: Page) -> UIImage {
        let key = "\(nb.id)-pt-\(page.id)" as NSString
        if let img = imageCache.object(forKey: key) { return img }
        let img = pageImage(nb, page: page, width: 200)
        imageCache.setObject(img, forKey: key)
        return img
    }

    func invalidate(_ nb: Notebook, page: Page? = nil) {
        imageCache.removeObject(forKey: "\(nb.id)-thumb" as NSString)
        if let page { imageCache.removeObject(forKey: "\(nb.id)-pt-\(page.id)" as NSString) }
    }

    /// Renders a full page (paper, PDF, items, ink) at the given pixel width.
    func pageImage(_ nb: Notebook, page: Page, width: CGFloat, ink overrideInk: PKDrawing? = nil, paper: Bool = true) -> UIImage {
        if nb.isBoard { return boardImage(nb, width: width) }   // whiteboards have no page edges
        let size = CGSize(width: pageWidth, height: page.height)
        let ink = overrideInk ?? drawing(nb, page: page)
        let bg = page.pdfIndex.flatMap { pdfImage(nb, index: $0) }
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let r = UIGraphicsImageRenderer(size: CGSize(width: width, height: width * page.aspect), format: fmt)
        let paperImg: UIImage? = (paper && bg == nil && nb.paper(for: page) != .blank)
            ? ImageRenderer(content: PaperView(template: nb.paper(for: page), fit: 1, date: page.date).frame(width: pageWidth, height: page.height).environment(\.colorScheme, .light)).uiImage
            : nil
        return r.image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: r.format.bounds.size))
            let s = width / pageWidth
            ctx.cgContext.scaleBy(x: s, y: s)
            bg?.draw(in: CGRect(origin: .zero, size: size))
            paperImg?.draw(in: CGRect(origin: .zero, size: size))
            for item in page.items {
                let origin = CGPoint(x: item.x * pageWidth, y: item.y * size.height)
                switch item.kind {
                case .image:
                    if let f = item.imageFile, let im = image(nb, file: f) {
                        let w = item.width * pageWidth
                        im.draw(in: CGRect(x: origin.x, y: origin.y, width: w, height: w * im.size.height / max(im.size.width, 1)))
                    }
                case .graph:
                    let w = item.width * pageWidth
                    let gv = GraphView(functions: item.text.split(separator: "\n").map(String.init), xMin: item.xMin, xMax: item.xMax, yMin: item.yMin, yMax: item.yMax)
                        .frame(width: w, height: w * 0.75)
                    let rr = ImageRenderer(content: gv); rr.scale = 2
                    rr.uiImage?.draw(in: CGRect(x: origin.x, y: origin.y, width: w, height: w * 0.75))
                case .cover:
                    // exports show the hidden block as a grey box
                    UIColor(white: 0.82, alpha: 1).setFill()
                    UIBezierPath(roundedRect: CGRect(x: origin.x, y: origin.y, width: item.width * pageWidth, height: item.height * size.height), cornerRadius: 8).fill()
                case .link:
                    ("↗ " + (item.text.split(separator: "|").last.map(String.init) ?? "Link") as NSString)
                        .draw(at: CGPoint(x: origin.x + 6, y: origin.y + 6), withAttributes: [.font: UIFont.systemFont(ofSize: 16, weight: .semibold), .foregroundColor: UIColor.systemBlue])
                case .sticky: break
                case .formula, .text:
                    let font: UIFont = item.kind == .formula
                        ? UIFont(descriptor: UIFont.systemFont(ofSize: 26 * item.scale).fontDescriptor.withDesign(.serif)!, size: 26 * item.scale)
                        : .systemFont(ofSize: 18 * item.scale)
                    let tw = item.kind == .text ? item.width * pageWidth : pageWidth * (1 - item.x)
                    (item.text as NSString).draw(in: CGRect(x: origin.x + 6, y: origin.y + 6, width: tw, height: size.height),
                                                 withAttributes: [.font: font, .foregroundColor: UIColor.black])
                }
            }
            // light trait: in dark mode PencilKit would render black ink as white (invisible on paper)
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                ink.image(from: CGRect(origin: .zero, size: size), scale: max(1, s * 2)).draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }

    // MARK: export

    func exportPDF(_ nb: Notebook) -> URL? { exportPDF(nb, pages: nb.pages) }

    /// PDF of some pages. Pages are drawn sharp (3×) and stored as JPEG so a long notebook stays small enough for WhatsApp/mail.
    func exportPDF(_ nb: Notebook, pages: [Page], paper: Bool = true, suffix: String = "") -> URL? {
        flush()
        let url = exportFolder().appendingPathComponent(exportName(nb, suffix) + ".pdf")
        let first = pages.first ?? Page()
        let r = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: pageWidth, height: first.height),
                                      format: { let f = UIGraphicsPDFRendererFormat(); f.documentInfo = [kCGPDFContextTitle as String: nb.title, kCGPDFContextCreator as String: "Kvanta"]; return f }())
        do {
            try r.writePDF(to: url) { ctx in
                for page in pages {
                    autoreleasepool {
                        let b = CGRect(x: 0, y: 0, width: pageWidth, height: page.height)
                        ctx.beginPage(withBounds: b, pageInfo: [:])
                        let img = pageImage(nb, page: page, width: pageWidth * 3, paper: paper)
                        let jpg = img.jpegData(compressionQuality: 0.88).flatMap(UIImage.init(data:)) ?? img
                        jpg.draw(in: b)
                    }
                }
            }
            return url
        } catch { return nil }
    }

    /// Each page as a PNG (for sharing a single page as a picture).
    func exportImages(_ nb: Notebook, pages: [Page], paper: Bool = true) -> [URL] {
        flush()
        let dir = exportFolder()
        return pages.enumerated().compactMap { i, page in
            let n = (nb.pages.firstIndex(where: { $0.id == page.id }) ?? i) + 1
            let url = dir.appendingPathComponent(exportName(nb, " p\(n)") + ".png")
            guard let d = pageImage(nb, page: page, width: pageWidth * 2.5, paper: paper).pngData(), (try? d.write(to: url)) != nil else { return nil }
            return url
        }
    }

    private func exportFolder() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("export", isDirectory: true)
        try? FileManager.default.removeItem(at: d)          // old exports go
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func exportName(_ nb: Notebook, _ suffix: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let t = nb.title.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return (t.isEmpty ? "Kvanta" : t) + suffix
    }

    // MARK: handwriting search (on-device Vision OCR)

    private func loadOCR() {
        for nb in notebooks {
            if let d = try? Data(contentsOf: dir(nb.id).appendingPathComponent("ocr.json")),
               let m = try? JSONDecoder().decode([String: String].self, from: d) { handwriting[nb.id] = m }
        }
    }

    func scheduleOCR(_ drawing: PKDrawing, nb: Notebook, page: Page) {
        ocrPending[page.id]?.cancel()
        let nbID = nb.id, pageID = page.id.uuidString
        let rect = CGRect(x: 0, y: 0, width: pageWidth, height: page.height)
        let work = DispatchWorkItem { [weak self] in
            var img: UIImage?
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                let ink = drawing.image(from: rect, scale: 1.5)
                img = UIGraphicsImageRenderer(size: rect.size).image { c in
                    UIColor.white.setFill(); c.fill(rect); ink.draw(in: rect)
                }
            }
            guard let cg = img?.cgImage else { return }
            DispatchQueue.global(qos: .utility).async {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.usesLanguageCorrection = true
                try? VNImageRequestHandler(cgImage: cg).perform([req])
                let text = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
                DispatchQueue.main.async { self?.setOCR(text, nbID: nbID, pageID: pageID) }
            }
        }
        ocrPending[page.id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)   // after you've paused, not after every stroke
    }

    /// Handwriting text for search, from the sum/spell reader.
    func setHandwriting(_ text: String, nb: UUID, page: UUID) {
        guard handwriting[nb]?[page.uuidString] != text else { return }
        setOCR(text, nbID: nb, pageID: page.uuidString)
    }

    private func setOCR(_ text: String, nbID: UUID, pageID: String) {
        var m = handwriting[nbID] ?? [:]
        m[pageID] = text
        handwriting[nbID] = m
        if let d = try? JSONEncoder().encode(m) { try? d.write(to: dir(nbID).appendingPathComponent("ocr.json")) }
    }

    /// Everything searchable in a notebook: title, folder, typed items, handwriting.
    /// Everything readable on one page: handwriting (OCR) + typed blocks.
    func pageText(_ nb: Notebook, page: Page) -> String {
        ([handwriting[nb.id]?[page.id.uuidString] ?? ""] + page.items.filter { $0.kind == .text || $0.kind == .formula }.map(\.text)).joined(separator: "\n")
    }

    func searchable(_ nb: Notebook) -> String {
        ([nb.title, nb.folder] + nb.pages.flatMap { $0.items.map(\.text) } + (handwriting[nb.id].map { Array($0.values) } ?? []))
            .joined(separator: " ")
    }

    /// Index of the first page whose handwriting or items match.
    func firstMatch(_ nb: Notebook, _ q: String) -> Int? {
        nb.pages.firstIndex { p in
            (handwriting[nb.id]?[p.id.uuidString] ?? "").localizedCaseInsensitiveContains(q) ||
            p.items.contains { $0.text.localizedCaseInsensitiveContains(q) }
        }
    }

    // MARK: images

    func addImage(_ image: UIImage, nb: Notebook) -> String? {
        let name = "img-\(UUID().uuidString).jpg"
        let maxSide: CGFloat = 2000
        let s = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * s, height: image.size.height * s)
        let resized = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = resized.jpegData(compressionQuality: 0.85) else { return nil }
        try? FileManager.default.createDirectory(at: dir(nb.id), withIntermediateDirectories: true)
        try? data.write(to: dir(nb.id).appendingPathComponent(name))
        return name
    }

    func image(_ nb: Notebook, file: String) -> UIImage? {
        let key = "\(nb.id)-\(file)" as NSString
        if let img = imageCache.object(forKey: key) { return img }
        guard let img = UIImage(contentsOfFile: dir(nb.id).appendingPathComponent(file).path) else { return nil }
        imageCache.setObject(img, forKey: key)
        return img
    }

    // MARK: focus todos

    /// Millisecond timestamp of the last to-do change (for web sync, last write wins).
    var todosUpdated: Double { UserDefaults.standard.double(forKey: "todosUpdated") }

    func saveTodos(stamp: Double? = nil) {
        if let d = try? JSONEncoder().encode(todos) { UserDefaults.standard.set(d, forKey: "todos") }
        UserDefaults.standard.set(stamp ?? Date().timeIntervalSince1970 * 1000, forKey: "todosUpdated")
    }
    func addTodo(_ t: String) {
        let s = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        todos.append(Todo(text: s)); saveTodos()
    }
    func toggleTodo(_ t: Todo) {
        guard let i = todos.firstIndex(of: t) else { return }
        todos[i].done.toggle(); saveTodos()
    }
    func removeTodo(_ t: Todo) { todos.removeAll { $0.id == t.id }; saveTodos() }
    func clearDoneTodos() { todos.removeAll(where: \.done); saveTodos() }

    // MARK: custom formulas

    func addCustomFormula(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !customFormulas.contains(t) else { return }
        customFormulas.insert(t, at: 0)
        UserDefaults.standard.set(customFormulas, forKey: "customFormulas")
    }

    func removeCustomFormula(_ s: String) {
        customFormulas.removeAll { $0 == s }
        UserDefaults.standard.set(customFormulas, forKey: "customFormulas")
    }
}
