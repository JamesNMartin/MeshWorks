import Foundation
import simd

struct Finish: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case fillet = "Fillet", chamfer = "Chamfer" }
    var kind: Kind
    var size: Float
    /// Variable-radius corner fillet: radius at the far end of the edge
    /// (`size` is the radius at the start). Corner fillets only.
    var endSize: Float? = nil
    var valid: Bool { (0.01...5000).contains(size) && endSize.map { (0.01...5000).contains($0) && kind == .fillet } != false }
}

struct EdgeTreatment: Codable, Equatable {
    var corners: [Int:Finish] = [:]
    var start: Finish?
    var end: Finish?
    var empty: Bool { corners.isEmpty && start == nil && end == nil }
}

extension Feature {
    var cornerIndices:[Int] { sketch?.cornerIndices ?? Array(outline.indices) }
    var hasCorners: Bool { sketch != nil || shape == .rectangle || shape == .hexagon }
    var canFinish: Bool { hole == nil && draft == nil && boolean == nil && !advanced && revolution == nil && (hasCorners || endCondition != .through) }

    // Trim each incident segment by the tangent distance. Build the local
    // arc from its two tangencies so reflex and clockwise corners also work.
    private func trimmed(_ path:[P], by corners:[Int:Finish]) -> [P]? {
        guard !corners.isEmpty else { return path }
        let indices = cornerIndices
        guard hasCorners && corners.keys.allSatisfy(indices.indices.contains) else { return nil }
        let treatments = Dictionary(uniqueKeysWithValues:corners.map { (indices[$0.key],$0.value) })
        var trims = [Float](repeating:0,count:path.count)
        var output = [P]()
        for i in path.indices {
            let p = path[i]
            guard let finish = treatments[i] else { output.append(p); continue }
            guard finish.valid else { return nil }
            let a = normalize(path[(i+path.count-1)%path.count]-p)
            let b = normalize(path[(i+1)%path.count]-p)
            let half = acos(max(-1,min(1,dot(a,b))))/2
            guard half > 0.00001 && half < .pi/2-0.00001 else { return nil }
            let radius = finish.size
            let distance = finish.kind == .fillet ? radius/tan(half) : radius
            trims[i] = distance
            let first = p+distance*a
            let last = p+distance*b
            output.append(first)
            if finish.kind == .fillet {
                let origin = p + normalize(a+b)*(radius/sin(half))
                let u = first-origin, v = last-origin
                let sweep = atan2(u.x*v.y-u.y*v.x,dot(u,v))
                let n = max(2,Int(ceil(abs(sweep)*24/Float.pi-0.001)))
                for j in 1..<n {
                    let t = sweep*Float(j)/Float(n)
                    output.append(origin+P(cos(t)*u.x-sin(t)*u.y,sin(t)*u.x+cos(t)*u.y))
                }
            }
            output.append(last)
        }
        for i in path.indices {
            let j = (i+1)%path.count
            guard trims[i]+trims[j] < length(path[j]-path[i])-tolerance else { return nil }
        }
        return output
    }

    // Intersect adjacent inward-offset lines at each corner. Keeping ring
    // indices aligned gives planar side panels between successive stations.
    private func insetVectors(_ path:[P]) -> [P] {
        let sign: Float = Sketch(path).signedArea < 0 ? -1 : 1
        return path.indices.map { i in
            let a = normalize(path[i]-path[(i+path.count-1)%path.count])
            let b = normalize(path[(i+1)%path.count]-path[i])
            let sum = a+b
            return P(-sum.y,sum.x)*(sign/(1+dot(a,b)))
        }
    }

