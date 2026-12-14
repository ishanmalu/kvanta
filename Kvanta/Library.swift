import Foundation

struct Formula: Identifiable, Hashable {
    var id: String { name + text }
    let name: String
    let text: String
}

struct FormulaGroup: Identifiable {
    var id: String { title }
    let title: String
    let items: [Formula]
}

private func f(_ n: String, _ t: String) -> Formula { Formula(name: n, text: t) }

enum Library {
    static func groups(for s: Subject) -> [FormulaGroup] {
        switch s {
        case .free: return groups(for: .algebra) + groups(for: .calculus) + groups(for: .mechanics)
        case .algebra: return [
            FormulaGroup(title: "Equations", items: [
                f("Quadratic formula", "x = (−b ± √(b² − 4ac)) / 2a"),
                f("Discriminant", "Δ = b² − 4ac"),
                f("Difference of squares", "a² − b² = (a − b)(a + b)"),
                f("Square of sum", "(a + b)² = a² + 2ab + b²"),
                f("Cube of sum", "(a + b)³ = a³ + 3a²b + 3ab² + b³"),
            ]),
            FormulaGroup(title: "Exponents & logs", items: [
                f("Product rule", "aᵐ · aⁿ = aᵐ⁺ⁿ"),
                f("Power rule", "(aᵐ)ⁿ = aᵐⁿ"),
                f("Log product", "log(xy) = log x + log y"),
                f("Log power", "log(xⁿ) = n log x"),
                f("Change of base", "logₐ x = ln x / ln a"),
            ]),
            FormulaGroup(title: "Sequences", items: [
                f("Arithmetic nth term", "aₙ = a₁ + (n − 1)d"),
                f("Arithmetic sum", "Sₙ = n(a₁ + aₙ) / 2"),
                f("Geometric nth term", "aₙ = a₁ rⁿ⁻¹"),
                f("Geometric sum", "Sₙ = a₁(1 − rⁿ) / (1 − r)"),
                f("Infinite geometric", "S∞ = a₁ / (1 − r),  |r| < 1"),
                f("Binomial theorem", "(a + b)ⁿ = Σ C(n,k) aⁿ⁻ᵏ bᵏ"),
            ]),
        ]
        case .calculus: return [
            FormulaGroup(title: "Derivatives", items: [
                f("Definition", "f′(x) = lim_{h→0} (f(x+h) − f(x)) / h"),
                f("Power rule", "d/dx xⁿ = n xⁿ⁻¹"),
                f("Product rule", "(uv)′ = u′v + uv′"),
                f("Quotient rule", "(u/v)′ = (u′v − uv′) / v²"),
                f("Chain rule", "dy/dx = dy/du · du/dx"),
                f("Exponential", "d/dx eˣ = eˣ"),
                f("Log", "d/dx ln x = 1/x"),
                f("Trig", "d/dx sin x = cos x,  d/dx cos x = −sin x"),
            ]),
            FormulaGroup(title: "Integrals", items: [
                f("Power rule", "∫ xⁿ dx = xⁿ⁺¹ / (n+1) + C"),
                f("1/x", "∫ 1/x dx = ln|x| + C"),
                f("Exponential", "∫ eˣ dx = eˣ + C"),
                f("By parts", "∫ u dv = uv − ∫ v du"),
                f("Fundamental theorem", "∫ₐᵇ f(x) dx = F(b) − F(a)"),
            ]),
            FormulaGroup(title: "Series & limits", items: [
                f("Taylor series", "f(x) = Σ f⁽ⁿ⁾(a)(x − a)ⁿ / n!"),
                f("eˣ series", "eˣ = 1 + x + x²/2! + x³/3! + …"),
                f("Special limit", "lim_{x→0} sin x / x = 1"),
                f("e limit", "lim_{n→∞} (1 + 1/n)ⁿ = e"),
            ]),
        ]
        case .geometry: return [
            FormulaGroup(title: "Trigonometry", items: [
                f("Pythagoras", "a² + b² = c²"),
                f("Identity", "sin²θ + cos²θ = 1"),
                f("Tangent", "tan θ = sin θ / cos θ"),
                f("Sine rule", "a / sin A = b / sin B = c / sin C"),
                f("Cosine rule", "c² = a² + b² − 2ab cos C"),
                f("Double angle", "sin 2θ = 2 sin θ cos θ"),
                f("Compound angle", "sin(A ± B) = sin A cos B ± cos A sin B"),
            ]),
            FormulaGroup(title: "Areas & volumes", items: [
                f("Circle area", "A = πr²"),
                f("Circumference", "C = 2πr"),
                f("Triangle", "A = ½ ab sin C"),
                f("Sphere volume", "V = ⁴⁄₃ πr³"),
                f("Sphere surface", "A = 4πr²"),
                f("Cylinder", "V = πr²h"),
                f("Cone", "V = ⅓ πr²h"),
            ]),
            FormulaGroup(title: "Coordinates", items: [
                f("Distance", "d = √((x₂ − x₁)² + (y₂ − y₁)²)"),
                f("Gradient", "m = (y₂ − y₁) / (x₂ − x₁)"),
                f("Line", "y − y₁ = m(x − x₁)"),
                f("Circle", "(x − a)² + (y − b)² = r²"),
            ]),
        ]
        case .linear: return [
            FormulaGroup(title: "Vectors", items: [
                f("Dot product", "a · b = |a||b| cos θ"),
                f("Magnitude", "|a| = √(a₁² + a₂² + a₃²)"),
                f("Cross product", "|a × b| = |a||b| sin θ"),
                f("Projection", "proj_b a = (a · b / |b|²) b"),
            ]),
            FormulaGroup(title: "Matrices", items: [
                f("2×2 determinant", "det A = ad − bc"),
                f("2×2 inverse", "A⁻¹ = 1/(ad − bc) [d −b; −c a]"),
                f("Eigenvalues", "det(A − λI) = 0"),
                f("Eigenvector", "Av = λv"),
                f("Transpose product", "(AB)ᵀ = BᵀAᵀ"),
            ]),
        ]
        case .mechanics: return [
            FormulaGroup(title: "Kinematics (SUVAT)", items: [
                f("Velocity", "v = u + at"),
                f("Displacement", "s = ut + ½at²"),
                f("No time", "v² = u² + 2as"),
                f("Average", "s = ½(u + v)t"),
            ]),
            FormulaGroup(title: "Dynamics", items: [
                f("Newton's 2nd law", "F = ma"),
                f("Weight", "W = mg"),
                f("Momentum", "p = mv"),
                f("Impulse", "J = FΔt = Δp"),
                f("Friction", "F ≤ μR"),
                f("Hooke's law", "F = −kx"),
            ]),
            FormulaGroup(title: "Energy & power", items: [
                f("Kinetic energy", "Eₖ = ½mv²"),
                f("Potential energy", "Eₚ = mgh"),
                f("Work", "W = Fs cos θ"),
                f("Power", "P = W / t = Fv"),
                f("Elastic energy", "E = ½kx²"),
            ]),
            FormulaGroup(title: "Circular & gravity", items: [
                f("Centripetal accel.", "a = v² / r = ω²r"),
                f("Angular velocity", "ω = 2π / T"),
                f("Gravitation", "F = Gm₁m₂ / r²"),
                f("Torque", "τ = rF sin θ"),
            ]),
        ]
        case .em: return [
            FormulaGroup(title: "Circuits", items: [
                f("Ohm's law", "V = IR"),
                f("Power", "P = IV = I²R = V²/R"),
                f("Charge", "Q = It"),
                f("Series resistors", "R = R₁ + R₂ + …"),
                f("Parallel resistors", "1/R = 1/R₁ + 1/R₂ + …"),
                f("Kirchhoff current", "Σ I_in = Σ I_out"),
                f("Kirchhoff voltage", "Σ V = 0 around a loop"),
            ]),
            FormulaGroup(title: "Fields", items: [
                f("Coulomb's law", "F = kq₁q₂ / r²"),
                f("Electric field", "E = F / q = V / d"),
                f("Capacitance", "C = Q / V"),
                f("Capacitor energy", "E = ½CV²"),
                f("Force on wire", "F = BIL sin θ"),
                f("Force on charge", "F = qvB"),
                f("Faraday's law", "ε = −N dΦ/dt"),
            ]),
        ]
        case .waves: return [
            FormulaGroup(title: "Waves", items: [
                f("Wave equation", "v = fλ"),
                f("Period", "T = 1 / f"),
                f("Doppler", "f′ = f (v ± v₀) / (v ∓ vₛ)"),
                f("Double slit", "λ = ax / D"),
                f("Grating", "d sin θ = nλ"),
            ]),
            FormulaGroup(title: "Optics", items: [
                f("Refractive index", "n = c / v"),
                f("Snell's law", "n₁ sin θ₁ = n₂ sin θ₂"),
                f("Critical angle", "sin C = 1 / n"),
                f("Thin lens", "1/f = 1/u + 1/v"),
                f("Magnification", "m = v / u"),
            ]),
        ]
        case .thermo: return [
            FormulaGroup(title: "Thermodynamics", items: [
                f("Ideal gas", "pV = nRT"),
                f("Ideal gas (molecules)", "pV = NkT"),
                f("Specific heat", "Q = mcΔT"),
                f("Latent heat", "Q = mL"),
                f("First law", "ΔU = Q − W"),
                f("Mean KE", "½m⟨c²⟩ = ³⁄₂ kT"),
                f("Efficiency", "η = 1 − T_c / T_h"),
            ]),
        ]
        case .modern: return [
            FormulaGroup(title: "Quantum", items: [
                f("Photon energy", "E = hf = hc / λ"),
                f("Photoelectric", "hf = φ + Eₖ,max"),
                f("de Broglie", "λ = h / p"),
                f("Uncertainty", "Δx Δp ≥ ħ / 2"),
            ]),
            FormulaGroup(title: "Relativity & nuclear", items: [
                f("Mass–energy", "E = mc²"),
                f("Lorentz factor", "γ = 1 / √(1 − v²/c²)"),
                f("Time dilation", "t = γt₀"),
                f("Radioactive decay", "N = N₀ e^(−λt)"),
                f("Half-life", "t½ = ln 2 / λ"),
            ]),
        ]
        }
    }

