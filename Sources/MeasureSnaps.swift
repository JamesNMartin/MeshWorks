import Foundation
import simd

/// A snappable point: sketch and model corners, edge midpoints, arc centers.
struct SnapPoint {
    enum Kind: String { case corner = "Corner", midpoint = "Midpoint", center = "Center", origin = "Origin" }
    var point: V
    var kind: Kind
    /// History step that owns the point (a sketch for linked features).
    var owner: Int?
    var label: String
}

/// One measurement pick: a snap point, an edge or a face.
struct MeasurePick {
    enum Kind { case point(SnapPoint.Kind), edge, face }
    var kind: Kind
    var point: V
    var normal: V = .zero
    var edge: RulerSegment?
    var owner: Int?
    var label: String
    var isPoint: Bool { if case .point = kind { return true }; return false }
}

extension Array where Element == Feature {
    /// Snap points from sketches and feature profiles, in history order.
    /// Points of a feature built from a sketch belong to that sketch, so
    /// moving them moves the sketch and everything built on it.
    func measureSnaps(names:(Int)->String) -> [SnapPoint] {
        guard let resolved = supported() else { return [] }
        let steps = resolved.steps
        var used = Set<UUID>()
        for (j,f) in steps.enumerated() where !resolved.inactive.contains(j) { if let p = f.profile { used.insert(p) } }
        var result = [SnapPoint(point:.zero,kind:.origin,owner:nil,label:"Origin")]
        for (i,s) in steps.enumerated() {
            if s.isEquations || s.suppressed { continue }
            if let g = s.refGeometry {
                switch g {
                case .point(let p): result.append(SnapPoint(point:p,kind:.origin,owner:nil,label:names(i)))
                case .axis(let o,_): result.append(SnapPoint(point:o,kind:.origin,owner:nil,label:names(i)+" origin"))
                case .coordinateSystem(let pose): result.append(SnapPoint(point:pose.translation,kind:.origin,owner:nil,label:names(i)+" origin"))
                }
                continue
            }
            if s.isPlane {
                result.append(SnapPoint(point:s.map(V(0,0,s.offset)),kind:.origin,owner:nil,label:names(i)+" origin"))
                continue
            }
            let zs:[Float]
            var owner = i
            if s.isSketch {
                if let id = s.uid, used.contains(id) { continue }
                zs = [s.offset]
            } else {
                guard !resolved.inactive.contains(i), s.boolean == nil, !s.advanced else { continue }
                if let ref = s.profile, let j = steps.firstIndex(where:{ $0.uid == ref }) { owner = j }
                zs = s.revolution != nil ? [s.offset] : [s.startZ,s.endZ]
            }
            let name = names(owner)
            for c in s.placedSketch?.construction ?? [] {
                for (q,kind) in [(c.a,SnapPoint.Kind.corner),(c.b,.corner),((c.a+c.b)/2,.midpoint)] {
                    result.append(SnapPoint(point:s.map(V(q.x,q.y,zs[0])),kind:kind,owner:owner,label:name+" · Centerline "+kind.rawValue.lowercased()))
                }
            }
            for loop in s.regionLoops {
                guard let sketch = loop.feature.placedSketch else { continue }
                let pts = sketch.points
                for k in pts.indices {
                    let a = pts[k], b = pts[(k+1)%pts.count]
                    var flat = [(a,SnapPoint.Kind.corner)]
                    if let arc = sketch.edges[k].arc, let g = arc.geometry(from:a,to:b) {
                        flat.append((g.center,.center))
                        let r = a-g.center, t = Float(g.sweep/2)
                        flat.append((g.center+P(r.x*cos(t)-r.y*sin(t),r.x*sin(t)+r.y*cos(t)),.midpoint))
                    } else {
                        flat.append(((a+b)/2,.midpoint))
                    }
                    for z in zs {
                        for (q,kind) in flat {
                            result.append(SnapPoint(point:s.map(V(q.x,q.y,z)),kind:kind,owner:owner,label:name+" · "+kind.rawValue))
                        }
                    }
                }
            }
        }
        return result
    }
}