    func finishedRings() -> [(path:[P],z:Float)]? {
        guard let treatment, canFinish, !treatment.empty else { return nil }
        if treatment.corners.values.contains(where:{ $0.endSize != nil }) {
            // Variable radius: blend each corner's radius along the depth.
            guard treatment.start == nil, treatment.end == nil, endCondition != .through else { return nil }
            let lo = min(startZ,endZ), hi = max(startZ,endZ)
            let flip = depth < 0
            var rings = [(path:[P],z:Float)]()
            for k in 0...12 {
                let t = Float(k)/12
                let u = flip ? 1-t : t
                let corners = treatment.corners.mapValues { f -> Finish in
                    var g = f; g.size = f.size+((f.endSize ?? f.size)-f.size)*u; g.endSize = nil; return g
                }
                guard let path = trimmed(outline,by:corners) else { return nil }
                if let first = rings.first, first.path.count != path.count { return nil }
                if sketch != nil && Sketch(path).triangles == nil { return nil }
                rings.append((path,lo+(hi-lo)*t))
            }
            return rings
        }
        guard let path = trimmed(outline,by:treatment.corners) else { return nil }
        let start = depth > 0 ? treatment.start : treatment.end
        let end = depth > 0 ? treatment.end : treatment.start
        let lo = min(startZ,endZ), hi = max(startZ,endZ)
        guard (start?.size ?? 0)+(end?.size ?? 0) < hi-lo-tolerance else { return nil }
        if endCondition == .through && (start != nil || end != nil) { return nil }
        if sketch != nil && Sketch(path).triangles == nil { return nil }
        if start == nil && end == nil { return [(path,lo),(path,hi)] }
        let inward = insetVectors(path)
        func offsetPath(_ amount:Float) -> [P] {
            path.indices.map { path[$0]+amount*inward[$0] }
        }
        let limit = max(start?.size ?? 0,end?.size ?? 0)
        let cap = offsetPath(limit)
        for i in path.indices {
            let j = (i+1)%path.count
            guard dot(cap[j]-cap[i],normalize(path[j]-path[i])) > tolerance else { return nil }
        }
        if sketch != nil && Sketch(cap).triangles == nil { return nil }
        func stations(_ finish: Finish?, at z:Float, sign:Float) -> [([P],Float)] {
            guard let finish else { return [(path,z)] }
            let r = finish.size
            var rows = [(offsetPath(r),z)]
            if finish.kind == .fillet {
                for i in 1..<12 {
                    let a = Float.pi*Float(i)/24
                    rows.append((offsetPath(r*(1-sin(a))),z+sign*r*(1-cos(a))))
                }
            }
            rows.append((path,z+sign*r))
            return rows
        }
        guard start?.valid != false, end?.valid != false else { return nil }
        return stations(start,at:lo,sign:1)+stations(end,at:hi,sign:-1).reversed()
    }

    func finishedSolid(_ id:Int, world:(V)->V) -> [Face] {
        guard let rings = (hole != nil || draft != nil) ? steppedRings() : finishedRings() else { return [] }
        var result = [Face]()
        // A rib's wall loop has its own winding (its sketch is only the carrier).
        let clockwise = rib != nil ? Sketch(rings[0].path).signedArea < 0 : (sketch?.signedArea ?? 1) < 0
        var previous = [V]()
        for (index,station) in rings.enumerated() {
            let ring = station.path.map { world(V($0.x,$0.y,station.z)) }
            if index == 0 || index == rings.count-1 {
                let caps = sketch == nil ? [Array(ring.indices)] : (Sketch(station.path).triangles ?? [])
                for cap in caps {
                    var vertices = cap.map { ring[$0] }
                    if index == 0 { vertices.reverse() }
                    if let face = Face(vertices,id) { result.append(face) }
                }
            }
            if index > 0 {
                for i in ring.indices {
                    let j = (i+1)%ring.count
                    var quad = [previous[i],previous[j],ring[j],ring[i]]
                    if clockwise { quad.reverse() }
                    if let face = Face(quad,id) { result.append(face) }
                }
            }
            previous = ring
        }
        return result
    }
}

struct Shell:Codable {
    enum Opening:String,Codable,CaseIterable {
        case end = "End", start = "Start", both = "Both", enclosed = "Closed"
        var atStart:Bool { self == .start || self == .both }
        var atEnd:Bool { self == .end || self == .both }
    }
    var thickness:Float
    var opening:Opening = .end
    /// Multi-thickness: wall thickness per outline side (index in CCW
    /// order from the outline's first point), and the closed bottom's.
    var sides:[Int:Float]? = nil
    var floor:Float? = nil
    func side(_ i:Int) -> Float { sides?[i] ?? thickness }
}

extension Feature {
    var canShell:Bool {
        hole == nil && draft == nil && boolean == nil && !advanced && !cut && revolution == nil && endCondition != .through &&
        treatment?.start == nil && treatment?.end == nil
    }

