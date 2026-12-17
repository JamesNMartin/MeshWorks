import Foundation

/// A named global variable, e.g. `thickness = 8` or `wall = thickness/4`.
struct Variable: Codable, Equatable {
    var name: String
    var expression: String
}

enum ExpressionError: Error, LocalizedError {
    case syntax(String), unknown(String), domain(String)
    var errorDescription: String? {
        switch self {
        case .syntax(let s): return "Check the expression near “\(s)”."
        case .unknown(let s): return "“\(s)” is not a defined variable."
        case .domain(let s): return "“\(s)” gives a value that is not a finite number."
        }
    }
}

/// Recursive-descent evaluator: numbers, variables, + - * / ^, parentheses,
/// unary minus and functions. Trigonometry uses degrees, like CAD dimensions.
struct Expression {
    private let chars: [Character]
    private var i = 0
    private let vars: [String:Double]

    static func evaluate(_ text:String,_ vars:[String:Double] = [:]) throws -> Double {
        var parser = Expression(chars:Array(text),vars:vars)
        let value = try parser.sum()
        parser.skip()
        guard parser.i == parser.chars.count else { throw ExpressionError.syntax(String(parser.chars[parser.i...].prefix(8))) }
        guard value.isFinite else { throw ExpressionError.domain(text) }
        return value
    }
    static func isName(_ s:String) -> Bool {
        guard let first = s.first, first.isLetter || first == "_", s.count <= 40 else { return false }
        return s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" } && !functions.keys.contains(s.lowercased()) && s.lowercased() != "pi"
    }
    private init(chars:[Character],vars:[String:Double]) { self.chars = chars; self.vars = vars }

    private static let functions: [String:([Double]) -> Double?] = [
        "sin": { $0.count == 1 ? sin($0[0] * .pi/180) : nil },
        "cos": { $0.count == 1 ? cos($0[0] * .pi/180) : nil },
        "tan": { $0.count == 1 ? tan($0[0] * .pi/180) : nil },
        "asin": { $0.count == 1 ? asin($0[0])*180 / .pi : nil },
        "acos": { $0.count == 1 ? acos($0[0])*180 / .pi : nil },
        "atan": { $0.count == 1 ? atan($0[0])*180 / .pi : nil },
        "sqrt": { $0.count == 1 ? sqrt($0[0]) : nil },
        "abs": { $0.count == 1 ? abs($0[0]) : nil },
        "round": { $0.count == 1 ? $0[0].rounded() : nil },
        "floor": { $0.count == 1 ? floor($0[0]) : nil },
        "ceil": { $0.count == 1 ? ceil($0[0]) : nil },
        "min": { $0.isEmpty ? nil : $0.min() },
        "max": { $0.isEmpty ? nil : $0.max() }
    ]

    private mutating func skip() { while i < chars.count && chars[i].isWhitespace { i += 1 } }
    private mutating func eat(_ c:Character) -> Bool {
        skip()
        if i < chars.count && chars[i] == c { i += 1; return true }
        return false
    }
    private var rest: String { String(chars[min(i,chars.count)...].prefix(8)) }

    private mutating func sum() throws -> Double {
        var v = try product()
        while true {
            if eat("+") { v += try product() }
            else if eat("-") { v -= try product() }
            else { return v }
        }
    }
    private mutating func product() throws -> Double {
        var v = try power()
        while true {
            if eat("*") { v *= try power() }
            else if eat("/") { v /= try power() }
            else { return v }
        }
    }
    private mutating func power() throws -> Double {
        let base = try unary()
        if eat("^") { return pow(base,try power()) }
        return base
    }
    private mutating func unary() throws -> Double {
        if eat("-") { return -(try unary()) }
        if eat("+") { return try unary() }
        return try atom()
    }
    private mutating func atom() throws -> Double {
        skip()
        guard i < chars.count else { throw ExpressionError.syntax("end") }
        if eat("(") {
            let v = try sum()
            guard eat(")") else { throw ExpressionError.syntax(rest) }
            return v
        }
        let c = chars[i]
        if c.isNumber || c == "." {
            let start = i
            while i < chars.count && (chars[i].isNumber || chars[i] == ".") { i += 1 }
            if i < chars.count && (chars[i] == "e" || chars[i] == "E") {
                let mark = i
                i += 1
                if i < chars.count && (chars[i] == "-" || chars[i] == "+") { i += 1 }
                if i < chars.count && chars[i].isNumber { while i < chars.count && chars[i].isNumber { i += 1 } } else { i = mark }
            }
            guard let v = Double(String(chars[start..<i])) else { throw ExpressionError.syntax(String(chars[start..<i])) }
            return v
        }
        if c.isLetter || c == "_" {
            let start = i
            while i < chars.count && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_") { i += 1 }
            let name = String(chars[start..<i])
            if eat("(") {
                guard let f = Expression.functions[name.lowercased()] else { throw ExpressionError.unknown(name) }
                var args = [Double]()
                if !eat(")") {
                    repeat { args.append(try sum()) } while eat(",")
                    guard eat(")") else { throw ExpressionError.syntax(rest) }
                }
                guard let v = f(args) else { throw ExpressionError.syntax(name) }
                return v
            }
            if name.lowercased() == "pi" { return .pi }
            guard let v = vars[name] else { throw ExpressionError.unknown(name) }
            return v
        }
        throw ExpressionError.syntax(rest)
    }
}

