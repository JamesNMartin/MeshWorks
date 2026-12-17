import Foundation
import simd

enum DXFError:LocalizedError {
    case format,limit,empty,overlap
    var errorDescription:String? {
        switch self {
        case .format: return "Choose a text DXF with planar model-space geometry."
        case .limit: return "This DXF exceeds the profile import limits. Export fewer entities or layers."
        case .empty: return "No usable closed contours. Check units, gaps, branches and unsupported entities."
        case .overlap: return "Selected contours touch or cross. Select them separately."
        }
    }
}

struct DXFDrawing {
    enum Units:Int,CaseIterable {
        case mm = 4,inch = 1,cm = 5,meter = 6,foot = 2,mil = 9
        var name:String {
            switch self {
            case .mm: "mm"
            case .inch: "in"
            case .cm: "cm"
            case .meter: "m"
            case .foot: "ft"
            case .mil: "mil"
            }
        }
        /// The open document's length unit (exports are written in it, as in SolidWorks).
        static var document: Units {
            switch DocumentUnits.current.length {
            case .millimeters: .mm
            case .centimeters: .cm
            case .meters: .meter
            case .inches: .inch
            case .feet: .foot
            }
        }
        var scale:Double {
            switch self {
            case .mm: 1
            case .inch: 25.4
            case .cm: 10
            case .meter: 1000
            case .foot: 304.8
            case .mil: 0.0254
            }
        }
    }
    typealias XY = SIMD2<Double>
    private struct Edge {
        let start,end:XY
        let bulge:Double
        let layer:String
    }
    private struct Ring {
        let center:XY
        let radius:Double
        let layer:String
    }
    private struct Pair { let code:Int; let value:String }
    private var edges = [Edge]()
    private var rings = [Ring]()
    private(set) var units:Units?
    private(set) var ignored = 0
    static let maxBytes = 4*1024*1024

