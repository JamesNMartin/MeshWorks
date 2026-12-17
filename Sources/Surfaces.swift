import Foundation
import simd

/// Surface bodies: zero-thickness sheets from an open sketch path (its
/// connected centerlines), extruded along the sketch normal or revolved
/// about the sketch's vertical axis. They add no solid; Thicken turns them
/// into one.
struct SurfaceSpec: Codable, Equatable {
    enum Kind: String, Codable { case extrude = "Extruded", revolve = "Revolved", loft = "Lofted" }
    var kind: Kind
    /// Extrude: depth in mm. Revolve: sweep in degrees.
    var amount: Float
    /// Loft: the other sketch step (its centerline path) to blend to.
    var to: UUID? = nil
    /// Trim: keep the part of the surface on the normal side of this plane.
    var trim: Datum? = nil
    /// Trim by a closed sketch outline projected along the sketch normal:
    /// keep the inside (true) or outside (false).
    var trimSketch: UUID? = nil
    var keepInside: Bool? = nil
    /// Trim by an extruded surface (treated as unbounded along its
    /// extrusion): keep the left (true) or right side of its path.
    var trimSurface: UUID? = nil
    var keepLeft: Bool? = nil
    var valid: Bool {
        if let trim, !trim.valid { return false }
        if kind == .loft { return to != nil }
        return amount.isFinite && amount != 0 && (kind == .extrude ? abs(amount) <= 5000 : abs(amount) <= 360)
    }
}

extension Face {
    /// Body slot that marks surface faces (shown, but not exported as solid).
    static let surfaceSlot = 999
    /// `sourceID` marking the back side of a surface sheet.
    static let surfaceBack = -2
}

extension Feature {
    var surfaceName: String? { surface.map { "Surface-"+$0.kind.rawValue } ?? (surfaceMesh == nil ? nil : "Surface-Imported") }
    /// Both sides of the sheet, so it shows and can be tapped from either side.
    func surfaceFaces(id:Int) -> [Face] {
        if let surfaceMesh {
            var faces = [Face]()
            for t in surfaceMesh {
                for (k,pts) in [t,t.reversed()].enumerated() {
                    if var f = Face(pts,id) { f.bodySlot = Face.surfaceSlot; if k == 1 { f.sourceID = Face.surfaceBack }; faces.append(f) }
                }
            }
            return faces
        }
        guard let surface, surface.valid, surface.kind != .loft, let raw = sketch?.chainedPath, raw.count >= 2 else { return [] }
        let t = angle * .pi/180
        let path = raw.map { center+P(cos(t)*$0.x-sin(t)*$0.y,sin(t)*$0.x+cos(t)*$0.y) }
        var rows = [[V]]()
        switch surface.kind {
        case .extrude:
            rows = [path.map { map(V($0.x,$0.y,offset)) },path.map { map(V($0.x,$0.y,offset+surface.amount)) }]
        case .loft: return []
        case .revolve:
            let steps = max(2,Int((abs(surface.amount)/7.5).rounded(.up)))
            for k in 0...steps {
                let a = surface.amount*Float.pi/180*Float(k)/Float(steps)
                // About the sketch's local Y axis: x → (x cos a, z = x sin a).
                rows.append(path.map { map(V($0.x*cos(a),$0.y,offset+$0.x*sin(a))) })
            }
        }
        return Feature.sheet(rows,id:id)
    }
    /// This sketch's centerline path in model space.
    var worldPath:[V]? {
        guard let raw = sketch?.chainedPath, raw.count >= 2 else { return nil }
        let t = angle * .pi/180
        return raw.map { let q = center+P(cos(t)*$0.x-sin(t)*$0.y,sin(t)*$0.x+cos(t)*$0.y); return map(V(q.x,q.y,offset)) }
    }
    /// `n` points evenly spaced by arc length along a polyline.
    static func resample(_ path:[V],_ n:Int) -> [V] {
        var lengths:[Float] = [0]
        for (a,b) in zip(path,path.dropFirst()) { lengths.append(lengths.last!+length(b-a)) }
        let total = max(lengths.last!,1e-6)
        return (0..<n).map { k in
            let target = total*Float(k)/Float(n-1)
            var i = 0
            while i < path.count-2 && lengths[i+1] < target { i += 1 }
            let span = max(lengths[i+1]-lengths[i],1e-9)
            return path[i]+(path[i+1]-path[i])*((target-lengths[i])/span)
        }
    }
    /// Loft between two paths: both resampled to the same count.
    static func loftFaces(_ a:[V],_ b:[V],id:Int) -> [Face] {
        let n = min(200,max(a.count,b.count)*8)
        return sheet([resample(a,n),resample(b,n)],id:id)
    }
    static func sheet(_ rows:[[V]],id:Int) -> [Face] {
        var faces = [Face]()
        for (lo,hi) in zip(rows,rows.dropFirst()) {
            for i in 0..<(lo.count-1) {
                let quad = [lo[i],lo[i+1],hi[i+1],hi[i]]
                for (k,pts) in [quad,quad.reversed()].enumerated() {
                    if var f = Face(pts,id) { f.bodySlot = Face.surfaceSlot; if k == 1 { f.sourceID = Face.surfaceBack }; faces.append(f) }
                }
            }
        }
        return faces
    }
}

