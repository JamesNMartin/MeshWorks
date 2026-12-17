import Foundation
import simd

/// Flex: deform the whole body built so far — twist or taper along a model
/// axis between the body's ends. Faces are refined first so the shape bends
/// smoothly; refinement splits each edge at the same midpoints from both
/// sides, so a closed body stays closed.
struct Flex: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable { case twist = "Twist", taper = "Taper", bend = "Bend", deform = "Point deform" }
    var mode:Mode
    /// Twist: degrees from one end to the other. Taper: end scale (%).
    /// Bend: degrees of arc the body's length is bent through.
    var amount:Float
    /// Model axis 0 = X, 1 = Y, 2 = Z.
    var axis:Int = 2
    /// Point deform: centre and radius of influence; `amount` is the push
    /// distance (mm) along `axis` (negative pushes the other way).
    var point:V? = nil
    var radius:Float? = nil
    var valid:Bool {
        guard amount.isFinite, (0...2).contains(axis) else { return false }
        switch mode {
        case .twist: return abs(amount) <= 1080 && amount != 0
        case .taper: return (1...1000).contains(amount) && amount != 100
        case .bend: return abs(amount) <= 300 && amount != 0
        case .deform:
            guard let point, let radius, point.x.isFinite, point.y.isFinite, point.z.isFinite, abs(point).max() <= 5000 else { return false }
            return (0.5...5000).contains(radius) && amount != 0 && abs(amount) <= radius
        }
    }
    var title:String {
        switch mode {
        case .twist: return String(format:"Twist %g°",amount)
        case .taper: return String(format:"Taper %g%%",amount)
        case .bend: return String(format:"Bend %g°",amount)
        case .deform: return String(format:"Deform %g mm",amount)
        }
    }

    func apply(_ faces:[Face]) -> [Face] {
        guard valid, !faces.isEmpty else { return faces }
        let b = faces.bounds
        // Local frame: w along the flex axis, u/v across it.
        let k = axis, i = (axis+1)%3, j = (axis+2)%3
        let low = b.low[k], span = max(b.high[k]-low,1e-6)
        let mid = (b.low+b.high)/2
        let size = max(length(b.high-b.low),1e-3)
        let limit = mode == .deform ? min(size/12,(radius ?? 1)/8) : size/(mode == .taper ? 12 : 40)
        func deform(_ p:V) -> V {
            let t = (p[k]-low)/span
            var q = p
            switch mode {
            case .twist:
                let a = amount*Float.pi/180*t
                let x = p[i]-mid[i], y = p[j]-mid[j]
                q[i] = mid[i]+x*cos(a)-y*sin(a); q[j] = mid[j]+x*sin(a)+y*cos(a)
            case .taper:
                let s = 1+(amount/100-1)*t
                q[i] = mid[i]+(p[i]-mid[i])*s; q[j] = mid[j]+(p[j]-mid[j])*s
            case .deform:
                let r = length(p-(point ?? .zero))/(radius ?? 1)
                if r < 1 { let w = (1-r*r); q[k] += amount*w*w }
            case .bend:
                // Bend the axis into an arc in the (axis, i) plane about a
                // centre on the i side; the arc length equals the body length.
                let theta = amount*Float.pi/180
                let r = span/theta
                let a = theta*t
                let d = p[i]-mid[i]
                q[k] = low+(r-d)*sin(a)
                q[i] = mid[i]+r-(r-d)*cos(a)
            }
            return q
        }
        var out = [Face]()
        out.reserveCapacity(faces.count*8)
        for face in faces {
            let pts = face.points
            for n in 1..<(pts.count-1) {
                var stack = [(pts[0],pts[n],pts[n+1])]
                while let (a,b2,c) = stack.popLast() {
                    let ab = length(b2-a), bc = length(c-b2), ca = length(a-c)
                    let m = max(ab,bc,ca)
                    if m <= limit || stack.count > 200_000 {
                        if var f = Face([deform(a),deform(b2),deform(c)],face.id) {
                            f.sourceID = face.sourceID; f.bodySlot = face.bodySlot
                            out.append(f)
                        }
                        continue
                    }
                    if m == ab { let h = (a+b2)/2; stack.append((a,h,c)); stack.append((h,b2,c)) }
                    else if m == bc { let h = (b2+c)/2; stack.append((a,b2,h)); stack.append((a,h,c)) }
                    else { let h = (c+a)/2; stack.append((a,b2,h)); stack.append((h,b2,c)) }
                }
            }
        }
        return out
    }
}

