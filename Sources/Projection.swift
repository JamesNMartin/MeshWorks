import Foundation
import simd

enum DrawingView: String, CaseIterable, Codable {
    case top = "Top", front = "Front", right = "Right", iso = "Isometric"
    var axes: (V,V,V) {
        let x = V(1,0,0), y = V(0,1,0), z = V(0,0,1)
        switch self {
        case .top: return (x,y,z)
        case .front: return (x,z,-y)
        case .right: return (y,z,x)
        case .iso:
            let u = normalize(x+y), n = normalize(x-y+z)
            return (u,cross(n,u),n)
        }
    }
}

struct Stroke2D {
    var a: P
    var b: P
    var hidden: Bool
}

private struct Occluder {
    let lo:P, hi:P
    let sides:[V]
    let point:V, normal:V
    init(_ vertices:[V],_ n:V) {
        point = vertices[0]
        normal = n
        var planes = [V]()
        var low = P(repeating:.infinity),high = -low
        for i in vertices.indices {
            let a = vertices[i], b = vertices[(i+1)%vertices.count]
            let p = P(a.x,a.y)
            low = simd_min(low,p)
            high = simd_max(high,p)
            let side = P(a.y-b.y,b.x-a.x)
            if length(side) > tolerance {
                let unit = normalize(side)
                planes.append(V(unit.x,unit.y,-dot(p,unit)))
            }
        }
        lo = low
        hi = high
        sides = planes
    }
    // Clip the projected segment by a convex face and by its depth plane.
    func occlusion(_ a:V,_ b:V) -> (Float,Float)? {
        let p = V(a.x,a.y,1),q = V(b.x,b.y,1)
        var lower: Float = 0, upper: Float = 1
        func clip(_ start:Float,_ end:Float) -> Bool {
            if start < 0 && end < 0 { return false }
            if start < 0 { lower = max(lower,start/(start-end)) }
            if end < 0 { upper = min(upper,start/(start-end)) }
            return lower < upper
        }
        guard clip(dot(point-a,normal)-0.0005,dot(point-b,normal)-0.0005) else { return nil }
        for side in sides {
            guard clip(dot(p,side)+tolerance,dot(q,side)+tolerance) else { return nil }
        }
        return (lower,upper)
    }
}

struct Projection {
    struct Circle: Codable {
        var center:P
        var radius:Float
    }
    var circles = [Circle]()
    var view:DrawingView
    var strokes:[Stroke2D]
    var low:P
    var high:P
    var center:P { (low+high)/2 }
    var size:P { high-low }

    init(_ view:DrawingView,faces:[Face],features:[Feature] = []) {
        self.view = view
        let (u,v,n) = view.axes
        func map(_ p:V) -> V { V(dot(p,u),dot(p,v),dot(p,n)) }
        let blockers = faces.compactMap { face -> Occluder? in
            let normal = map(face.normal)
            guard normal.z > 0.00001 else { return nil }
            return Occluder(face.points.map(map),normal)
        }
        let minimum = blockers.reduce(P(repeating:Float.infinity)) { simd_min($0,$1.lo) }
        let maximum = blockers.reduce(P(repeating:-Float.infinity)) { simd_max($0,$1.hi) }
        low = blockers.isEmpty ? .zero : minimum
        high = blockers.isEmpty ? .zero : maximum
        strokes = []
        guard !blockers.isEmpty else { return }

        // A small uniform index keeps clipping local on feature-heavy parts.
        let steps = min(64,max(4,Int(sqrt(Double(blockers.count)))))
        let cell = simd_max(maximum-minimum,P(repeating:0.001))/Float(steps)
        func cells(_ a:P,_ b:P,_ visit:(Int)->Void) {
            let l = simd_clamp((a-minimum)/cell,.zero,P(repeating:Float(steps-1)))
            let h = simd_clamp((b-minimum)/cell,.zero,P(repeating:Float(steps-1)))
            for y in Int(l.y)...Int(h.y) {
                for x in Int(l.x)...Int(h.x) { visit(y*steps+x) }
            }
        }
        var buckets = [[Int]](repeating:[],count:steps*steps)
        for (i,f) in blockers.enumerated() { cells(f.lo,f.hi) { buckets[$0].append(i) } }
        var visited = [Int](repeating:-1,count:blockers.count)
        var raw = [Stroke2D]()
        for (edge,pair) in faces.boundaries(viewDirection:n).enumerated() {
            let a = map(pair.0), b = map(pair.1)
            let p = P(a.x,a.y), q = P(b.x,b.y)
            let d = q-p
            guard length(d) > 0.001 else { continue }
            let lo = simd_min(p,q), hi = simd_max(p,q)
            var ranges = [(Float,Float)]()
            cells(lo,hi) { k in
                for i in buckets[k] where visited[i] != edge {
                    visited[i] = edge
                    let f = blockers[i]
                    if (hi-f.lo).min() < 0 || (f.hi-lo).min() < 0 { continue }
                    if let interval = f.occlusion(a,b) { ranges.append(interval) }
                }
            }
            var t: Float = 0
            for (start,end) in ranges.sorted(by:{ $0.0 < $1.0 }) where end > t {
                if start > t { raw.append(Stroke2D(a:p+d*t,b:p+d*start,hidden:false)) }
                raw.append(Stroke2D(a:p+d*max(start,t),b:p+d*end,hidden:true))
                t = end
            }
            if t < 1 { raw.append(Stroke2D(a:p+d*t,b:q,hidden:false)) }
        }
        strokes = Self.collapse(raw)
        // Confirm that an original analytic circle still has a visible
        // perimeter after the later features in the tree have rebuilt.
        guard view != .iso else { return }
        for f in features where !f.suppressed && f.shape == .circle && f.sketch == nil && !f.advanced && f.revolution == nil {
            for reflected in (f.mirror == nil ? [false] : [false,true]) {
              for i in f.activeCopies {
                let mirror = reflected ? f.mirror : nil
                guard abs(dot(mirror?.direction(f.axis) ?? f.axis,n)) > 0.999 else { continue }
                let source = f.instancePoint(V(f.center.x,f.center.y,0),copy:i)
                let c = map(mirror?.point(source) ?? source)
                let center = P(c.x,c.y)
                var diameters = [f.width]
                if let hole = f.hole,hole.kind != .simple { diameters.append(hole.diameter) }
                if let cap = f.draftEnd(),let p = cap.first { diameters.append(2*length(p-f.center)) }
                for diameter in diameters {
                    let radius = diameter/2
                    if circles.contains(where:{ length($0.center-center) < tolerance && abs($0.radius-radius) < tolerance }) { continue }
                    let limit = max(0.001,radius*0.0025)
                    let points = strokes.filter { !$0.hidden && abs(length($0.a-center)-radius)<limit && abs(length($0.b-center)-radius)<limit }
                    let sectors = Set(points.map { s in
                        let p = (s.a+s.b)/2-center
                        return Int(floor((atan2(p.y,p.x)+Float.pi)*8/Float.pi))%16
                    })
                    if sectors.count >= 16 { circles.append(Circle(center:center,radius:radius)) }
                }
              }
            }
        }
    }