extension Array where Element == Feature {
    /// Faces of every visible surface step (after resolving links).
    func surfaceFaces() -> [Face] {
        guard let resolved = supported() else { return [] }
        let steps = resolved.steps
        return steps.enumerated().flatMap { i,f -> [Face] in
            guard !f.suppressed else { return [] }
            if f.surface?.kind == .loft {
                guard let id = f.surface?.to, let j = steps.firstIndex(where:{ $0.uid == id }),
                      let a = f.worldPath, let b = steps[j].worldPath else { return [] }
                return Feature.loftFaces(a,b,id:i)
            }
            return f.surfaceFaces(id:i)
        }.trimmed(by:steps).trimmedBySketches(steps).trimmedBySurfaces(steps)
    }
}

enum Knit {
    /// Join surfaces (one side each) into a closed solid: try each surface's
    /// orientation, cap flat open boundary loops, keep the first closed
    /// result with positive volume.
    static func solid(_ surfaces:[[Face]],id:Int) -> [Face]? {
        let k = surfaces.count
        guard k >= 1, k <= 8 else { return nil }
        func key(_ p:V) -> SIMD3<Int32> { SIMD3<Int32>((p*1000).rounded(.toNearestOrAwayFromZero)) }
        for mask in 0..<(1 << k) {
            var faces = [Face]()
            for (i,set) in surfaces.enumerated() {
                for f in set {
                    let pts = mask & (1 << i) != 0 ? Array(f.points.reversed()) : f.points
                    if let g = Face(pts,id) { faces.append(g) }
                }
            }
            // Open edges, chained into loops (a hole is walked against its border).
            var count = [SIMD2<Int>:Int](), point = [SIMD3<Int32>:V](), ids = [SIMD3<Int32>:Int]()
            func index(_ p:V) -> Int { let q = key(p); if let i = ids[q] { return i }; ids[q] = ids.count; point[q] = p; return ids[q]! }
            var keyOf = [Int:SIMD3<Int32>]()
            for f in faces {
                for j in f.points.indices {
                    let a = index(f.points[j]), b = index(f.points[(j+1)%f.points.count])
                    keyOf[a] = key(f.points[j]); keyOf[b] = key(f.points[(j+1)%f.points.count])
                    count[SIMD2(a,b),default:0] += 1
                }
            }
            var next = [Int:Int]()
            var ok = true
            for (e,n) in count where count[SIMD2(e.y,e.x)] == nil {
                guard n == 1, next[e.y] == nil else { ok = false; break }
                next[e.y] = e.x
            }
            guard ok else { continue }
            var seen = Set<Int>()
            for start in next.keys.sorted() where !seen.contains(start) {
                var loop = [start], cur = start
                seen.insert(start)
                while let n = next[cur], n != start {
                    guard !seen.contains(n) else { ok = false; break }
                    loop.append(n); seen.insert(n); cur = n
                }
                guard ok, loop.count >= 3 else { ok = false; break }
                let pts = loop.map { point[keyOf[$0]!]! }
                let c = pts.reduce(V.zero,+)/Float(pts.count)
                var normal = V.zero
                for j in pts.indices { normal += cross(pts[j]-c,pts[(j+1)%pts.count]-c) }
                guard length(normal) > 1e-6 else { ok = false; break }
                let n = normalize(normal)
                guard pts.allSatisfy({ abs(dot($0-c,n)) < 0.01 }) else { ok = false; break }   // flat caps only
                for j in pts.indices { if let g = Face([pts[j],pts[(j+1)%pts.count],c],id) { faces.append(g) } }
            }
            guard ok else { continue }
            if IndexedMesh(faces).isClosed && faces.volume > 1e-6 { return faces }
        }
        return nil
    }
}

extension Array where Element == Feature {
    /// One side of each visible surface step, grouped per surface.
    func surfaceSets() -> [[Face]] {
        let all = surfaceFaces()
        let ids = Swift.Set(all.map(\.id)).sorted()
        return ids.map { i in all.filter { $0.id == i && $0.sourceID != Face.surfaceBack } }
    }
}

extension Array where Element == Face {
    /// Clip each face to the kept side of its surface step's trim plane.
    func trimmed(by steps:[Feature]) -> [Face] {
        flatMap { f -> [Face] in
            guard steps.indices.contains(f.id), let plane = steps[f.id].surface?.trim else { return [f] }
            guard let g = f.clipped(keeping:plane) else { return [] }
            return [g]
        }
    }
}

extension Face {
    /// Sutherland–Hodgman clip against the half-space dot(p − point, normal) ≥ 0.
    func clipped(keeping plane:Datum) -> Face? {
        let n = normalize(plane.normal)
        func d(_ p:V) -> Float { dot(p-plane.point,n) }
        var out = [V]()
        for j in points.indices {
            let a = points[j], b = points[(j+1)%points.count]
            let da = d(a), db = d(b)
            if da >= 0 { out.append(a) }
            if (da >= 0) != (db >= 0) { out.append(a+(b-a)*(da/(da-db))) }
        }
        guard out.count >= 3, var g = Face(out,id) else { return nil }
        g.bodySlot = bodySlot; g.sourceID = sourceID
        return g
    }
}