/// Curvature map support: an estimate of a face's curvature (1/mm) from how
/// far the smoothed vertex normals tilt away from the face normal, per unit
/// distance across the face in the tilt direction. Flat faces give 0.
enum Curvature {
    static func of(_ face:Face,normals:SurfaceNormals) -> Float {
        let c = face.points.reduce(V.zero,+)/Float(face.points.count)
        let n = normalize(face.normal)
        var k:Float = 0
        for p in face.points {
            let s = normals.at(p,on:face)
            let tilt = s-n
            guard length(tilt) > 1e-4 else { continue }
            let d = abs(dot(p-c,normalize(tilt)))
            guard d > 1e-4 else { continue }
            k = max(k,acos(max(-1,min(1,dot(s,n))))/d)
        }
        return k
    }
    /// Blue (flat) → cyan → green → yellow → red (radius ≤ `tight` mm).
    static func color(_ k:Float,tight:Float) -> V {
        guard k > 1e-5 else { return V(0.22,0.38,0.85) }
        let t = max(0,min(1,(log10(k*tight)+2)/2))   // radius 100·tight → 0, tight → 1
        let stops:[V] = [V(0.22,0.38,0.85),V(0.15,0.75,0.85),V(0.25,0.78,0.3),V(0.97,0.82,0.2),V(0.9,0.22,0.2)]
        let x = t*Float(stops.count-1), i = min(Int(x),stops.count-2)
        return stops[i]+(stops[i+1]-stops[i])*(x-Float(i))
    }
}

/// SolidWorks-style Draft on one planar face: the face tilts about the line
/// where it meets the neutral plane (perpendicular to `pull` at height
/// `neutral` along it). Vertices on the face slide along the face normal, so
/// neighbouring faces that contain that direction (the usual prismatic case)
/// stay flat.
struct FaceDraft: Codable, Equatable {
    var point: V
    var normal: V
    var pull: V
    var neutral: Float
    var degrees: Float
    var valid: Bool {
        abs(length(normal)-1) < 1e-3 && abs(length(pull)-1) < 1e-3 && abs(dot(normal,pull)) < 0.2 &&
        degrees.isFinite && abs(degrees) > 0 && abs(degrees) < 45 && neutral.isFinite && length(point) < 100000
    }
    func apply(_ faces:[Face]) -> [Face] {
        func key(_ p:V) -> SIMD3<Int32> { SIMD3<Int32>((p*1000).rounded(.toNearestOrAwayFromZero)) }
        var moving = Set<SIMD3<Int32>>()
        for f in faces where dot(normalize(f.normal),normal) > 0.999 && f.points.allSatisfy({ abs(dot($0-point,normal)) < 1e-3 }) {
            for p in f.points { moving.insert(key(p)) }
        }
        guard !moving.isEmpty else { return faces }
        let t = tan(degrees * .pi/180)
        return faces.compactMap { f in
            let pts = f.points.map { p -> V in
                guard moving.contains(key(p)) else { return p }
                return p-normal*((dot(p,pull)-neutral)*t)
            }
            guard var g = Face(pts,f.id) else { return nil }
            g.sourceID = f.sourceID; g.bodySlot = f.bodySlot
            return g
        }
    }
}

