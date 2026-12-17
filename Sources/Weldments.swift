import Foundation
import simd

/// Weldment structural members: a standard profile swept along a sketch
/// path, mitred at every corner, with a cut list.
struct WeldProfile: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case squareTube = "Square tube", rectTube = "Rectangular tube", pipe = "Round pipe", bar = "Solid bar", round = "Round bar" }
    var kind:Kind
    var width:Float
    var height:Float
    var wall:Float
    var name:String {
        switch kind {
        case .squareTube: return String(format:"SQ %g × %g × %g",width,width,wall)
        case .rectTube: return String(format:"RECT %g × %g × %g",width,height,wall)
        case .pipe: return String(format:"PIPE Ø%g × %g",width,wall)
        case .bar: return String(format:"BAR %g × %g",width,height)
        case .round: return String(format:"ROD Ø%g",width)
        }
    }
    /// Half the profile's size across the sketch plane. The sweep turns the
    /// profile's local X out of the plane, so in-plane is its height.
    var halfAcross:Float { (kind == .rectTube || kind == .bar ? height : width)/2 }
    var hollow:Bool { kind == .squareTube || kind == .rectTube || kind == .pipe }
    var valid:Bool {
        guard width.isFinite, height.isFinite, wall.isFinite, (1...1000).contains(width), (1...1000).contains(kind == .rectTube || kind == .bar ? height : width) else { return false }
        return !hollow || (wall > 0.2 && wall*2 < min(width,kind == .rectTube ? height : width)-0.2)
    }
    func outer(plane:Plane,offset:Float) -> Feature {
        let h = kind == .rectTube || kind == .bar ? height : width
        return Feature(shape:kind == .pipe || kind == .round ? .circle : .rectangle,plane:plane,center:.zero,width:width,height:h,offset:offset)
    }
}