extension Array where Element == Face {
    /// Exact trim by a sketch outline: faces are split along every sketch
    /// edge that crosses them (by the plane through the edge and the sketch
    /// normal), so each piece is wholly inside or outside; pieces whose
    /// centre projects inside (or outside) are kept.
    func trimmedBySketches(_ steps:[Feature]) -> [Face] {
        flatMap { f -> [Face] in
            guard steps.indices.contains(f.id), let spec = steps[f.id].surface, let uid = spec.trimSketch,
                  let tool = steps.first(where:{ $0.uid == uid }), tool.isSketch else { return [f] }
            let o = tool.map(V(0,0,tool.offset)), u = tool.map(V(1,0,tool.offset))-o, v = tool.map(V(0,1,tool.offset))-o
            let normal = normalize(cross(u,v))
            let loop = tool.outline
            guard loop.count >= 3 else { return [f] }
            func flat(_ q:V) -> P { P(dot(q-o,u),dot(q-o,v)) }
            let keep = spec.keepInside ?? true
            var pieces = [f.points]
            for j in loop.indices {
                let a = loop[j], b = loop[(j+1)%loop.count]
                guard length(b-a) > 1e-6 else { continue }
                let lo = P(Swift.min(a.x,b.x),Swift.min(a.y,b.y)), hi = P(Swift.max(a.x,b.x),Swift.max(a.y,b.y))
                let A = o+u*a.x+v*a.y, B = o+u*b.x+v*b.y
                let cut = Datum(point:A,normal:normalize(cross(B-A,normal)))
                var next = [[V]]()
                for piece in pieces {
                    let side = piece.map { dot($0-cut.point,cut.normal) }
                    let q = piece.map(flat)
                    let pLo = P(q.map(\.x).min()!,q.map(\.y).min()!), pHi = P(q.map(\.x).max()!,q.map(\.y).max()!)
                    let straddles = side.contains { $0 > 1e-4 } && side.contains { $0 < -1e-4 }
                    let overlaps = pLo.x <= hi.x+1e-4 && lo.x <= pHi.x+1e-4 && pLo.y <= hi.y+1e-4 && lo.y <= pHi.y+1e-4
                    guard straddles && overlaps else { next.append(piece); continue }
                    for d in [cut,Datum(point:cut.point,normal:-cut.normal)] {
                        if let g = Face(piece,f.id)?.clipped(keeping:d) { next.append(g.points) }
                    }
                }
                pieces = next
            }
            return pieces.compactMap { pts -> Face? in
                let c = pts.reduce(V.zero,+)/Float(pts.count)
                guard Feature.inside(flat(c),loop) == keep, var g = Face(pts,f.id) else { return nil }
                g.bodySlot = f.bodySlot; g.sourceID = f.sourceID
                return g
            }
        }
    }
}

extension Array where Element == Face {
    /// Split faces by the planes of an extruded tool surface's path
    /// segments, then keep pieces on the chosen side of the nearest segment.
    func trimmedBySurfaces(_ steps:[Feature]) -> [Face] {
        flatMap { f -> [Face] in
            guard steps.indices.contains(f.id), let spec = steps[f.id].surface, let uid = spec.trimSurface,
                  let k = steps.firstIndex(where:{ $0.uid == uid }), let toolSpec = steps[k].surface else { return [f] }
            if toolSpec.kind != .extrude {
                return Face.trimmed(f,byFacets:steps.toolFacets(k),keepFront:spec.keepLeft ?? true)
            }
            guard let path = steps[k].worldPath else { return [f] }
            let tool = steps[k]
            let axis = normalize(tool.map(V(0,0,tool.offset+1))-tool.map(V(0,0,tool.offset)))
            let segments = zip(path,path.dropFirst()).filter { length($0.1-$0.0) > 1e-6 }
            var pieces = [f.points]
            for (a,b) in segments {
                let d = normalize(b-a), n = normalize(cross(axis,d))
                let cut = Datum(point:a,normal:n)
                var next = [[V]]()
                for piece in pieces {
                    let side = piece.map { dot($0-a,n) }, along = piece.map { dot($0-a,d) }
                    let straddles = side.contains { $0 > 1e-4 } && side.contains { $0 < -1e-4 }
                    let overlaps = along.max()! >= -1e-4 && along.min()! <= length(b-a)+1e-4
                    guard straddles && overlaps else { next.append(piece); continue }
                    for h in [cut,Datum(point:a,normal:-n)] {
                        if let g = Face(piece,f.id)?.clipped(keeping:h) { next.append(g.points) }
                    }
                }
                pieces = next
            }
            let keepLeft = spec.keepLeft ?? true
            return pieces.compactMap { pts -> Face? in
                let c = pts.reduce(V.zero,+)/Float(pts.count)
                // Nearest segment, measured across the extrusion axis.
                var best:(dist:Float,side:Float) = (.infinity,0)
                for (a,b) in segments {
                    let d = normalize(b-a), n = normalize(cross(axis,d))
                    var q = c-a; q -= axis*dot(q,axis)
                    let t = Swift.max(0,Swift.min(length(b-a),dot(q,d)))
                    let dist = length(q-d*t)
                    if dist < best.dist-1e-5 { best = (dist,dot(q,n)) }
                }
                guard (best.side >= 0) == keepLeft, var g = Face(pts,f.id) else { return nil }
                g.bodySlot = f.bodySlot; g.sourceID = f.sourceID
                return g
            }
        }
    }
}

