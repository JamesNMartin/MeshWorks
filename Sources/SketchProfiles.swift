import Foundation
import simd

extension Feature {
    /// Feature type as listed in the design tree.
    var treeKind: String {
        if isSketch { return "Sketch" }
        if let sensor { return "Sensor-"+sensor.kind.rawValue }
        if decal != nil { return "Decal" }
        if isEquations { return "Equations" }
        if isPlane { return "Plane" }
        if sketch3D != nil { return "3DSketch" }
        if let surfaceName { return surfaceName }
        if let refGeometry { return refGeometry.kind }
        if bodyMove != nil { return "Body-Move/Copy" }
        if splitBody != nil { return "Split" }
        if let bodyOp { return "Body-"+bodyOp.kind.rawValue.capitalized }
        if moveFace != nil { return "Move Face" }
        if faceDraft != nil { return "Draft" }
        if flex != nil { return "Flex" }
        if sheet != nil { return "Base-Flange" }
        if sheetParent != nil { return "Edge-Flange" }
        if weld != nil { return "Structural Member" }
        if let boolean { return boolean.operation.rawValue }
        if hole != nil { return "Hole" }
        if shell != nil { return "Shell" }
        if loft != nil { return cut ? "Cut-Loft" : "Loft" }
        if sweepPath != nil { return cut ? "Cut-Sweep" : "Sweep" }
        if revolution != nil { return cut ? "Cut-Revolve" : "Revolve" }
        return cut ? "Cut-Extrude" : "Boss-Extrude"
    }
    /// Sketch geometry in plane coordinates, with the step's center and angle
    /// applied. Parametric profiles become equivalent lines and arcs.
    /// Plane coordinates of the revolve axis: origin `a`, direction `d`.
    /// `local` puts a plane point into axis coordinates (x = radius,
    /// y = along the axis); `plane` maps back. Without a centerline the
    /// axis is the plane's vertical axis and both are the identity.
    var revolveFrame: (local:(P)->P, plane:(P)->P) {
        guard let k = revolveAxis, let lines = placedSketch?.construction, lines.indices.contains(k),
              lines[k].length >= 0.01 else { return ({ $0 },{ $0 }) }
        let a = lines[k].a, d = normalize(lines[k].b-lines[k].a), n = P(d.y,-d.x)
        return ({ p in P(dot(p-a,n),dot(p-a,d)) },{ q in a+n*q.x+d*q.y })
    }
    var placedSketch: Sketch? {
        let t = angle * .pi/180
        func place(_ p:P) -> P { center + P(cos(t)*p.x-sin(t)*p.y,sin(t)*p.x+cos(t)*p.y) }
        if var s = sketch {
            s.points = s.points.map(place)
            for k in s.edges.indices { s.edges[k].fixed = s.edges[k].fixed.map(place) }
            s.construction = s.construction?.map { Sketch.Centerline(a:place($0.a),b:place($0.b)) }
            return s.valid ? s : nil
        }
        let x = width/2, y = height/2
        var s:Sketch
        switch shape {
        case .rectangle:
            s = Sketch([P(-x,-y),P(x,-y),P(x,y),P(-x,y)].map(place))
        case .hexagon:
            s = Sketch((0..<6).map { k in let a = Float(k)*Float.pi/3; return place(P(x*cos(a),x*sin(a))) })
        case .ellipse:
            // Width and height are the two axes; 72 straight segments.
            s = Sketch((0..<72).map { k in let a = Float(k)*Float.pi/36; return place(P(x*cos(a),y*sin(a))) })
        case .circle:
            s = Sketch([P(x,0),P(-x,0)].map(place))
            for k in 0..<2 { s.edges[k].arc = .init(radius:x,clockwise:false) }
        case .slot:
            guard x > y else {
                s = Sketch([P(x,0),P(-x,0)].map(place))
                for k in 0..<2 { s.edges[k].arc = .init(radius:x,clockwise:false) }
                break
            }
            let c = x-y
            s = Sketch([P(-c,-y),P(c,-y),P(c,y),P(-c,y)].map(place))
            s.edges[1].arc = .init(radius:y,clockwise:false)
            s.edges[3].arc = .init(radius:y,clockwise:false)
        }
        return s.valid ? s : nil
    }
}

