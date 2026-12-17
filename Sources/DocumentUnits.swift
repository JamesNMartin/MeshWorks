import Foundation

/// Document Properties → Units, modelled on SolidWorks. Geometry is always
/// stored in millimetres and degrees; these settings only change how values
/// are shown and typed.
struct DocumentUnits: Codable, Equatable {
    enum System: String, Codable, CaseIterable {
        case mks = "MKS", cgs = "CGS", mmgs = "MMGS", ips = "IPS", custom = "Custom"
        var detail: String {
            switch self {
            case .mks: "meter, kilogram, second"
            case .cgs: "centimeter, gram, second"
            case .mmgs: "millimeter, gram, second"
            case .ips: "inch, pound, second"
            case .custom: "choose each unit"
            }
        }
    }
    enum Length: String, Codable, CaseIterable {
        case millimeters, centimeters, meters, inches, feet
        /// Millimetres in one unit.
        var scale: Double {
            switch self {
            case .millimeters: 1
            case .centimeters: 10
            case .meters: 1000
            case .inches: 25.4
            case .feet: 304.8
            }
        }
        var symbol: String {
            switch self {
            case .millimeters: "mm"
            case .centimeters: "cm"
            case .meters: "m"
            case .inches: "in"
            case .feet: "ft"
            }
        }
    }
    enum Angle: String, Codable, CaseIterable {
        case degrees, radians
        var symbol: String { self == .degrees ? "°" : " rad" }
    }
    enum Mass: String, Codable, CaseIterable {
        case grams, kilograms, pounds
        /// Grams in one unit.
        var scale: Double { self == .grams ? 1 : self == .kilograms ? 1000 : 453.59237 }
        var symbol: String { self == .grams ? "g" : self == .kilograms ? "kg" : "lb" }
    }
    enum Rounding: String, Codable, CaseIterable {
        case halfAwayFromZero = "Round half away from zero"
        case halfTowardZero = "Round half towards zero"
        case halfEven = "Round half to even"
        case truncate = "Truncate without rounding"
    }

    var system: System = .mmgs
    var length: Length = .millimeters
    var lengthDecimals = 2
    var dualLength: Length? = .inches
    var dualDecimals = 3
    var angle: Angle = .degrees
    var angleDecimals = 2
    var mass: Mass = .grams
    var massDecimals = 3
    var rounding: Rounding = .halfAwayFromZero

    static let decimalRange = 0...8

    /// Pick a standard system and its units.
    mutating func apply(_ next: System) {
        system = next
        switch next {
        case .mks: length = .meters; mass = .kilograms; lengthDecimals = 4
        case .cgs: length = .centimeters; mass = .grams; lengthDecimals = 3
        case .mmgs: length = .millimeters; mass = .grams; lengthDecimals = 2
        case .ips: length = .inches; mass = .pounds; lengthDecimals = 3
        case .custom: break
        }
        if next != .custom { dualLength = next == .ips ? .millimeters : .inches }
    }
    /// After changing one unit by hand the system becomes Custom unless it still matches.
    mutating func settle() {
        let matching = System.allCases.first { s in
            guard s != .custom else { return false }
            var t = DocumentUnits(); t.apply(s)
            return t.length == length && t.mass == mass
        }
        system = matching ?? .custom
    }

    var valid: Bool {
        [lengthDecimals,dualDecimals,angleDecimals,massDecimals].allSatisfy(Self.decimalRange.contains)
    }

    // MARK: Conversion
    func toDisplay(mm value: Double) -> Double { value/length.scale }
    func fromDisplay(_ value: Double) -> Double { value*length.scale }
    func angleToDisplay(degrees: Double) -> Double { angle == .degrees ? degrees : degrees * .pi/180 }
    func angleFromDisplay(_ value: Double) -> Double { angle == .degrees ? value : value*180 / .pi }