    // Superimposed front and rear edges become one visible vector.
    private static func collapse(_ raw:[Stroke2D]) -> [Stroke2D] {
        struct Event { var t:Float; var visible:Int; var hidden:Int }
        struct Line { var u:P; var o:P; var events:[Event] = [] }
        var lines = [SIMD3<Int32>:Line]()
        for s in raw where length(s.b-s.a) > tolerance {
            var u = normalize(s.b-s.a)
            if abs(u.x) > 0.001 ? u.x < 0 : u.y < 0 { u = -u }
            let normal = P(-u.y,u.x)
            let offset = dot(s.a,normal)
            let key = SIMD3<Int32>(V(u.x*10000,u.y*10000,offset*1000).rounded(.toNearestOrAwayFromZero))
            let axis = lines[key]?.u ?? u
            let a = dot(s.a,axis), b = dot(s.b,axis)
            lines[key,default:Line(u:u,o:offset*normal)].events.append(Event(t:min(a,b),visible:s.hidden ? 0 : 1,hidden:s.hidden ? 1 : 0))
            lines[key]?.events.append(Event(t:max(a,b),visible:s.hidden ? 0 : -1,hidden:s.hidden ? -1 : 0))
        }
        var result = [Stroke2D]()
        for line in lines.values {
            var visible = 0, hidden = 0
            var last: Float?
            var merged = [Stroke2D]()
            for event in line.events.sorted(by:{ $0.t < $1.t }) {
                if let start = last,event.t-start > tolerance,visible+hidden > 0 {
                    let a = line.o+line.u*start,b = line.o+line.u*event.t
                    if let prev = merged.last,prev.hidden == (visible == 0),length(prev.b-a) < 0.001 {
                        merged[merged.count-1].b = b
                    } else { merged.append(Stroke2D(a:a,b:b,hidden:visible == 0)) }
                }
                visible += event.visible
                hidden += event.hidden
                last = event.t
            }
            result += merged.filter { length($0.a-$0.b) > 0.001 }
        }
        return result
    }
    func dxf(hidden:Bool) -> Data { Self.dxf(strokes,hidden:hidden) }
    static func dxf(_ strokes:[Stroke2D],hidden:Bool = false) -> Data {
        var text = "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1009\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        for s in strokes where hidden || !s.hidden {
            text += "0\nLINE\n8\n\(s.hidden ? "HIDDEN" : "VISIBLE")\n"
            text += String(format:"10\n%.6f\n20\n%.6f\n30\n0\n11\n%.6f\n21\n%.6f\n31\n0\n",s.a.x,s.a.y,s.b.x,s.b.y)
        }
        text += "0\nENDSEC\n0\nEOF\n"
        return Data(text.replacingOccurrences(of:"\n",with:"\r\n").utf8)
    }
}