    // Build corresponding outer/inner loops in CCW order. Reject collapsed
    // edges and self-intersections instead of silently changing topology.
    func shellLoops() -> (outer:[P],inner:[P])? {
        guard let shell, canShell, (0.01...5000).contains(shell.thickness),
              var path = trimmed(outline,by:treatment?.corners ?? [:]), path.count >= 3 else { return nil }
        let t = shell.thickness
        guard (shell.sides ?? [:]).values.allSatisfy({ (0.01...5000).contains($0) }), shell.floor.map({ (0.01...5000).contains($0) }) ?? true else { return nil }
        let bottom = shell.opening.atStart ? 0 : shell.floor ?? t
        let top = shell.opening.atEnd ? 0 : t
        guard abs(depth)-bottom-top >= 0.01 else { return nil }
        if Sketch(path).signedArea < 0 { path.reverse() }
        let inward = insetVectors(path)
        var inner = path.indices.map { path[$0]+inward[$0]*t }
        if shell.sides?.isEmpty == false {
            // Each inner corner is where the two neighbouring sides' offset lines meet.
            let n = path.count
            func line(_ i:Int) -> (P,P) {
                let d = normalize(path[(i+1)%n]-path[i])
                return (path[i]+P(-d.y,d.x)*shell.side(i),d)
            }
            inner = path.indices.map { i in
                let (p1,d1) = line((i+n-1)%n), (p2,d2) = line(i)
                let den = d1.x*d2.y-d1.y*d2.x
                guard abs(den) > 1e-6 else { return p2 }
                let s = ((p2.x-p1.x)*d2.y-(p2.y-p1.y)*d2.x)/den
                return p1+d1*s
            }
        }
        for i in path.indices {
            let j = (i+1)%path.count
            guard dot(inner[j]-inner[i],normalize(path[j]-path[i])) > tolerance else { return nil }
        }
        if sketch != nil {
            guard Sketch(inner).triangles != nil, Sketch(inner).signedArea > 0 else { return nil }
            for p in inner {
                for i in path.indices {
                    let a = path[i], d = path[(i+1)%path.count]-a
                    let closest = a+d*min(1,max(0,dot(p-a,d)/length_squared(d)))
                    if length(p-closest) < t-0.001 { return nil }
                }
            }
        }
        return (path,inner)
    }

    func shellSolid(_ id:Int,world:(V)->V) -> [Face] {
        guard let shell, let (outer,inner) = shellLoops() else { return [] }
        let t = shell.thickness, floor = shell.floor ?? t
        let bottomOpen = depth > 0 ? shell.opening.atStart : shell.opening.atEnd
        let topOpen = depth > 0 ? shell.opening.atEnd : shell.opening.atStart
        let lo = min(startZ,endZ), hi = max(startZ,endZ)
        func ring(_ points:[P],_ z:Float) -> [V] { points.map { world(V($0.x,$0.y,z)) } }
        let a = ring(outer,lo), b = ring(outer,hi)
        let c = ring(inner,bottomOpen ? lo : lo+(depth > 0 ? floor : t)), d = ring(inner,topOpen ? hi : hi-(depth > 0 ? t : floor))
        var faces = [Face]()
        func emit(_ points:[V]) { if let face = Face(points,id) { faces.append(face) } }
        func cap(_ path:[P],_ points:[V],down:Bool) {
            let patches = sketch == nil ? [Array(path.indices)] : Sketch(path).triangles ?? []
            for patch in patches {
                var vertices = patch.map { points[$0] }
                if down { vertices.reverse() }
                emit(vertices)
            }
        }
        for i in outer.indices {
            let j = (i+1)%outer.count
            emit([a[i],a[j],b[j],b[i]])
            emit([c[j],c[i],d[i],d[j]])
            if bottomOpen { emit([a[j],a[i],c[i],c[j]]) }
            if topOpen { emit([b[i],b[j],d[j],d[i]]) }
        }
        if !bottomOpen { cap(outer,a,down:true); cap(inner,c,down:false) }
        if !topOpen { cap(outer,b,down:false); cap(inner,d,down:true) }
        return faces
    }
}