extension Array where Element == Variable {
    /// Evaluate in order; each variable may use the ones before it.
    func values() throws -> [String:Double] {
        var env = [String:Double]()
        for v in self {
            guard Expression.isName(v.name), env[v.name] == nil else { throw ExpressionError.syntax(v.name) }
            env[v.name] = try Expression.evaluate(v.expression,env)
        }
        return env
    }
}

/// A SolidWorks-style configuration: a named variant of the part that
/// overrides global variables and suppresses chosen features.
struct Configuration: Codable, Equatable {
    var name: String
    /// Variable name → expression used instead of the default.
    var values: [String:String] = [:]
    /// Features (by uid) switched off in this configuration.
    var suppressed: [UUID] = []
    /// Plain (unbound) dimensions set in this configuration only, keyed
    /// "<feature uid>|<dimension>" (dimension from `Feature.bindable`).
    var dimensions: [String:Double]? = nil
    init(name:String,values:[String:String] = [:],suppressed:[UUID] = [],dimensions:[String:Double]? = nil) {
        self.name = name; self.values = values; self.suppressed = suppressed; self.dimensions = dimensions
    }
    static func key(_ uid:UUID,_ dimension:String) -> String { uid.uuidString+"|"+dimension }
    static func parse(_ key:String) -> (UUID,String)? {
        let parts = key.split(separator:"|",maxSplits:1)
        guard parts.count == 2, let uid = UUID(uuidString:String(parts[0])), Feature.bindable.contains(String(parts[1])) else { return nil }
        return (uid,String(parts[1]))
    }
}

extension Feature {
    /// The variables with the active configuration's overrides applied.
    var configuredVariables: [Variable]? {
        guard var vars = variables else { return nil }
        guard let name = activeConfiguration, let config = configurations?.first(where:{ $0.name == name }) else { return vars }
        for k in vars.indices { if let e = config.values[vars[k].name] { vars[k].expression = e } }
        return vars
    }
    /// Dimension overrides to apply now: the active configuration's value,
    /// or the stored Default for any dimension some configuration changes.
    var configuredDimensions: [String:Double] {
        var result = dimensionDefaults ?? [:]
        if let name = activeConfiguration, let config = configurations?.first(where:{ $0.name == name }) {
            for (k,v) in config.dimensions ?? [:] { result[k] = v }
        }
        return result
    }
    var activeConfigurationSuppressed: Set<UUID> {
        guard let name = activeConfiguration, let config = configurations?.first(where:{ $0.name == name }) else { return [] }
        return Set(config.suppressed)
    }
    var configurationsValid: Bool {
        guard let configs = configurations else { return activeConfiguration == nil }
        let names = configs.map { $0.name.trimmingCharacters(in:.whitespaces) }
        guard !names.contains(""), Set(names).count == names.count, configs.count <= 50 else { return false }
        if let a = activeConfiguration, !names.contains(a) { return false }
        let known = Set((variables ?? []).map(\.name))
        let defaults = dimensionDefaults ?? [:]
        guard defaults.allSatisfy({ Configuration.parse($0.key) != nil && $0.value.isFinite && abs($0.value) <= 5000 }) else { return false }
        for c in configs {
            guard Set(c.values.keys).isSubset(of:known) else { return false }
            // Every configured dimension needs a Default to return to.
            guard (c.dimensions ?? [:]).allSatisfy({ defaults[$0.key] != nil && $0.value.isFinite && abs($0.value) <= 5000 }) else { return false }
            var vars = variables ?? []
            for k in vars.indices { if let e = c.values[vars[k].name] { vars[k].expression = e } }
            guard (try? vars.values()) != nil else { return false }
        }
        return true
    }
}

extension Array where Element == Feature {
    /// Switch every equations step to configuration `name` (nil = Default).
    func activating(configuration name:String?) -> [Feature] {
        map { step in
            var s = step
            if s.isEquations { s.activeConfiguration = name.flatMap { n in s.configurations?.contains { $0.name == n } == true ? n : nil } }
            return s
        }
    }
}

extension Feature {
    /// Dimension names that can be bound to an equation.
    /// Bound dimensions measured in the length unit (angles, sweep, draft
    /// and count are not).
    static func isLengthBinding(_ key:String) -> Bool {
        ["width","height","depth","offset","x","y","wall","spacing"].contains(key) || (key.hasPrefix("L") && Int(key.dropFirst()) != nil)
    }
    /// The current document length unit as a `bindingUnit` (nil for mm).
    static var currentBindingUnit:Float? {
        let s = Float(DocumentUnits.current.length.scale)
        return s == 1 ? nil : s
    }
    static let bindable = ["width","height","depth","offset","x","y","angle","sweep","wall","draft","count","spacing"]

