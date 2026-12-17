import Foundation
import simd

struct LoftSection: Codable {
    var shape:Profile
    var width:Float
    var height:Float
    var center:P
    var offset:Float
    var angle:Float
    var sketch:Sketch?
    init(_ f:Feature) {
        shape = f.shape
        width = f.width
        height = f.height
        center = f.center
        offset = f.offset
        angle = f.angle
        sketch = f.sketch
    }
    func profile(on plane:Plane) -> Feature {
        Feature(shape:shape,plane:plane,center:center,width:width,height:height,offset:offset,angle:angle,sketch:sketch)
    }
}

struct SweepPath: Codable {
    var points:[V]
    var radius:Float = 0
    var stations:[V]? {
        guard points.count >= 2, (0...5000).contains(radius),
              points.allSatisfy({ length($0) < 50000 }) else { return nil }
        var result = [points[0]]
        var previousTrim:Float = 0
        for i in 1..<points.count {
            let p = points[i]
            let incoming = p-points[i-1]
            guard length(incoming) > 0.01+previousTrim else { return nil }
            previousTrim = 0
            if i == points.count-1 { result.append(p); continue }
            let outgoing = points[i+1]-p
            guard length(outgoing) > 0.01 else { return nil }
            let a = normalize(incoming), b = normalize(outgoing)
            let cosine = max(-1,min(1,dot(a,b)))
            guard cosine > -0.9999 else { return nil }
            if radius == 0 || cosine > 0.99999 { result.append(p); continue }
            let arc = acos(cosine)
            let trim = radius*tan(arc/2)
            guard trim < length(p-result.last!)-0.01 && trim < length(outgoing)-0.01 else { return nil }
            previousTrim = trim
            let axis = normalize(cross(a,b))
            let start = p-trim*a
            let center = start+radius*cross(axis,a)
            let divisions = max(2,Int(ceil(arc*24/Float.pi)))
            for j in 0...divisions {
                let q = simd_quatf(angle:arc*Float(j)/Float(divisions),axis:axis)
                result.append(center+q.act(start-center))
            }
        }
        return result
    }
    var distance:Float {
        guard let stations else { return 0 }
        return zip(stations,stations.dropFirst()).reduce(0) { $0+length($1.1-$1.0) }
    }
}

