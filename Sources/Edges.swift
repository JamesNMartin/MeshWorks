import Foundation
import simd

struct Finish: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case fillet = "Fillet", chamfer = "Chamfer" }
    var kind: Kind
    var size: Float
    var valid: Bool { (0.01...5000).contains(size) }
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
                let n = max(2,Int(ceil(abs(sweep)*24/Float.pi)))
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
        guard let treatment, canFinish, !treatment.empty,
              let path = trimmed(outline,by:treatment.corners) else { return nil }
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
        let clockwise = (sketch?.signedArea ?? 1) < 0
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
        let bottom = shell.opening.atStart ? 0 : t
        let top = shell.opening.atEnd ? 0 : t
        guard abs(depth)-bottom-top >= 0.01 else { return nil }
        if Sketch(path).signedArea < 0 { path.reverse() }
        let inward = insetVectors(path)
        let inner = path.indices.map { path[$0]+inward[$0]*t }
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
        let t = shell.thickness
        let bottomOpen = depth > 0 ? shell.opening.atStart : shell.opening.atEnd
        let topOpen = depth > 0 ? shell.opening.atEnd : shell.opening.atStart
        let lo = min(startZ,endZ), hi = max(startZ,endZ)
        func ring(_ points:[P],_ z:Float) -> [V] { points.map { world(V($0.x,$0.y,z)) } }
        let a = ring(outer,lo), b = ring(outer,hi)
        let c = ring(inner,bottomOpen ? lo : lo+t), d = ring(inner,topOpen ? hi : hi-t)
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

    func shoulder(_ bore:Float) -> Float {
        switch kind {
        case .simple: return 0
        case .counterbore: return recess
        case .countersink: return (diameter-bore)/(2*tan(angle*Float.pi/360))
        }
    }
}

extension Feature {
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
        if hole.kind == .simple { return true }
        let shoulder = hole.shoulder(width)
        return hole.diameter > width+0.01 && (0.01...5000).contains(shoulder) &&
            (endCondition == .through || abs(depth) > shoulder+0.01)
    }

    // The sketch is the neutral section. Positive angles narrow the far cap
    // by the perpendicular distance from each edge, including signed cuts.
    func draftEnd() -> [P]? {
        guard canDraft,let draft,abs(draft) < 89 else { return nil }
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
