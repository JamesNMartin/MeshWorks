import Foundation
import simd

struct SectionPlane {
    var axis:Plane
    var offset:Float
    var flipped = false
    var normal:V { axis.map(V(0,0,1)) }
    var clip:SIMD4<Float> { SIMD4(normal,-offset)*(flipped ? -1 : 1) }
    func local(_ point:V) -> P { P(dot(point,axis.map(V(1,0,0))),dot(point,axis.map(V(0,1,0)))) }
    func world(_ point:P) -> V { axis.map(V(point.x,point.y,offset)) }
    func limits(_ faces:[Face]) -> ClosedRange<Float> {
        let bounds = faces.bounds
        let a = dot(normal,bounds.low), b = dot(normal,bounds.high)
        guard a.isFinite && b.isFinite else { return 0...0 }
        return min(a,b)...max(a,b)
    }
}

struct SectionMesh {
    var triangles = [V]()
    var edges = [Stroke2D]()
    var area:Double = 0
    var complete = true
    private struct Crossing {
        let a,b:P
        func x(_ y:Float) -> Float { a.x+(b.x-a.x)*((y-a.y)/(b.y-a.y)) }
    }

    init(faces:[Face],plane:SectionPlane) {
        // Half-open crossings at a vertex keep adjacent polygons consistent.
        // Pair intersections independently per body so a bore stays empty
        // even inside a second, overlapping body.
        let n = plane.normal, offset = plane.offset
        var groups = [Int:[Crossing]]()
        for face in faces {
            var first:P?
            for i in face.points.indices {
                let a = face.points[i], b = face.points[(i+1)%face.points.count]
                let u = dot(n,a)-offset, v = dot(n,b)-offset
                guard (u > 0) != (v > 0) else { continue }
                let point = plane.local(a+(b-a)*(u/(u-v)))
                guard let start = first else { first = point; continue }
                if length(point-start) > 0.000001 {
                    edges.append(Stroke2D(a:start,b:point,hidden:false))
                    if start.y != point.y {
                        groups[face.bodySlot,default:[]].append(start.y < point.y ? Crossing(a:start,b:point) : Crossing(a:point,b:start))
                    }
                }
                break
            }
        }
        for segments in groups.values {
            let sorted = segments.sorted { $0.a.y < $1.a.y }
            let heights = Set(segments.flatMap { [$0.a.y,$0.b.y] }).sorted()
            var active = [Crossing](),next = 0
            for (low,high) in zip(heights,heights.dropFirst()) where high-low > 0.00001 {
                let mid = (low+high)/2
                active.removeAll { $0.b.y <= mid }
                while next < sorted.count && sorted[next].a.y <= mid {
                    if sorted[next].b.y > mid { active.append(sorted[next]) }
                    next += 1
                }
                active.sort { $0.x(mid) < $1.x(mid) }
                guard active.count.isMultiple(of:2) else { complete = false; continue }
                for i in stride(from:0,to:active.count,by:2) {
                    let l = active[i],r = active[i+1]
                    let width = r.x(mid)-l.x(mid)
                    guard width > 0 else { continue }
                    area += Double(width)*Double(high-low)
                    let a = plane.world(P(l.x(low),low)),b = plane.world(P(r.x(low),low))
                    let c = plane.world(P(r.x(high),high)),d = plane.world(P(l.x(high),high))
                    triangles += [a,b,c,a,c,d]
                }
            }
        }
    }
}