extension Feature {
    var advanced:Bool { loft != nil || sweepPath != nil }
    var railValid:Bool {
        if boundary == true && (loft?.count ?? 0) < 2 { return false }
        for guide in [guide,guideY].compactMap({ $0 }) {
            guard loft != nil, (2...200).contains(guide.count), guide.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.x > 0 && abs($0.y) < 50000 && $0.x < 50000 }) else { return false }
            let ys = guide.map(\.y)
            guard (ys.max() ?? 0)-(ys.min() ?? 0) > 0.01 else { return false }
        }
        guard advanced else { return true }
        guard revolution == nil, treatment == nil, endCondition == nil || endCondition == .blind else { return false }
        if let loft {
            guard sweepPath == nil, !loft.isEmpty else { return false }
            let increasing = loft[0].offset > offset
            var previous = offset
            for section in loft {
                guard section.profile(on:plane).valid, abs(section.offset-previous) >= 0.01,
                      (section.offset > previous) == increasing else { return false }
                previous = section.offset
            }
            return true
        }
        return sweepRings() != nil
    }

    private var ccw:[P] {
        if (sketch?.signedArea ?? 1) < 0 { return outline.reversed() }
        return outline
    }

    // Carry the section with a rotation-minimizing frame. At each polyline
    // joint, intersect the incoming extrusion with the angle bisector plane.
    func sweepRings() -> [[V]]? {
        guard let centers = sweepPath?.stations else { return nil }
        let profile = ccw
        guard !profile.isEmpty else { return nil }
        let pivot = sketch == nil ? center : profile.reduce(P.zero,+)/Float(profile.count)
        let base = V(pivot.x,pivot.y,offset)
        let tangents = zip(centers,centers.dropFirst()).map { normalize($1-$0) }
        var frame = simd_quatf(from:V(0,0,1),to:tangents[0])
        var rings = [[V]]()
        for i in centers.indices {
            let t = tangents[max(0,i-1)]
            let next = tangents[min(i,tangents.count-1)]
            let bisector = normalize(t+next)
            guard dot(t,bisector) > 0.001 else { return nil }
            var ring = [V]()
            for p in profile {
                let radial = frame.act(V(p.x-pivot.x,p.y-pivot.y,0))
                let point = base+centers[i]+radial-t*(dot(bisector,radial)/dot(bisector,t))
                if let prev = rings.last, dot(point-prev[ring.count],t) <= tolerance { return nil }
                ring.append(point)
            }
            rings.append(ring)
            frame = simd_normalize(simd_quatf(from:t,to:next)*frame)
        }
        return rings
    }

    func railSolid(_ id:Int,world:(V)->V) -> [Face] {
        var faces = [Face]()
        func emit(_ vertices:[V]) {
            if let face = Face(vertices.map(world),id) { faces.append(face) }
        }
        func cap(_ ring:[V],_ profile:Feature,reverse:Bool) {
            let polygons = profile.sketch == nil ? [Array(ring.indices)] : (Sketch(profile.ccw).triangles ?? [])
            for polygon in polygons {
                var points = polygon.map { ring[$0] }
                if reverse { points.reverse() }
                emit(points)
            }
        }
        if let rings = sweepRings(),let first = rings.first,let last = rings.last {
            cap(first,self,reverse:true)
            for (a,b) in zip(rings,rings.dropFirst()) {
                for i in a.indices {
                    let j = (i+1)%a.count
                    emit([a[i],a[j],b[j],b[i]])
                }
            }
            cap(last,self,reverse:false)
            return faces
        }
        guard let loft,!loft.isEmpty else { return [] }
        var profiles = [self]+loft.map { $0.profile(on:plane) }
        if profiles[0].offset > profiles[1].offset { profiles.reverse() }
        var rings = [[V]]()
        for profile in profiles {
            var path = profile.ccw
            if let previous = rings.last, previous.count != path.count {
                // Match the seam by direction around each profile's centroid.
                let c = path.reduce(P.zero,+)/Float(path.count)
                let prior = previous.reduce(V.zero,+)/Float(previous.count)
                let dir = normalize(P(previous[0].x-prior.x,previous[0].y-prior.y))
                let index = path.indices.max { dot(normalize(path[$0]-c),dir) < dot(normalize(path[$1]-c),dir) } ?? 0
                path = Array(path[index...])+Array(path[..<index])
            }
            rings.append(path.map { V($0.x,$0.y,profile.offset) })
        }
        // Cap indices must follow each ring's seam, including a rotated seam.
        func endCap(_ ring:[V],custom:Bool,reverse:Bool) {
            let polygons = custom ? Sketch(ring.map { P($0.x,$0.y) }).triangles ?? [] : [Array(ring.indices)]
            for indices in polygons {
                var p = indices.map { ring[$0] }
                if reverse { p.reverse() }
                emit(p)
            }
        }
        endCap(rings[0],custom:profiles[0].sketch != nil,reverse:true)
        endCap(rings.last!,custom:profiles.last!.sketch != nil,reverse:false)
        if boundary == true && rings.count >= 3 {
            // Resample every section to the same point count (by arc
            // length from its seam), keeping the end rings exact so the
            // caps still match, then blend 8 steps per span.
            let n = rings.map(\.count).max()!
            func resample(_ ring:[V]) -> [V] {
                if ring.count == n { return ring }
                var lengths:[Float] = [0]
                for i in ring.indices { lengths.append(lengths.last!+length(ring[(i+1)%ring.count]-ring[i])) }
                let total = lengths.last!
                return (0..<n).map { k in
                    let target = total*Float(k)/Float(n)
                    var i = 0
                    while i < ring.count-1 && lengths[i+1] < target { i += 1 }
                    let span = max(lengths[i+1]-lengths[i],1e-9)
                    return ring[i]+(ring[(i+1)%ring.count]-ring[i])*((target-lengths[i])/span)
                }
            }
            let stations = rings.map(resample)
            var blended = [rings[0].count == n ? rings[0] : stations[0]]
            let m = stations.count
            for k in 0..<(m-1) {
                let p0 = k == 0 ? stations[0] : stations[k-1], p1 = stations[k], p2 = stations[k+1]
                let p3 = k+2 < m ? stations[k+2] : stations[m-1]
                for step in 1...8 {
                    let t = Float(step)/8, t2 = t*t, t3 = t2*t
                    blended.append((0..<n).map { i in
                        let a = 2*p1[i], b = p2[i]-p0[i], c = 2*p0[i]-5*p1[i]+4*p2[i]-p3[i], d = -p0[i]+3*p1[i]-3*p2[i]+p3[i]
                        return 0.5*(a+b*t+c*t2+d*t3)
                    })
                }
            }
            // End rings with a different count stitch to the blend below.
            blended[blended.count-1] = stations[m-1]
            if rings[0].count != n { blended.insert(rings[0],at:0) }
            if rings[m-1].count != n { blended.append(rings[m-1]) }
            rings = blended
        }
        let guides = [(guide,0),(guideY,1)].compactMap { g,axis in g.map { ($0,axis) } }.filter { $0.0.count >= 2 }
        let curves = guideCurves?.curves ?? []
        if !guides.isEmpty || !curves.isEmpty, rings.count >= 2 {
            // Densify a straight loft so the guide has rings to shape.
            if boundary != true {
                var dense = [rings[0]]
                for (a,b) in zip(rings,rings.dropFirst()) {
                    if a.count == b.count {
                        for k in 1...8 { let t = Float(k)/8; dense.append(zip(a,b).map { $0+($1-$0)*t }) }
                    } else { dense.append(b) }
                }
                rings = dense
            }
            // Direction 2 curves: on each ring between the end sections, the
            // vertex the curve starts nearest is moved onto the curve at that
            // height; neighbours follow with a smooth falloff over a quarter
            // of the ring.
            for c in curves {
                let ends = (rings[0], rings[rings.count-1])
                func meanZ(_ r:[V]) -> Float { r.map(\.z).reduce(0,+)/Float(r.count) }
                guard let start = GuideCurves.point(c,atZ:meanZ(ends.0)) else { continue }
                let j = ends.0.indices.min { simd_length(P(ends.0[$0].x-start.x,ends.0[$0].y-start.y)) < simd_length(P(ends.0[$1].x-start.x,ends.0[$1].y-start.y)) } ?? 0
                for k in 1..<(rings.count-1) where rings[k].count == ends.0.count {
                    guard let target = GuideCurves.point(c,atZ:meanZ(rings[k])) else { continue }
                    let n = rings[k].count
                    let d = P(target.x-rings[k][j].x,target.y-rings[k][j].y)
                    rings[k] = rings[k].indices.map { i in
                        let s = Float(Swift.min(abs(i-j),n-abs(i-j)))/Float(n)
                        guard s < 0.25 else { return rings[k][i] }
                        let w = 0.5*(1+cos(Float.pi*s/0.25))
                        var q = rings[k][i]; q.x += d.x*w; q.y += d.y*w
                        return q
                    }
                }
            }
            for (guide,axis) in guides {
            let g = guide.sorted { $0.y < $1.y }
            func width(_ z:Float) -> Float {
                if z <= g[0].y { return g[0].x }
                if z >= g[g.count-1].y { return g[g.count-1].x }
                let k = g.indices.dropLast().first { g[$0+1].y >= z }!
                let t = (z-g[k].y)/max(g[k+1].y-g[k].y,1e-6)
                return g[k].x+(g[k+1].x-g[k].x)*t
            }
            func extent(_ ring:[V]) -> (Float,Float,Float) {
                let cx = ring.map { $0[axis] }.reduce(0,+)/Float(ring.count)
                return (cx,ring.map { abs($0[axis]-cx) }.max() ?? 1,ring.map(\.z).reduce(0,+)/Float(ring.count))
            }
            let first = extent(rings[0]), last = extent(rings[rings.count-1])
            let r0 = width(first.2)/max(first.1,1e-6), r1 = width(last.2)/max(last.1,1e-6)
            for k in 1..<(rings.count-1) {
                let (cx,e,z) = extent(rings[k])
                guard e > 1e-6 else { continue }
                let t = (z-first.2)/max(last.2-first.2,1e-6)
                // Relative to the guide's ratio at the ends, so the end sections stay exact.
                let ratio = (width(z)/e)/max(r0+(r1-r0)*t,1e-6)
                rings[k] = rings[k].map { var q = $0; q[axis] = cx+($0[axis]-cx)*ratio; return q }
            }
            }
        }
        for (a,b) in zip(rings,rings.dropFirst()) {
            func fractions(_ ring:[V]) -> [Float] {
                var lengths:[Float] = [0]
                for i in ring.indices { lengths.append(lengths.last!+length(ring[(i+1)%ring.count]-ring[i])) }
                return lengths.map { $0/lengths.last! }
            }
            let fa = fractions(a), fb = fractions(b)
            var i = 0,j = 0
            while i < a.count || j < b.count {
                let p = a[i%a.count], q = b[j%b.count]
                let x:Float = i < a.count ? fa[i+1] : .infinity
                let y:Float = j < b.count ? fb[j+1] : .infinity
                if a.count == b.count || abs(x-y) < 0.00001 {
                    let r = a[(i+1)%a.count], s = b[(j+1)%b.count]
                    if abs(dot(normalize(cross(r-p,q-p)),s-p)) < tolerance {
                        emit([p,r,s,q])
                    } else { emit([p,r,s]); emit([p,s,q]) }
                    i += 1; j += 1
                } else if x < y {
                    emit([p,a[(i+1)%a.count],q])
                    i += 1
                } else {
                    emit([p,b[(j+1)%b.count],q])
                    j += 1
                }
            }
        }
        return faces
    }
}