    /// Set one bound dimension. Depth keeps its direction unless the value is negative.
    func applying(_ key:String,_ value:Double) -> Feature? {
        let v = Float(value)
        guard v.isFinite, abs(v) <= 5000 else { return nil }
        var f = self
        switch key {
        case "width": f.width = v
        case "height": f.height = v
        case "depth": f.depth = v < 0 ? v : (depth < 0 ? -v : v)
        case "offset": f.offset = v
        case "x": f.center.x = v
        case "y": f.center.y = v
        case "angle": f.angle = v
        case "sweep": f.revolution = v
        case "wall": guard f.shell != nil else { return nil }; f.shell?.thickness = v
        case "draft": f.draft = v
        case "count": guard v >= 1, v <= 12 else { return nil }; f.count = Int(v.rounded())
        case "spacing": f.spacing = v
        default:
            // 3D sketch corner angles: "A1" (between lines 1 and 2), …
            if key.hasPrefix("A"), let n = Int(key.dropFirst()), sketch3D != nil {
                guard let points = sketch3D(corner:n-1,degrees:v) else { return nil }
                f.sketch3D = related3D(points)
                return f
            }
            // 3D sketch line lengths: "L1", "L2", …
            guard key.hasPrefix("L"), let n = Int(key.dropFirst()), sketch3D != nil else { return nil }
            var lengths = sketch3DLengths
            guard lengths.indices.contains(n-1) else { return nil }
            lengths[n-1] = v
            guard let points = sketch3D(withLengths:lengths) else { return nil }
            f.sketch3D = related3D(points)
        }
        return f
    }
}

/// SolidWorks-style design table as CSV: the first column names the
/// configuration, the other columns are global variables. An empty cell
/// keeps the Default value. A row named "Default" is ignored.
enum DesignTable {
    enum Problem: Error, Equatable { case empty, noNameColumn, unknownVariable(String), badRow(Int), duplicate(String), invalidValue(String) }
    static func csv(_ configurations:[Configuration], variables:[Variable]) -> String {
        func cell(_ s:String) -> String { s.contains(",") || s.contains("\"") ? "\"" + s.replacingOccurrences(of:"\"",with:"\"\"") + "\"" : s }
        var lines = [(["Configuration"] + variables.map(\.name)).map(cell).joined(separator:",")]
        lines.append((["Default"] + variables.map(\.expression)).map(cell).joined(separator:","))
        for c in configurations { lines.append(([c.name] + variables.map { c.values[$0.name] ?? "" }).map(cell).joined(separator:",")) }
        return lines.joined(separator:"\n") + "\n"
    }
    static func rows(_ text:String) -> [[String]] {
        var rows = [[String]](), row = [String](), cell = "", quoted = false
        var chars = Array(text.replacingOccurrences(of:"\r\n",with:"\n")), i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" { if i+1 < chars.count && chars[i+1] == "\"" { cell.append("\""); i += 1 } else { quoted = false } }
                else { cell.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," || c == ";" { row.append(cell); cell = "" }
            else if c == "\n" { row.append(cell); rows.append(row); row = []; cell = "" }
            else { cell.append(c) }
            i += 1
        }
        if !cell.isEmpty || !row.isEmpty { row.append(cell); rows.append(row) }
        chars = []
        return rows.map { $0.map { $0.trimmingCharacters(in:.whitespaces) } }.filter { !$0.allSatisfy(\.isEmpty) }
    }
    /// Configurations from a table; suppression lists of configurations with
    /// the same name in `existing` are kept.
    static func parse(_ text:String, variables:[Variable], existing:[Configuration] = []) throws -> [Configuration] {
        let table = rows(text)
        guard let header = table.first else { throw Problem.empty }
        guard header.count >= 1, !header[0].isEmpty else { throw Problem.noNameColumn }
        let known = Set(variables.map(\.name))
        for name in header.dropFirst() where !known.contains(name) { throw Problem.unknownVariable(name) }
        var result = [Configuration]()
        for (r,row) in table.dropFirst().enumerated() {
            guard row.count <= header.count, let name = row.first, !name.isEmpty else { throw Problem.badRow(r+2) }
            if name == "Default" { continue }
            guard !result.contains(where:{ $0.name == name }) else { throw Problem.duplicate(name) }
            var config = existing.first { $0.name == name } ?? Configuration(name:name)
            config.values = [:]
            for (k,value) in row.enumerated().dropFirst() where !value.isEmpty { config.values[header[k]] = value }
            var vars = variables
            for k in vars.indices { if let e = config.values[vars[k].name] { vars[k].expression = e } }
            guard (try? vars.values()) != nil else { throw Problem.invalidValue(name) }
            result.append(config)
        }
        return result
    }
}
