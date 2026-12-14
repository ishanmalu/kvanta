import SwiftUI
import WebKit

/// Find an image on the web without leaving Kvanta: search Google Images,
/// long-press an image → Copy, and the clipboard banner adds it to the page.
struct ImageSearchSheet: View {
    @Environment(\.dismiss) var dismiss
    var initialQuery = ""
    let onImage: (UIImage) -> Void
    @State private var query = ""
    @State private var url: URL? = nil
    @State private var clip: UIImage? = nil
    @State private var loading = false
    @ObservedObject private var net = Sync.shared

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search images, e.g. free body diagram", text: $query)
                        .submitLabel(.search).autocorrectionDisabled()
                        .onSubmit(search)
                    if loading { ProgressView().controlSize(.small) }
                }
                .padding(11)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 14).padding(.vertical, 10)

                ZStack(alignment: .bottom) {
                    if !net.online {
                        ContentUnavailableView("You're offline", systemImage: "wifi.slash",
                                               description: Text("Image search needs the internet. You can still add photos from your library or camera."))
                    } else if let url {
                        WebView(url: url, loading: $loading)
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 40, weight: .light))
                            Text("Search, then long-press any image and tap **Copy**.\nIt'll show up below, ready to add.")
                                .multilineTextAlignment(.center)
                        }
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if let clip {
                        HStack(spacing: 14) {
                            Image(uiImage: clip).resizable().scaledToFill().frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading) {
                                Text("Image copied").font(.subheadline.weight(.semibold))
                                Text("Add it to your page").font(.caption).foregroundStyle(.white.opacity(0.7))
                            }
                            Spacer()
                            Button("Add") { onImage(clip); Haptic.success(); dismiss() }
                                .font(.subheadline.weight(.bold))
                                .padding(.horizontal, 18).padding(.vertical, 9)
                                .background(Color.quanta, in: Capsule())
                        }
                        .foregroundStyle(.white)
                        .padding(12)
                        .background(.black, in: RoundedRectangle(cornerRadius: 18))
                        .padding(14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .navigationTitle("Find image")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .onAppear {
                query = initialQuery
                if !query.isEmpty { search() }
                checkClipboard(initial: true)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in checkClipboard() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in checkClipboard() }
            .animation(.snappy, value: clip != nil)
        }
        .presentationDetents([.large])
        .modifier(PageSizing())
    }

    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let e = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return }
        url = URL(string: "https://www.google.com/search?tbm=isch&q=\(e)")
    }

    private func checkClipboard(initial: Bool = false) {
        // Avoid the paste prompt on open; only read once the user has copied something.
        guard !initial || UIPasteboard.general.hasImages, UIPasteboard.general.hasImages else { return }
        if let img = UIPasteboard.general.image { clip = img; if !initial { Haptic.tap() } }
    }
}

struct WebView: UIViewRepresentable {
    let url: URL
    @Binding var loading: Bool
    func makeCoordinator() -> C { C(self) }
    func makeUIView(context: Context) -> WKWebView {
        let w = WKWebView()
        w.navigationDelegate = context.coordinator
        w.allowsBackForwardNavigationGestures = true
        w.load(URLRequest(url: url))
        return w
    }
    func updateUIView(_ w: WKWebView, context: Context) {
        if context.coordinator.last != url { context.coordinator.last = url; w.load(URLRequest(url: url)) }
    }
    final class C: NSObject, WKNavigationDelegate {
        let p: WebView; var last: URL?
        init(_ p: WebView) { self.p = p; last = p.url }
        func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { p.loading = true }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) { p.loading = false }
        func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { p.loading = false }
    }
}

struct PageSizing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.presentationSizing(.page) } else { content }
    }
}