// Station zero is the base profile. Additional stations are loft profiles
// or the control vertices of a sweep, in local coordinates.
extension Feature {
    var stationCount:Int { 1 + (loft?.count ?? sweepPath?.points.count ?? 0) }

    func profile(at station:Int) -> Feature {
        guard station > 0, let loft else { return self }
        var result = loft[station-1].profile(on:plane)
        result.frame = frame
        return result
    }

    func replacingProfile(at station:Int,with profile:Feature) -> Feature {
        guard station > 0, loft != nil else { return profile }
        var next = self
        next.loft?[station-1] = LoftSection(profile)
        return next
    }

    var pathOrigin:V {
        let pivot = sketch == nil ? center : outline.reduce(P.zero,+)/Float(outline.count)
        return V(pivot.x,pivot.y,offset)
    }

    func addingStation(after station:Int) -> Feature? {
        guard (0..<stationCount).contains(station) else { return nil }
        var next = self
        if let loft {
            var section = LoftSection(profile(at:station))
            let z = section.offset
            if station < loft.count {
                section.offset = (z+loft[station].offset)/2
            } else {
                section.offset += z-profile(at:station-1).offset
            }
            next.loft?.insert(section,at:station)
        } else if let points = sweepPath?.points, station > 0 {
            let p = points[station-1]
            let q = station < points.count ? (p+points[station])/2 : p+(p-points[station-2])
            next.sweepPath?.points.insert(q,at:station)
        } else { return nil }
        return next.valid ? next : nil
    }