extension Feature {
    /// One feature per sketch loop, with nesting depth (0 = outermost).
    /// Whether two closed loops cross or touch.
    static func loopsCross(_ p:[P],_ q:[P]) -> Bool {
        guard p.count >= 2, q.count >= 2 else { return false }
        let pl = p.reduce(P(repeating:.infinity)) { simd_min($0,$1) }, ph = p.reduce(P(repeating:-.infinity)) { simd_max($0,$1) }
        let ql = q.reduce(P(repeating:.infinity)) { simd_min($0,$1) }, qh = q.reduce(P(repeating:-.infinity)) { simd_max($0,$1) }
        guard (simd_min(ph,qh)-simd_max(pl,ql)).min() >= 0 else { return false }
        func turn(_ a:P,_ b:P,_ c:P) -> Float { (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x) }
        for i in p.indices {
            let a = p[i], b = p[(i+1)%p.count]
            for j in q.indices {
                let c = q[j], d = q[(j+1)%q.count]
                if (simd_min(simd_max(a,b),simd_max(c,d))-simd_max(simd_min(a,b),simd_min(c,d))).min() < 0 { continue }
                if turn(a,b,c)*turn(a,b,d) <= 0 && turn(c,d,a)*turn(c,d,b) <= 0 { return true }
            }
        }
        return false
    }
    var regionLoops: [(feature:Feature,depth:Int)] {
        var main = self
        main.contours = nil
        var loops = [main]
        for c in contours ?? [] {
            var g = main
            g.sketch = c
            g.shape = .rectangle
            g.center = .zero
            g.angle = 0
            loops.append(g)
        }
        let outlines = loops.map(\.outline)
        return loops.indices.map { k in
            let pts = outlines[k]
            // A point on the loop itself: for non-crossing loops it lies inside
            // exactly the loops that enclose this one (centroids fail for rings).
            guard let probe = pts.first else { return (loops[k],0) }
            let depth = outlines.indices.filter { $0 != k && Feature.inside(probe,outlines[$0]) }.count
            return (loops[k],depth)
        }.sorted { $0.depth < $1.depth }
    }
    static func inside(_ p:P,_ poly:[P]) -> Bool {
        var result = false
        var j = poly.count-1
        for i in poly.indices {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y) && p.x < (b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x { result.toggle() }
            j = i
        }
        return result
    }
    /// Build the region tool (outer loops minus holes plus islands) per
    /// instance, then add it to or cut it from the target.
    func combineRegions(_ index:Int,into target:inout [Face]) {
        let loops = regionLoops.map { entry -> (Feature,Bool) in
            var g = entry.feature
            g.cut = false
            let hole = entry.depth % 2 == 1
            if hole {
                // Overshoot hole prisms so they never share a cap plane with the outline.
                g.endCondition = .blind
                g.offset = min(startZ,endZ)-0.01
                g.depth = abs(depth)+0.02
            }
            return (g,hole)
        }
        instances { copy,reflected in
            var tool = [Face]()
            for (g,hole) in loops {
                let prism = g.solid(index,copy:copy,mirrored:reflected)
                guard !prism.isEmpty else { continue }
                tool = tool.isEmpty && !hole ? prism : combine(tool,prism,cut:hole)
            }
            guard !tool.isEmpty else { return }
            target = combine(target,tool,cut:cut)
        }
    }
}

