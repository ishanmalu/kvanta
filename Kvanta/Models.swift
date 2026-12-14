import Foundation
import CoreGraphics

/// Logical page width. Drawings live in this coordinate space so they look
/// identical on iPhone, iPad mini and in either orientation.
let pageWidth: CGFloat = 768

enum Subject: String, Codable, CaseIterable, Identifiable {
    case free, algebra, calculus, geometry, linear, mechanics, em, waves, thermo, modern
    var id: String { rawValue }
    var title: String {
        switch self {
        case .free: "All topics"
        case .algebra: "Algebra"
        case .calculus: "Calculus"
        case .geometry: "Geometry & Trig"
        case .linear: "Linear Algebra"
        case .mechanics: "Mechanics"
        case .em: "Electricity & Magnetism"
        case .waves: "Waves & Optics"
        case .thermo: "Thermodynamics"
        case .modern: "Modern Physics"
        }
    }
    var icon: String {
        switch self {
        case .free: "scribble"
        case .algebra: "x.squareroot"
        case .calculus: "function"
        case .geometry: "triangle"
        case .linear: "square.grid.3x3"
        case .mechanics: "arrow.up.right"
        case .em: "bolt"
        case .waves: "waveform"
        case .thermo: "thermometer.medium"
        case .modern: "atom"
        }
    }
}

enum PaperTemplate: String, Codable, CaseIterable, Identifiable {
    case blank, lined, grid, dotted, engineering, isometric, cornell
    case problems, cartesian, polar, twoColumn, formulaSheet, lab, journal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .twoColumn: "Working + notes"
        case .formulaSheet: "Formula sheet"
        case .problems: "Problem set"
        case .cartesian: "Cartesian graph"
        case .polar: "Polar graph"
        case .lab: "Physics lab report"
        case .journal: "Journal"
        default: rawValue.capitalized
        }
    }
    var group: String {
        switch self {
        case .blank, .lined, .grid, .dotted, .engineering, .isometric, .cornell: "Basic"
        case .problems, .cartesian, .polar, .twoColumn, .formulaSheet: "Maths"
        case .lab: "Physics"
        case .journal: "Journal"
        }
    }
    static var groups: [(String, [PaperTemplate])] {
        ["Basic", "Maths", "Physics", "Journal"].map { g in (g, allCases.filter { $0.group == g }) }
    }
}

/// cover = "tap to reveal" block · link = jump to another page · sticky = whiteboard note
enum ItemKind: String, Codable { case formula, text, image, graph, cover, link, sticky }

/// Placed on top of the ink: typeset formula, typed text block, or photo.
/// Position/width are page fractions so they survive any screen size.
struct PageItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: ItemKind
    var text: String = ""
    var imageFile: String? = nil
    var x: Double = 0.1
    var y: Double = 0.1
    var width: Double = 0.4
    var scale: Double = 1
    /// Height as a page fraction (cover blocks).
    var height: Double = 0
    /// Locked items sit under the ink so you can write over them.
    var locked = false
    /// Graph window (graph items only). Functions live in `text`, one per line.
    var xMin = -10.0, xMax = 10.0, yMin = -7.5, yMax = 7.5

    init(kind: ItemKind, text: String = "", imageFile: String? = nil, x: Double = 0.1, y: Double = 0.1, width: Double = 0.4) {
        self.kind = kind; self.text = text; self.imageFile = imageFile; self.x = x; self.y = y; self.width = width
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decodeIfPresent(ItemKind.self, forKey: .kind) ?? .text
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        imageFile = try c.decodeIfPresent(String.self, forKey: .imageFile)
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0.1
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0.1
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 0.4
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 0
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        xMin = try c.decodeIfPresent(Double.self, forKey: .xMin) ?? -10
        xMax = try c.decodeIfPresent(Double.self, forKey: .xMax) ?? 10
        yMin = try c.decodeIfPresent(Double.self, forKey: .yMin) ?? -7.5
        yMax = try c.decodeIfPresent(Double.self, forKey: .yMax) ?? 7.5
    }
}

struct Page: Codable, Identifiable, Equatable {
    var id = UUID()
    var pdfIndex: Int? = nil
    var aspect: Double = 1.4142
    var items: [PageItem] = []
    var bookmarked = false
    /// Overrides the notebook's paper for this page.
    var template: PaperTemplate? = nil
    /// Journal entry date (journal notebooks).
    var date: Date? = nil