    func removingStation(_ station:Int) -> Feature? {
        guard (1..<stationCount).contains(station) else { return nil }
        var next = self
        if let loft, loft.count > 1 { next.loft?.remove(at:station-1) }
        else if let path = sweepPath, path.points.count > 2 { next.sweepPath?.points.remove(at:station-1) }
        else { return nil }
        return next.valid ? next : nil
    }
}

extension Feature {
    func handle(at station:Int) -> V {
        if let path = sweepPath, station > 0 { return map(pathOrigin+path.points[station-1]) }
        let section = profile(at:station)
        return map(section.pathOrigin)
    }

    // Move in the section plane for lofts. For path vertices use the most
    // face-on local plane to avoid amplifying a small drag along a hidden axis.
    func movingStation(_ station:Int,by delta:P,axes:[P],snap:Bool,pivot:Bool = false) -> Feature? {
        guard advanced || hole != nil || (pivot && patternArc != nil), (0..<stationCount).contains(station),axes.count == 3 else { return nil }
        func det(_ a:P,_ b:P) -> Float { a.x*b.y-a.y*b.x }
        var i = 0, j = 1
        if !pivot && sweepPath != nil && station > 0 {
            for pair in [(0,2),(1,2)] where abs(det(axes[pair.0],axes[pair.1])) > abs(det(axes[i],axes[j])) {
                (i,j) = pair
            }
        }
        let a = axes[i], b = axes[j], determinant = det(a,b)
        var change = V.zero
        if abs(determinant) > 0.1*max(length_squared(a),length_squared(b)) {
            change[i] = det(delta,b)/determinant
            change[j] = det(a,delta)/determinant
        } else {
            let k = length_squared(a) > length_squared(b) ? i : j
            guard length_squared(axes[k]) > 0 else { return nil }
            change[k] = dot(delta,axes[k])/length_squared(axes[k])
        }
        if snap { change = change.rounded(.toNearestOrAwayFromZero) }
        var next = self
        if pivot {
            next.editPattern { $0.pivot += P(change.x,change.y) }
        } else if sweepPath != nil && station > 0 {
            next.sweepPath?.points[station-1] += change
        } else {
            var section = profile(at:station)
            section.center += P(change.x,change.y)
            next = replacingProfile(at:station,with:section)
        }
        return next.valid ? next : nil
    }
}

extension Feature {
    /// Sweep path for this profile along a model-space polyline (a 3D
    /// sketch): the path is expressed in the profile's plane and moved so it
    /// starts at the profile, which is turned to face along the first line.
    func sweepPath(along world:[V],radius:Float = 0) -> SweepPath? {
        guard world.count >= 2 else { return nil }
        let inverse = frame?.rotation.inverse
        func local(_ w:V) -> V { plane.unmap(inverse?.act(w) ?? w) }
        let path = SweepPath(points:world.map { local($0-world[0]) },radius:radius)
        return path.stations == nil ? nil : path
    }
}

