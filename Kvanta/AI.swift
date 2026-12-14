import SwiftUI
import Security
import Vision

/// OpenRouter settings. The key lives in the iOS Keychain, never in the app bundle.
enum AISettings {
    static let defaultModel = "google/gemma-4-31b-it:free"      // $0, vision
    static let defaultFallback = "z-ai/glm-5.3-flash"           // ~$0.0001 per solve
    private static let service = "dev.ishanmalu.kvanta.openrouter"

    static var model: String {
        get { UserDefaults.standard.string(forKey: "aiModel") ?? defaultModel }
        set { UserDefaults.standard.set(newValue, forKey: "aiModel") }
    }
    static var fallback: String {
        get { UserDefaults.standard.string(forKey: "aiFallback") ?? defaultFallback }
        set { UserDefaults.standard.set(newValue, forKey: "aiFallback") }
    }

    static var key: String? {
        get {
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
            return String(data: d, encoding: .utf8)
        }
        set {
            let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
            SecItemDelete(base as CFDictionary)
            guard let v = newValue?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return }
            var add = base
            add[kSecValueData as String] = Data(v.utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}

enum AIMode: String, CaseIterable, Identifiable {
    case solve, hint, check, explain, text
    var id: String { rawValue }
    var title: String { ["solve": "Solve", "hint": "Hint", "check": "Check my work", "explain": "Explain", "text": "To text"][rawValue]! }
    var icon: String { ["solve": "equal.circle", "hint": "lightbulb", "check": "checkmark.seal", "explain": "text.book.closed", "text": "character.cursor.ibeam"][rawValue]! }
    var instruction: String {
        switch self {
        case .text: "Transcribe the handwriting exactly."
        case .solve: "Solve the problem. Show short numbered steps, then a final line starting with 'Answer:'."
        case .hint: "Do NOT solve it. Give one or two short hints for the next step only."
        case .check: "Check the student's working. Point out the first mistake (quote the line) and how to fix it, or say it is correct. Then give the correct final answer on a line starting with 'Answer:'."
        case .explain: "Explain the concept, law or formula shown, briefly and clearly, with one tiny example."
        }
    }
}

enum AIError: LocalizedError {
    case noKey, http(Int, String), empty
    var errorDescription: String? {
        switch self {
        case .noKey: "Add your OpenRouter key in Settings first."
        case .http(let c, let m): c == 429 ? "Free model is busy (rate limited). Try again in a minute, or add a few cents of credit so the cheap fallback kicks in." : "OpenRouter error \(c): \(m)"
        case .empty: "The model returned nothing. Try again."
        }
    }
}

enum AIService {
    static let system = """
    You are Kvanta, a precise maths and physics tutor inside a handwriting notes app. \
    The input is a crop of handwritten or typed notes. Read it carefully. \
    Write maths with Unicode (x², √, π, ∫, Δ, ≤, →, subscripts like v₀), never LaTeX or markdown headings. \
    Keep it short: phone-sized answers. Use SI units and state them.
    """

    static func ask(mode: AIMode, image: UIImage?, text: String?) async throws -> (String, String) {
        if mode == .text { return (try await recognize(image, fallback: text), "on-device · free") }
        guard let key = AISettings.key, !key.isEmpty else { throw AIError.noKey }
        var content: [[String: Any]] = [["type": "text", "text": mode.instruction + (text.map { "\n\nProblem: " + $0 } ?? "")]]
        if let image, let data = downscale(image).jpegData(compressionQuality: 0.7) {
            content.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + data.base64EncodedString()]])
        }
        let body: [String: Any] = [
            "models": [AISettings.model, AISettings.fallback].filter { !$0.isEmpty },
            "messages": [["role": "system", "content": system], ["role": "user", "content": content]],
            "max_tokens": 900,
            "temperature": 0.2,
        ]
        var req = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Kvanta", forHTTPHeaderField: "X-Title")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard code == 200 else {
            let msg = ((json?["error"] as? [String: Any])?["message"] as? String) ?? String(data: data, encoding: .utf8) ?? ""
            throw AIError.http(code, String(msg.prefix(200)))
        }
        let msg = ((json?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String
        guard let out = msg?.trimmingCharacters(in: .whitespacesAndNewlines), !out.isEmpty else { throw AIError.empty }
        return (clean(out), (json?["model"] as? String) ?? "")
    }

    /// Handwriting → text with Apple Vision, entirely on device.
    static func recognize(_ image: UIImage?, fallback: String?) async throws -> String {
        guard let cg = image?.cgImage else { return fallback ?? "" }
        return try await Task.detached(priority: .userInitiated) {
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            try VNImageRequestHandler(cgImage: cg).perform([req])
            let lines = (req.results ?? []).sorted { $0.boundingBox.minY > $1.boundingBox.minY }
                .compactMap { $0.topCandidates(1).first?.string }
            guard !lines.isEmpty else { throw AIError.empty }
            return lines.joined(separator: "\n")
        }.value
    }

    /// Small images = fewer tokens = cheaper and faster.
    static func downscale(_ img: UIImage, maxSide: CGFloat = 1024) -> UIImage {
        let s = min(1, maxSide / max(img.size.width, img.size.height))
        guard s < 1 else { return img }
        let size = CGSize(width: img.size.width * s, height: img.size.height * s)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// Strip stray markdown the model may add.
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "**", with: "")
         .replacingOccurrences(of: "\\(", with: "").replacingOccurrences(of: "\\)", with: "")
         .replacingOccurrences(of: "\\[", with: "").replacingOccurrences(of: "\\]", with: "")
         .split(separator: "\n", omittingEmptySubsequences: false)
         .map { $0.hasPrefix("#") ? String($0.drop(while: { $0 == "#" || $0 == " " })) : String($0) }
         .joined(separator: "\n")
    }
}