extension Array where Element == Feature {
    /// Front-side facets of surface step `k` (revolved or lofted), untrimmed.
    func toolFacets(_ k:Int) -> [[V]] {
        let f = self[k]
        var faces = [Face]()
        if f.surface?.kind == .loft {
            guard let id = f.surface?.to, let j = firstIndex(where:{ $0.uid == id }), let a = f.worldPath, let b = self[j].worldPath else { return [] }
            faces = Feature.loftFaces(a,b,id:k)
        } else {
            faces = f.surfaceFaces(id:k)
        }
        return faces.filter { $0.sourceID != Face.surfaceBack }.map(\.points)
    }
}

extension Face {
    /// Split by each tool facet's plane where they overlap, then keep the
    /// pieces on the front (facet-normal) side of their nearest facet, or
    /// the back side.
    static func trimmed(_ f:Face,byFacets facets:[[V]],keepFront:Bool) -> [Face] {
        guard !facets.isEmpty else { return [f] }
        func box(_ pts:[V]) -> (V,V) { (pts.reduce(pts[0]) { simd_min($0,$1) },pts.reduce(pts[0]) { simd_max($0,$1) }) }
        let normals = facets.map { q -> V in
            var n = V.zero
            for j in 1..<(q.count-1) { n += cross(q[j]-q[0],q[j+1]-q[0]) }
            return length(n) > 0 ? normalize(n) : V(0,0,1)
        }
        let boxes = facets.map(box)
        var pieces = [f.points]
        for (k,q) in facets.enumerated() {
            let n = normals[k], (lo,hi) = boxes[k]
            var next = [[V]]()
            for piece in pieces {
                let side = piece.map { dot($0-q[0],n) }
                let (plo,phi) = box(piece)
                let overlaps = all(plo .<= hi+V(repeating:1e-3)) && all(lo .<= phi+V(repeating:1e-3))
                guard overlaps, side.contains(where:{ $0 > 1e-4 }), side.contains(where:{ $0 < -1e-4 }) else { next.append(piece); continue }
                for d in [Datum(point:q[0],normal:n),Datum(point:q[0],normal:-n)] {
                    if let g = Face(piece,f.id)?.clipped(keeping:d) { next.append(g.points) }
                }
            }
            pieces = next
        }
        func distance(_ p:V,_ q:[V],_ n:V) -> Float {
            let h = dot(p-q[0],n), r = p-n*h
            var inside = true
            for j in q.indices where dot(cross(q[(j+1)%q.count]-q[j],r-q[j]),n) < -1e-6 { inside = false }
            if inside { return abs(h) }
            return q.indices.map { j -> Float in
                let a = q[j], b = q[(j+1)%q.count], t = Swift.max(0,Swift.min(1,dot(p-a,b-a)/Swift.max(dot(b-a,b-a),1e-12)))
                return length(p-(a+(b-a)*t))
            }.min()!
        }
        return pieces.compactMap { pts -> Face? in
            let c = pts.reduce(V.zero,+)/Float(pts.count)
            let k = facets.indices.min { distance(c,facets[$0],normals[$0]) < distance(c,facets[$1],normals[$1]) }!
            guard (dot(c-facets[k][0],normals[k]) >= 0) == keepFront, var g = Face(pts,f.id) else { return nil }
            g.bodySlot = f.bodySlot; g.sourceID = f.sourceID
            return g
        }
    }
}

