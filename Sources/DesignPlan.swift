import Foundation
import simd

/// A simple, checkable description of a part, as the on-device model
/// returns it. Converted into the same linked sketch + feature steps a
/// person would build, so the result is fully editable afterwards.
///
/// Coordinates: millimetres, origin at the centre of the base's bottom
/// face, X to the right, Y to the back, Z up.
struct DesignPlan: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case base, boss, cut, hole }
    enum Shape: String, Codable, CaseIterable { case rectangle, circle, slot, hexagon }
    /// Which face of the base a feature is on. Side faces: front is −Y,
    /// back +Y, right +X, left −X; `x` (front/back) or `y` (left/right) is
    /// the position across the face and `z` the height above the bottom.
    enum Side: String, Codable, CaseIterable { case top, front, back, left, right }
    struct Step: Codable, Equatable {
        var kind: Kind
        var shape: Shape
        var name: String?
        /// Width (X) and length (Y); a circle or hexagon uses `width` as diameter.
        var width: Double
        var length: Double?
        /// Height of a base or boss, or depth of a blind cut. Cuts and holes
        /// with no depth go through everything below.
        var height: Double?
        var x: Double = 0
        var y: Double = 0
        /// Copies in a grid: columns along X, rows along Y.
        var columns: Int?
        var rows: Int?
        var spacingX: Double?
        var spacingY: Double?
        /// Copies around the Z axis on a circle of this radius (bolt circle).
        var circularCount: Int?
        var circleRadius: Double?
        /// Rounded vertical corners (rectangles and hexagons).
        var cornerRadius: Double?
        var face: Side? = nil
        var z: Double? = nil
        var onSide: Bool { face != nil && face != .top }
    }
    var name: String
    var material: String?
    var steps: [Step]
    /// A turned (lathe) part: diameter sections stacked up Z from the
    /// bottom. When present they replace the base block with one revolve.
    struct Section: Codable, Equatable { var diameter: Double; var length: Double }
    var turned: [Section]? = nil
    /// Features the prompt mentions that the draft lacks (set by sanitized).
    var missing: [String]?
    /// Features filled in with default sizes because the model left them out.
    var added: [String]?

    /// Repair what small language models commonly get wrong before building:
    /// a base duplicated as a boss, a cut that removes the whole footprint,
    /// duplicate features, holes or patterns outside the base, a round part
    /// drawn square, and features the prompt never mentions.
    func sanitized(prompt: String, fixedBase: Bool = false) -> DesignPlan {
        var plan = self
        let text = prompt.lowercased()
        guard var base = plan.steps.first(where: { $0.kind == .base }) else { return plan }
        let words = Set(text.split(whereSeparator: { !$0.isLetter }).map(String.init))
        // Editing an existing part: its size is the base, never reshaped.
        let round = !fixedBase && !words.isDisjoint(with: ["round", "disc", "disk", "circular", "flange", "washer", "cylinder", "puck"])
        if round && base.shape == .rectangle { base.shape = .circle }
        // Sizes the prompt states win over the model's (it sometimes
        // shrinks or swaps them).
        if !fixedBase {
            let stated = Self.statedBase(in: prompt)
            if let w = stated.width { base.width = w }
            if let l = stated.length { base.length = l }
            if let h = stated.height { base.height = h }
        }
        if base.shape == .circle || base.shape == .hexagon { base.length = base.width }
        if base.shape != .rectangle && base.shape != .hexagon { base.cornerRadius = nil }
        let wantsRound = !fixedBase && ["rounded", "fillet", "radius", "radii", "round corners"].contains(where: { text.contains($0) })
        if !wantsRound || base.shape == .circle { base.cornerRadius = nil }
        else if (base.cornerRadius ?? 0) < 0.5 { base.cornerRadius = (min(base.width, base.length ?? base.width)*0.1).rounded() }
        let bw = base.width, bl = base.length ?? base.width, bh = base.height ?? 10
        let half = (x: bw/2, y: bl/2)
        let mentions = (
            bolt: ["bolt", "circle of", "pcd", "evenly"].contains { text.contains($0) },
            bore: ["bore", "centre hole", "center hole", "central hole", "middle"].contains { text.contains($0) },
            corner: text.contains("corner"),
            slot: text.contains("slot"),
            boss: ["boss", "post", "pillar", "standoff", "hub", "raised", "peg"].contains { text.contains($0) })
        var kept = [Step]()
        // Single features first, so a bolt circle can clear an already-sized bore.
        let ordered = plan.steps.filter { ($0.circularCount ?? 1) <= 1 } + plan.steps.filter { ($0.circularCount ?? 1) > 1 }
        for var s in ordered where s.kind != .base {
            let w = s.width, l = s.shape == .circle || s.shape == .hexagon ? s.width : (s.length ?? s.width)
            if s.onSide {
                // A side feature: keep it on its face; depth = the face's
                // thickness through means through.
                let across = s.face == .front || s.face == .back ? bw : bl
                let through = s.face == .front || s.face == .back ? bl : bw
                if w >= across*0.9 && l >= bh*0.9 { continue }
                if s.kind == .boss && !mentions.boss { continue }
                if s.kind == .hole { s.shape = .circle; s.length = nil; if s.width < 2.5 { s.width = max(3, (min(across, bh)*0.15).rounded()) } }
                if s.kind != .boss, let h = s.height, h >= through - 0.01 { s.height = nil }
                s.columns = nil; s.rows = nil; s.circularCount = nil; s.circleRadius = nil
                let pos = s.face == .front || s.face == .back ? s.x : s.y
                let clamped = min(max(pos, -across/2 + w/2 + 1), across/2 - w/2 - 1)
                if s.face == .front || s.face == .back { s.x = clamped; s.y = 0 } else { s.y = clamped; s.x = 0 }
                s.z = min(max(s.z ?? bh/2, l/2 + 0.5), bh - l/2 - 0.5)
                kept.append(s)
                continue
            }
            // Same footprint as the base: a duplicate boss or a cut that erases it.
            if w >= bw*0.9 && l >= bl*0.9 { continue }
            let name = (s.name ?? "").lowercased()
            if (s.circularCount ?? 1 > 1 || name.contains("bolt")) && !mentions.bolt { continue }
            if name.contains("bore") && !mentions.bore { continue }
            if name.contains("corner") && !mentions.corner { continue }
            if s.shape == .slot && !mentions.slot { continue }
            if s.kind == .boss && !mentions.boss { continue }
            if s.kind == .hole {
                s.shape = .circle; s.length = nil
                // Sizes the prompt states win; tiny holes get a usable default.
                let central = (s.columns ?? 1) <= 1 && (s.rows ?? 1) <= 1 && (s.circularCount ?? 1) <= 1
                if central, name.contains("bore") || name.contains("cent"), let d = Self.size(before: ["bore", "centre hole", "center hole"], in: text) { s.width = d }
                else if !central, let d = Self.size(before: ["hole", "holes"], in: text) { s.width = d }
                else if s.width < 2.5 { s.width = max(3, (min(bw, bl)*0.08).rounded()) }
            }
            // Depth equal to the base thickness means through.
            if s.kind != .boss, let h = s.height, h >= bh - 0.01 { s.height = nil }
            if let c = s.circularCount, c > 1 {
                s.columns = nil; s.rows = nil; s.spacingX = nil; s.spacingY = nil
                let outer = min(half.x, half.y) - w/2 - 1
                var bore: Double = 0
                for k in kept where k.kind == .hole && (k.circularCount ?? 1) <= 1 && (k.columns ?? 1) <= 1 && (k.rows ?? 1) <= 1
                    && abs(k.x) < 0.01 && abs(k.y) < 0.01 && k.width < min(bw, bl)*0.8 { bore = max(bore, k.width/2) }
                let inner = bore + w/2 + 1
                guard outer > inner || outer > w/2 else { continue }
                var r = s.circleRadius ?? (inner+outer)/2
                if r < inner || r > outer { r = outer > inner ? (inner+outer)/2 : outer }
                s.circleRadius = r
                s.x = 0; s.y = 0
            } else {
                let cols = max(s.columns ?? 1, 1), rows = max(s.rows ?? 1, 1)
                // A grid must fit inside the base with a small margin.
                if cols > 1 { let limit = bw - w - 2; s.spacingX = min(s.spacingX ?? limit, limit/Double(cols-1)*Double(cols-1)/Double(cols-1)); if s.spacingX! <= w { s.spacingX = limit } }
                if rows > 1 { let limit = bl - l - 2; s.spacingY = min(s.spacingY ?? limit, limit); if s.spacingY! <= l { s.spacingY = limit } }
                if cols > 1 || rows > 1 { s.x = 0; s.y = 0 }
                else {
                    s.x = min(max(s.x, -half.x + w/2 + 1), half.x - w/2 - 1)
                    s.y = min(max(s.y, -half.y + l/2 + 1), half.y - l/2 - 1)
                }
            }
            // Duplicate of a kept feature.
            if kept.contains(where: { $0.kind == s.kind && abs($0.width - s.width) < 0.01 && abs($0.x - s.x) < 0.01 && abs($0.y - s.y) < 0.01 && $0.circularCount == s.circularCount && $0.columns == s.columns }) { continue }
            kept.append(s)
        }
        plan.steps = [base] + kept
        if let t = plan.turned {
            // Clamp, merge equal neighbours, at most 8 sections.
            var merged = [Section]()
            for s in t.prefix(8) {
                let d = min(max(s.diameter, 1), 500), l = min(max(s.length, 0.5), 500)
                if let last = merged.last, abs(last.diameter - d) < 0.01 { merged[merged.count-1].length += l } else { merged.append(Section(diameter: d, length: l)) }
            }
            plan.turned = merged.isEmpty ? nil : merged
        }
        // Say what the prompt asked for that the draft lacks.
        let has = { (test: (Step) -> Bool) in kept.contains(where: test) }
        var missing = [String]()
        if mentions.slot && !has({ $0.shape == .slot }) { missing.append("slot") }
        if mentions.bore && !has({ $0.kind == .hole && ($0.circularCount ?? 1) <= 1 && ($0.columns ?? 1) <= 1 }) { missing.append("bore") }
        if mentions.bolt && !has({ ($0.circularCount ?? 1) > 1 }) { missing.append("bolt circle") }
        if mentions.corner && text.contains("hole") && !has({ ($0.columns ?? 1) > 1 }) { missing.append("corner holes") }
        if mentions.boss && !has({ $0.kind == .boss }) { missing.append("boss") }
        plan.missing = missing.isEmpty ? nil : missing
        // Fill the common omissions with sized defaults, then clean again.
        let side = min(bw, bl)
        var filled = [Step]()
        for item in missing {
            switch item {
            case "corner holes":
                let d = Self.size(before: ["hole", "holes"], in: text) ?? max(3, (side*0.08).rounded())
                let inset = max(d, (side*0.12).rounded())
                filled.append(Step(kind: .hole, shape: .circle, name: "Corner Holes", width: d, columns: 2, rows: 2, spacingX: bw - 2*inset, spacingY: bl - 2*inset))
            case "bore":
                filled.append(Step(kind: .hole, shape: .circle, name: "Centre Bore", width: Self.size(before: ["bore", "centre hole", "center hole"], in: text) ?? (side*0.3).rounded()))
            case "bolt circle":
                let numbers = ["three": 3, "four": 4, "five": 5, "six": 6, "eight": 8, "3": 3, "4": 4, "5": 5, "6": 6, "8": 8]
                let tokens = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
                let at = tokens.firstIndex(of: "bolt") ?? 0
                let count = (at > 0 ? numbers[tokens[at-1]] : nil) ?? 4
                filled.append(Step(kind: .hole, shape: .circle, name: "Bolt Holes", width: Self.size(before: ["bolt holes", "bolt hole"], in: text) ?? max(3, (side*0.08).rounded()), circularCount: count))
            case "slot":
                filled.append(Step(kind: .cut, shape: .slot, name: "Slot", width: (bw*0.4).rounded(), length: max(4, (bl*0.1).rounded())))
            default: break
            }
        }
        if !filled.isEmpty {
            var again = plan
            again.steps += filled
            again.missing = nil
            var cleaned = again.sanitized(prompt: prompt, fixedBase: fixedBase)
            cleaned.added = filled.compactMap(\.name)
            return cleaned
        }
        return plan
    }
    /// Base sizes the prompt states, in mm: "60 × 40 × 5 mm", "60 x 40 mm …
    /// 5 mm thick", "80 mm across", "Ø80", "8 mm thick/tall/high".
    static func statedBase(in text: String) -> (width: Double?, length: Double?, height: Double?) {
        let t = text.lowercased().replacingOccurrences(of: "×", with: "x").replacingOccurrences(of: ",", with: " ")
        func unit(_ u: String) -> Double { u.hasPrefix("in") || u == "\"" ? 25.4 : u == "cm" ? 10 : 1 }
        func match(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
            return (1..<m.numberOfRanges).map { k in Range(m.range(at: k), in: t).map { String(t[$0]) } ?? "" }
        }
        let num = "([0-9]+(?:\\.[0-9]+)?)\\s*(mm|cm|inches|inch|in|\")?"
        // Not a feature's size ("Ø6 holes", "8 mm diameter bore").
        let feature = "(?![0-9.])(?!\\s*(?:[a-z]+\\s+)?(?:holes?|bores?|bolts?|slots?|boss|posts?|pins?|pockets?|counterbores?)\\b)"
        var w: Double?, l: Double?, h: Double?
        if let g = match(num + "\\s*(?:x|by)\\s*" + num + "(?:\\s*(?:x|by)\\s*" + num + ")?") {
            // A unit written once at the end applies to all three.
            let last = [g[5], g[3], g[1]].first { !$0.isEmpty } ?? "mm"
            func v(_ n: String, _ u: String) -> Double? { Double(n).map { $0 * unit(u.isEmpty ? last : u) } }
            w = v(g[0], g[1]); l = v(g[2], g[3])
            if !g[4].isEmpty { h = v(g[4], g[5]) }
        } else if let g = match("(?:ø|⌀|diameter(?: of)?)\\s*" + num + feature) ?? match(num + "\\s*(?:across|diameter|wide|dia\\b)" + feature) {
            w = Double(g[0]).map { $0 * unit(g[1]) }
        }
        if h == nil, let g = match(num + "\\s*(?:thick|tall|high|deep|thickness)") { h = Double(g[0]).map { $0 * unit(g[1]) } }
        func ok(_ v: Double?) -> Double? { v.flatMap { (0.5...2000).contains($0) ? $0 : nil } }
        return (ok(w), ok(l), ok(h))
    }
    /// "a 30 mm bore", "6mm holes", "Ø8 holes" → the number before the noun.
    static func size(before nouns: [String], in text: String) -> Double? {
        for noun in nouns {
            let pattern = "(?:ø|⌀)?\\s*([0-9]+(?:\\.[0-9]+)?)\\s*(?:mm)?\\s*(?:[a-z.]+\\s+){0,2}" + NSRegularExpression.escapedPattern(for: noun) + "\\b"
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let r = Range(m.range(at: 1), in: text), let v = Double(text[r]), (0.5...500).contains(v) else { continue }
            return v
        }
        return nil
    }

    struct Result {
        var steps: [Feature]
        var notes: [String]
    }

    /// Build linked sketch + feature steps. Steps that would be invalid are
    /// skipped with a note instead of failing the whole design.
    /// The plan as a base block plus a size-only description, for asking the
    /// model to add to an existing part (Edit with AI).
    static func baseStep(for part: [Feature]) -> Step? {
        let b = part.rebuild().bounds
        guard b.low.x.isFinite, b.high.x > b.low.x else { return nil }
        let s = b.high - b.low
        return Step(kind: .base, shape: .rectangle, name: "Existing Part", width: Double(s.x), length: Double(s.y), height: Double(s.z))
    }
    /// `existing`: add the plan's features to this part instead of a new base
    /// (Edit with AI). Positions are then from the centre of its footprint,
    /// side faces are its bounding faces and `z` is above its bottom.
    func features(existing: [Feature] = []) -> Result? {
        var out = [Feature]()
        var notes = [String]()
        var top: Float = 0          // highest solid so far
        var baseTop: Float = 0
        var baseSize = (w: Float(0), l: Float(0))
        var origin = V(0, 0, 0)
        if !existing.isEmpty {
            let b = existing.rebuild().bounds
            guard b.low.x.isFinite, b.high.x > b.low.x else { return nil }
            out = existing
            origin = V((b.low.x+b.high.x)/2, (b.low.y+b.high.y)/2, b.low.z)
            top = b.high.z; baseTop = b.high.z - b.low.z
            baseSize = (b.high.x - b.low.x, b.high.y - b.low.y)
        }
        var counts = [Kind: Int]()
        func clamp(_ v: Double, _ lo: Float, _ hi: Float) -> Float { min(max(Float(v), lo), hi) }
        let material = self.material.flatMap { m in SolidMaterial.samples.first { $0.name.lowercased() == m.lowercased() } }
        if let t = turned, !t.isEmpty, existing.isEmpty {
            // Turned base: a stepped profile on Front revolved about Z.
            var pts = [P(0,0)]
            var zAt: Float = 0
            for s in t {
                let r = Float(s.diameter)/2
                if pts.count > 1 || pts.last != P(r,0) { pts.append(P(r,zAt)) }
                zAt += Float(s.length)
                pts.append(P(r,zAt))
            }
            pts.append(P(0,zAt))
            var sketch = Feature(plane: .front)
            sketch.sketch = Sketch(pts)
            sketch.sketchOnly = true; sketch.uid = UUID(); sketch.label = "Turned Profile"
            var f = sketch
            f.sketchOnly = nil; f.uid = UUID(); f.label = "Turned Body"; f.profile = sketch.uid
            f.revolution = 360; f.depth = 10; f.material = material
            if sketch.sketch?.valid == true, f.valid {
                out = [sketch, f]
                baseTop = zAt; top = zAt
                let widest = Float(t.map(\.diameter).max() ?? 1)
                baseSize = (widest, widest)
            } else { notes.append("The turned profile couldn't be built; using the block base instead.") }
        }
        for (k, step) in steps.prefix(24).enumerated() where !(step.kind == .base && !out.isEmpty) {
            counts[step.kind, default: 0] += 1
            let n = counts[step.kind]!
            let fallback = ["base": "Base", "boss": "Boss", "cut": "Cut", "hole": "Holes"][step.kind.rawValue]! + (n > 1 ? " \(n)" : "")
            let label = step.name?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40).description ?? fallback
            let title = label.isEmpty ? fallback : label
            var shape: Profile = switch step.shape {
            case .rectangle: .rectangle
            case .circle: .circle
            case .slot: .slot
            case .hexagon: .hexagon
            }
            if step.kind == .hole { shape = .circle }
            let w = clamp(step.width, 0.5, 2000)
            var h = clamp(step.length ?? step.width, 0.5, 2000)
            if shape == .slot && h > w { h = w }
            let z: Float
            switch step.kind {
            case .base: z = 0
            case .boss: z = top
            case .cut, .hole: z = top
            }
            var sketch = Feature(shape: shape, plane: .top, center: P(Float(step.x) + origin.x, Float(step.y) + origin.y), width: w, height: shape == .circle || shape == .hexagon ? w : h, offset: z)
            // Side faces: Front plane (local x → X, y → Z, offset → −Y) or
            // Right plane (local x → Y, y → Z, offset → X). `inward` is the
            // depth sign that goes into the part.
            var inward: Float = -1
            if step.onSide && step.kind != .base, let face = step.face {
                let zc = Float(step.z ?? Double(baseTop/2)) + origin.z
                switch face {
                case .front: sketch.plane = .front; sketch.offset = baseSize.l/2 - origin.y; sketch.center = P(Float(step.x) + origin.x, zc); inward = -1
                case .back: sketch.plane = .front; sketch.offset = -baseSize.l/2 - origin.y; sketch.center = P(Float(step.x) + origin.x, zc); inward = 1
                case .right: sketch.plane = .right; sketch.offset = baseSize.w/2 + origin.x; sketch.center = P(Float(step.y) + origin.y, zc); inward = -1
                case .left: sketch.plane = .right; sketch.offset = -baseSize.w/2 + origin.x; sketch.center = P(Float(step.y) + origin.y, zc); inward = 1
                case .top: break
                }
            }
            sketch.sketchOnly = true
            sketch.uid = UUID()
            sketch.label = title + " Sketch"
            var f = sketch
            f.sketchOnly = nil; f.picture = nil
            f.uid = UUID()
            f.label = title
            f.profile = sketch.uid
            let side = step.onSide && step.kind != .base
            switch step.kind {
            case .base, .boss:
                f.depth = clamp(step.height ?? 10, 0.1, 2000)*(side ? -inward : 1)
                f.material = material
            case .cut, .hole:
                f.cut = true
                let reach = side ? (sketch.plane == .front ? baseSize.l : baseSize.w) : top
                if let d = step.height, d > 0 { f.depth = (side ? inward : -1)*clamp(d, 0.1, 2000) }
                else { f.depth = (side ? inward : -1)*max(1, reach); f.endCondition = .through }
            }
            if let c = step.circularCount, c > 1 {
                // Bolt circle: put the first copy at the radius, pivot at the origin.
                let r = Float(step.circleRadius ?? Double(hypot(Float(step.x), Float(step.y))))
                sketch.center = P(r, 0)
                f.center = sketch.center
                f.count = min(c, 12)
                f.patternArc = 360
            } else if (step.columns ?? 1) > 1 || (step.rows ?? 1) > 1 {
                let cols = min(max(step.columns ?? 1, 1), 12), rows = min(max(step.rows ?? 1, 1), 3)
                let sx = Float(step.spacingX ?? 20), sy = Float(step.spacingY ?? 20)
                // Centre the grid on (x, y).
                sketch.center = P(Float(step.x) - sx*Float(cols-1)/2, Float(step.y) - sy*Float(rows-1)/2)
                f.center = sketch.center
                f.count = cols
                f.spacing = sx
                if rows > 1 { f.patternLayout = PatternLayout(rows: rows, rowPitch: sy) }
            }
            if let r = step.cornerRadius, r > 0, step.kind == .base || step.kind == .boss, shape == .rectangle || shape == .hexagon {
                let limit = min(w, h)/2 - 0.05
                var t = EdgeTreatment()
                for i in f.cornerIndices.indices { t.corners[i] = Finish(kind: .fillet, size: min(Float(r), limit)) }
                f.treatment = t
                if !f.valid { f.treatment = nil; notes.append("\(title): corner radius dropped.") }
            }
            guard sketch.valid, f.valid else { notes.append("Step \(k+1) (\(title)) skipped: its size is out of range."); continue }
            if step.kind != .base, !side, !out.isEmpty {
                // Bosses and cuts must overlap the part's footprint.
                let b = out.rebuild().bounds
                let o = f.outline
                let lo = o.reduce(P(.infinity,.infinity)) { simd_min($0,$1) }, hi = o.reduce(-P(.infinity,.infinity)) { simd_max($0,$1) }
                let overlaps = lo.x < b.high.x && hi.x > b.low.x && lo.y < b.high.y && hi.y > b.low.y
                if !overlaps { notes.append("Step \(k+1) (\(title)) skipped: it doesn't touch the part."); continue }
            }
            var trial = out + [sketch, f]
            if trial.supported() == nil || trial.rebuildBodies().errors.isEmpty == false {
                // A cut that misses the solid or a boss in thin air.
                trial = out
                notes.append("Step \(k+1) (\(title)) skipped: it doesn't touch the part.")
                continue
            }
            if step.kind == .cut || step.kind == .hole, trial.rebuildBodies().faces.volume < 0.05*max(out.rebuildBodies().faces.volume, 1) {
                notes.append("Step \(k+1) (\(title)) skipped: it would remove almost the whole part.")
                continue
            }
            out = trial
            if step.kind == .base { baseTop = max(baseTop, f.endZ); top = max(top, baseTop); baseSize = (w, shape == .circle || shape == .hexagon ? w : h) }
            if step.kind == .boss { top = max(top, f.endZ) }
        }
        guard out.contains(where: { !$0.isReference && !$0.cut }) else { return nil }
        if let added { notes.append("Added with default sizes: \(added.joined(separator: ", ")). Edit them from the Design Tree.") }
        if let missing { notes.append("Not drafted: \(missing.joined(separator: ", ")). Add it in the editor, or rephrase with sizes.") }
        return Result(steps: out, notes: notes)
    }
}