extension Feature {
    /// Inner loop of a Thin Feature: the profile outline offset inward by
    /// `thin`. Nil when the wall doesn't fit (it would cross itself or
    /// close up).
    var thinLoop: Sketch? {
        guard let t = thin, t > 0 else { return nil }
        var pts = outline
        guard pts.count >= 3 else { return nil }
        let area = pts.indices.reduce(Float(0)) { $0 + pts[$1].x*pts[($1+1)%pts.count].y - pts[$1].y*pts[($1+1)%pts.count].x }/2
        if area < 0 { pts.reverse() }
        guard abs(area) > 0 else { return nil }
        let n = pts.count
        var inner = [P]()
        for i in 0..<n {
            let a = pts[(i+n-1)%n], b = pts[i], c = pts[(i+1)%n]
            let d1 = simd_normalize(b-a), d2 = simd_normalize(c-b)
            // Inward normals of a counter-clockwise loop point left.
            let n1 = P(-d1.y,d1.x), n2 = P(-d2.y,d2.x)
            let bisector = n1+n2
            let len = simd_length(bisector)
            guard len > 1e-4 else { return nil }
            let m = bisector/len
            let cosHalf = simd_dot(m,n1)
            guard cosHalf > 0.2 else { return nil }   // very sharp corner
            inner.append(b + m*(t/cosHalf))
        }
        // Each inner vertex must sit a full wall inside every outer edge.
        func distance(_ p:P,_ a:P,_ b:P) -> Float {
            let d = b-a, l2 = simd_length_squared(d)
            let u = l2 > 0 ? min(max(simd_dot(p-a,d)/l2,0),1) : 0
            return simd_length(a+d*u-p)
        }
        for q in inner {
            guard Feature.inside(q,pts) else { return nil }
            let nearest = pts.indices.map { distance(q,pts[$0],pts[($0+1)%n]) }.min() ?? 0
            guard nearest > t*0.98 else { return nil }
        }
        let innerArea = inner.indices.reduce(Float(0)) { $0 + inner[$1].x*inner[($1+1)%n].y - inner[$1].y*inner[($1+1)%n].x }/2
        guard innerArea > 0.01 else { return nil }
        let loop = Sketch(inner)
        return loop.valid ? loop : nil
    }
}

extension Feature {
    /// The rib path: the sketch's centerlines chained end to end. Nil unless
    /// every centerline joins the chain.
    var ribPath: [P]? {
        guard var lines = sketch?.construction, !lines.isEmpty else { return nil }
        // A thin revolve's axis centerline is not part of the wall's path.
        if revolution != nil, let k = revolveAxis, lines.indices.contains(k) { lines.remove(at:k) }
        lines.removeAll { $0.reference == true }
        guard !lines.isEmpty else { return nil }
        let first = lines.removeFirst()
        var path = [first.a,first.b]
        let join: Float = 0.01
        while !lines.isEmpty {
            guard let k = lines.firstIndex(where:{ l in
                [l.a,l.b].contains { simd_distance($0,path.last!) < join || simd_distance($0,path.first!) < join }
            }) else { return nil }
            let l = lines.remove(at:k)
            if simd_distance(l.a,path.last!) < join { path.append(l.b) }
            else if simd_distance(l.b,path.last!) < join { path.append(l.a) }
            else if simd_distance(l.b,path.first!) < join { path.insert(l.a,at:0) }
            else { path.insert(l.b,at:0) }
        }
        return path
    }
    /// Closed outline of the rib wall: the path offset half the thickness to
    /// each side with mitred joins and square ends.
    var ribOutline: [P]? {
        guard let t = rib else { return nil }
        if let reach = ribReach { return ribLoop(thickness:t,sides:reach > 0 ? (reach,0) : (0,reach)) }
        return ribLoop(thickness:t)
    }
    /// The rib's wall outline at a given thickness (point for point the
    /// same as `ribOutline`, so drafted ribs can blend between the two).
    func ribLoop(thickness t:Float,sides:(Float,Float)? = nil) -> [P]? {
        guard t > 0, let path = ribPath, path.count >= 2 else { return nil }
        let h = t/2
        var dirs = [P]()
        for i in 0..<(path.count-1) {
            let d = path[i+1]-path[i]
            guard simd_length(d) > t else { return nil }
            dirs.append(simd_normalize(d))
        }
        if path.count > 2, simd_distance(path.first!,path.last!) < 0.01 { return nil }   // closed loops are profiles, not ribs
        var left = [P](), right = [P]()
        for i in path.indices {
            let n: P
            if i == 0 { n = P(-dirs[0].y,dirs[0].x) }
            else if i == path.count-1 { n = P(-dirs[i-1].y,dirs[i-1].x) }
            else {
                let n1 = P(-dirs[i-1].y,dirs[i-1].x), n2 = P(-dirs[i].y,dirs[i].x)
                let m = n1+n2
                guard simd_length(m) > 1e-3 else { return nil }
                let mm = simd_normalize(m)
                let c = simd_dot(mm,n1)
                guard c > 0.3 else { return nil }
                n = mm/c
            }
            left.append(path[i]+n*(sides?.0 ?? h))
            right.append(path[i]+n*(sides?.1 ?? -h))
        }
        let loop = left + right.reversed()
        guard Sketch(loop).valid else { return nil }
        return loop
    }
}

