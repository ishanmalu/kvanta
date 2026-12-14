import PencilKit
func stroke(_ pts: [CGPoint], hold: Double) -> PKStroke {
    var t = 0.0
    var sp = pts.map { p -> PKStrokePoint in t += 0.01; return PKStrokePoint(location: p, timeOffset: t, size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: .pi/2) }
    if hold > 0 { let l = pts.last!; for k in 1...10 { sp.append(PKStrokePoint(location: CGPoint(x: l.x + 1, y: l.y), timeOffset: t + hold * Double(k) / 10, size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: .pi/2)) } }
    return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: sp, creationDate: Date()))
}
func wobble(_ i: Int) -> CGFloat { CGFloat((i * 37) % 7) - 3 }
func seg(_ a: CGPoint, _ b: CGPoint, _ n: Int = 30) -> [CGPoint] { (0..<n).map { i in let t = CGFloat(i)/CGFloat(n); return CGPoint(x: a.x+(b.x-a.x)*t + wobble(i), y: a.y+(b.y-a.y)*t + wobble(i+3)) } }
let circle = (0...60).map { i -> CGPoint in let a = Double(i)/60*2 * .pi; return CGPoint(x: 200+100*cos(a)+Double(wobble(i)), y: 200+95*sin(a)+Double(wobble(i+1))) }
let rect = seg(CGPoint(x:0,y:0),CGPoint(x:200,y:0)) + seg(CGPoint(x:200,y:0),CGPoint(x:200,y:120)) + seg(CGPoint(x:200,y:120),CGPoint(x:0,y:120)) + seg(CGPoint(x:0,y:120),CGPoint(x:0,y:2))
let tri = seg(CGPoint(x:0,y:200),CGPoint(x:100,y:0)) + seg(CGPoint(x:100,y:0),CGPoint(x:200,y:200)) + seg(CGPoint(x:200,y:200),CGPoint(x:2,y:199))
let line = seg(CGPoint(x:0,y:0),CGPoint(x:300,y:40),40)
func describe(_ s: PKStroke?) -> String { guard let s else { return "no snap" }; let b = s.renderBounds; return "snapped, \(s.path.count) pts, bounds \(Int(b.width))×\(Int(b.height))" }
print("circle+hold:", describe(ShapeSnap.snap(stroke(circle, hold: 0.6))))
print("rect+hold:  ", describe(ShapeSnap.snap(stroke(rect, hold: 0.6))))
print("tri+hold:   ", describe(ShapeSnap.snap(stroke(tri, hold: 0.6))))
print("line+hold:  ", describe(ShapeSnap.snap(stroke(line, hold: 0.6))))
print("circle,no hold:", describe(ShapeSnap.snap(stroke(circle, hold: 0))))
let scribble = (0..<60).map { i in CGPoint(x: Double(i)*5, y: 50*sin(Double(i)/3)) }
print("scribble+hold:", describe(ShapeSnap.snap(stroke(scribble, hold: 0.6))))
// scribble to erase
let zig: [CGPoint] = (0..<40).map { (i: Int) -> CGPoint in
    let dx: Double = i % 2 == 0 ? 0 : 60
    return CGPoint(x: 100 + dx + Double(i), y: 300 + Double(i) * 0.8)
}
let word = stroke(seg(CGPoint(x: 110, y: 305), CGPoint(x: 190, y: 320), 20), hold: 0)
let far = stroke(seg(CGPoint(x: 500, y: 500), CGPoint(x: 600, y: 520), 20), hold: 0)
let zs = stroke(zig, hold: 0)
print("scratch detected:", ScratchOut.isScratch(zs), "victims:", ScratchOut.victims([word, far], scratch: zs))
print("circle is scratch:", ScratchOut.isScratch(stroke(circle, hold: 0)), "line is scratch:", ScratchOut.isScratch(stroke(line, hold: 0)))
print("handwritten 'm' is scratch:", ScratchOut.isScratch(stroke(scribble, hold: 0)))
