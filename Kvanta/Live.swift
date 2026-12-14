import SwiftUI
import Network
import PencilKit
import CoreImage.CIFilterBuiltins

/// Live whiteboard: the iPad serves a page on the local network (or Tailscale) and
/// streams ink to it with Server-Sent Events: the pencil's points while you write,
/// then the finished stroke. A random key in the link keeps other people out.
@MainActor
final class LiveBoard: ObservableObject {
    static let shared = LiveBoard()
    static let port: UInt16 = 8040
    /// Read from touch handlers on every Pencil sample: a plain flag, so nothing happens when the board is off.
    nonisolated(unsafe) static var isOn = false

    @Published private(set) var running = false
    @Published private(set) var viewers = 0
    @Published private(set) var error: String?
    private(set) var key = ""

    private var listener: NWListener?
    private var streams: [ObjectIdentifier: NWConnection] = [:]
    private let queue = DispatchQueue(label: "kvanta.live")
    private var ping: Timer?

    // what's on screen now
    private var pageID: UUID?
    private var size = CGSize(width: 768, height: 1024)
    private var template = "blank"
    private var strokes: [String] = []           // encoded finished strokes
    private var lastCount = 0
    var templates: [UUID: (String, CGSize)] = [:]

    // MARK: start / stop

    func start() {
        guard !running else { return }
        key = (0..<10).map { _ in String("abcdefghjkmnpqrstuvwxyz23456789".randomElement()!) }.joined()
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!)
            l.newConnectionHandler = { [weak self] c in Task { @MainActor in self?.accept(c) } }
            l.stateUpdateHandler = { [weak self] s in
                Task { @MainActor in
                    if case .failed(let e) = s { self?.error = "Couldn't start: \(e.localizedDescription)"; self?.stop() }
                }
            }
            l.start(queue: queue)
            listener = l
            running = true; error = nil; Self.isOn = true
            ping = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in Task { @MainActor in self?.broadcast(": ping\n\n") } }
        } catch { self.error = "Couldn't start: \(error.localizedDescription)" }
    }

    func stop() {
        listener?.cancel(); listener = nil
        streams.values.forEach { $0.cancel() }; streams = [:]
        ping?.invalidate(); ping = nil
        running = false; viewers = 0; Self.isOn = false
    }

    /// Links to open on another device: Wi-Fi first, then Tailscale.
    var links: [(String, String)] {
        Self.addresses().map { (name, ip) in (name, "http://\(ip):\(Self.port)/?k=\(key)") }
    }

    // MARK: ink in

    /// The page you're looking at / writing on.
    func show(page: UUID, drawing: PKDrawing) {
        guard running else { return }
        if let (t, s) = templates[page] { template = t; size = s }
        pageID = page
        strokes = drawing.strokes.map(Self.encode)
        lastCount = strokes.count
        broadcast(event(["t": "page", "w": size.width, "h": size.height, "bg": template], strokes: strokes))
    }

    /// A finished change on a page (stroke added, erased, undone…).
    func changed(page: UUID, drawing: PKDrawing) {
        guard running else { return }
        if page != pageID { show(page: page, drawing: drawing); return }
        let n = drawing.strokes.count
        if n == lastCount + 1, let s = drawing.strokes.last {
            let e = Self.encode(s)
            strokes.append(e); lastCount = n
            broadcast(event(["t": "add"], strokes: [e]))
        } else {
            strokes = drawing.strokes.map(Self.encode); lastCount = n
            broadcast(event(["t": "full"], strokes: strokes))
        }
    }

    /// Points of the stroke being drawn right now (page coordinates).
    func live(page: UUID, _ pts: [CGPoint], tool: PKTool?, begin: Bool) {
        guard running, page == pageID, let ink = tool as? PKInkingTool, !pts.isEmpty else { return }
        let flat = pts.flatMap { [round1($0.x), round1($0.y)] }
        var o: [String: Any] = ["t": begin ? "lb" : "lm", "p": flat]
        if begin {
            o["c"] = Self.hex(ink.color); o["a"] = ink.inkType == .marker ? 0.35 : 1
            o["w"] = ink.inkType == .marker ? ink.width : max(1.2, ink.width * 0.9)
        }
        send(o)
    }
    func liveEnd(page: UUID) { if running, page == pageID { send(["t": "le"]) } }

    // MARK: encoding

    private static func encode(_ s: PKStroke) -> String {
        let pts = s.path.interpolatedPoints(by: .distance(2.5)).map { $0.location.applying(s.transform) }
        let sizes = s.path.map(\.size.width)
        let w = sizes.isEmpty ? 2 : sizes.reduce(0, +) / CGFloat(sizes.count)
        let marker = s.ink.inkType == .marker
        let flat = pts.map { "\(round1($0.x)),\(round1($0.y))" }.joined(separator: ",")
        return "{\"c\":\"\(hex(s.ink.color))\",\"a\":\(marker ? 0.35 : 1),\"w\":\(round1(w)),\"p\":[\(flat)]}"
    }
    private static func hex(_ c: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02x%02x%02x", Int(r * 255), Int(g * 255), Int(b * 255))
    }

    private func event(_ head: [String: Any], strokes: [String]) -> String {
        var h = (try? JSONSerialization.data(withJSONObject: head)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        h.removeLast()
        return "data: \(h),\"s\":[\(strokes.joined(separator: ","))]}\n\n"
    }
    private func send(_ o: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return }
        broadcast("data: \(s)\n\n")
    }
    private func broadcast(_ text: String) {
        let d = Data(text.utf8)
        for c in streams.values { c.send(content: d, completion: .contentProcessed { _ in }) }
    }

    // MARK: tiny HTTP server

    private func accept(_ c: NWConnection) {
        c.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled: Task { @MainActor in self?.drop(c) }
            default: break
            }
        }
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, _, _ in
            let req = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            Task { @MainActor in self?.handle(req, c) }
        }
    }

    private func handle(_ req: String, _ c: NWConnection) {
        let line = req.split(separator: "\r\n").first.map(String.init) ?? ""
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET", let url = URLComponents(string: String(parts[1])) else { return reply(c, 400, "Bad request") }
        let k = url.queryItems?.first { $0.name == "k" }?.value ?? ""
        guard !key.isEmpty, k == key else { return reply(c, 403, "This link has expired. Open the new one from Kvanta.") }
        switch url.path {
        case "/":
            reply(c, 200, LivePage.html, type: "text/html; charset=utf-8")
        case "/events":
            let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nConnection: keep-alive\r\nX-Accel-Buffering: no\r\n\r\nretry: 1000\n\n"
            c.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
            streams[ObjectIdentifier(c)] = c
            viewers = streams.count
            Haptic.tap()
            let snap = event(["t": "page", "w": size.width, "h": size.height, "bg": template], strokes: strokes)
            c.send(content: Data(snap.utf8), completion: .contentProcessed { _ in })
            // notice the browser leaving
            c.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, done, err in
                if done || err != nil { Task { @MainActor in self?.drop(c) } }
            }
        default:
            reply(c, 404, "Not found")
        }
    }

    private func reply(_ c: NWConnection, _ code: Int, _ body: String, type: String = "text/plain; charset=utf-8") {
        let b = Data(body.utf8)
        let status = [200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found"][code] ?? "OK"
        let head = "HTTP/1.1 \(code) \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(b.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8) + b, completion: .contentProcessed { _ in c.cancel() })
    }

    private func drop(_ c: NWConnection) {
        if streams.removeValue(forKey: ObjectIdentifier(c)) != nil { viewers = streams.count }
        c.cancel()
    }

    // MARK: addresses

    private static func addresses() -> [(String, String)] {
        var out: [(String, String)] = []
        var ifa: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifa) == 0, let first = ifa else { return [] }
        defer { freeifaddrs(ifa) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: p.pointee.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let ip = String(cString: host)
            if name == "en0" { out.insert(("Wi-Fi", ip), at: 0) }
            else if name.hasPrefix("utun"), ip.hasPrefix("100.") { out.append(("Tailscale", ip)) }
            else if name.hasPrefix("en"), !ip.hasPrefix("169.254") { out.append(("Network", ip)) }
        }
        return out
    }
}