struct DeleteFace: Codable, Equatable {
    var point: V
    var normal: V
    var valid: Bool { abs(length(normal)-1) < 1e-3 && [point.x,point.y,point.z].allSatisfy(\.isFinite) && length(point) < 100000 }
    /// The faces with the picked face removed and its openings filled, or
    /// nil when the face isn't found or an opening isn't flat.
    func apply(_ faces:[Face],id:Int) -> [Face]? {
        // The facet the point lies on (nearest centroid among those whose
        // plane passes through it), then every facet smoothly joined to it.
        let candidates = faces.indices.filter { abs(dot(faces[$0].points[0]-point,normalize(faces[$0].normal))) < 0.02 && dot(normalize(faces[$0].normal),normal) > 0.9 }
        guard let start = candidates.min(by:{ length(faces[$0].points.reduce(V.zero,+)/Float(faces[$0].points.count)-point) < length(faces[$1].points.reduce(V.zero,+)/Float(faces[$1].points.count)-point) }) else { return nil }
        let patch = faces.smoothPatch(from:start)
        func key(_ p:V) -> SIMD3<Int32> { SIMD3<Int32>((p*10000).rounded(.toNearestOrAwayFromZero)) }
        // The patch's own boundary: directed edges not cancelled inside it.
        var directed = [[SIMD3<Int32>]:Int]()
        var at = [SIMD3<Int32>:V]()
        for f in patch {
            for k in f.points.indices {
                let a = f.points[k], b = f.points[(k+1)%f.points.count]
                at[key(a)] = a; at[key(b)] = b
                if let n = directed[[key(b),key(a)]] { if n == 1 { directed[[key(b),key(a)]] = nil } else { directed[[key(b),key(a)]] = n-1 } }
                else { directed[[key(a),key(b)],default:0] += 1 }
            }
        }
        var next = [SIMD3<Int32>:SIMD3<Int32>]()
        for (e,n) in directed {
            guard n == 1, next[e[0]] == nil else { return nil }
            next[e[0]] = e[1]
        }
        var loops = [[V]]()
        var left = next
        while let (s,_) = left.first {
            var loop = [V](), k = s
            while let n = left.removeValue(forKey:k) { loop.append(at[k]!); k = n; if k == s { break } }
            guard k == s, loop.count >= 3 else { return nil }
            loops.append(loop)
        }
        guard !loops.isEmpty else { return nil }
        let keep = Set(patch.map { $0.points.map(key) })
        var out = faces.filter { !keep.contains($0.points.map(key)) }
        for loop in loops {
            // Newell normal; the loop must be flat (within 1% of its size).
            var n = V.zero
            for k in loop.indices { let a = loop[k], b = loop[(k+1)%loop.count]; n += V((a.y-b.y)*(a.z+b.z),(a.z-b.z)*(a.x+b.x),(a.x-b.x)*(a.y+b.y)) }
            guard length(n) > 1e-9 else { return nil }
            n = normalize(n)
            let c = loop.reduce(V.zero,+)/Float(loop.count)
            let size = loop.map { length($0-c) }.max() ?? 1
            guard loop.allSatisfy({ abs(dot($0-c,n)) < Swift.max(0.01,size*0.01) }) else { return nil }
            let (u,v) = Cam.basis(n)
            guard let tris = Sketch(loop.map { P(dot($0-c,u),dot($0-c,v)) }).triangles else { return nil }
            for t in tris where t.count == 3 {
                var p = t.map { loop[$0] }
                if dot(cross(p[1]-p[0],p[2]-p[0]),n) < 0 { p.reverse() }
                if var g = Face(p,id) { g.bodySlot = patch[0].bodySlot; out.append(g) }
            }
        }
        return out
    }
}