struct HoleSpec:Codable {
    enum MetricThread:String,Codable,CaseIterable {
        case m3 = "M3x0.5", m4 = "M4x0.7", m5 = "M5x0.8"
        case m6 = "M6x1", m8 = "M8x1.25", m10 = "M10x1.5"
        var major:Float {
            switch self {
            case .m3: 3
            case .m4: 4
            case .m5: 5
            case .m6: 6
            case .m8: 8
            case .m10: 10
            }
        }
        var tapDrill:Float {
            switch self {
            case .m3: 2.5
            case .m4: 3.3
            case .m5: 4.2
            case .m6: 5
            case .m8: 6.8
            case .m10: 8.5
            }
        }
    }
    enum Kind:String,Codable,CaseIterable {
        case simple = "Hole", counterbore = "Counterbore", countersink = "Countersink"
    }
    var kind:Kind
    var diameter:Float
    var recess:Float
    var angle:Float = 90
    var thread:MetricThread?
    var threadDepth:Float?
    /// SolidWorks Advanced Hole: stacked elements. `diameter` is at the
    /// face side, `endDiameter` (cones/countersinks) at the inner side.
    struct Element:Codable,Equatable {
        var diameter:Float
        var length:Float
        var endDiameter:Float? = nil
        var valid:Bool { (0.01...5000).contains(diameter) && (0.01...5000).contains(length) && (endDiameter.map { (0.01...5000).contains($0) } ?? true) }
        static func counterbore(_ d:Float,_ l:Float) -> Element { Element(diameter:d,length:l) }
        static func countersink(_ d:Float,angle:Float,to bore:Float) -> Element {
            Element(diameter:d,length:max(0.01,(d-bore)/(2*tan(angle*Float.pi/360))),endDiameter:bore)
        }
    }
    /// Near side elements, from the start face inward.
    var near:[Element]? = nil
    /// Far side elements, from the far face inward.
    var far:[Element]? = nil
    /// Set on through holes when resolved: how far past the far face the bore runs.
    var farOvershoot:Float? = nil
    /// Typed elements: "11x5" counterbore Ø11 deep 5, "12v90" countersink
    /// Ø12 at 90° down to the previous diameter (`bore` at first), "9-7x4"
    /// taper Ø9 to Ø7 over 4; separated by commas. Empty text → [].
    static func parseElements(_ text:String,bore:Float) -> [Element]? {
        var out = [Element]()
        var inner = bore
        let parts = text.split(separator:",").map { $0.trimmingCharacters(in:.whitespaces).lowercased() }.filter { !$0.isEmpty }
        // Elements are listed face-first; a countersink narrows to the next
        // element (or the bore), so read from the inside out.
        for part in parts.reversed() {
            let e:Element
            if let v = part.firstIndex(of:"v") {
                guard let d = Float(part[..<v]), let a = Float(part[part.index(after:v)...]), (1...179).contains(a), d > inner+0.01 else { return nil }
                e = .countersink(d,angle:a,to:inner)
            } else if let x = part.firstIndex(of:"x") {
                let head = part[..<x], l = Float(part[part.index(after:x)...])
                let ds = head.split(separator:"-").compactMap { Float($0) }
                guard let l, (1...2).contains(ds.count), ds.count == head.split(separator:"-").count else { return nil }
                e = Element(diameter:ds[0],length:l,endDiameter:ds.count == 2 ? ds[1] : nil)
            } else { return nil }
            guard e.valid else { return nil }
            out.insert(e,at:0)
            inner = e.diameter
        }
        return out
    }
    static func describe(_ elements:[Element]?) -> String {
        (elements ?? []).map { e in
            if let end = e.endDiameter {
                let a = 2*atan((e.diameter-end)/(2*e.length))*180/Float.pi
                return abs(a-a.rounded()) < 0.01 ? String(format:"%gv%g",e.diameter,a.rounded()) : String(format:"%g-%gx%g",e.diameter,end,e.length)
            }
            return String(format:"%gx%g",e.diameter,e.length)
        }.joined(separator:", ")
    }
    var isAdvanced:Bool { !(near ?? []).isEmpty || !(far ?? []).isEmpty }
    var stackLength:Float { ((near ?? [])+(far ?? [])).reduce(0) { $0+$1.length } }

