import Foundation

/// Three small parts that show the SolidWorks-style workflow: named
/// sketches in the design tree, features linked to them, cuts, patterns,
/// fillets, a revolve about a centerline, a reference plane and Up To Next.
enum SampleDesigns {
    struct Sample {
        var name: String
        var steps: [Feature]
    }

    private static func sketch(_ f: Feature, _ label: String) -> Feature {
        var s = f
        s.sketchOnly = true
        s.uid = UUID()
        s.label = label
        return s
    }
    private static func feature(from s: Feature, _ label: String, depth: Float, cut: Bool = false) -> Feature {
        var f = s
        f.sketchOnly = nil; f.picture = nil
        f.uid = UUID()
        f.label = label
        f.profile = s.uid
        f.planeRef = nil
        f.depth = depth
        f.cut = cut
        return f
    }
    private static func rounded(_ f: Feature, _ r: Float) -> Feature {
        var f = f
        var t = EdgeTreatment()
        for k in f.cornerIndices.indices { t.corners[k] = Finish(kind: .fillet, size: r) }
        f.treatment = t
        return f
    }

    /// Extrude, linked sketches, a bore, a 2×2 hole pattern, filleted corners.
    static var bracket: Sample {
        let baseSketch = sketch(Feature(shape: .rectangle, width: 80, height: 50), "Base Sketch")
        var base = rounded(feature(from: baseSketch, "Base Plate", depth: 6), 6)
        base.material = SolidMaterial(name: "Aluminum", density: 2.70)
        let bossSketch = sketch(Feature(shape: .circle, width: 24, offset: 6), "Boss Sketch")
        let boss = feature(from: bossSketch, "Boss", depth: 14)
        var bore = Feature(shape: .circle, width: 12, offset: 20, depth: -20, cut: true)
        bore.endCondition = .through
        bore.label = "Bore"
        bore.uid = UUID()
        var holes = Feature(shape: .circle, center: P(-30, -17), width: 6, offset: 6, depth: -6, cut: true, count: 2, spacing: 60)
        holes.endCondition = .through
        holes.patternLayout = PatternLayout(rows: 2, rowPitch: 34)
        holes.label = "Mounting Holes"
        holes.uid = UUID()
        return Sample(name: "Sample – Mounting Bracket", steps: [baseSketch, base, bossSketch, boss, bore, holes])
    }

    /// Revolve an L-shaped profile about a centerline, then a bolt circle.
    static var bushing: Sample {
        var profile = Sketch([P(6, 0), P(25, 0), P(25, 5), P(11, 5), P(11, 20), P(6, 20)])
        profile.construction = [Sketch.Centerline(a: P(0, -4), b: P(0, 24))]
        var s = Feature(plane: .front)
        s.sketch = profile
        let profileSketch = sketch(s, "Profile Sketch")
        var body = feature(from: profileSketch, "Revolve", depth: 10)
        body.revolution = 360
        body.revolveAxis = 0
        body.material = SolidMaterial(name: "Brass", density: 8.50)
        var bolts = Feature(shape: .circle, center: P(18, 0), width: 4.5, offset: -1, depth: 7, cut: true, count: 6)
        bolts.patternArc = 360
        bolts.label = "Bolt Circle"
        bolts.uid = UUID()
        return Sample(name: "Sample – Flanged Bushing", steps: [profileSketch, body, bolts])
    }

    /// A reference plane, sketches placed on it, Up To Next and a slot cut.
    static var stand: Sample {
        let baseSketch = sketch(Feature(shape: .rectangle, width: 70, height: 50), "Base Sketch")
        var base = rounded(feature(from: baseSketch, "Base", depth: 5), 4)
        base.material = SolidMaterial(name: "PLA", density: 1.24)
        var plane = Feature(plane: .top, offset: 40)
        plane.planeOnly = true
        plane.uid = UUID()
        plane.label = "Top Plate Plane"
        var pillarSketch = sketch(Feature(shape: .circle, width: 16, offset: 40), "Pillar Sketch")
        pillarSketch.planeRef = plane.uid
        var pillar = feature(from: pillarSketch, "Pillar (Up To Next)", depth: -5)
        pillar.endCondition = .upToNext
        var plateSketch = sketch(Feature(shape: .rectangle, width: 50, height: 30, offset: 40), "Top Plate Sketch")
        plateSketch.planeRef = plane.uid
        let plate = rounded(feature(from: plateSketch, "Top Plate", depth: 4), 3)
        var slot = Feature(shape: .slot, center: P(0, 11), width: 24, height: 5, offset: 44, depth: -4, cut: true)
        slot.label = "Cable Slot"
        slot.uid = UUID()
        return Sample(name: "Sample – Desk Stand", steps: [baseSketch, base, plane, pillarSketch, pillar, plateSketch, plate, slot])
    }

    static var all: [Sample] { [bracket, bushing, stand] }

    /// Write the samples as MMGS part documents. Existing names get a
    /// numbered copy instead of being overwritten.
    @discardableResult
    static func install(in store: ProjectStore) throws -> [URL] {
        var units = DocumentUnits()
        units.apply(.mmgs)
        return try all.map { sample in
            let url = try store.create(.part, named: sample.name, units: units)
            try JSONEncoder().encode(sample.steps).write(to: url, options: .atomic)
            return url
        }
    }
}