extension Feature {
    /// Spline through `points` (Catmull-Rom tangents), 12 samples per span.
    /// `start`/`end` set the direction at the first/last point (a handle);
    /// a two-point spline needs at least one of them to bend.
    /// Handles as one direction per point: [start, end] (two) spreads to
    /// the ends with the inner points free; zero = free.
    static func spreadHandles(_ h:[V]?,count n:Int) -> [V]? {
        guard let h else { return nil }
        if h.count == n { return h }
        guard h.count == 2, n >= 2 else { return nil }
        var all = [V](repeating:.zero,count:n); all[0] = h[0]; all[n-1] = h[1]
        return all
    }
    static func spline3D(_ points:[V],start:V? = nil,end:V? = nil,handles:[V]? = nil,weights:[Float]? = nil) -> [V] {
        let n = points.count
        var dirs = handles?.count == n ? handles! : [V](repeating:.zero,count:n)
        if let start, n >= 2 { dirs[0] = start }
        if let end, n >= 2 { dirs[n-1] = end }
        guard n >= 3 || (n == 2 && dirs.contains { length($0) > 1e-6 }) else { return points }
        var m = (0..<n).map { i -> V in
            let a = points[max(0,i-1)], b = points[min(n-1,i+1)]
            return (b-a)*0.5
        }
        for i in 0..<n where length(dirs[i]) > 1e-6 {
            // Handle length: the neighbouring spans' mean (one span at an end).
            let span = i == 0 ? length(points[1]-points[0]) : i == n-1 ? length(points[n-1]-points[n-2]) : (length(points[i+1]-points[i])+length(points[i]-points[i-1]))/2
            m[i] = normalize(dirs[i])*span*(weights?.count == n ? weights![i] : 1)
        }
        var out = [points[0]]
        for i in 0..<(n-1) {
            let p1 = points[i], p2 = points[i+1], m1 = m[i], m2 = m[i+1]
            for k in 1...12 {
                let t = Float(k)/12, t2 = t*t, t3 = t2*t
                out.append(p1*(2*t3-3*t2+1)+m1*(t3-2*t2+t)+p2*(-2*t3+3*t2)+m2*(t3-t2))
            }
        }
        return out
    }
    /// The 3D sketch's path for sweeps and members (spline sampled), and the
    /// corner radius that goes with it.
    /// An open 2D sketch (centerlines chained end to end) as a sweep path in
    /// world space, like SolidWorks sweeping along a sketched open contour.
    var openPathWorld:[V]? {
        guard isSketch, sketch?.isOpen == true, let path = ribPath, path.count >= 2 else { return nil }
        return path.map { map(V($0.x,$0.y,offset)) }
    }
    /// Any sweep path a step offers: a 3D sketch, or an open 2D sketch.
    var anySweepPath:(points:[V],radius:Float)? {
        sketch3DPath ?? openPathWorld.map { ($0,Float(0)) }
    }
    var sketch3DPath:(points:[V],radius:Float)? {
        if let helix { return (helix.points,0) }
        guard let sketch3D else { return nil }
        if let arcs = sketch3DArcs, !arcs.isEmpty, sketch3DSpline != true {
            var out = [sketch3D[0]]
            var k = 1
            while k < sketch3D.count {
                if arcs.contains(k), k+1 < sketch3D.count, let arc = Feature.arc3D(sketch3D[k-1],sketch3D[k],sketch3D[k+1]) {
                    out += arc.dropFirst(); k += 2
                } else { out.append(sketch3D[k]); k += 1 }
            }
            return (out,0)
        }
        return sketch3DSpline == true ? (Feature.spline3D(sketch3D,handles:Feature.spreadHandles(sketch3DHandles,count:sketch3D.count),weights:sketch3DHandleWeights),0) : (sketch3D,sketch3DRadius ?? 0)
    }
}

extension Feature {
    /// 3D sketch line lengths (between consecutive points).
    var sketch3DLengths:[Float] {
        guard let p = sketch3D else { return [] }
        return zip(p,p.dropFirst()).map { length($1-$0) }
    }
    /// Points with each line set to `lengths` (same directions); later
    /// points move with the end of the line before them, like a driving
    /// dimension in SolidWorks. Nil for a wrong count or a non-positive length.
    func sketch3D(withLengths lengths:[Float]) -> [V]? {
        guard let p = sketch3D, lengths.count == p.count-1,
              lengths.allSatisfy({ $0.isFinite && $0 > 0.01 && $0 < 50000 }) else { return nil }
        var out = [p[0]]
        for (k,l) in lengths.enumerated() { out.append(out[k]+normalize(p[k+1]-p[k])*l) }
        return out
    }
}