    // MARK: Formatting
    func round(_ value: Double, decimals: Int) -> Double {
        let p = pow(10, Double(decimals))
        let x = value*p
        let r: Double
        switch rounding {
        case .halfAwayFromZero: r = x.rounded(.toNearestOrAwayFromZero)
        case .halfEven: r = x.rounded(.toNearestOrEven)
        case .truncate: r = x.rounded(.towardZero)
        case .halfTowardZero:
            let f = x.rounded(.towardZero)
            r = abs(x-f) > 0.5+1e-9 ? x.rounded(.awayFromZero) : f
        }
        return r/p
    }
    func number(_ value: Double, decimals: Int) -> String {
        let v = round(value, decimals: decimals)
        return String(format: "%.\(decimals)f", v == 0 ? 0 : v)
    }
    /// Length in the document unit, e.g. "12.70 mm".
    func length(_ mm: Double, symbol: Bool = true) -> String {
        number(toDisplay(mm: mm), decimals: lengthDecimals) + (symbol ? " " + length.symbol : "")
    }
    /// Secondary (dual dimension) length, e.g. "0.500 in", or nil.
    func dual(_ mm: Double) -> String? {
        guard let dualLength, dualLength != length else { return nil }
        return number(mm/dualLength.scale, decimals: dualDecimals) + " " + dualLength.symbol
    }
    func angle(_ degrees: Double) -> String {
        number(angleToDisplay(degrees: degrees), decimals: angleDecimals) + angle.symbol
    }
    func area(_ mm2: Double) -> String {
        number(mm2/(length.scale*length.scale), decimals: lengthDecimals) + " " + length.symbol + "²"
    }
    func volume(_ mm3: Double) -> String {
        number(mm3/pow(length.scale,3), decimals: lengthDecimals) + " " + length.symbol + "³"
    }
    func mass(_ grams: Double) -> String {
        number(grams/mass.scale, decimals: massDecimals) + " " + mass.symbol
    }
    /// Parse a typed length in the document unit (a trailing unit symbol overrides it).
    func parseLength(_ text: String) -> Double? {
        var t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        var unit = length
        for u in Length.allCases.sorted(by: { $0.symbol.count > $1.symbol.count }) where t.lowercased().hasSuffix(u.symbol) {
            unit = u
            t = String(t.dropLast(u.symbol.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        guard let v = Self.parseNumber(t) else { return nil }
        return v*unit.scale
    }
    /// A typed number, or calculator arithmetic such as "40/3+2" or
    /// "2×(5−1)" (the keypad's × ÷ − are accepted).
    static func parseNumber(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if let v = Double(t) { return v.isFinite ? v : nil }
        guard !t.isEmpty, !t.hasPrefix("=") else { return nil }
        let math = t.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: "−", with: "-")
        guard let v = try? Expression.evaluate(math), v.isFinite else { return nil }
        return v
    }

    // MARK: Storage
    /// Units live beside the part file ("Name.meshworks.units") so the part format stays unchanged.
    static func url(for document: URL) -> URL { document.appendingPathExtension("units") }
    static func load(for document: URL) -> DocumentUnits {
        guard let data = try? Data(contentsOf: url(for: document)),
              let units = try? JSONDecoder().decode(DocumentUnits.self, from: data), units.valid else { return .newDocumentDefault }
        return units
    }
    func save(for document: URL) throws {
        try JSONEncoder().encode(self).write(to: Self.url(for: document), options: .atomic)
    }
    /// Units new documents start with (the "template").
    static var newDocumentDefault: DocumentUnits {
        get {
            guard let data = UserDefaults.standard.data(forKey: "MeshWorksDefaultUnits"),
                  let u = try? JSONDecoder().decode(DocumentUnits.self, from: data), u.valid else { return DocumentUnits() }
            return u
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "MeshWorksDefaultUnits") }
    }
    /// Units of the document open in the workspace.
    nonisolated(unsafe) static var current = DocumentUnits()
}

extension DocumentUnits {
    /// A length in the document unit for drawing notes: value only, at the
    /// document's length decimals with trailing zeros dropped ("6", "0.236").
    static func note(_ mm: Float) -> String {
        let f = pow(10, Double(max(0, min(6, current.lengthDecimals))))
        let v = (current.toDisplay(mm: Double(mm))*f).rounded()/f
        return String(format: "%g", v)
    }
}