    func shoulder(_ bore:Float) -> Float {
        switch kind {
        case .simple: return 0
        case .counterbore: return recess
        case .countersink: return (diameter-bore)/(2*tan(angle*Float.pi/360))
        }
    }
}

extension Feature {
    /// SolidWorks-style hole callout (without the count), e.g.
    /// "Ø6.6 THRU ⌴ Ø11 ↧ 6.4", "Ø6.6 ↧ 10 ⌵ Ø12 × 90°", "M6x1 ↧ 10 (Ø5 ↧ 12)".
    func holeCallout(through:Bool) -> String {
        let n = DocumentUnits.note
        let drill = "Ø"+n(width)+(through ? " THRU" : " ↧ "+n(abs(depth)))
        guard let h = hole else { return drill }
        if h.isAdvanced {
            func part(_ e:HoleSpec.Element) -> String {
                e.endDiameter.map { "⌵ Ø"+n(e.diameter)+" → Ø"+n($0)+" ↧ "+n(e.length) } ?? "⌴ Ø"+n(e.diameter)+" ↧ "+n(e.length)
            }
            var text = (h.near ?? []).map(part)+[drill]
            if let far = h.far, !far.isEmpty { text.append("FAR SIDE "+far.map(part).joined(separator:" ")) }
            return text.joined(separator:" ")
        }
        var text = drill
        switch h.kind {
        case .simple: break
        case .counterbore: text += " ⌴ Ø"+n(h.diameter)+" ↧ "+n(h.recess)
        case .countersink: text += " ⌵ Ø"+n(h.diameter)+String(format:" × %g°",h.angle)
        }
        if let thread = h.thread {
            let tap = h.threadDepth ?? (through ? nil : abs(depth))
            return thread.rawValue+(tap.map { " ↧ "+n($0) } ?? " THRU")+" ("+text+")"
        }
        return text
    }
    var canDraft:Bool {
        boolean == nil && !advanced && hole == nil && revolution == nil && treatment == nil &&
        shell == nil && endCondition != .through
    }
    var canDrill:Bool {
        cut && shape == .circle && sketch == nil && !advanced && boolean == nil && revolution == nil &&
        treatment == nil && shell == nil && draft == nil && endCondition != .symmetric
    }
    var holeValid:Bool {
        guard let hole else { return true }
        guard canDrill, (1...179).contains(hole.angle), (0.01...5000).contains(hole.diameter),
              (0.01...5000).contains(hole.recess) else { return false }
        if let tap = hole.threadDepth {
            guard hole.thread != nil, (0.01...5000).contains(tap),
                  endCondition == .through || tap <= abs(depth)+0.001 else { return false }
        }
        if hole.isAdvanced {
            guard hole.kind == .simple, hole.thread == nil, ((hole.near ?? [])+(hole.far ?? [])).allSatisfy(\.valid),
                  (hole.near ?? []).count+(hole.far ?? []).count <= 8 else { return false }
            return endCondition == .through || abs(depth) > hole.stackLength+0.01
        }
        if hole.kind == .simple { return true }
        let shoulder = hole.shoulder(width)
        return hole.diameter > width+0.01 && (0.01...5000).contains(shoulder) &&
            (endCondition == .through || abs(depth) > shoulder+0.01)
    }

    // The sketch is the neutral section. Positive angles narrow the far cap
    // by the perpendicular distance from each edge, including signed cuts.
    func draftEnd() -> [P]? {
        guard canDraft,let draft,abs(draft) < 89 else { return nil }
        if let t = rib {
            guard ribReach == nil else { return nil }
            // Rib draft (SolidWorks): the set thickness is at the sketch
            // plane; the wall widens toward the part.
            guard abs(draft) <= 45 else { return nil }
            let end = t+2*tan(draft*Float.pi/180)*abs(depth)
            guard end >= 0.05, let loop = ribLoop(thickness:end), loop.count == outline.count else { return nil }
            let a = angle * .pi/180
            return loop.map { center+P(cos(a)*$0.x-sin(a)*$0.y,sin(a)*$0.x+cos(a)*$0.y) }
        }
        let path = outline
        let offset = tan(draft*Float.pi/180)*abs(depth)
        let directions = insetVectors(path)
        let cap = path.indices.map { path[$0]+directions[$0]*offset }
        for i in path.indices {
            let j = (i+1)%path.count
            guard abs(cap[i]).max() <= 50000, dot(cap[j]-cap[i],normalize(path[j]-path[i])) > tolerance else { return nil }
        }
        if sketch != nil && Sketch(cap).triangles == nil { return nil }
        return cap
    }