/// SolidWorks Filled Surface: a smooth patch spanning a closed boundary.
/// Rings shrink from the boundary to its centre (star-shaped outlines only)
/// and the height off the best-fit plane is relaxed until every inner point
/// is the average of its neighbours, so the patch meets the boundary exactly.
enum FilledSurface {
    static func triangles(boundary raw:[V]) -> [[V]]? {
        var loop = raw
        if loop.count > 2, length(loop.first!-loop.last!) < 1e-4 { loop.removeLast() }
        guard loop.count >= 3 else { return nil }
        // Even spacing round the boundary, 64–256 points.
        let perimeter = loop.indices.reduce(Float(0)) { $0+length(loop[($1+1)%loop.count]-loop[$1]) }
        guard perimeter > 1e-3 else { return nil }
        let m = Swift.max(64,Swift.min(256,loop.count*4))
        var ring = [V]()
        var k = 0, along: Float = 0
        for j in 0..<m {
            let target = perimeter*Float(j)/Float(m)
            while k < loop.count, along+length(loop[(k+1)%loop.count]-loop[k]) < target { along += length(loop[(k+1)%loop.count]-loop[k]); k += 1 }
            let a = loop[k%loop.count], b = loop[(k+1)%loop.count], seg = Swift.max(length(b-a),1e-9)
            ring.append(a+(b-a)*((target-along)/seg))
        }
        var n = V.zero
        for i in ring.indices { let a = ring[i], b = ring[(i+1)%m]; n += V((a.y-b.y)*(a.z+b.z),(a.z-b.z)*(a.x+b.x),(a.x-b.x)*(a.y+b.y)) }
        guard length(n) > 1e-9 else { return nil }
        n = normalize(n)
        let c = ring.reduce(V.zero,+)/Float(m)
        let (u,v) = Cam.basis(n)
        let q = ring.map { P(dot($0-c,u),dot($0-c,v)) }, h0 = ring.map { dot($0-c,n) }
        // Star-shaped about the centre: angles keep turning one way.
        let angles = q.map { atan2($0.y,$0.x) }
        var turn: Float = 0
        for i in 0..<m {
            var d = angles[(i+1)%m]-angles[i]
            if d > Float.pi { d -= 2*Float.pi } else if d < -Float.pi { d += 2*Float.pi }
            guard d > 1e-5 else { return nil }
            turn += d
        }
        guard abs(turn-2*Float.pi) < 0.01, q.allSatisfy({ length($0) > 1e-4 }) else { return nil }
        let rings = Swift.max(8,m/8)
        // h[r][i]: ring r (0 = boundary), h at the centre separately.
        var h = (0..<rings).map { r in h0.map { $0*Float(rings-r)/Float(rings) } }
        var centre = h0.reduce(0,+)/Float(m)*0
        for _ in 0..<600 {
            for r in 1..<rings {
                for i in 0..<m {
                    let inner = r+1 < rings ? h[r+1][i] : centre
                    h[r][i] = (h[r][(i+m-1)%m]+h[r][(i+1)%m]+h[r-1][i]+inner)/4
                }
            }
            centre = h[rings-1].reduce(0,+)/Float(m)
        }
        func point(_ r:Int,_ i:Int) -> V {
            let t = Float(rings-r)/Float(rings)
            let p = q[i]*t
            return c+u*p.x+v*p.y+n*h[r][i]
        }
        let mid = c+n*centre
        var tris = [[V]]()
        for r in 0..<(rings-1) {
            for i in 0..<m {
                let j = (i+1)%m
                tris.append([point(r,i),point(r,j),point(r+1,j)])
                tris.append([point(r,i),point(r+1,j),point(r+1,i)])
            }
        }
        for i in 0..<m { tris.append([point(rings-1,i),point(rings-1,(i+1)%m),mid]) }
        return tris
    }
}

/// SolidWorks Ruled Surface along a curve: a ribbon `width` wide.
/// Perpendicular: across the curve, square to it and to `vector`.
/// Tapered: leaning `degrees` from `vector` away from the curve.
enum RuledSurface {
    static func triangles(path:[V],vector:V,width:Float,taper degrees:Float? = nil) -> [[V]]? {
        guard path.count >= 2, length(vector) > 1e-6, width.isFinite, abs(width) > 1e-3, abs(width) <= 5000 else { return nil }
        let a = normalize(vector)
        var edge = [V]()
        for i in path.indices {
            let t = normalize(path[Swift.min(path.count-1,i+1)]-path[Swift.max(0,i-1)])
            let across = cross(t,a)
            guard length(across) > 1e-3 else { return nil }   // curve runs along the vector
            let side = normalize(across)
            let dir: V
            if let degrees {
                let r = degrees*Float.pi/180
                dir = normalize(a*cos(r)+side*sin(r))
            } else { dir = side }
            edge.append(path[i]+dir*width)
        }
        var tris = [[V]]()
        for i in 0..<(path.count-1) {
            tris.append([path[i],path[i+1],edge[i+1]])
            tris.append([path[i],edge[i+1],edge[i]])
        }
        return tris
    }
}