extension Feature {
    static func alongAxis(_ name:String) -> V? { name == "X" ? V(1,0,0) : name == "Y" ? V(0,1,0) : name == "Z" ? V(0,0,1) : nil }
    /// Model relations carry a direction taken from the model: "F x,y,z"
    /// (normal to a face), "E x,y,z" (parallel to an edge), "T x,y,z" (in
    /// a face's plane: perpendicular to its normal).
    static func modelDirection(_ name:String) -> (kind:Character,dir:V)? {
        guard let kind = name.first, "FET".contains(kind) else { return nil }
        let v = (name.dropFirst().split(separator:"@").first ?? "").split(separator:",").compactMap { Float($0.trimmingCharacters(in:.whitespaces)) }
        guard v.count == 3, v.allSatisfy(\.isFinite) else { return nil }
        let d = V(v[0],v[1],v[2])
        guard length(d) > 1e-6 else { return nil }
        return (kind,normalize(d))
    }
    /// "F0,0,1" or, following the model, "F0,0,1@<feature uuid>@x,y,z"
    /// (the tapped point identifies which face or edge of that feature).
    static func modelRelation(_ kind:Character,_ d:V,anchor:(feature:UUID,at:V)? = nil) -> String {
        "\(kind)"+String(format:"%g,%g,%g",d.x,d.y,d.z)+(anchor.map { "@"+$0.feature.uuidString+"@"+String(format:"%g,%g,%g",$0.at.x,$0.at.y,$0.at.z) } ?? "")
    }
    static func modelAnchor(_ name:String) -> (feature:UUID,at:V)? {
        let parts = name.split(separator:"@")
        guard parts.count == 3, let id = UUID(uuidString:String(parts[1])) else { return nil }
        let v = parts[2].split(separator:",").compactMap { Float($0) }
        guard v.count == 3, v.allSatisfy(\.isFinite) else { return nil }
        return (id,V(v[0],v[1],v[2]))
    }
    var hasModelAnchors:Bool {
        !(sketch3DOnFaceRef ?? [:]).isEmpty || (sketch3DAlong ?? []).contains { Feature.modelAnchor($0) != nil }
    }
    /// Re-find each anchored face or edge on the current model (the face of
    /// that feature most like the one tapped, near the tapped point) and
    /// update the relation, then re-apply the sketch's relations.
    func followingModel(_ faces:[Face],index:(UUID)->Int?) -> Feature {
        guard let points = sketch3D else { return self }
        var next = self
        func face(_ j:Int,_ n:V,_ at:V) -> Face? {
            faces.filter { $0.id == j }.max { a,b in
                func score(_ f:Face) -> Float { dot(normalize(f.normal),n)-0.002*abs(dot(at-f.points[0],normalize(f.normal))) }
                return score(a) < score(b)
            }.flatMap { dot(normalize($0.normal),n) > 0.5 ? $0 : nil }
        }
        if var along = next.sketch3DAlong {
            for k in along.indices {
                guard let (kind,old) = Feature.modelDirection(along[k]), let anchor = Feature.modelAnchor(along[k]), let j = index(anchor.feature) else { continue }
                var dir:V?
                if kind == "E" {
                    let edges = faces.filter { $0.id == j }.boundaries()
                    dir = edges.min { a,b in
                        func score(_ e:(V,V)) -> Float {
                            let d = e.1-e.0, l2 = Swift.max(dot(d,d),1e-12)
                            let t = Swift.max(0,Swift.min(1,dot(anchor.at-e.0,d)/l2))
                            return length(e.0+d*t-anchor.at)+20*(1-abs(dot(normalize(d),old)))
                        }
                        return score(a) < score(b)
                    }.map { e in let d = normalize(e.1-e.0); return dot(d,old) < 0 ? -d : d }
                } else {
                    dir = face(j,old,anchor.at).map { normalize($0.normal) }
                }
                if let dir { along[k] = Feature.modelRelation(kind,dir,anchor:anchor) }
            }
            next.sketch3DAlong = along
        }
        if var on = next.sketch3DOnFace {
            for (k,j) in (sketch3DOnFaceRef ?? [:]).compactMap({ k,id in index(id).map { (k,$0) } }) {
                guard let v = on[k], v.count >= 6 else { continue }
                let at = V(v[0],v[1],v[2]), old = normalize(V(v[3],v[4],v[5]))
                guard let f = face(j,old,at) else { continue }
                let n = normalize(f.normal)
                let hit = at-n*dot(at-f.points[0],n)
                let pieces = faces.filter { $0.id == j && dot(normalize($0.normal),n) > 0.999 && abs(dot($0.points[0]-hit,n)) < 1e-3 }.map(\.points)
                on[k] = Feature.encode(plane:hit,normal:n,region:pieces.isEmpty || pieces.count > 400 ? nil : pieces)
            }
            next.sketch3DOnFace = on
        }
        next.sketch3D = next.related3D(points)
        return next
    }
    /// Applies Along X/Y/Z relations: each related line keeps its length,
    /// turns onto its axis (keeping its sense), and later points move with it.
    static func along(_ points:[V],_ relations:[String]) -> [V] {
        // Repeat until settled: a relation to a later line that another
        // relation turns needs a second pass.
        var p = points
        for _ in 0..<5 {
            let next = alongPass(p,relations)
            let moved = zip(next,p).map { length($0-$1) }.max() ?? 0
            p = next
            if moved < 1e-5 { break }
        }
        return p
    }
    private static func alongPass(_ points:[V],_ relations:[String]) -> [V] {
        var p = points
        for (k,name) in relations.enumerated() where k+1 < p.count {
            var axis = alongAxis(name)
            if let (kind,dir) = modelDirection(name), kind != "T" { axis = dir }
            // "P<n>": parallel to line n (1-based) of the same sketch.
            if axis == nil, name.hasPrefix("P"), let n = Int(name.dropFirst()), n-1 != k, n >= 1, n < p.count {
                let d = p[n]-p[n-1]
                if length(d) > 1e-6 { axis = normalize(d) }
            }
            let d = p[k+1]-p[k], l = length(d)
            // "N<n>": perpendicular to line n: drop the part along it (the
            // smallest turn), keeping the length.
            if axis == nil, name.hasPrefix("N"), let n = Int(name.dropFirst()), n-1 != k, n >= 1, n < p.count {
                let other = p[n]-p[n-1]
                if length(other) > 1e-6 {
                    let o = normalize(other)
                    var flat = d-o*dot(d,o)
                    if length(flat) < 1e-6 { flat = cross(o,abs(o.z) < 0.9 ? V(0,0,1) : V(1,0,0)) }
                    axis = normalize(flat)
                }
            }
            if axis == nil, let (kind,o) = modelDirection(name), kind == "T" {
                var flat = d-o*dot(d,o)
                if length(flat) < 1e-6 { flat = cross(o,abs(o.z) < 0.9 ? V(0,0,1) : V(1,0,0)) }
                axis = normalize(flat)
            }
            guard let axis else { continue }
            let sense:Float = dot(d,axis) < 0 ? -1 : 1
            let target = p[k]+axis*(sense*l)
            let shift = target-p[k+1]
            guard length(shift) > 1e-6 else { continue }
            for j in (k+1)..<p.count { p[j] += shift }
        }
        return p
    }
    /// Points after edits, with this 3D sketch's relations re-applied.
    func related3D(_ points:[V]) -> [V] {
        var p = points
        for _ in 0..<5 {
            // Points onto their faces' planes, then the line relations.
            for (k,v) in sketch3DOnFace ?? [:] where p.indices.contains(k) && v.count >= 6 {
                let o = V(v[0],v[1],v[2]), n = V(v[3],v[4],v[5])
                guard length(n) > 1e-6 else { continue }
                let u = normalize(n)
                p[k] -= u*dot(p[k]-o,u)
                // Kept inside the face's own edges when they were stored.
                if let region = Feature.faceRegion(decoding:v) { p[k] = Feature.clamp(p[k],into:region,normal:u) }
            }
            if let rel = sketch3DAlong, rel.count == p.count-1 { p = Feature.along(p,rel) }
            let off = (sketch3DOnFace ?? [:]).map { k,v -> Float in
                guard p.indices.contains(k), v.count >= 6, length(V(v[3],v[4],v[5])) > 1e-6 else { return 0 }
                return abs(dot(p[k]-V(v[0],v[1],v[2]),normalize(V(v[3],v[4],v[5]))))
            }.max() ?? 0
            if off < 1e-5 { break }
        }
        return p
    }
}