private func round1(_ v: CGFloat) -> Double { (Double(v) * 10).rounded() / 10 }

/// Watches pencil/finger touches on a canvas without interfering, for live streaming.
final class LiveTouches: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var pageID: (() -> UUID?)?
    weak var canvas: PKCanvasView?
    private var tracking: UITouch?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false
        delegate = self
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }

    private func pts(_ t: UITouch, _ e: UIEvent?) -> [CGPoint] {
        guard let c = canvas else { return [] }
        let all = e?.coalescedTouches(for: t) ?? [t]
        return all.map { let l = $0.location(in: c); return CGPoint(x: l.x / c.zoomScale, y: l.y / c.zoomScale) }
    }
    private func draws(_ t: UITouch) -> Bool {
        guard let c = canvas, c.drawingGestureRecognizer.isEnabled else { return false }
        return t.type == .pencil || c.drawingPolicy == .anyInput
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        // not ours (fingers, live board off…): step aside at once so scrolling/taps are never held up
        guard LiveBoard.isOn, tracking == nil, touches.count == 1, let t = touches.first, draws(t), let id = pageID?() else {
            if tracking == nil { state = .failed }
            return
        }
        tracking = t
        let p = pts(t, event)
        Task { @MainActor in LiveBoard.shared.live(page: id, p, tool: self.canvas?.tool, begin: true) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let t = tracking, touches.contains(t), let id = pageID?() else { return }
        let p = pts(t, event)
        Task { @MainActor in LiveBoard.shared.live(page: id, p, tool: self.canvas?.tool, begin: false) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { super.touchesEnded(touches, with: event); finish(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { super.touchesCancelled(touches, with: event); finish(touches) }
    override func canPrevent(_ g: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by g: UIGestureRecognizer) -> Bool { false }
    private func finish(_ touches: Set<UITouch>) {
        guard let t = tracking, touches.contains(t) else { state = .failed; return }
        tracking = nil
        if let id = pageID?() { Task { @MainActor in LiveBoard.shared.liveEnd(page: id) } }
        state = .failed
    }
    override func reset() { super.reset(); tracking = nil }
}

/// The "Live whiteboard" sheet: start/stop, link, QR code, viewer count.
struct LiveSheet: View {
    @ObservedObject var live = LiveBoard.shared
    @Environment(\.dismiss) private var dismiss
    let onStart: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: Binding(get: { live.running }, set: { on in
                        if on { live.start(); onStart() } else { live.stop() }
                        Haptic.select()
                    })) {
                        Label("Share live", systemImage: "dot.radiowaves.left.and.right")
                    }
                    .tint(.red)
                } footer: {
                    Text("Your writing appears instantly in a browser on a laptop, phone or projector on the same Wi-Fi, or on your Tailscale. It shows the page you're on and follows you to other pages. Stops when you close the notebook or leave the app.")
                }
                if let e = live.error { Section { Text(e).foregroundStyle(.red) } }
                if live.running {
                    Section("Open this on the other device") {
                        ForEach(live.links, id: \.1) { name, link in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                if let qr = Self.qr(link) {
                                    Image(uiImage: qr).interpolation(.none).resizable().frame(width: 150, height: 150)
                                }
                                Text(link).font(.callout.monospaced()).textSelection(.enabled)
                                Button { UIPasteboard.general.string = link; Haptic.success() } label: { Label("Copy link", systemImage: "doc.on.doc") }
                            }
                            .padding(.vertical, 4)
                        }
                        if live.links.isEmpty { Text("No network. Connect to Wi-Fi first.").foregroundStyle(.secondary) }
                    }
                    Section { Label(live.viewers == 1 ? "1 watching" : "\(live.viewers) watching", systemImage: "eye") }
                }
            }
            .navigationTitle("Live whiteboard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    static func qr(_ s: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(s.utf8)
        guard let img = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)),
              let cg = CIContext().createCGImage(img, from: img.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// The page the browser loads (served by the iPad itself).
enum LivePage {
    static let html = #"""
<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Kvanta · Live</title>
<style>
:root{color-scheme:light dark}
html,body{margin:0;height:100%;background:#e9e9ec;font:14px -apple-system,system-ui,sans-serif;overflow:hidden}
@media (prefers-color-scheme:dark){html,body{background:#111}}
#wrap{position:fixed;inset:0;display:flex;align-items:center;justify-content:center}
canvas{background:#fff;box-shadow:0 10px 40px rgba(0,0,0,.18);border-radius:4px}
#bar{position:fixed;top:12px;left:12px;display:flex;gap:8px;align-items:center;padding:6px 12px;border-radius:99px;
 background:rgba(255,255,255,.75);backdrop-filter:blur(12px);-webkit-backdrop-filter:blur(12px);box-shadow:0 2px 12px rgba(0,0,0,.12);color:#111;font-weight:600}
#dot{width:9px;height:9px;border-radius:50%;background:#aaa}
#dot.on{background:#e5383b;animation:p 1.6s infinite}@keyframes p{50%{opacity:.35}}
#fs{border:0;background:none;font:inherit;color:#555;cursor:pointer}
</style></head><body>
<div id="bar"><span id="dot"></span><span id="st">Connecting…</span><button id="fs" title="Full screen">⤢</button></div>
<div id="wrap"><canvas id="c"></canvas></div>
<script>
const k=new URLSearchParams(location.search).get('k');
const cv=document.getElementById('c'),ctx=cv.getContext('2d');
let W=768,H=1024,bg='blank',strokes=[],live=null,scale=1,queued=false;
function fit(){const m=24,s=Math.min((innerWidth-m*2)/W,(innerHeight-m*2)/H);scale=s;const d=devicePixelRatio||1;
 cv.style.width=W*s+'px';cv.style.height=H*s+'px';cv.width=Math.round(W*s*d);cv.height=Math.round(H*s*d);draw()}
function paper(){const u=32;ctx.lineWidth=0.6;ctx.strokeStyle='rgba(0,0,0,.09)';ctx.fillStyle='rgba(0,0,0,.22)';
 const grid=['grid','engineering','problems','cartesian','lab','formulaSheet'].includes(bg),lined=['lined','cornell','journal','twoColumn'].includes(bg);
 ctx.beginPath();
 if(grid){for(let x=0;x<=W;x+=u){ctx.moveTo(x,0);ctx.lineTo(x,H)}for(let y=0;y<=H;y+=u){ctx.moveTo(0,y);ctx.lineTo(W,y)}}
 else if(lined){for(let y=u*3;y<H;y+=u){ctx.moveTo(0,y);ctx.lineTo(W,y)}}
 ctx.stroke();
 if(bg==='dotted'||bg==='isometric'){for(let x=u;x<W;x+=u)for(let y=u;y<H;y+=u){ctx.fillRect(x-.8,y-.8,1.6,1.6)}}}
function line(s){const p=s.p;if(!p||p.length<2)return;ctx.globalAlpha=s.a??1;ctx.strokeStyle=s.c||'#000';ctx.lineWidth=s.w||2;
 ctx.lineCap='round';ctx.lineJoin='round';ctx.beginPath();ctx.moveTo(p[0],p[1]);
 if(p.length===2){ctx.lineTo(p[0]+.01,p[1])}
 for(let i=2;i<p.length-2;i+=2){const mx=(p[i]+p[i+2])/2,my=(p[i+1]+p[i+3])/2;ctx.quadraticCurveTo(p[i],p[i+1],mx,my)}
 if(p.length>=4)ctx.lineTo(p[p.length-2],p[p.length-1]);ctx.stroke();ctx.globalAlpha=1}
function draw(){queued=false;const d=devicePixelRatio||1;ctx.setTransform(scale*d,0,0,scale*d,0,0);ctx.clearRect(0,0,W,H);
 paper();for(const s of strokes)line(s);if(live)line(live)}
function later(){if(!queued){queued=true;requestAnimationFrame(draw)}}
function connect(){const es=new EventSource('/events?k='+encodeURIComponent(k));
 es.onopen=()=>{dot.className='on';st.textContent='Live'};
 es.onerror=()=>{dot.className='';st.textContent='Reconnecting…'};
 es.onmessage=e=>{const m=JSON.parse(e.data);
  if(m.t==='page'){W=m.w;H=m.h;bg=m.bg;strokes=m.s;live=null;fit();return}
  if(m.t==='full'){strokes=m.s;live=null}
  else if(m.t==='add'){strokes.push(...m.s);live=null}
  else if(m.t==='lb'){live={c:m.c,a:m.a,w:m.w,p:m.p.slice()}}
  else if(m.t==='lm'&&live){live.p.push(...m.p)}
  later()}}
fs.onclick=()=>document.fullscreenElement?document.exitFullscreen():document.documentElement.requestFullscreen?.();
addEventListener('resize',fit);fit();connect();
</script></body></html>
"""#
}