extension Array where Element == Face {
    /// SolidWorks Intersection Curve: where a plane cuts the model, as
    /// closed loops (largest first), each simplified to ≤ 200 points.
    func intersectionLoops(point:V,normal:V) -> [[V]] {
        let n = normalize(normal)
        func key(_ p:V) -> SIMD3<Int32> { SIMD3<Int32>((p*1000).rounded(.toNearestOrAwayFromZero)) }
        var segments = [(V,V)]()
        for f in self {
            var hits = [V]()
            let pts = f.points
            for i in pts.indices {
                let a = pts[i], b = pts[(i+1)%pts.count]
                let da = dot(a-point,n), db = dot(b-point,n)
                if (da > 0) != (db > 0), abs(da-db) > 1e-9 { hits.append(a+(b-a)*(da/(da-db))) }
            }
            if hits.count == 2, length(hits[0]-hits[1]) > 1e-5 { segments.append((hits[0],hits[1])) }
        }
        return Self.chainLoops(segments)
    }
    /// Chain unordered segments end to end into closed loops (largest
    /// first), each simplified to ≤ 200 points.
    static func chainLoops(_ segments:[(V,V)]) -> [[V]] {
        func key(_ p:V) -> SIMD3<Int32> { SIMD3<Int32>((p*1000).rounded(.toNearestOrAwayFromZero)) }
        var ends = [SIMD3<Int32>:[Int]]()
        for (k,s) in segments.enumerated() { ends[key(s.0),default:[]].append(k); ends[key(s.1),default:[]].append(k) }
        var used = Set<Int>(), loops = [[V]]()
        for start in segments.indices where !used.contains(start) {
            used.insert(start)
            var loop = [segments[start].0,segments[start].1]
            while true {
                let tail = key(loop.last!)
                guard let next = ends[tail]?.first(where:{ !used.contains($0) }) else { break }
                used.insert(next)
                let s = segments[next]
                loop.append(key(s.0) == tail ? s.1 : s.0)
            }
            if loop.count >= 4, length(loop.first!-loop.last!) < 1e-2 { loops.append(loop) }
        }
        func lengthOf(_ l:[V]) -> Float { zip(l,l.dropFirst()).reduce(0) { $0+simd.length($1.1-$1.0) } }
        return loops.sorted { lengthOf($0) > lengthOf($1) }.map { l in
            // Drop collinear points, then thin to ≤ 200.
            var kept = [l[0]]
            for i in 1..<(l.count-1) where simd.length(cross(l[i]-kept.last!,l[i+1]-l[i])) > 1e-6 { kept.append(l[i]) }
            kept.append(l.last!)
            let step = Swift.max(1,Int((Float(kept.count)/199).rounded(.up)))
            var out = Swift.stride(from:0,to:kept.count,by:step).map { kept[$0] }
            if out.last! != kept.last! { out.append(kept.last!) }
            return out
        }
    }
}

extension Feature {
    /// SolidWorks Projected Curve (sketch onto faces): this sketch's
    /// outline (or open centerline path) projected along its normal onto
    /// the nearest faces, as 3D-sketch points (≤ 200). Nil if any of it
    /// misses the model.
    func projectedCurve(onto faces:[Face]) -> [V]? {
        let closed = openPathWorld == nil
        let source: [V]
        if let open = openPathWorld { source = open }
        else {
            let ring = outline.map { map(V($0.x,$0.y,offset)) }
            guard ring.count >= 3 else { return nil }
            source = ring+[ring[0]]
        }
        let total = zip(source,source.dropFirst()).reduce(Float(0)) { $0+length($1.1-$1.0) }
        guard total > 1e-3 else { return nil }
        let spacing = total/Float(closed ? 160 : 120)
        var dense = [source[0]]
        for (a,b) in zip(source,source.dropFirst()) {
            let k = Swift.max(1,Int((length(b-a)/spacing).rounded(.up)))
            for j in 1...k { dense.append(a+(b-a)*(Float(j)/Float(k))) }
        }
        let target = ProjectionTarget(faces.flatMap { $0.triangles })
        let d = normalize(direction(V(0,0,1)))
        var out = [V]()
        for p in dense {
            guard let (hit,_) = target.hit(p,along:d) else { return nil }
            if out.last.map({ length($0-hit) > 1e-4 }) ?? true { out.append(hit) }
        }
        let step = Swift.max(1,Int((Float(out.count)/199).rounded(.up)))
        var thin = Swift.stride(from:0,to:out.count,by:step).map { out[$0] }
        if thin.last! != out.last! { thin.append(out.last!) }
        return thin.count >= 2 ? thin : nil
    }
}

extension Feature {
    /// SolidWorks Planar Surface: this closed sketch's region (holes kept)
    /// as flat triangles on its plane, facing along the sketch normal.
    func planarSurface() -> [[V]]? {
        var slab = self
        slab.sketchOnly = nil; slab.picture = nil; slab.surface = nil; slab.cut = false
        slab.body = nil; slab.uid = nil; slab.depth = 1; slab.count = 1
        let n = normalize(direction(V(0,0,1)))
        let base = map(V(0,0,offset))
        let caps = [slab].rebuild().filter { dot(normalize($0.normal),-n) > 0.999 && abs(dot($0.points[0]-base,n)) < 1e-3 }
        let tris = caps.flatMap { $0.triangles }.map { Array($0.reversed()) }
        return tris.isEmpty ? nil : tris
    }
}