extension Array where Element == RulerSegment {
    /// Model corners (not the facets of curved edges) and midpoints of real edges.
    func cornerSnaps(limit:Int = 1500) -> [SnapPoint] {
        func key(_ v:V) -> SIMD3<Int32> { SIMD3<Int32>((v*1000).rounded(.toNearestOrAwayFromZero)) }
        var directions = [SIMD3<Int32>:[V]]()
        for e in self where e.distance > 1e-4 {
            directions[key(e.a),default:[]].append(e.direction)
            directions[key(e.b),default:[]].append(-e.direction)
        }
        func isCorner(_ v:V) -> Bool {
            guard let d = directions[key(v)] else { return false }
            if d.count >= 3 { return true }
            return d.count == 2 && dot(d[0],-d[1]) < 0.906 // bends more than 25°
        }
        var result = [SnapPoint](), seen = Set<SIMD3<Int32>>()
        for e in self where e.distance > 1e-4 {
            for v in [e.a,e.b] where isCorner(v) && seen.insert(key(v)).inserted {
                result.append(SnapPoint(point:v,kind:.corner,owner:nil,label:"Model · Corner"))
            }
            if e.distance >= 0.5 && isCorner(e.a) && isCorner(e.b) {
                result.append(SnapPoint(point:(e.a+e.b)/2,kind:.midpoint,owner:nil,label:"Model · Midpoint"))
            }
            if result.count >= limit { break }
        }
        return result
    }
}

    /// Distance between two picks and the segment that shows it.
struct Measurement {
    var title:String, distance:Float, from:V, to:V, angle:Float?, parallel:Bool, showDelta:Bool
    init(_ t:(String,Float,V,V,Float?,Bool,Bool)) { (title,distance,from,to,angle,parallel,showDelta) = t }
    init(_ a:MeasurePick,_ b:MeasurePick) { self.init(Measurement.compute(a,b)) }
    static func compute(_ a:MeasurePick,_ b:MeasurePick) -> (String,Float,V,V,Float?,Bool,Bool) {
        switch (a.kind,b.kind) {
        case (.face,.face):
            let angle = RulerSegment.angle(a.normal,b.normal)
            if abs(dot(a.normal,b.normal)) > 0.999 {
                let offset = dot(b.point-a.point,a.normal)
                return ("Parallel faces",abs(offset),a.point,a.point+offset*a.normal,angle,true,false)
            }
            return ("Angle",0,a.point,b.point,angle,false,false)
        case (.face,_),(_,.face):
            let (face,other) = { if case .face = a.kind { return (a,b) } else { return (b,a) } }()
            let p = other.edge.map { ($0.a+$0.b)/2 } ?? other.point
            let offset = dot(p-face.point,face.normal)
            let foot = p-offset*face.normal
            let (from,to) = face.point == a.point ? (foot,p) : (p,foot)
            return ("Normal distance",abs(offset),from,to,nil,true,true)
        case (.edge,.edge):
            let gap = a.edge!.gap(to:b.edge!)
            let angle = RulerSegment.angle(a.edge!.direction,b.edge!.direction)
            return (angle < 0.01 || angle > 179.99 ? "Parallel edges" : "Minimum gap",gap.distance,gap.a,gap.b,nil,true,true)
        case (.edge,_):
            let foot = a.edge!.closest(b.point)
            return ("Point to edge",length(b.point-foot),foot,b.point,nil,true,true)
        case (_,.edge):
            let foot = b.edge!.closest(a.point)
            return ("Point to edge",length(foot-a.point),a.point,foot,nil,true,true)
        default:
            return ("Distance",length(b.point-a.point),a.point,b.point,nil,true,true)
        }
    }
}

extension Array where Element == Feature {
    /// Translate a sketch or feature by a model-space delta. Sketches move
    /// within their plane (and along its normal when not on a reference
    /// plane or face). Returns nil when the move is not possible.
    func moving(_ i:Int,by delta:V) -> Feature? {
        guard indices.contains(i) else { return nil }
        let step = self[i]
        let du = dot(delta,step.u), dv = dot(delta,step.v), dn = dot(delta,step.axis)
        let pinned = step.planeRef != nil || step.support != nil
        if pinned && abs(dn) > 0.001 { return nil }
        let bound = Set(step.bindings?.keys.map { $0 } ?? [])
        if (abs(du) > 1e-6 && bound.contains("x")) || (abs(dv) > 1e-6 && bound.contains("y")) || (abs(dn) > 1e-6 && bound.contains("offset")) { return nil }
        var next = step
        if step.isSketch {
            next.center += P(du,dv)
            if !pinned { next.offset += dn }
            next.contours = step.contours?.map { c in
                var c = c
                c.points = c.points.map { $0+P(du,dv) }
                for k in c.edges.indices { c.edges[k].fixed = c.edges[k].fixed.map { $0+P(du,dv) } }
                return c
            }
            return next.valid ? next : nil
        }
        guard step.profile == nil else { return nil }
        return step.translated(by:delta)
    }
}

extension SnapPoint {
    /// The candidate nearest `hit` within `radius`, else `hit` itself.
    static func snapped(_ hit:V,to candidates:[V],radius:Float) -> (point:V,snapped:Bool) {
        guard let best = candidates.min(by:{ length($0-hit) < length($1-hit) }), length(best-hit) <= radius else { return (hit,false) }
        return (best,true)
    }
}
