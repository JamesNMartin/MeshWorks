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