private struct PartingEdgeKey:Hashable { let a,b:SIMD3<Int32> }
extension Array where Element == Face {
    /// SolidWorks Parting Line: edges where faces that release up the pull
    /// (normal · pull > ~0) meet faces that don't, chained into loops.
    /// `undrafted` is the share of surface area square to the pull (0…1),
    /// which needs draft to mould.
    func partingLines(pull:V) -> (loops:[[V]],undrafted:Float,planarAt:Float?) {
        let d = normalize(pull)
        let tol:Float = 0.0087 // sin 0.5°
        func key(_ p:V) -> SIMD3<Int32> { SIMD3<Int32>((p*1000).rounded(.toNearestOrAwayFromZero)) }
        func undirected(_ a:SIMD3<Int32>,_ b:SIMD3<Int32>) -> PartingEdgeKey { (a.x,a.y,a.z) < (b.x,b.y,b.z) ? PartingEdgeKey(a:a,b:b) : PartingEdgeKey(a:b,b:a) }
        var edges = [(a:V,b:V,up:Bool)]()
        var square:Float = 0, total:Float = 0
        for f in self where f.bodySlot != Face.surfaceSlot {
            let c = dot(f.normal,d)
            let pts = f.points
            var area = V.zero
            for i in 2..<Swift.max(2,pts.count) { area += cross(pts[i-1]-pts[0],pts[i]-pts[0]) }
            let a = simd.length(area)/2
            total += a
            if abs(c) <= tol { square += a }
            for i in pts.indices where key(pts[i]) != key(pts[(i+1)%pts.count]) { edges.append((pts[i],pts[(i+1)%pts.count],c > tol)) }
        }
        // Boolean results meet at T-junctions: split edges with no partner
        // at the loose vertices lying along them.
        var count = [PartingEdgeKey:Int]()
        for e in edges { count[undirected(key(e.a),key(e.b)),default:0] += 1 }
        var looseByKey = [SIMD3<Int32>:V]()
        for e in edges where count[undirected(key(e.a),key(e.b))] == 1 { looseByKey[key(e.a)] = e.a; looseByKey[key(e.b)] = e.b }
        let loose = looseByKey.values.sorted { $0.x < $1.x }
        let xs = loose.map(\.x)
        func lowerBound(_ x:Float) -> Int {
            var lo = 0, hi = xs.count
            while lo < hi { let mid = (lo+hi)/2; if xs[mid] < x { lo = mid+1 } else { hi = mid } }
            return lo
        }
        var pieces = [(a:V,b:V,up:Bool)]()
        for e in edges {
            guard count[undirected(key(e.a),key(e.b))] == 1 else { pieces.append(e); continue }
            let v = e.b-e.a, l2 = simd.length_squared(v)
            var cuts = [(Float,V)]()
            var j = lowerBound(Swift.min(e.a.x,e.b.x)-1e-3)
            while j < xs.count && xs[j] <= Swift.max(e.a.x,e.b.x)+1e-3 {
                let q = loose[j]; j += 1
                let t = dot(q-e.a,v)/l2
                guard t > 1e-5, t < 1-1e-5, simd.length(e.a+v*t-q) < 2e-3 else { continue }
                cuts.append((t,q))
            }
            var prev = e.a
            for (_,q) in cuts.sorted(by:{ $0.0 < $1.0 }) where key(q) != key(prev) { pieces.append((prev,q,e.up)); prev = q }
            if key(prev) != key(e.b) { pieces.append((prev,e.b,e.up)) }
        }
        var sides = [PartingEdgeKey:(up:Bool,a:V,b:V,mixed:Bool)]()
        for e in pieces {
            let k = undirected(key(e.a),key(e.b))
            if let s = sides[k] { sides[k] = (s.up,s.a,s.b,s.mixed || s.up != e.up) } else { sides[k] = (e.up,e.a,e.b,false) }
        }
        let loops = Self.chainLoops(sides.values.filter { $0.mixed }.map { ($0.a,$0.b) })
        let heights = loops.flatMap { $0 }.map { dot($0,d) }
        let planar = heights.isEmpty ? nil : (heights.max()!-heights.min()! < 1e-3 ? heights[0] : nil)
        return (loops,total > 0 ? square/total : 0,planar)
    }
}

/// SolidWorks Tooling Split (mold tools), for a flat parting line square to
/// Z: a block round the part (its own body), the part subtracted from it
/// (the part is kept), then the block split at the parting plane. The block
/// side away from the pull is the core; the split-off side the cavity.
enum ToolingSplit {
    static func steps(for part:[Feature],pullUp:Bool,at z:Float,margin:Float) -> [Feature]? {
        let faces = part.rebuild()
        guard !faces.isEmpty, (0.5...5000).contains(margin), z.isFinite else { return nil }
        let b = faces.bounds
        guard z > b.low.z-1e-3, z < b.high.z+1e-3 else { return nil }
        let blockID = UUID(), cavityID = UUID()
        var block = Feature(width:b.high.x-b.low.x+2*margin,height:b.high.y-b.low.y+2*margin,offset:b.low.z-margin,depth:b.high.z-b.low.z+2*margin)
        block.center = P((b.low.x+b.high.x)/2,(b.low.y+b.high.y)/2)
        block.uid = blockID; block.body = blockID; block.label = "Mold block"
        var cut = Feature(body:blockID,boolean:BodyBoolean(operation:.subtract,tool:.primarySolid,keepTool:true))
        cut.uid = UUID(); cut.label = "Mold cavity (part removed)"
        var split = Feature(); split.uid = cavityID; split.body = cavityID
        split.splitBody = SplitBody(point:V(0,0,z),normal:V(0,0,pullUp ? 1 : -1),source:blockID)
        split.label = "Tooling split"
        let out = [block,cut,split]
        guard out.allSatisfy(\.valid) else { return nil }
        return out
    }
}