enum Weldment {
    /// Steps for one member run along `path` (plane coordinates): the
    /// solid sweep, and for tubes a cut sweep slightly longer at both ends.
    /// Trim a run's ends back to the outer faces of existing members they
    /// land on (butt joints). `others`: (path, half-width across the plane).
    /// Returns the trimmed path and which ends were trimmed.
    static func trimmed(path:[P],against others:[(path:[P],half:Float)],reach:Float = 25) -> (path:[P],start:Bool,end:Bool) {
        guard path.count >= 2 else { return (path,false,false) }
        var out = path
        var flags = [false,false]
        for (k,endIndex) in [0,path.count-1].enumerated() {
            let inner = endIndex == 0 ? path[1] : path[path.count-2]
            let e = path[endIndex]
            let dir = normalize(e-inner)             // pointing out of the run
            var best:Float?
            var extend:Float?
            for other in others {
                for (a,b) in zip(other.path,other.path.dropFirst()) {
                    let seg = b-a, len = length(seg)
                    guard len > 1e-4 else { continue }
                    let u = seg/len
                    let along = dot(e-a,u)
                    guard along >= -other.half, along <= len+other.half else { continue }
                    let n = P(-u.y,u.x)
                    let side = dot(e-a,n)                // signed distance from that centerline
                    if abs(side) > other.half+0.01 {
                        // Short of the member: extend along dir to its near face.
                        let s = dot(dir,n)
                        guard abs(s) > 0.2, (side > 0) == (s < 0) else { continue }
                        let gap = (abs(side)-other.half)/abs(s)
                        let hit = e+dir*gap
                        let hitAlong = dot(hit-a,u)
                        guard gap <= reach, hitAlong >= 0, hitAlong <= len else { continue }
                        extend = min(extend ?? .infinity,gap)
                        continue
                    }
                    let s = dot(dir,n)                    // approach toward the centerline?
                    guard abs(s) > 0.2 else { continue }
                    // Face on the side we come from: n·x = −sign(s)·half.
                    let face = -(s > 0 ? 1 : -1)*other.half
                    let back = (side-face)/s             // distance to move back along −dir
                    guard back > 0.01, back < length(e-inner)-0.5 else { continue }
                    best = max(best ?? 0,back)
                }
            }
            if let back = best { out[endIndex] = e-dir*back; flags[k] = true }
            else if let gap = extend { out[endIndex] = e+dir*gap; flags[k] = true }
        }
        return (out,flags[0],flags[1])
    }
    /// An existing member as a box around its centreline: `n1` in its sketch
    /// plane across the run (half `h1`), `n2` the plane normal (half `h2`).
    struct Box3 { var path:[V]; var n2:V; var h1:Float; var h2:Float }
    static func box(_ f:Feature) -> Box3? {
        guard let w = f.weld, let pts = f.sweepPath?.points, f.frame == nil else { return nil }
        return Box3(path:pts.map { f.plane.map(V($0.x,$0.y,f.offset)) },n2:f.plane.map(V(0,0,1)),h1:w.halfAcross,h2:w.width/2)
    }
    /// 3D trim/extend: move each end of `path` (world points) along the
    /// run's own direction to the face of the first member box it enters
    /// (trim when the end is inside a box, extend when within `reach`).
    static func trimmed3D(path:[V],against boxes:[Box3],reach:Float = 25) -> (path:[V],start:Bool,end:Bool) {
        guard path.count >= 2 else { return (path,false,false) }
        var out = path
        var flags = [false,false]
        for (k,endIndex) in [0,path.count-1].enumerated() {
            let inner = endIndex == 0 ? path[1] : path[path.count-2]
            let e = path[endIndex]
            let t0 = length(e-inner)
            guard t0 > 1e-4 else { continue }
            let dir = (e-inner)/t0
            var trim:Float?, extend:Float?
            for b in boxes {
                for (a,c) in zip(b.path,b.path.dropFirst()) {
                    let len = length(c-a)
                    guard len > 1e-4 else { continue }
                    let u = (c-a)/len, n1 = normalize(cross(b.n2,u))
                    // Slabs: along u [0,len], n1 [−h1,h1], n2 [−h2,h2].
                    var tin = -Float.infinity, tout = Float.infinity
                    var ok = true
                    for (axis,lo,hi) in [(u,Float(0),len),(n1,-b.h1,b.h1),(b.n2,-b.h2,b.h2)] {
                        let o = dot(inner-a,axis), d = dot(dir,axis)
                        if abs(d) < 1e-6 { if o < lo || o > hi { ok = false; break }; continue }
                        var t1 = (lo-o)/d, t2 = (hi-o)/d
                        if t1 > t2 { swap(&t1,&t2) }
                        tin = max(tin,t1); tout = min(tout,t2)
                    }
                    guard ok, tin < tout, tin > 0.5 else { continue }
                    if tin < t0-0.01 && t0 <= tout+0.01 { trim = max(trim ?? 0,tin) }
                    else if tin > t0+0.01 && tin <= t0+reach { extend = min(extend ?? .infinity,tin) }
                }
            }
            if let t = trim ?? extend { out[endIndex] = inner+dir*t; flags[k] = true }
        }
        return (out,flags[0],flags[1])
    }
    static func members(path:[P],plane:Plane,offset:Float,profile:WeldProfile,label:String,trimStart:Bool = false,trimEnd:Bool = false) -> [Feature] {
        members(points:path.map { V($0.x,$0.y,0) },plane:plane,offset:offset,profile:profile,label:label,trimStart:trimStart,trimEnd:trimEnd)
    }
    /// Members along a 3D path (plane-local points; `.top` at offset 0 = model space).
    static func members(points path:[V],plane:Plane,offset:Float,profile:WeldProfile,label:String,trimStart:Bool = false,trimEnd:Bool = false,radius:Float = 0) -> [Feature] {
        guard path.count >= 2, profile.valid else { return [] }
        var solid = profile.outer(plane:plane,offset:offset)
        solid.sweepPath = SweepPath(points:path,radius:radius)
        solid.depth = 1
        solid.uid = UUID()
        solid.label = label
        solid.weld = profile
        guard profile.hollow else { return [solid] }
        var bore = solid
        let w = profile.wall
        bore.width -= 2*w
        if profile.kind != .pipe { bore.height -= 2*w } else { bore.height = bore.width }
        var extended = path
        let a = normalize(path[1]-path[0]), b = normalize(path[path.count-1]-path[path.count-2])
        // Open ends: run the bore past the end. Butted ends: stop just short
        // so the bore doesn't cut into the member it rests on.
        extended[0] -= a*(trimStart ? -0.01 : 0.5); extended[extended.count-1] += b*(trimEnd ? -0.01 : 0.5)
        bore.sweepPath = SweepPath(points:extended,radius:radius)
        bore.cut = true
        bore.weld = nil
        bore.uid = UUID()
        bore.label = label+" bore"
        return [solid,bore]
    }
    /// End caps: plates of `thickness` closing both open ends of a member
    /// run, flush with the profile's outside, outside the path's length.
    /// Oriented exactly as the sweep's section at that end.
    static func endCaps(path:[P],plane:Plane,offset:Float,profile:WeldProfile,thickness:Float) -> [Feature] {
        guard path.count >= 2, profile.valid, (0.2...100).contains(thickness) else { return [] }
        let pts = path.map { V($0.x,$0.y,0) }
        let tangents = zip(pts,pts.dropFirst()).map { normalize($1-$0) }
        var q = simd_quatf(from:V(0,0,1),to:tangents[0])
        let start = q
        for (t,next) in zip(tangents,tangents.dropFirst()) { q = simd_normalize(simd_quatf(from:t,to:next)*q) }
        let basis = simd_quatf(simd_float3x3(columns:(plane.map(V(1,0,0)),plane.map(V(0,1,0)),plane.map(V(0,0,1)))))
        func cap(_ local:simd_quatf,at c:V,outward:Bool) -> Feature {
            var f = profile.outer(plane:plane,offset:0)
            f.frame = Placement(translation:plane.map(c+V(0,0,offset)),orientation:simd_normalize(basis*local*basis.inverse).vector)
            f.offset = outward ? 0 : -thickness
            f.depth = thickness
            f.uid = UUID()
            f.label = "End cap"
            return f
        }
        return [cap(start,at:pts[0],outward:false),cap(q,at:pts[pts.count-1],outward:true)]
    }
    /// Gussets: a triangular plate of `thickness` in the inside of every
    /// corner of the run, legs `size` long along the members' inner faces,
    /// centred on the sketch plane (the members' mid-plane).
    static func gussets(path:[P],plane:Plane,offset:Float,profile:WeldProfile,size:Float,thickness:Float) -> [Feature] {
        guard path.count >= 3, profile.valid, (1...2000).contains(size), (0.2...100).contains(thickness) else { return [] }
        let half = (profile.kind == .rectTube || profile.kind == .bar ? profile.height : profile.width)/2
        var out = [Feature]()
        for i in 1..<(path.count-1) {
            let c = path[i]
            let u = normalize(path[i-1]-c), v = normalize(path[i+1]-c)
            let bis = u+v
            guard length(bis) > 1e-3 else { continue }     // straight through: no corner
            let phi = acos(max(-1,min(1,dot(u,v))))
            guard phi > 0.1, phi < Float.pi-0.05 else { continue }
            // Inner corner where the members' inside faces meet; nudge the
            // plate 0.05 mm into the walls so the union welds cleanly.
            let q = c+normalize(bis)*((half-0.05)/sin(phi/2))
            let loop = [q,q+u*size,q+v*size]
            var f = Feature(plane:plane)
            f.sketch = Sketch(u.x*v.y-u.y*v.x > 0 ? loop : loop.reversed())
            f.offset = offset-thickness/2
            f.depth = thickness
            f.uid = UUID()
            f.label = "Gusset"
            out.append(f)
        }
        return out
    }
    struct CutItem: Equatable { var profile:String; var length:Float; var startAngle:Float; var endAngle:Float }
    /// One item per straight member: centre-line length and the mitre
    /// angle at each end (0 = square cut).
    static func cutList(path:[P],profile:WeldProfile) -> [CutItem] {
        guard path.count >= 2 else { return [] }
        func turn(_ i:Int) -> Float {
            guard i > 0, i < path.count-1 else { return 0 }
            let u = normalize(path[i]-path[i-1]), v = normalize(path[i+1]-path[i])
            return acos(max(-1,min(1,dot(u,v))))*90/Float.pi
        }
        return (0..<(path.count-1)).map { i in
            CutItem(profile:profile.name,length:length(path[i+1]-path[i]),startAngle:turn(i),endAngle:turn(i+1))
        }
    }
    static func csv(_ items:[CutItem]) -> String {
        var lines = ["Item,Profile,Length (mm),Start mitre (°),End mitre (°)"]
        for (k,c) in items.enumerated() { lines.append(String(format:"%d,%@,%.2f,%.1f,%.1f",k+1,c.profile,c.length,c.startAngle,c.endAngle)) }
        return lines.joined(separator:"\n")+"\n"
    }
}

extension Array where Element == Feature {
    /// Cut list across every structural member in the part.
    var weldmentCutList:[Weldment.CutItem] {
        flatMap { f -> [Weldment.CutItem] in
            guard let profile = f.weld, let pts = f.sweepPath?.points else { return [] }
            return Weldment.cutList(path:pts.map { P($0.x,$0.y) },profile:profile)
        }
    }
}
