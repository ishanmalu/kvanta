import Foundation
var fail = 0
func t(_ s: String, _ x: Double, _ want: Double) {
    guard let e = MathParser.parse(s) else { print("PARSE FAIL", s); fail += 1; return }
    let v = e.eval(x)
    if abs(v - want) > 1e-9 { print("FAIL", s, "x=\(x)", v, "want", want); fail += 1 }
}
t("2+3*4", 0, 14); t("2^3^2", 0, 512); t("-x^2", 3, -9); t("y = 2x + 1", 3, 7)
t("sin(pi/2)", 0, 1); t("3sin x", .pi/2, 3); t("x²", 4, 16); t("√(16)", 0, 4); t("(x+1)(x−1)", 3, 8)
t("f(x) = e^x", 0, 1); t("ln(e)", 0, 1); t("|x-5|", 2, 3); t("2π", 0, 2 * .pi); t("10 ÷ 4", 0, 2.5)
t("sin^2 x + cos^2 x", 0.7, 1); t("2^-x", 1, 0.5); t("xsin(x)", .pi/2, .pi/2); t("log 100", 0, 2)
print(MathParser.parse("2+") == nil ? "ok-reject" : "BAD-accept")
print(fail == 0 ? "ALL PASS" : "\(fail) failures")