/// A picture laid on a face: centre, face normal, the picture's up
/// direction (in the face) and its size. The image is stored as PNG in
/// the part, so the file stays self-contained (≤ 1024 px, ≤ 2 MB).
struct Decal: Codable, Equatable {
    var png: Data
    var center: V
    var normal: V
    var up: V
    var width: Float
    var height: Float
    var valid: Bool {
        !png.isEmpty && png.count <= 2_000_000 && [center.x,center.y,center.z].allSatisfy(\.isFinite) && abs(center).max() < 50000 &&
            abs(length(normal)-1) < 1e-3 && abs(length(up)-1) < 1e-3 && abs(dot(normal,up)) < 1e-3 &&
            (0.1...20000).contains(width) && (0.1...20000).contains(height)
    }
    /// Placed on a face at `point`, `width` wide keeping the image's aspect
    /// (`aspect` = height / width), upright: world Z (or Y on faces square
    /// to Z) projected into the face.
    static func placed(png:Data,at point:V,normal n:V,width:Float,aspect:Float) -> Decal? {
        let n = normalize(n)
        var up = V(0,0,1)-n*dot(V(0,0,1),n)
        if length(up) < 0.1 { up = V(0,1,0)-n*dot(V(0,1,0),n) }
        guard length(up) > 1e-4, aspect.isFinite, aspect > 0 else { return nil }
        let d = Decal(png:png,center:point,normal:n,up:normalize(up),width:width,height:width*aspect)
        return d.valid ? d : nil
    }
    /// Corners (lower-left, lower-right, upper-right, upper-left) lifted
    /// `lift` mm off the face so it draws above it.
    func corners(lift:Float = 0.02) -> [V] {
        let right = cross(up,normal)
        let c = center+normal*lift, r = right*width/2, u = up*height/2
        return [c-r-u,c+r-u,c+r+u,c-r+u]
    }
}

extension Decal {
    /// Triangles (world point + texture uv, v down) of the decal trimmed to
    /// the flat faces it lies on: the parts over holes, past edges or on
    /// other faces drop out. Empty when it's on no face.
    func mesh(on faces:[Face],lift:Float = 0.02) -> [(p:V,uv:SIMD2<Float>)] {
        let n = normalize(normal), u = normalize(up), r = cross(u,n)
        func local(_ p:V) -> P { P(dot(p-center,r),dot(p-center,u)) }
        let hw = width/2, hh = height/2
        // Sutherland–Hodgman against the rectangle's four sides.
        func clip(_ poly:[P]) -> [P] {
            var out = poly
            let planes:[(P,Float)] = [(P(1,0),hw),(P(-1,0),hw),(P(0,1),hh),(P(0,-1),hh)]
            for (axis,limit) in planes {
                guard !out.isEmpty else { break }
                let input = out; out = []
                for i in input.indices {
                    let a = input[i], b = input[(i+1)%input.count]
                    let da = limit-dot(a,axis), db = limit-dot(b,axis)
                    if da >= 0 { out.append(a) }
                    if (da >= 0) != (db >= 0) { out.append(a+(b-a)*(da/(da-db))) }
                }
            }
            return out
        }
        var result = [(p:V,uv:SIMD2<Float>)]()
        for f in faces where dot(f.normal,n) > 0.999 {
            guard let first = f.points.first, abs(dot(first-center,n)) < 0.01 else { continue }
            for tri in f.triangles {
                let poly = clip(tri.map(local))
                guard poly.count >= 3 else { continue }
                func vertex(_ q:P) -> (p:V,uv:SIMD2<Float>) { (center+r*q.x+u*q.y+n*lift,SIMD2((q.x+hw)/width,(hh-q.y)/height)) }
                for k in 1..<(poly.count-1) { result += [vertex(poly[0]),vertex(poly[k]),vertex(poly[k+1])] }
            }
        }
        return result
    }
}

/// SolidWorks Parting Surface (mold tools): a ribbon running outward from a
/// closed parting line, square to the pull, `width` wide. Works for
/// stepped (non-flat) parting lines too.
enum PartingSurface {
    static func triangles(loop:[V],pull:V,width:Float) -> [[V]]? {
        guard loop.count >= 4, length(loop.first!-loop.last!) < 0.02, (0.1...5000).contains(width), length(pull) > 1e-6 else { return nil }
        let d = normalize(pull)
        // Outward: the side away from the loop's middle, seen along the pull.
        let mid = loop.dropLast().reduce(V.zero,+)/Float(loop.count-1)
        let k = loop.count/2
        let t = normalize(loop[k+1]-loop[k-1])
        let side = normalize(cross(t,d))
        var radial = loop[k]-mid; radial -= d*dot(radial,d)
        let sign:Float = dot(side,radial) >= 0 ? 1 : -1
        return RuledSurface.triangles(path:loop,vector:d,width:sign*width)
    }
}