    init(pdfIndex: Int? = nil, aspect: Double = 1.4142) { self.pdfIndex = pdfIndex; self.aspect = aspect }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        pdfIndex = try c.decodeIfPresent(Int.self, forKey: .pdfIndex)
        aspect = try c.decodeIfPresent(Double.self, forKey: .aspect) ?? 1.4142
        items = try c.decodeIfPresent([PageItem].self, forKey: .items) ?? []
        bookmarked = try c.decodeIfPresent(Bool.self, forKey: .bookmarked) ?? false
        template = try? c.decodeIfPresent(PaperTemplate.self, forKey: .template)
        date = try c.decodeIfPresent(Date.self, forKey: .date)
    }

    var height: CGFloat { pageWidth * aspect }
}

struct Notebook: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var folder: String = ""
    var subject: Subject = .free
    var template: PaperTemplate = .grid
    var pages: [Page] = [Page()]
    var hasPDF = false
    var pinned = false
    var updated = Date()
    var cover = "ink"
    var coverImage: String? = nil
    var journal = false
    var kind = ""
    var recordings: [Recording] = []
    /// Subject tags ("Maths", "Exam"…): a notebook can have several, unlike folders.
    var tags: [String] = []
    /// "" = notebook, "sheet" = a single loose page, "board" = endless whiteboard.
    var form: String = ""
    /// Needs Face ID / passcode to open.
    var secured = false
    var isSheet: Bool { form == "sheet" }
    var isBoard: Bool { form == "board" }

    init(title: String, folder: String = "", subject: Subject = .free, template: PaperTemplate = .grid) {
        self.title = title; self.folder = folder; self.subject = subject; self.template = template
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Untitled"
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? ""
        subject = try c.decodeIfPresent(Subject.self, forKey: .subject) ?? .free
        template = (try? c.decodeIfPresent(PaperTemplate.self, forKey: .template)) ?? .grid
        pages = try c.decodeIfPresent([Page].self, forKey: .pages) ?? [Page()]
        if pages.isEmpty { pages = [Page()] }
        hasPDF = try c.decodeIfPresent(Bool.self, forKey: .hasPDF) ?? false
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        updated = try c.decodeIfPresent(Date.self, forKey: .updated) ?? Date()
        cover = try c.decodeIfPresent(String.self, forKey: .cover) ?? "ink"
        coverImage = try c.decodeIfPresent(String.self, forKey: .coverImage)
        journal = try c.decodeIfPresent(Bool.self, forKey: .journal) ?? false
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        recordings = try c.decodeIfPresent([Recording].self, forKey: .recordings) ?? []
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        form = try c.decodeIfPresent(String.self, forKey: .form) ?? ""
        secured = try c.decodeIfPresent(Bool.self, forKey: .secured) ?? false
    }
}

struct Todo: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var done = false
    var created = Date()
}

/// An audio recording; strokes drawn between start and start+duration replay in sync.
struct Recording: Codable, Identifiable, Equatable {
    var id = UUID()
    var file: String
    var start: Date
    var duration: Double
}

extension Notebook {
    func paper(for page: Page) -> PaperTemplate { page.template ?? template }
    /// The notebook's mode. Journal is stored as the `journal` flag for backwards compatibility.
    var mode: NotebookMode {
        get { journal ? .journal : (NotebookMode(rawValue: kind) ?? (subject == .free && template != .grid ? .notes : .science)) }
        set { journal = newValue == .journal; if newValue != .journal { kind = newValue.rawValue } }
    }
}

/// Two main modes (Maths & Physics, Notes) plus Languages and Journal.
/// Each mode decides which side panel the notebook offers.
enum NotebookMode: String, CaseIterable, Identifiable {
    case science, notes, languages, journal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .science: "Maths & Physics"
        case .notes: "Notes"
        case .languages: "Languages"
        case .journal: "Journal"
        }
    }
    var blurb: String {
        switch self {
        case .science: "Formulas, calculator, graphs, AI solve"
        case .notes: "Headings, checklists, callouts"
        case .languages: "Accents, vocab lists, phrases"
        case .journal: "Dated entries, one per day"
        }
    }
    var icon: String {
        switch self {
        case .science: "function"
        case .notes: "doc.text"
        case .languages: "character.book.closed"
        case .journal: "book"
        }
    }
    var panelIcon: String {
        switch self {
        case .science: "x.squareroot"
        case .notes: "list.bullet.rectangle"
        case .languages: "character.book.closed"
        case .journal: "quote.bubble"
        }
    }
    var defaultTemplate: PaperTemplate {
        switch self {
        case .science: .grid
        case .notes: .lined
        case .languages: .twoColumn
        case .journal: .journal
        }
    }
}