    func steppedRings() -> [(path:[P],z:Float)]? {
        var rows:[(path:[P],z:Float)] = []
        if let hole {
            guard holeValid else { return nil }
            let sign:Float = depth < 0 ? -1 : 1
            let run = hole.shoulder(width)
            let path = outline
            if hole.isAdvanced {
                func ring(_ d:Float) -> [P] { abs(d-width) < 1e-6 ? path : path.map { center+($0-center)*(d/width) } }
                var stack:[(d:Float,z:Float)] = []
                func add(_ d:Float,_ z:Float) {
                    if let last = stack.last, abs(last.d-d) < 1e-6 && abs(last.z-z) < 1e-6 { return }
                    stack.append((d,z))
                }
                var z = startZ
                for e in hole.near ?? [] {
                    add(e.diameter,z); z += sign*e.length; add(e.endDiameter ?? e.diameter,z)
                }
                add(width,z)
                let over = hole.farOvershoot ?? 0
                let farFace = endZ-sign*over
                var zf = farFace-sign*(hole.far ?? []).reduce(0) { $0+$1.length }
                add(width,zf)
                for e in (hole.far ?? []).reversed() {
                    add(e.endDiameter ?? e.diameter,zf); zf += sign*e.length; add(e.diameter,zf)
                }
                if over > 0 { add(stack.last!.d,endZ) }
                rows = stack.map { (ring($0.d),$0.z) }
                if depth < 0 { rows.reverse() }
                return rows
            }
            let opening = hole.kind == .simple ? path : path.map { center+($0-center)*(hole.diameter/width) }
            rows.append((opening,startZ))
            if hole.kind == .counterbore { rows.append((opening,startZ+sign*run)) }
            if hole.kind != .simple { rows.append((path,startZ+sign*run)) }
            rows.append((path,endZ))
        } else if let end = draftEnd() {
            rows = [(outline,startZ),(end,endZ)]
        } else { return nil }
        if depth < 0 { rows.reverse() }
        return rows
    }
}

extension Feature {
    /// Rectangle extrusion with its far end rounded into a half-cylinder
    /// across the shorter side (SolidWorks full-round fillet between the two
    /// long side faces; the short end faces stay flat).
    func fullRoundSolid(_ id:Int,world:(V)->V) -> [Face] {
        let alongX = width >= height
        let long = alongX ? width : height, short = alongX ? height : width
        let r = short/2
        let lo = min(startZ,endZ), hi = max(startZ,endZ)
        let up = depth >= 0
        // Section in (across, z): bottom edge, then the arc over the top.
        var section = [P(-r,up ? lo : hi),P(r,up ? lo : hi)]
        let base = up ? hi-r : lo+r
        for k in 0...16 {
            let a = Float.pi*Float(k)/16
            section.append(P(r*cos(a),base+(up ? 1 : -1)*r*sin(a)))
        }
        if Sketch(section).signedArea < 0 { section.reverse() }
        let t = angle * .pi/180
        func point(_ along:Float,_ s:P) -> V {
            let local = alongX ? P(along,s.x) : P(-s.x,along)
            let q = center+P(cos(t)*local.x-sin(t)*local.y,sin(t)*local.x+cos(t)*local.y)
            return world(V(q.x,q.y,s.y))
        }
        // Orientation: the across axis × z must agree with +along.
        let flip = alongX ? false : true
        var faces = [Face]()
        func emit(_ pts:[V]) { if let f = Face(flip ? pts.reversed() : pts,id) { faces.append(f) } }
        let a0 = -long/2, a1 = long/2
        for tri in Sketch(section).triangles ?? [] {
            emit(tri.reversed().map { point(a1,section[$0]) }.reversed().map { $0 })
            emit(tri.map { point(a0,section[$0]) }.reversed())
        }
        for i in section.indices {
            let j = (i+1)%section.count
            emit([point(a0,section[i]),point(a0,section[j]),point(a1,section[j]),point(a1,section[i])])
        }
        return faces
    }
}