extension Sketch {
    /// The same sketch moved by `d` (fixed points follow; centerlines are
    /// dropped from the copy).
    func translated(by d:P) -> Sketch? {
        var next = self
        next.points = points.map { $0+d }
        for i in edges.indices {
            if let f = edges[i].fixed { next.edges[i].fixed = f+d }
            if let sp = edges[i].spline { next.edges[i].spline = sp.map { $0+d } }
        }
        next.construction = nil
        return next.valid ? next : nil
    }
}

extension Sketch {
    /// The same sketch turned `degrees` counter-clockwise about `pivot`.
    /// Horizontal/vertical relations are freed unless the turn is a
    /// multiple of 90°; angle dimensions turn with it.
    func rotated(about pivot:P,degrees:Float) -> Sketch? {
        let t = degrees * .pi/180, c = cos(t), s = sin(t)
        func turn(_ p:P) -> P { let v = p-pivot; return pivot+P(c*v.x-s*v.y,s*v.x+c*v.y) }
        let quarter = (degrees/90).rounded()
        let square = abs(degrees/90-quarter) < 1e-4
        let swap = square && Int(quarter) % 2 != 0
        var next = self
        next.points = points.map(turn)
        for i in edges.indices {
            if let f = edges[i].fixed { next.edges[i].fixed = turn(f) }
            if let sp = edges[i].spline { next.edges[i].spline = sp.map(turn) }
            if let a = edges[i].angle {
                var r = (a+degrees).truncatingRemainder(dividingBy:360)
                if r < 0 { r += 360 }
                next.edges[i].angle = r
            }
            switch edges[i].axis {
            case .horizontal: next.edges[i].axis = !square ? .free : swap ? .vertical : .horizontal
            case .vertical: next.edges[i].axis = !square ? .free : swap ? .horizontal : .vertical
            default: break
            }
        }
        next.construction = nil
        return next.valid ? next : nil
    }
}

extension Feature {
    /// Every closed loop of a sketch step: the main sketch, then contours.
    private var allLoops:[[P]] {
        var loops = [sketch.map { $0.sampled ?? $0.points } ?? []]
        for c in contours ?? [] { loops.append(c.sampled ?? c.points) }
        return loops.filter { $0.count >= 3 }
    }
    static func loopsOverlap(_ a:[P],_ b:[P]) -> Bool {
        func cross(_ o:P,_ p:P,_ q:P) -> Float { (p.x-o.x)*(q.y-o.y)-(p.y-o.y)*(q.x-o.x) }
        for i in a.indices {
            let p1 = a[i], p2 = a[(i+1)%a.count]
            for j in b.indices {
                let q1 = b[j], q2 = b[(j+1)%b.count]
                let d1 = cross(q1,q2,p1), d2 = cross(q1,q2,p2), d3 = cross(p1,p2,q1), d4 = cross(p1,p2,q2)
                if ((d1 > 0) != (d2 > 0)) && ((d3 > 0) != (d4 > 0)) && d1 != 0 && d2 != 0 && d3 != 0 && d4 != 0 { return true }
            }
        }
        return inside(a[0],b) || inside(b[0],a)
    }
    /// Add sketch loops as extra contours when none touches an existing loop
    /// or another new one.
    func addingLoops(_ extra:[Sketch]) -> Feature? {
        guard isSketch, !extra.isEmpty else { return nil }
        var loops = allLoops
        for e in extra {
            let pts = e.sampled ?? e.points
            guard !loops.contains(where:{ Feature.loopsOverlap($0,pts) }) else { return nil }
            loops.append(pts)
        }
        var next = self
        next.contours = (contours ?? []) + extra
        return next.valid ? next : nil
    }
    /// SolidWorks Mirror Entities: a mirrored copy of the main loop across
    /// centerline `k`, kept beside the original.
    func mirroringCopy(across k:Int) -> Feature? {
        guard let line = sketch?.construction?[safe:k], var copy = sketch?.reflected(across:line) else { return nil }
        copy.construction = nil
        return addingLoops([copy])
    }
    /// SolidWorks Linear Sketch Pattern: copies of the main loop along X
    /// and Y (instance 1 is the original).
    func linearSketchPattern(columns:Int,rows:Int,dx:Float,dy:Float) -> Feature? {
        guard let sketch, (1...25).contains(columns), (1...25).contains(rows), columns*rows > 1 else { return nil }
        var copies = [Sketch]()
        for r in 0..<rows { for c in 0..<columns where r > 0 || c > 0 {
            guard let moved = sketch.translated(by:P(Float(c)*dx,Float(r)*dy)) else { return nil }
            copies.append(moved)
        } }
        return addingLoops(copies)
    }
}