    init(data:Data) throws {
        guard data.count<=Self.maxBytes else { throw DXFError.limit }
        guard !data.contains(0),let text = String(data:data,encoding:.utf8) ?? String(data:data,encoding:.isoLatin1) else { throw DXFError.format }
        let cleaned = text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
        guard cleaned.utf8.lazy.filter({ $0 == 10 }).prefix(160001).count<=160000 else { throw DXFError.limit }
        let lines = cleaned.split(separator:"\n",omittingEmptySubsequences:false)
        var pairs = [Pair]()
        for i in stride(from:0,to:lines.count-1,by:2) {
            let key = lines[i].trimmingCharacters(in:.whitespaces.union(CharacterSet(charactersIn:"\u{feff}")))
            if key.isEmpty && i+2>=lines.count { break }
            guard let code = Int(key) else { throw DXFError.format }
            if code != 999 { pairs.append(Pair(code:code,value:lines[i+1].trimmingCharacters(in:.whitespaces))) }
        }
        var section = "",i = 0
        var poly:[(XY,Double)]?
        var polyLayer = "",polyClosed = false
        while i<pairs.count {
            let first = pairs[i]
            i += 1
            guard first.code == 0 else { continue }
            let start = i
            while i<pairs.count && pairs[i].code != 0 { i += 1 }
            let fields = pairs[start..<i]
            func field(_ code:Int) -> String? { fields.first { $0.code == code }?.value }
            func number(_ code:Int,_ fallback:Double? = nil) throws -> Double {
                if let raw = field(code) {
                    guard let n = Double(raw),n.isFinite,abs(n)<=1e9 else { throw DXFError.format }
                    return n
                }
                if let fallback { return fallback }
                throw DXFError.format
            }
            let kind = first.value.uppercased()
            if kind == "SECTION" {
                section = field(2)?.uppercased() ?? ""
                if section == "HEADER",let j = fields.firstIndex(where:{ $0.code == 9 && $0.value == "$INSUNITS" }),
                   j+1<i,pairs[j+1].code == 70,let raw = Int(pairs[j+1].value) { units = Units(rawValue:raw) }
                continue
            }
            if kind == "ENDSEC" { section = ""; poly = nil; continue }
            guard section == "ENTITIES" else { continue }
            if kind == "SEQEND" {
                if let poly { try append(poly,closed:polyClosed,layer:polyLayer) }
                poly = nil
                continue
            }
            let layer = String((field(8) ?? "0").prefix(128))
            guard try number(67,0)==0,try number(210,0)==0,try number(220,0)==0,try number(230,1)==1,
                  try number(30,0)==0,try number(31,0)==0,try number(38,0)==0 else {
                poly = nil
                ignored += 1
                continue
            }
            let flags = Int(field(70) ?? "0") ?? 0
            switch kind {
            case "LINE":
                edges.append(Edge(start:try XY(number(10),number(20)),end:try XY(number(11),number(21)),bulge:0,layer:layer))
            case "ARC","CIRCLE":
                let c = try XY(number(10),number(20)),r = try number(40)
                guard r>0 else { throw DXFError.format }
                if kind == "CIRCLE" { rings.append(Ring(center:c,radius:r,layer:layer)); break }
                let a = try number(50)
                var sweep = try (number(51)-a).truncatingRemainder(dividingBy:360)
                if sweep<0 { sweep += 360 }
                guard sweep>0 else { throw DXFError.format }
                func at(_ angle:Double) -> XY {
                    let t = angle*Double.pi/180
                    return c+XY(cos(t),sin(t))*r
                }
                edges.append(Edge(start:at(a),end:at(a+sweep),bulge:tan(sweep*Double.pi/720),layer:layer))
            case "LWPOLYLINE":
                var vertices = [(XY,Double)]()
                for pair in fields where pair.code == 10 || pair.code == 20 || pair.code == 42 {
                    guard let n = Double(pair.value),n.isFinite,abs(n)<=1e9 else { throw DXFError.format }
                    if pair.code == 10 { vertices.append((XY(n,.nan),0)) }
                    else if vertices.isEmpty { throw DXFError.format }
                    else if pair.code == 20 { vertices[vertices.count-1].0.y = n }
                    else { vertices[vertices.count-1].1 = n }
                }
                guard vertices.allSatisfy({ $0.0.y.isFinite }),try number(90)==Double(vertices.count) else { throw DXFError.format }
                try append(vertices,closed:flags & 1 != 0,layer:layer)
            case "POLYLINE":
                guard flags & 126 == 0 else { ignored += 1; poly = nil; continue }
                poly = []
                polyLayer = layer
                polyClosed = flags & 1 != 0
            case "VERTEX":
                if poly != nil { poly?.append((try XY(number(10),number(20)),try number(42,0))) }
            default: ignored += 1
            }
            guard edges.count+rings.count<=8192 else { throw DXFError.limit }
        }
        guard edges.count+rings.count<=8192 else { throw DXFError.limit }
        guard pairs.last?.code == 0,pairs.last?.value.uppercased() == "EOF",section.isEmpty else { throw DXFError.format }
        if edges.isEmpty && rings.isEmpty { throw DXFError.empty }
    }
    private mutating func append(_ points:[(XY,Double)],closed:Bool,layer:String) throws {
        guard points.count>=2 else { throw DXFError.format }
        for i in 0..<(closed ? points.count : points.count-1) {
            let a = points[i],b = points[(i+1)%points.count]
            if a.0 != b.0 { edges.append(Edge(start:a.0,end:b.0,bulge:a.1,layer:layer)) }
        }
    }
}

struct DXFProfile {
    let layer:String
    let feature:Feature
    let path:[P]
    let area:Double
    let fill:[P]

    init(layer:String,feature:Feature) {
        self.layer = layer
        self.feature = feature
        path = feature.outline
        let loop = Sketch(path)
        area = abs(loop.signedArea)
        let vertices = path
        fill = (loop.triangles ?? []).flatMap { indices in indices.map { vertices[$0] } }
    }
    func contains(_ p:P) -> Bool {
        var inside = false
        for i in path.indices {
            let a = path[i],b = path[(i+1)%path.count]
            if (a.y>p.y) != (b.y>p.y),p.x < a.x+(b.x-a.x)*(p.y-a.y)/(b.y-a.y) { inside.toggle() }
        }
        return inside
    }
    func intersects(_ other:DXFProfile) -> Bool {
        for i in path.indices {
            let a = path[i],b = path[(i+1)%path.count]
            for j in other.path.indices {
                let c = other.path[j],d = other.path[(j+1)%other.path.count]
                if (simd_min(simd_max(a,b),simd_max(c,d))-simd_max(simd_min(a,b),simd_min(c,d))).min()<0 { continue }
                if Sketch.turn(a,b,c)*Sketch.turn(a,b,d)<=0 && Sketch.turn(c,d,a)*Sketch.turn(c,d,b)<=0 { return true }
            }
        }
        return false
    }
    func placed(on base:Feature) -> Feature {
        var placed = base
        placed.uid = UUID()
        placed.shape = feature.shape
        placed.center = feature.center
        placed.sketch = feature.sketch
        placed.width = feature.width
        placed.height = feature.height
        placed.angle = 0
        return placed
    }
}

