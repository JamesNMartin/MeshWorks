import Foundation
import simd

/// SolidWorks Convert Entities for a planar face: the outline (and holes)
/// of the model face under a tap, in the sketch coordinates of `base`.
extension Array where Element == Face {
    func convertedLoops(at hit:V, normal:V, base:Feature) -> (outer:[P], holes:[[P]])? {
        let n = normalize(normal)
        // Sketch coordinates: undo the frame, then the plane mapping.
        func local(_ w:V) -> P {
            var d = w-base.origin
            if let frame = base.frame { d = frame.rotation.inverse.act(d) }
            switch base.plane {
            case .top: return P(d.x,d.y)
            case .front: return P(d.x,d.z)
            case .right: return P(d.y,d.z)
            }
        }
        let flat = filter { dot($0.normal,n) > 0.9999 && abs(dot($0.points[0]-hit,n)) < 0.01 }
        guard !flat.isEmpty else { return nil }
        // Quantize so shared vertices match exactly.
        func key(_ p:P) -> SIMD2<Int64> { SIMD2<Int64>(Int64((p.x*1e4).rounded()),Int64((p.y*1e4).rounded())) }
        var position = [SIMD2<Int64>:P]()
        var edges = [(SIMD2<Int64>,SIMD2<Int64>)]()
        for face in flat {
            let pts = face.points.map(local)
            for i in pts.indices {
                let a = key(pts[i]), b = key(pts[(i+1)%pts.count])
                position[a] = pts[i]; position[b] = pts[(i+1)%pts.count]
                if a != b { edges.append((a,b)) }
            }
        }
        // Split edges at vertices lying on them (T-junctions from the BSP).
        let vertices = [SIMD2<Int64>](position.keys)
        var split = [(SIMD2<Int64>,SIMD2<Int64>)]()
        for (a,b) in edges {
            let pa = position[a]!, pb = position[b]!, d = pb-pa, l2 = length_squared(d)
            var cuts:[(Float,SIMD2<Int64>)] = []
            for v in vertices where v != a && v != b {
                let q = position[v]!
                let t = dot(q-pa,d)/l2
                guard t > 1e-4, t < 1-1e-4, length(pa+d*t-q) < 2e-4 else { continue }
                cuts.append((t,v))
            }
            var prev = a
            for (_,v) in cuts.sorted(by:{ $0.0 < $1.0 }) { split.append((prev,v)); prev = v }
            split.append((prev,b))
        }
        // Interior edges appear once in each direction; cancel them.
        var count = [[SIMD2<Int64>]:Int]()
        for (a,b) in split { count[[a,b],default:0] += 1 }
        var next = [SIMD2<Int64>:[SIMD2<Int64>]]()
        for ((a,b),c) in count.map({ (($0.key[0],$0.key[1]),$0.value) }) {
            let left = c - (count[[b,a]] ?? 0)
            if left > 0 { for _ in 0..<left { next[a,default:[]].append(b) } }
        }
        // Chain the boundary into loops.
        var loops = [[P]]()
        while let start = next.first(where:{ !$0.value.isEmpty })?.key {
            var loop = [start], at = start
            while true {
                guard var outs = next[at], !outs.isEmpty else { return nil }
                let to = outs.removeLast()
                next[at] = outs
                if to == start { break }
                loop.append(to)
                at = to
                guard loop.count < 5000 else { return nil }
            }
            // Merge near-duplicate points (BSP slivers), then drop collinear ones.
            var pts = [P]()
            for q in loop.map({ position[$0]! }) where pts.last.map({ length($0-q) >= 0.005 }) ?? true { pts.append(q) }
            while pts.count > 1 && length(pts[0]-pts[pts.count-1]) < 0.005 { pts.removeLast() }
            var i = 0
            while pts.count > 3 && i < pts.count {
                let a = pts[(i+pts.count-1)%pts.count], b = pts[i], c = pts[(i+1)%pts.count]
                if abs(Float(Sketch.turn(a,b,c))) < 1e-6*Swift.max(1,length(c-a)) { pts.remove(at:i) } else { i += 1 }
            }
            if pts.count >= 3 && abs(pts.indices.reduce(Float(0)) { $0 + pts[$1].x*pts[($1+1)%pts.count].y - pts[$1].y*pts[($1+1)%pts.count].x }) > 0.02 { loops.append(pts) }
        }
        func area(_ p:[P]) -> Float { p.indices.reduce(0) { $0 + cross2(p[$1],p[($1+1)%p.count]) }/2 }
        func cross2(_ a:P,_ b:P) -> Float { a.x*b.y-a.y*b.x }
        func inside(_ q:P,_ p:[P]) -> Bool {
            var c = false, j = p.count-1
            for i in p.indices {
                if (p[i].y > q.y) != (p[j].y > q.y) && q.x < (p[j].x-p[i].x)*(q.y-p[i].y)/(p[j].y-p[i].y)+p[i].x { c.toggle() }
                j = i
            }
            return c
        }
        let h = local(hit)
        // Outer boundaries wind the same way as the face; holes the other way.
        let sign:Float = area(loops.max(by:{ abs(area($0)) < abs(area($1)) }) ?? []) < 0 ? -1 : 1
        let outers = loops.filter { area($0)*sign > 0 && inside(h,$0) }
        guard let outer = outers.min(by:{ abs(area($0)) < abs(area($1)) }) else { return nil }
        let holes = loops.filter { area($0)*sign < 0 && inside($0[0],outer) && !inside(h,$0) }
        let ccw = { (p:[P]) -> [P] in area(p) < 0 ? p.reversed() : p }
        return (ccw(outer),holes.map(ccw))
    }
}