/// Result sheet: pick a mode, see the answer, drop it on the page.
struct AISheet: View {
    @Environment(\.dismiss) var dismiss
    let image: UIImage?
    let text: String?
    let onInsert: (String) -> Void
    @State private var mode: AIMode = .solve
    @State private var answer = ""
    @State private var usedModel = ""
    @State private var error: String? = nil
    @State private var loading = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 180)
                            .frame(maxWidth: .infinity)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.12)))
                    } else if let text {
                        Text(text).font(.system(size: 22, design: .serif)).padding(.vertical, 6)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(AIMode.allCases) { m in
                                Button { mode = m; Haptic.select(); run() } label: { Label(m.title, systemImage: m.icon) }
                                    .chip(mode == m)
                            }
                        }
                    }.buttonStyle(.plain)

                    if loading {
                        HStack(spacing: 10) { ProgressView(); Text("Thinking…").foregroundStyle(.secondary) }
                            .padding(.vertical, 20).frame(maxWidth: .infinity)
                    } else if let error {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(error).foregroundStyle(.secondary)
                            HStack {
                                Button("Try again") { run() }.chip(true)
                                if AISettings.key == nil && mode != .text { Button("Settings") { showSettings = true }.chip(false) }
                            }.buttonStyle(.plain)
                        }
                    } else if !answer.isEmpty {
                        Text(answer)
                            .font(.system(size: 17, design: .serif))
                            .textSelection(.enabled)
                            .lineSpacing(4)
                        if !usedModel.isEmpty {
                            Text(usedModel).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Kvanta AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItemGroup(placement: .confirmationAction) {
                    Button { UIPasteboard.general.string = answer; Haptic.tap() } label: { Image(systemName: "doc.on.doc") }
                        .disabled(answer.isEmpty)
                    Button("Insert") { onInsert(answer); Haptic.success(); dismiss() }.bold().disabled(answer.isEmpty)
                }
            }
            .sheet(isPresented: $showSettings, onDismiss: { if AISettings.key != nil { run() } }) { SettingsSheet() }
            .onAppear { run() }
        }
        .presentationDetents([.medium, .large])
    }

    private func run() {
        loading = true; error = nil; answer = ""
        let m = mode
        Task {
            do {
                let (a, model) = try await AIService.ask(mode: m, image: image, text: text)
                guard m == mode else { return }
                answer = a; usedModel = model; Haptic.success()
            } catch {
                if let u = error as? URLError, [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .cannotFindHost].contains(u.code) {
                    self.error = "You're offline. AI needs the internet. Everything else (writing, calculator, sum bubbles, spell check, shapes) works offline."
                } else { self.error = error.localizedDescription }
                Haptic.warn()
            }
            loading = false
        }
    }
}