extension Feature {
    /// The tapped model face as convex pieces: every coplanar fragment of
    /// the same feature as the fragment under `hit` (BSP output splits a
    /// face into convex pieces). Nil if no fragment holds the hit.
    static func faceRegion(_ faces:[Face],hit:V,normal:V) -> [[V]]? {
        let n = normalize(normal)
        func coplanar(_ f:Face) -> Bool { dot(normalize(f.normal),n) > 0.999 && abs(dot(f.points[0]-hit,n)) < 1e-3 }
        guard let under = faces.first(where:{ coplanar($0) && inside(hit,$0.points,normal:n) }) else { return nil }
        let pieces = faces.filter { $0.id == under.id && coplanar($0) }.map(\.points)
        return pieces.count <= 400 ? pieces : [under.points]
    }
    static func inside(_ p:V,_ poly:[V],normal n:V) -> Bool {
        var sign:Float = 0
        for i in poly.indices {
            let a = poly[i], b = poly[(i+1)%poly.count]
            let s = dot(cross(b-a,p-a),n)
            if abs(s) < 1e-6 { continue }
            if sign == 0 { sign = s > 0 ? 1 : -1 } else if (s > 0) != (sign > 0) { return false }
        }
        return true
    }
    /// `p` (on the plane) if inside a piece, else the nearest point on a
    /// piece's edges.
    static func clamp(_ p:V,into pieces:[[V]],normal n:V) -> V {
        if pieces.contains(where:{ inside(p,$0,normal:n) }) { return p }
        var best = p, d = Float.infinity
        for poly in pieces {
            for i in poly.indices {
                let a = poly[i], b = poly[(i+1)%poly.count], e = b-a
                let t = Swift.max(0,Swift.min(1,dot(p-a,e)/Swift.max(dot(e,e),1e-12)))
                let q = a+e*t
                if length(q-p) < d { d = length(q-p); best = q }
            }
        }
        return best
    }
    /// Plane [x,y,z,nx,ny,nz] followed by pieces as [count, x,y,z, …].
    static func encode(plane hit:V,normal n:V,region:[[V]]?) -> [Float] {
        var v = [hit.x,hit.y,hit.z,n.x,n.y,n.z]
        for poly in region ?? [] { v.append(Float(poly.count)); for q in poly { v += [q.x,q.y,q.z] } }
        return v
    }
    static func faceRegion(decoding v:[Float]) -> [[V]]? {
        guard v.count > 6 else { return nil }
        var pieces = [[V]](), i = 6
        while i < v.count {
            let m = Int(v[i]); i += 1
            guard m >= 3, i+3*m <= v.count else { return nil }
            pieces.append((0..<m).map { k in V(v[i+3*k],v[i+3*k+1],v[i+3*k+2]) }); i += 3*m
        }
        return pieces.isEmpty ? nil : pieces
    }
}