    static let symbols: [String] = [
        "+", "−", "×", "÷", "=", "≠", "≈", "±", "≤", "≥", "<", ">",
        "√", "∛", "²", "³", "ⁿ", "⁻¹", "½", "∞", "π", "e",
        "∫", "∬", "∮", "∑", "∏", "∂", "∇", "Δ", "d/dx", "lim",
        "→", "⇒", "⇔", "∈", "∉", "⊂", "∪", "∩", "∅", "∀", "∃", "ℝ", "ℕ", "ℤ", "ℂ",
        "α", "β", "γ", "δ", "ε", "θ", "λ", "μ", "ρ", "σ", "τ", "φ", "ω", "Ω", "Φ", "Ψ",
        "°", "∠", "⊥", "∥", "·", "⃗", "ħ", "∝",
    ]

    static let units: [String] = ["m", "s", "kg", "N", "J", "W", "Pa", "Hz", "C", "V", "A", "Ω", "T", "K", "mol", "m/s", "m/s²", "N·m", "eV"]

    static let constants: [Formula] = [
        f("Gravity (Earth)", "g = 9.81 m/s²"),
        f("Speed of light", "c = 3.00 × 10⁸ m/s"),
        f("Planck", "h = 6.63 × 10⁻³⁴ J·s"),
        f("Reduced Planck", "ħ = 1.05 × 10⁻³⁴ J·s"),
        f("Gravitational", "G = 6.67 × 10⁻¹¹ N·m²/kg²"),
        f("Elementary charge", "e = 1.60 × 10⁻¹⁹ C"),
        f("Electron mass", "mₑ = 9.11 × 10⁻³¹ kg"),
        f("Proton mass", "mₚ = 1.67 × 10⁻²⁷ kg"),
        f("Boltzmann", "k = 1.38 × 10⁻²³ J/K"),
        f("Avogadro", "Nₐ = 6.02 × 10²³ mol⁻¹"),
        f("Gas constant", "R = 8.31 J/(mol·K)"),
        f("Coulomb constant", "k = 8.99 × 10⁹ N·m²/C²"),
        f("Permittivity", "ε₀ = 8.85 × 10⁻¹² F/m"),
        f("Permeability", "μ₀ = 4π × 10⁻⁷ H/m"),
    ]
}