/// SolidWorks Move Face → Offset (Shapr3D push/pull): the flat face at
/// `point` moves `distance` along its outward normal; the side walls
/// around it grow or shrink to follow (exact for walls square to it).
struct MoveFace: Codable, Equatable {
    var point: V
    var normal: V
    var distance: Float
    var valid: Bool {
        abs(length(normal)-1) < 1e-3 && [point.x,point.y,point.z,distance].allSatisfy(\.isFinite) &&
            length(point) < 100000 && abs(distance) > 1e-3 && abs(distance) <= 5000
    }
    func apply(_ faces:[Face],id:Int) -> [Face]? {
        let candidates = faces.indices.filter { abs(dot(faces[$0].points[0]-point,normalize(faces[$0].normal))) < 0.02 && dot(normalize(faces[$0].normal),normal) > 0.9 }
        guard let start = candidates.min(by:{ length(faces[$0].points.reduce(V.zero,+)/Float(faces[$0].points.count)-point) < length(faces[$1].points.reduce(V.zero,+)/Float(faces[$1].points.count)-point) }) else { return nil }
        let n = normalize(faces[start].normal)
        // A facet of a curved face (smoothly joined to facets facing
        // other ways) can't be moved.
        guard faces.smoothPatch(from:start).allSatisfy({ dot(normalize($0.normal),n) > 0.999 }) else { return nil }
        func key(_ p:V) -> SIMD3<Int32> { SIMD3<Int32>((p*10000).rounded(.toNearestOrAwayFromZero)) }
        // The flat face: coplanar facets facing the same way, joined through
        // shared corners (Boolean results leave T-junctions, so shared edges
        // aren't enough).
        let base = faces[start].points[0]
        let coplanar = faces.indices.filter { dot(normalize(faces[$0].normal),n) > 0.999 && abs(dot(faces[$0].points[0]-base,n)) < 1e-3 }
        var byVertex = [SIMD3<Int32>:[Int]]()
        for i in coplanar { for p in faces[i].points { byVertex[key(p),default:[]].append(i) } }
        var inPatch: Set<Int> = [start], queue = [start]
        while let i = queue.popLast() {
            for p in faces[i].points { for j in byVertex[key(p)] ?? [] where !inPatch.contains(j) { inPatch.insert(j); queue.append(j) } }
        }
        let patch = inPatch.sorted().map { faces[$0] }
        // Edges split at any patch corner lying along them, then paired off:
        // what's left is the face's boundary.
        var corners = [SIMD3<Int32>:V]()
        for f in patch { for p in f.points { corners[key(p)] = p } }
        let cornerList = Array(corners.values)
        var directed = [[SIMD3<Int32>]:Int](), at = corners
        for f in patch {
            for k in f.points.indices {
                let a = f.points[k], b = f.points[(k+1)%f.points.count], d = b-a, l2 = dot(d,d)
                guard l2 > 1e-12 else { continue }
                var stops = [(Float(0),a)]
                for c in cornerList {
                    let t = dot(c-a,d)/l2
                    guard t > 1e-4, t < 1-1e-4, length(a+d*t-c) < 1e-4 else { continue }
                    stops.append((t,c))
                }
                stops.append((1,b)); stops.sort { $0.0 < $1.0 }
                for (p,q) in zip(stops,stops.dropFirst()) {
                    let ka = key(p.1), kb = key(q.1)
                    guard ka != kb else { continue }
                    at[ka] = p.1; at[kb] = q.1
                    if let c = directed[[kb,ka]] { directed[[kb,ka]] = c == 1 ? nil : c-1 }
                    else { directed[[ka,kb],default:0] += 1 }
                }
            }
        }
        // The prism over the face: a little overlap into the body (pull) or
        // past the face (push) keeps the Boolean away from coplanar faces.
        let e: Float = 0.01
        let lo = distance > 0 ? -e : distance, hi = distance > 0 ? distance : e
        var prism = [Face]()
        for f in patch {
            if let top = Face(f.points.map { $0+n*hi },id) { prism.append(top) }
            if let bottom = Face(f.points.reversed().map { $0+n*lo },id) { prism.append(bottom) }
        }
        for (edge,count) in directed where count > 0 {
            guard let a = at[edge[0]], let b = at[edge[1]] else { continue }
            for _ in 0..<count { if let side = Face([a+n*lo,b+n*lo,b+n*hi,a+n*hi],id) { prism.append(side) } }
        }
        guard prism.count >= 5 else { return nil }
        let out = combine(faces,prism,cut:distance < 0)
        guard !out.isEmpty, abs(out.volume-faces.volume) > 1e-4 else { return nil }
        return out
    }
}

extension MoveFace {
    /// SolidWorks Replace Face (flat to a parallel flat face): the move
    /// taking the face at `point` onto the plane of the face at `onto`.
    static func replacing(point:V,normal:V,onto target:V,targetNormal:V) -> MoveFace? {
        let n = normalize(normal)
        guard abs(dot(n,normalize(targetNormal))) > 0.999 else { return nil }
        let m = MoveFace(point:point,normal:n,distance:dot(target-point,n))
        return m.valid ? m : nil
    }
}