extension Feature {
    /// Angle (degrees, 0–180) between line k and line k+1 of the 3D sketch,
    /// measured inside the corner at point k+1 (180 = straight on).
    var sketch3DAngles:[Float] {
        guard let p = sketch3D, p.count >= 3 else { return [] }
        return (0..<(p.count-2)).map { k in
            let a = normalize(p[k]-p[k+1]), b = normalize(p[k+2]-p[k+1])
            return acos(Swift.max(-1,Swift.min(1,dot(a,b))))*180 / .pi
        }
    }
    /// Points with the corner at point k+1 set to `degrees`: everything after
    /// it turns about that point in the plane of the two lines (lengths kept).
    func sketch3D(corner k:Int,degrees:Float) -> [V]? {
        guard var p = sketch3D, k >= 0, k+2 < p.count, degrees.isFinite, degrees > 0.5, degrees < 179.5 else { return nil }
        let pivot = p[k+1], a = normalize(p[k]-pivot), b = normalize(p[k+2]-pivot)
        var axis = cross(a,b)
        if length(axis) < 1e-5 {
            // Straight (or folded back): turn in a plane holding a model axis.
            let helper = abs(a.z) < 0.9 ? V(0,0,1) : V(1,0,0)
            axis = cross(a,helper)
        }
        axis = normalize(axis)
        let now = sketch3DAngles[k]*Float.pi/180
        let turn = simd_quatf(angle:degrees*Float.pi/180-now,axis:axis)
        for j in (k+2)..<p.count { p[j] = pivot+turn.act(p[j]-pivot) }
        return p
    }
}

extension Feature {
    /// Circular arc from a through b to c (24 segments), or nil when the
    /// points are (nearly) on one line.
    static func arc3D(_ a:V,_ b:V,_ c:V) -> [V]? {
        let ab = b-a, ac = c-a, n = cross(ab,ac)
        let nn = dot(n,n)
        guard nn > 1e-8*Swift.max(1,dot(ab,ab)*dot(ac,ac)) else { return nil }
        let center = a+(cross(n,ab)*dot(ac,ac)+cross(ac,n)*dot(ab,ab))/(2*nn)
        let r = length(a-center), axis = normalize(n)
        func angle(_ p:V) -> Float {
            let u = normalize(a-center), v = cross(axis,u)
            var t = atan2(dot(p-center,v),dot(p-center,u))
            if t < 0 { t += 2 * .pi }
            return t
        }
        let end = angle(c)
        guard angle(b) < end, r < 50000 else { return nil }
        return (0...24).map { i in center+simd_quatf(angle:end*Float(i)/24,axis:axis).act(a-center) }
    }
}

extension Feature {
    /// Each 3D-spline point with the tip of its handle (world): an explicit
    /// handle as set, otherwise the automatic tangent, times its span and
    /// strength (as `spline3D` uses them).
    var splineHandleTips: [(point:V,tip:V)]? {
        guard sketch3DSpline == true, let pts = sketch3D, pts.count >= 2 else { return nil }
        let n = pts.count
        let h = Feature.spreadHandles(sketch3DHandles,count:n)
        return pts.indices.map { i in
            let span = Feature.handleSpan(pts,i)
            var d = h?[i] ?? .zero
            if length(d) < 1e-6 { d = pts[Swift.min(n-1,i+1)]-pts[Swift.max(0,i-1)] }
            let w = sketch3DHandleWeights?.count == n ? sketch3DHandleWeights![i] : 1
            return (pts[i],pts[i]+normalize(d)*span*w)
        }
    }
    static func handleSpan(_ points:[V],_ i:Int) -> Float {
        let n = points.count
        return i == 0 ? length(points[1]-points[0]) : i == n-1 ? length(points[n-1]-points[n-2]) : (length(points[i+1]-points[i])+length(points[i]-points[i-1]))/2
    }
    /// Sets handle `k` from a dragged tip: direction and strength (0.1–10).
    func settingSplineTip(_ k:Int,_ tip:V) -> Feature? {
        guard let pts = sketch3D, pts.indices.contains(k) else { return nil }
        let n = pts.count, d = tip-pts[k], span = Feature.handleSpan(pts,k)
        guard length(d) > 1e-4, span > 1e-6 else { return nil }
        var f = self
        var dirs = Feature.spreadHandles(sketch3DHandles,count:n) ?? [V](repeating:.zero,count:n)
        var weights = sketch3DHandleWeights?.count == n ? sketch3DHandleWeights! : [Float](repeating:1,count:n)
        dirs[k] = normalize(d)
        weights[k] = Swift.max(0.1,Swift.min(10,length(d)/span))
        f.sketch3DHandles = dirs
        f.sketch3DHandleWeights = weights.allSatisfy({ $0 == 1 }) ? nil : weights
        return f
    }
}