struct DXFContours {
    var profiles = [DXFProfile]()
    var ignored:Int
    // Largest first so an island is added after its containing hole.
    func features(_ selection:Set<Int>,on base:Feature) throws -> [Feature] {
        let chosen = selection.sorted().compactMap { profiles.indices.contains($0) ? profiles[$0] : nil }.sorted { $0.area>$1.area }
        guard !chosen.isEmpty else { throw DXFError.empty }
        guard chosen.count<=36,chosen.reduce(0,{ $0+$1.path.count })<=2400 else { throw DXFError.limit }
        var features = [Feature]()
        for (i,profile) in chosen.enumerated() {
            var depth = 0
            for earlier in chosen.prefix(i) {
                if earlier.intersects(profile) { throw DXFError.overlap }
                if earlier.contains(profile.path[0]) { depth += 1 }
            }
            var feature = profile.placed(on:base)
            feature.cut = base.cut != (depth%2 == 1)
            guard feature.valid else { throw DXFError.format }
            features.append(feature)
        }
        return features
    }
}

extension DXFDrawing {
    func contours(unit:Units,centered:Bool) throws -> DXFContours {
        var result = DXFContours(ignored:ignored)
        var low = XY(repeating:.infinity),high = XY(repeating:-.infinity)
        func include(_ p:XY) { low = simd_min(low,p); high = simd_max(high,p) }
        for e in edges { include(e.start); include(e.end) }
        for c in rings { include(c.center-c.radius); include(c.center+c.radius) }
        let shift = centered ? (low+high)/2 : .zero
        func scaled(_ p:XY) -> XY { (p-shift)*unit.scale }
        var total = 0
        func add(_ feature:Feature,_ layer:String) throws {
            guard feature.valid else { result.ignored += 1; return }
            let profile = DXFProfile(layer:layer,feature:feature)
            total += profile.path.count
            guard total<=16000,result.profiles.count<512 else { throw DXFError.limit }
            result.profiles.append(profile)
        }
        for ring in rings {
            let diameter = Float(2*ring.radius*unit.scale)
            try add(Feature(shape:.circle,center:P(scaled(ring.center)),width:diameter,height:diameter),ring.layer)
        }
        let layers = Dictionary(grouping:edges,by:\.layer)
        for layer in layers.keys.sorted() {
            guard let group = layers[layer] else { continue }
            let precision = 0.001
            typealias Key = SIMD2<Int>
            var buckets = [Key:[Int]](),points = [XY]()
            func node(_ p:XY) -> Int {
                let k = Key((p/precision).rounded(.down))
                for x in -1...1 {
                    for y in -1...1 {
                        if let match = buckets[k &+ Key(x,y)]?.first(where:{ length(points[$0]-p)<=precision }) { return match }
                    }
                }
                let id = points.count
                points.append(p)
                buckets[k,default:[]].append(id)
                return id
            }
            var links = [(a:Int,b:Int,bulge:Double)]()
            var neighbors = [Int:[Int]]()
            for edge in group {
                let a = node(scaled(edge.start)),b = node(scaled(edge.end))
                guard a != b else { continue }
                neighbors[a,default:[]].append(links.count)
                neighbors[b,default:[]].append(links.count)
                links.append((a,b,edge.bulge))
            }
            var visited = Set<Int>()
            for start in points.indices where !visited.contains(start) {
                var queue = [start],closed = true
                visited.insert(start)
                var head = 0
                while head<queue.count {
                    let current = queue[head]
                    head += 1
                    let incident = neighbors[current] ?? []
                    if incident.count != 2 { closed = false }
                    for edge in incident {
                        let e = links[edge],next = e.a == current ? e.b : e.a
                        if visited.insert(next).inserted { queue.append(next) }
                    }
                }
                guard closed,queue.count<=2048 else { result.ignored += 1; continue }
                var current = start,last = -1
                var vertices = [P](),curves = [Sketch.Arc?]()
                repeat {
                    guard let i = neighbors[current]?.first(where:{ $0 != last }),vertices.count<queue.count else { throw DXFError.format }
                    let e = links[i],forward = e.a == current
                    let next = forward ? e.b : e.a,bulge = forward ? e.bulge : -e.bulge
                    vertices.append(P(points[current]))
                    if abs(bulge)<1e-10 { curves.append(nil) }
                    else {
                        let radius = length(points[current]-points[next])*(1+bulge*bulge)/(4*abs(bulge))
                        curves.append(.init(radius:Float(radius),clockwise:bulge<0,major:abs(bulge)>1))
                    }
                    current = next
                    last = i
                } while current != start
                // Remove collinear seams introduced by section and drawing exports.
                var keep = [Int]()
                for i in vertices.indices {
                    let prev = (i+vertices.count-1)%vertices.count
                    let a = vertices[i]-vertices[prev],b = vertices[(i+1)%vertices.count]-vertices[i]
                    if curves[prev] == nil,curves[i] == nil,dot(a,b)>0,
                       abs(Sketch.turn(.zero,a,b)) < Double(length(a+b))*0.0001 { continue }
                    keep.append(i)
                }
                var sketch = Sketch(keep.map { vertices[$0] })
                for (i,k) in keep.enumerated() { sketch.edges[i].arc = curves[k] }
                guard let path = sketch.sampled,path.count<=512 else { result.ignored += 1; continue }
                try add(Feature(sketch:sketch),layer)
            }
        }
        result.profiles.sort { $0.area>$1.area }
        return result
    }
}