extension Feature {
    /// SolidWorks Circular Sketch Pattern: `count` instances of the main
    /// loop spread over `degrees` about `pivot` (360 = evenly all round).
    func circularSketchPattern(count:Int,degrees:Float,about pivot:P = .zero) -> Feature? {
        guard let sketch, (2...36).contains(count), degrees > 0, degrees <= 360 else { return nil }
        let step = degrees >= 359.999 ? 360/Float(count) : degrees/Float(count-1)
        var copies = [Sketch]()
        for k in 1..<count {
            guard let turned = sketch.rotated(about:pivot,degrees:step*Float(k)) else { return nil }
            copies.append(turned)
        }
        return addingLoops(copies)
    }
}

extension Array {
    subscript(safe i:Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: Trim / Extend (centerlines)
extension Sketch {
    /// Parameters (0…1 along centerline k, or beyond when `unbounded`)
    /// where it crosses other centerlines or the profile outline.
    func centerlineHits(_ k:Int,unbounded:Bool = false) -> [Float] {
        guard let lines = construction, lines.indices.contains(k) else { return [] }
        let c = lines[k], d = c.b-c.a
        var segs = [(P,P)]()
        for (j,o) in lines.enumerated() where j != k { segs.append((o.a,o.b)) }
        if let loop = sampled, loop.count >= 2 { for i in loop.indices { segs.append((loop[i],loop[(i+1)%loop.count])) } }
        var hits = [Float]()
        for (p,q) in segs {
            let e = q-p
            let den = d.x*e.y-d.y*e.x
            guard abs(den) > 1e-9 else { continue }
            let w = p-c.a
            let t = (w.x*e.y-w.y*e.x)/den, u = (w.x*d.y-w.y*d.x)/den
            guard (-1e-5...1+1e-5).contains(u) else { continue }
            if unbounded || (1e-4...1-1e-4).contains(t) { hits.append(t) }
        }
        return hits.sorted()
    }
    /// Extend the end of centerline k nearest `p` to the next crossing.
    func extendingCenterline(_ k:Int,near p:P) -> Sketch? {
        guard let lines = construction, lines.indices.contains(k) else { return nil }
        let c = lines[k]
        let atB = length(p-c.b) <= length(p-c.a)
        let hits = centerlineHits(k,unbounded:true)
        guard let t = atB ? hits.first(where:{ $0 > 1+1e-4 }) : hits.last(where:{ $0 < -1e-4 }) else { return nil }
        var next = self
        let point = c.a+(c.b-c.a)*t
        if atB { next.construction![k].b = point } else { next.construction![k].a = point }
        return next.valid ? next : nil
    }
    /// Remove the piece of centerline k around `p` between its crossings;
    /// a middle piece splits the line in two, no crossings deletes it.
    func trimmingCenterline(_ k:Int,near p:P) -> Sketch? {
        guard let lines = construction, lines.indices.contains(k) else { return nil }
        let c = lines[k], d = c.b-c.a
        let tp = min(max(dot(p-c.a,d)/max(length_squared(d),1e-12),0),1)
        let cuts = [Float(0)]+centerlineHits(k)+[1]
        guard let i = (0..<(cuts.count-1)).first(where:{ tp >= cuts[$0] && tp <= cuts[$0+1] }) else { return nil }
        var pieces = [Centerline]()
        if cuts[i] > 1e-4 { pieces.append(Centerline(a:c.a,b:c.a+d*cuts[i])) }
        if cuts[i+1] < 1-1e-4 { pieces.append(Centerline(a:c.a+d*cuts[i+1],b:c.b)) }
        var next = self
        next.construction!.remove(at:k)
        next.construction!.insert(contentsOf:pieces,at:k)
        if next.construction!.isEmpty { next.construction = nil }
        if next.points.isEmpty && next.construction == nil { return nil }
        return next.valid || next.points.isEmpty ? next : nil
    }
    /// Index of the centerline nearest `p` within `tolerance`.
    func nearestCenterline(to p:P,within tolerance:Float) -> Int? {
        guard let lines = construction else { return nil }
        func dist(_ c:Centerline) -> Float {
            let d = c.b-c.a, t = min(max(dot(p-c.a,d)/max(length_squared(d),1e-12),0),1)
            return length(c.a+d*t-p)
        }
        return lines.indices.filter { dist(lines[$0]) <= tolerance }.min { dist(lines[$0]) < dist(lines[$1]) }
    }
}

extension Sketch {
    /// Trim the closed outline along centerline k's full line, removing the
    /// side that contains `p` (the piece the user tapped). Arcs and splines
    /// become their sampled points; relations are cleared because the edges
    /// are new. Nil if the line misses the outline or the result breaks.
    func trimmingOutline(by k:Int,removing p:P) -> Sketch? {
        guard let lines = construction, lines.indices.contains(k), let loop = sampled, loop.count >= 3 else { return nil }
        let c = lines[k], d = c.b-c.a
        guard length(d) > 1e-6 else { return nil }
        func side(_ q:P) -> Float { (q.x-c.a.x)*d.y-(q.y-c.a.y)*d.x }
        let remove = side(p)
        guard abs(remove) > 1e-6 else { return nil }
        let keepSign: Float = remove > 0 ? -1 : 1
        var out = [P]()
        for i in loop.indices {
            let a = loop[i], b = loop[(i+1)%loop.count]
            let sa = side(a)*keepSign, sb = side(b)*keepSign
            if sa >= 0 { out.append(a) }
            if (sa >= 0) != (sb >= 0), sa != sb { out.append(a+(b-a)*(sa/(sa-sb))) }
        }
        // Drop repeats and points on straight runs.
        var clean = [P]()
        for q in out where clean.last.map({ length($0-q) > 1e-5 }) ?? true { clean.append(q) }
        if let f = clean.first, let l = clean.last, clean.count > 1, length(f-l) <= 1e-5 { clean.removeLast() }
        var i = 0
        while clean.count > 3 && i < clean.count {
            let a = clean[(i+clean.count-1)%clean.count], b = clean[i], e = clean[(i+1)%clean.count]
            if abs(Sketch.turn(a,b,e)) < 1e-7 { clean.remove(at:i) } else { i += 1 }
        }
        guard clean.count >= 3, clean.count < loop.count+loop.count else { return nil }
        // Nothing removed: the line didn't cross the tapped side.
        guard clean.count != loop.count || zip(clean,loop).contains(where:{ length($0-$1) > 1e-5 }) else { return nil }
        var next = Sketch(clean)
        next.construction = construction
        return next.valid ? next : nil
    }
}

extension Feature {
    /// Plane positions a sketch step offers to a sketch-driven pattern:
    /// centerline endpoints if it has any, else its outline corners.
    var patternTargets:[P] {
        guard isSketch, let sketch else { return [] }
        let t = angle * .pi/180
        func place(_ q:P) -> P { center+P(cos(t)*q.x-sin(t)*q.y,sin(t)*q.x+cos(t)*q.y) }
        let raw = (sketch.construction ?? []).isEmpty ? sketch.points : (sketch.construction ?? []).flatMap { [$0.a,$0.b] }
        var out = [P]()
        for q in raw.map(place) where !out.contains(where:{ length($0-q) < 0.01 }) { out.append(q) }
        return out
    }
    /// Fill pattern: grid points (pitch, optional stagger) inside this
    /// closed sketch, at least `margin` from its edges, centred on it.
    func fillTargets(pitch:Float,margin:Float,stagger:Bool) -> [P] {
        guard isSketch, pitch > 0.1 else { return [] }
        let loop = outline
        guard loop.count >= 3 else { return [] }
        func inside(_ q:P) -> Bool {
            var c = false
            for i in loop.indices {
                let a = loop[i], b = loop[(i+1)%loop.count]
                if (a.y > q.y) != (b.y > q.y), q.x < a.x+(q.y-a.y)/(b.y-a.y)*(b.x-a.x) { c.toggle() }
            }
            return c
        }
        func clearance(_ q:P) -> Float {
            loop.indices.map { i -> Float in
                let a = loop[i], b = loop[(i+1)%loop.count], d = b-a
                let t = max(0,min(1,dot(q-a,d)/max(dot(d,d),1e-9)))
                return length(a+d*t-q)
            }.min() ?? 0
        }
        let lo = loop.reduce(P(repeating:.infinity)) { simd_min($0,$1) }, hi = loop.reduce(P(repeating:-.infinity)) { simd_max($0,$1) }
        let c = (lo+hi)/2, rowPitch = stagger ? pitch*0.8660254 : pitch
        let nx = Int(((hi.x-lo.x)/pitch).rounded(.up))+1, ny = Int(((hi.y-lo.y)/rowPitch).rounded(.up))+1
        var out = [P]()
        for j in -ny...ny {
            for i in -nx...nx {
                let q = c+P((Float(i)+(stagger && j%2 != 0 ? 0.5 : 0))*pitch,Float(j)*rowPitch)
                if inside(q) && clearance(q) >= margin { out.append(q) }
                if out.count > 400 { return out }
            }
        }
        return out.sorted { ($0.y,$0.x) < ($1.y,$1.x) }
    }
}

extension Sketch {
    enum Definition: Equatable {
        case under(Int), full, over(Int)
        var title:String {
            switch self {
            case .under(let n): return "Under defined · \(n) degree\(n == 1 ? "" : "s") of freedom"
            case .full: return "Fully defined"
            case .over(let n): return "Over defined · \(n) extra constraint\(n == 1 ? "" : "s")"
            }
        }
        /// SolidWorks' Design Tree prefix: (-) under, (+) over, none when full.
        var prefix:String {
            switch self { case .under: return "(-) "; case .full: return ""; case .over: return "(+) " }
        }
    }
    /// Degrees of freedom left: 2 per point (and spline through-point)
    /// minus what the relations and dimensions fix. Positions count, so a
    /// sketch is fully defined only once something ties it to the origin.
    var freedom:Int {
        var dof = 2*points.count
        for e in edges {
            dof += 2*(e.spline?.count ?? 0)
            if e.axis != .free { dof -= 1 }
            if e.distance != nil { dof -= 1 }
            if let arc = e.arc { dof -= 1; if arc.tangent == true { dof -= 2 } }
            if e.fixed != nil { dof -= 2 }
            if e.angle != nil { dof -= 1 }
            if e.equalTo != nil { dof -= 1 }
            if e.alignment != nil { dof -= 1 }
        }
        return dof
    }
    var definition:Definition {
        let n = freedom
        return n > 0 ? .under(n) : n == 0 ? .full : .over(-n)
    }
}

extension Feature {
    /// Curve-driven pattern: `count` evenly spaced positions along this
    /// sketch's path (its chained centerlines, or else its outline loop),
    /// from the start, in plane coordinates.
    func curveTargets(count:Int) -> [P] {
        guard isSketch, let sketch, count >= 2 else { return [] }
        let t = angle * .pi/180
        func place(_ q:P) -> P { center+P(cos(t)*q.x-sin(t)*q.y,sin(t)*q.x+cos(t)*q.y) }
        var path:[P]
        var closed = false
        if let lines = sketch.construction, !lines.isEmpty {
            // Chain centerlines at whichever end of the chain they touch
            // (nearest when none touches).
            var rest = lines
            var chain = [rest[0].a,rest[0].b]
            rest.removeFirst()
            while !rest.isEmpty {
                var best = (k:0,front:false,flip:false,d:Float.infinity)
                for (k,c) in rest.enumerated() {
                    for (front,end) in [(false,chain.last!),(true,chain.first!)] {
                        let da = length(c.a-end), db = length(c.b-end)
                        if min(da,db) < best.d { best = (k,front,db < da,min(da,db)) }
                    }
                }
                let c = rest.remove(at:best.k)
                let next = best.flip ? c.a : c.b
                if best.front { chain.insert(next,at:0) } else { chain.append(next) }
            }
            path = chain.map(place)
        } else {
            path = (sketch.sampled ?? sketch.points).map(place)
            closed = true
            if let f = path.first { path.append(f) }
        }
        var lengths:[Float] = [0]
        for (a,b) in zip(path,path.dropFirst()) { lengths.append(lengths.last!+length(b-a)) }
        guard let total = lengths.last, total > 0.01 else { return [] }
        let intervals = Float(closed ? count : count-1)
        return (0..<count).map { k in
            let target = total*Float(k)/intervals
            var i = 0
            while i < lengths.count-2 && lengths[i+1] < target { i += 1 }
            let span = max(lengths[i+1]-lengths[i],1e-9)
            return path[i]+(path[i+1]-path[i])*((target-lengths[i])/span)
        }
    }
}

extension Feature {
    /// Reference plane normal to this sketch's centerline path at `fraction`
    /// (0…1 of its length): origin on the path, normal along the tangent,
    /// its X axis along the sketch plane's normal.
    func planeNormalToPath(at fraction:Float) -> Feature? {
        guard isSketch, (0...1).contains(fraction), let raw = sketch?.chainedPath, raw.count >= 2 else { return nil }
        let t = angle * .pi/180
        let path = raw.map { center+P(cos(t)*$0.x-sin(t)*$0.y,sin(t)*$0.x+cos(t)*$0.y) }
        var lengths:[Float] = [0]
        for (a,b) in zip(path,path.dropFirst()) { lengths.append(lengths.last!+length(b-a)) }
        guard let total = lengths.last, total > 0.01 else { return nil }
        let target = total*fraction
        var i = 0
        while i < path.count-2 && lengths[i+1] < target { i += 1 }
        let span = max(lengths[i+1]-lengths[i],1e-9)
        let q = path[i]+(path[i+1]-path[i])*((target-lengths[i])/span)
        let d = normalize(path[i+1]-path[i])
        let origin = map(V(q.x,q.y,offset))
        let tangent = normalize(direction(V(d.x,d.y,0)))
        var plane = Feature(plane:.top)
        plane.frame = Placement.basis(origin:origin,x:axis,z:tangent)
        plane.offset = 0
        plane.planeOnly = true
        plane.uid = UUID()
        return plane.valid ? plane : nil
    }
}

extension Sketch {
    /// SolidWorks "For construction" on the outline: its straight edges
    /// become centerlines and the outline is cleared. Curved edges are
    /// refused (centerlines are straight).
    /// Arcs and splines become runs of short centerlines along the curve
    /// (centerlines are straight), so paths still follow them.
    func outlineToConstruction(reference k:Int? = nil) -> Sketch? {
        guard points.count >= 2, points.count == edges.count else { return nil }
        var lines = [Centerline]()
        for i in points.indices {
            guard let run = segment(i), run.count >= 2 else { return nil }
            for (a,b) in zip(run,run.dropFirst()) where simd_distance(a,b) > 0.001 {
                lines.append(Centerline(a:a,b:b,reference:i == k ? true : nil))
            }
        }
        guard (construction ?? []).count+lines.count <= 100 else { return nil }
        var next = Sketch()
        next.construction = (construction ?? []) + lines
        return next
    }
    /// One straight outline edge (from point k to k+1) for construction:
    /// the outline opens into a chain of path lines, and that edge stays as
    /// a reference-only line.
    func edgeToConstruction(_ k:Int) -> Sketch? {
        guard points.indices.contains(k) else { return nil }
        return outlineToConstruction(reference:k)
    }
    /// Toggle one centerline between path geometry and reference only.
    func togglingReference(_ j:Int) -> Sketch? {
        guard construction?.indices.contains(j) == true else { return nil }
        var next = self
        next.construction![j].reference = next.construction![j].reference == true ? nil : true
        return next
    }
    /// The reverse: centerlines joined into one closed loop become the
    /// outline (other centerlines stay construction). Needs an empty outline.
    func constructionToOutline() -> Sketch? {
        guard points.isEmpty, let lines = construction, lines.count >= 3 else { return nil }
        // Try each subset that chains from a seed line until it closes.
        for seed in lines.indices {
            var rest = lines; let first = rest.remove(at:seed)
            var chain = [first.a,first.b]
            var used = [seed]
            var progress = true
            while progress && simd_distance(chain.first!,chain.last!) >= 0.01 {
                progress = false
                for (k,c) in rest.enumerated() {
                    if simd_distance(c.a,chain.last!) < 0.01 { chain.append(c.b) }
                    else if simd_distance(c.b,chain.last!) < 0.01 { chain.append(c.a) }
                    else { continue }
                    used.append(lines.firstIndex(of:c)!); rest.remove(at:k); progress = true; break
                }
            }
            guard chain.count >= 4, simd_distance(chain.first!,chain.last!) < 0.01 else { continue }
            var next = Sketch(Array(chain.dropLast()))
            next.construction = rest.isEmpty ? nil : rest
            if next.valid { return next }
        }
        return nil
    }
}