extension DXFContours {
    func newBody(_ selection:Set<Int>,on base:Feature,depth:Float) throws -> [Feature] {
        var seed = base
        seed.cut = false
        seed.endCondition = .blind
        seed.depth = depth
        var steps = try features(selection,on:seed)
        guard let id = steps.first?.uid else { throw DXFError.empty }
        for i in steps.indices { steps[i].body = id }
        return steps
    }
}

extension Feature {
    // Export the driving profile in sketch coordinates. Use classic POLYLINE
    // vertices with signed bulges so arc radii survive a second import.
    func profileDXF(units:DXFDrawing.Units = .mm) -> Data {
        // Coordinates in `units`, named by $INSUNITS; bulges are unitless.
        let k = Float(1/units.scale)
        var text = "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1009\n9\n$INSUNITS\n70\n\(units.rawValue)\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        if sketch == nil && shape == .circle {
            text += "0\nCIRCLE\n8\nPROFILE\n10\n\(center.x*k)\n20\n\(center.y*k)\n30\n0\n40\n\(width/2*k)\n"
        } else {
            let path = outline
            var vertices = path.map { ($0,0.0) }
            if let sketch {
                let indices = sketch.cornerIndices
                vertices = sketch.edges.indices.flatMap { i -> [(P,Double)] in
                    let a = sketch.points[i],b = sketch.points[(i+1)%sketch.points.count]
                    // Splines go out as their sampled polyline.
                    if sketch.edges[i].spline != nil, let samples = sketch.segment(i) { return samples.dropLast().map { ($0,0) } }
                    let sweep = sketch.edges[i].arc?.geometry(from:a,to:b)?.sweep ?? 0
                    return [(path[indices[i]],Double(tan(sweep/4)))]
                }
            } else if shape == .slot {
                if path.count == 50 { vertices = [(path[0],1),(path[24],0),(path[25],1),(path[49],0)] }
                else { vertices = [(path[0],1),(path[24],1)] }
            }
            text += "0\nPOLYLINE\n8\nPROFILE\n66\n1\n10\n0\n20\n0\n30\n0\n70\n1\n"
            for (p,bulge) in vertices {
                text += "0\nVERTEX\n8\nPROFILE\n10\n\(p.x*k)\n20\n\(p.y*k)\n30\n0\n42\n\(bulge)\n"
            }
            text += "0\nSEQEND\n8\nPROFILE\n"
        }
        text += "0\nENDSEC\n0\nEOF\n"
        return Data(text.replacingOccurrences(of:"\n",with:"\r\n").utf8)
    }
}
