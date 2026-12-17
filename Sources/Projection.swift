import Foundation
import simd

enum DrawingView: String, CaseIterable, Codable {
    case top = "Top", front = "Front", right = "Right", iso = "Isometric"
    /// Looking square onto an angled face (SolidWorks Auxiliary view).
    case auxiliary = "Auxiliary view"
    /// The standard sheet views (auxiliary needs a face, so it's left out).
    static var allCases: [DrawingView] { [.top,.front,.right,.iso,.section,.detail] }
    /// Front view of the part cut at the front mid-plane (SolidWorks A-A).
    case section = "Section A-A"
    /// A magnified circle of the front view (SolidWorks Detail view).
    case detail = "Detail B (2 : 1)"
    var axes: (V,V,V) {
        let x = V(1,0,0), y = V(0,1,0), z = V(0,0,1)
        switch self {
        case .top: return (x,y,z)
        case .front,.section,.detail: return (x,z,-y)
        case .right: return (y,z,x)
        case .iso,.auxiliary:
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
    /// Circular patterns seen end-on: pattern centre and bolt-circle radius.
    var boltCircles:[Circle]?
    /// Straight slots seen end-on: centre, unit direction along the slot
    /// (view coordinates), overall length and width.
    struct Slot: Codable {
        var center:P
        var axis:P
        var length:Float
        var width:Float
    }
    var slots:[Slot]?
    /// Patterned round features seen end-on: centres of the first two
    /// copies (one pitch).
    var pitches:[[P]]?
    /// Corner fillet/chamfer notes for extrudes seen end-on: the corner
    /// (view coordinates), outward direction and text ("4X R3").
    struct Note: Codable {
        var at:P
        var out:P
        var text:String
        /// Angle notes: the corner's two edges (view vectors to the
        /// neighbouring outline points).
        var arms:[P]? = nil
    }
    var notes:[Note]?
    /// Section hatching (45°) over the cut faces, in view coordinates.
    var hatch = [Stroke2D]()
    /// For a section view: the cutting plane's Y in world coordinates.
    var cut: Float?
    /// For a detail view: the circle it magnifies, in its source view's
    /// coordinates, and the magnification.
    var detailCircle: Circle?
    var magnify: Float = 1
    /// Break view: material between `breakAt` and `breakAt + breakShift`
    /// (view X) was taken out and the far side moved left by `breakShift`.
    var breakAt: Float?
    var breakShift: Float = 0
    /// Model distance between two view points, adding back what a break
    /// removed between them.
    func trueLength(_ a:P,_ b:P) -> Float {
        guard let at = breakAt else { return length(b-a) }
        func unshift(_ p:P) -> P { p.x > at+1e-4 ? P(p.x+breakShift,p.y) : p }
        return length(unshift(b)-unshift(a))
    }
    /// SolidWorks Break view: the part between view X `from` and `to` is
    /// removed and the ends closed up to a small gap with zig-zag lines.
    func broken(from:Float,to:Float) -> Projection? {
        guard breakAt == nil, view != .iso, view != .detail, from > low.x+size.x*0.05, to < high.x-size.x*0.05, to-from > size.x*0.1 else { return nil }
        let gap = Swift.max(size.x*0.03,0.5)
        let shift = to-from-gap
        var out = self
        func clip(_ s:Stroke2D) -> [Stroke2D] {
            var pieces = [Stroke2D]()
            let a = s.a, b = s.b
            func at(_ x:Float) -> P { abs(b.x-a.x) < 1e-9 ? a : a+(b-a)*((x-a.x)/(b.x-a.x)) }
            let lo = Swift.min(a.x,b.x), hi = Swift.max(a.x,b.x)
            // Left of the break.
            if lo < from {
                let p = a.x < b.x ? a : b, q = a.x < b.x ? b : a
                pieces.append(Stroke2D(a:p,b:hi <= from ? q : at(from),hidden:s.hidden))
            }
            // Right of the break, moved left.
            if hi > to {
                let p = a.x < b.x ? a : b, q = a.x < b.x ? b : a
                let start = lo >= to ? p : at(to)
                pieces.append(Stroke2D(a:start-P(shift,0),b:q-P(shift,0),hidden:s.hidden))
            }
            if abs(b.x-a.x) < 1e-6 && lo >= from && lo <= to { return [] }
            return pieces.filter { length($0.b-$0.a) > 1e-5 || abs(b.x-a.x) < 1e-6 }
        }
        out.strokes = strokes.flatMap(clip)
        out.hatch = hatch.flatMap(clip)
        func move(_ p:P) -> P? { p.x < from ? p : p.x > to ? p-P(shift,0) : nil }
        out.circles = circles.compactMap { c in
            guard c.center.x+c.radius < from || c.center.x-c.radius > to, let m = move(c.center) else { return nil }
            return Circle(center:m,radius:c.radius)
        }
        out.boltCircles = nil
        out.slots = slots?.compactMap { s in move(s.center).map { var t = s; t.center = $0; return t } }
        out.pitches = pitches?.compactMap { pair in let m = pair.compactMap(move); return m.count == pair.count && (pair.allSatisfy { $0.x < from } || pair.allSatisfy { $0.x > to }) ? m : nil }
        out.notes = notes?.compactMap { n in move(n.at).map { var t = n; t.at = $0; return t } }
        // Zig-zag break lines just inside each side of the gap.
        for x in [from,from+gap] {
            let n = 6, h = size.y+size.y*0.1, y0 = low.y-size.y*0.05, amp = gap*0.25
            for k in 0..<n {
                let y1 = y0+h*Float(k)/Float(n), y2 = y0+h*Float(k+1)/Float(n)
                out.strokes.append(Stroke2D(a:P(x+(k%2 == 0 ? -amp : amp),y1),b:P(x+(k%2 == 0 ? amp : -amp),y2),hidden:false))
            }
        }
        out.high.x -= shift
        out.breakAt = from+gap/2
        out.breakShift = shift
        return out
    }
    var view:DrawingView
    var strokes:[Stroke2D]
    var low:P
    var high:P
    var center:P { (low+high)/2 }
    var size:P { high-low }

    init(_ view:DrawingView,faces:[Face],features:[Feature] = [],axes custom:(V,V,V)? = nil) {
        self.view = view
        let (u,v,n) = custom ?? view.axes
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
        // Split lines (scribes) draw like edges, hidden where covered.
        let scribes = features.contains { $0.scribe == true } ? (features.supported()?.steps ?? features).scribeLines(inactive:features.bodyLayout.inactive) : []
        for (edge,pair) in (faces.boundaries(viewDirection:n)+scribes).enumerated() {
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
        var found = [Slot]()
        for f in (features.supported()?.steps ?? features) where !f.suppressed && !f.isReference && f.shape == .slot && f.sketch == nil && !f.advanced && f.revolution == nil && f.width > f.height+0.01 {
            guard abs(dot(f.axis,n)) > 0.999 else { continue }
            let t = f.angle * .pi/180
            for i in f.activeCopies {
                let c = map(f.instancePoint(V(f.center.x,f.center.y,0),copy:i))
                let e = map(f.instancePoint(V(f.center.x+cos(t),f.center.y+sin(t),0),copy:i))-c
                guard length(P(e.x,e.y)) > 1e-4 else { continue }
                let slot = Slot(center:P(c.x,c.y),axis:normalize(P(e.x,e.y)),length:f.width,width:f.height)
                if !found.contains(where:{ length($0.center-slot.center) < tolerance && abs($0.length-slot.length) < tolerance }) { found.append(slot) }
            }
        }
        slots = found.isEmpty ? nil : found
        var pitchPairs = [[P]]()
        for f in (features.supported()?.steps ?? features) where !f.suppressed && !f.isReference && f.shape == .circle && f.sketch == nil && !f.advanced && f.revolution == nil && f.patternArc == nil {
            let copies = f.activeCopies
            guard copies.count >= 2, abs(dot(f.axis,n)) > 0.999 else { continue }
            let a = map(f.instancePoint(V(f.center.x,f.center.y,0),copy:copies[0])), b = map(f.instancePoint(V(f.center.x,f.center.y,0),copy:copies[1]))
            let pa = P(a.x,a.y), pb = P(b.x,b.y)
            guard length(pb-pa) > 0.01, !pitchPairs.contains(where:{ length($0[0]-pa) < 0.01 && length($0[1]-pb) < 0.01 }) else { continue }
            pitchPairs.append([pa,pb])
        }
        pitches = pitchPairs.isEmpty ? nil : pitchPairs
        var cornerNotes = [Note]()
        // Hole callouts for round cuts seen end-on: "4X Ø6 THRU" / "Ø10 ↧ 4",
        // on the copy furthest to the top right.
        let allSteps = features.supported()?.steps ?? features
        let modelCenter = allSteps.isEmpty ? V.zero : (faces.bounds.low+faces.bounds.high)/2
        var holeGroups = [(size:String,count:Int,at:P,out:P)]()   // same size merged across features
        for f in allSteps where !f.suppressed && !f.isReference && f.cut && f.shape == .circle && f.sketch == nil && !f.advanced && f.revolution == nil && f.holeValid {
            let copies = f.activeCopies
            guard !copies.isEmpty, abs(dot(f.axis,n)) > 0.999 else { continue }
            let starts = copies.map { f.instancePoint(V(f.center.x,f.center.y,f.startZ),copy:$0) }
            let ends = copies.map { f.instancePoint(V(f.center.x,f.center.y,f.endZ),copy:$0) }
            guard let k = starts.indices.max(by:{ let a = map(starts[$0]), b = map(starts[$1]); return a.x+a.y < b.x+b.y }) else { continue }
            let through = f.endCondition == .through || !Projection.rayHits(faces,from:starts[k],to:ends[k])
            let r = Swift.max(f.width,f.hole.map { $0.kind == .simple ? 0 : $0.diameter } ?? 0)/2
            let c = map(starts[k]), mc = map(modelCenter)
            var out = P(c.x-mc.x,c.y-mc.y)
            out = length(out) > 1e-4 ? normalize(out) : P(0.7071,0.7071)
            let size = f.holeCallout(through:through)
            let at = P(c.x,c.y)+out*r
            if let g = holeGroups.firstIndex(where:{ $0.size == size }) {
                holeGroups[g].count += copies.count
                if at.x+at.y > holeGroups[g].at.x+holeGroups[g].at.y { holeGroups[g].at = at; holeGroups[g].out = out }
            } else { holeGroups.append((size,copies.count,at,out)) }
        }
        var bolts = [Circle]()
        // Circular patterns seen end-on: the angle between the first two
        // copies about the pattern centre ("6X 60°").
        for f in allSteps where !f.suppressed && !f.isReference && f.patternArc != nil && f.count >= 2 && abs(dot(f.axis,n)) > 0.999 {
            let copies = f.activeCopies
            guard copies.count >= 2 else { continue }
            let pv = map(f.patternPivot)
            let a = map(f.instancePoint(V(f.center.x,f.center.y,0),copy:copies[0])), b = map(f.instancePoint(V(f.center.x,f.center.y,0),copy:copies[1]))
            let arm1 = P(a.x-pv.x,a.y-pv.y), arm2 = P(b.x-pv.x,b.y-pv.y)
            guard length(arm1) > 1e-3, length(arm2) > 1e-3 else { continue }
            let deg = acos(Swift.max(-1,Swift.min(1,dot(normalize(arm1),normalize(arm2)))))*180 / .pi
            guard deg > 0.05 else { continue }
            let bis = normalize(arm1)+normalize(arm2)
            let out = length(bis) > 1e-4 ? normalize(bis) : normalize(P(-arm1.y,arm1.x))
            cornerNotes.append(Note(at:P(pv.x,pv.y),out:out,text:"\(f.count)X "+String(format:"%g°",(deg*10).rounded()/10),arms:[arm1,arm2]))
            // Bolt circle: its diameter on a leader at the top-left.
            let r = length(arm1)
            bolts.append(Circle(center:P(pv.x,pv.y),radius:r))
            let tl = normalize(P(-1,1))
            cornerNotes.append(Note(at:P(pv.x,pv.y)+tl*r,out:tl,text:"Ø"+DocumentUnits.note((2*r*100).rounded()/100)+" B.C."))
        }
        boltCircles = bolts.isEmpty ? nil : bolts
        for g in holeGroups { cornerNotes.append(Note(at:g.at,out:g.out,text:(g.count > 1 ? "\(g.count)X " : "")+g.size)) }
        for f in (features.supported()?.steps ?? features) where !f.suppressed && !f.isReference && f.revolution == nil && !f.advanced {
            guard let corners = f.treatment?.corners, !corners.isEmpty, f.hasCorners, abs(dot(f.axis,n)) > 0.999,
                  let copy = f.activeCopies.first else { continue }
            let outline = f.outline, indices = f.cornerIndices
            guard !outline.isEmpty else { continue }
            let centroid = outline.reduce(P.zero,+)/Float(outline.count)
            // One note per distinct finish.
            var groups = [(Finish,[Int])]()
            for key in corners.keys.sorted() {
                let fin = corners[key]!
                if let g = groups.firstIndex(where:{ $0.0 == fin }) { groups[g].1.append(key) } else { groups.append((fin,[key])) }
            }
            let o = map(f.instancePoint(V(centroid.x,centroid.y,0),copy:copy))
            for (fin,keys) in groups {
                // Put the note on the group's top-right-most corner (the
                // bottom and left carry the position dimension stacks).
                let candidates = keys.compactMap { key -> (V,P)? in
                    guard indices.indices.contains(key), outline.indices.contains(indices[key]) else { return nil }
                    let p = outline[indices[key]]
                    let a = map(f.instancePoint(V(p.x,p.y,0),copy:copy))
                    return (a,P(a.x-o.x,a.y-o.y))
                }
                guard let (a,out) = candidates.max(by:{ $0.1.x+$0.1.y < $1.1.x+$1.1.y }), length(out) > 1e-4 else { continue }
                let n = DocumentUnits.note
                let size = fin.kind == .fillet ? (fin.endSize.map { "R"+n(fin.size)+"–R"+n($0) } ?? "R"+n(fin.size)) : n(fin.size)+" × 45°"
                cornerNotes.append(Note(at:P(a.x,a.y),out:normalize(out),text:(keys.count > 1 ? "\(keys.count)X " : "")+size))
            }
        }
        // Angles: profile corners that aren't square or straight (and carry
        // no fillet/chamfer), grouped per angle, on the top-right-most one.
        for f in (features.supported()?.steps ?? features) where !f.suppressed && !f.isReference && f.revolution == nil && !f.advanced && f.hole == nil {
            guard f.hasCorners, abs(dot(f.axis,n)) > 0.999, let copy = f.activeCopies.first else { continue }
            let outline = f.outline
            guard outline.count >= 3 else { continue }
            let centroid = outline.reduce(P.zero,+)/Float(outline.count)
            let o = map(f.instancePoint(V(centroid.x,centroid.y,0),copy:copy))
            var groups = [(Int,[(P,P,P)])]()   // tenths of a degree → (corner, arm1, arm2)
            for (k,idx) in f.cornerIndices.enumerated() where outline.indices.contains(idx) && f.treatment?.corners[k] == nil {
                let p = outline[idx], a = outline[(idx+outline.count-1)%outline.count], b = outline[(idx+1)%outline.count]
                guard length(a-p) > 1e-4, length(b-p) > 1e-4 else { continue }
                let deg = acos(Swift.max(-1,Swift.min(1,dot(normalize(a-p),normalize(b-p)))))*180 / .pi
                guard abs(deg-90) > 0.5, deg < 179.5, deg > 0.5 else { continue }
                func view(_ q:P) -> P { let v = map(f.instancePoint(V(q.x,q.y,0),copy:copy)); return P(v.x,v.y) }
                let vp = view(p)
                let entry = (vp,view(a)-vp,view(b)-vp)
                let key = Int((deg*10).rounded())
                if let g = groups.firstIndex(where:{ $0.0 == key }) { groups[g].1.append(entry) } else { groups.append((key,[entry])) }
            }
            for (key,entries) in groups {
                guard let best = entries.max(by:{ ($0.0.x-o.x)+($0.0.y-o.y) < ($1.0.x-o.x)+($1.0.y-o.y) }) else { continue }
                let bis = -(normalize(best.1)+normalize(best.2))
                let out = length(bis) > 1e-4 ? normalize(bis) : P(-best.1.y,best.1.x)
                let text = (entries.count > 1 ? "\(entries.count)X " : "")+String(format:"%g°",Float(key)/10)
                cornerNotes.append(Note(at:best.0,out:out,text:text,arms:[best.1,best.2]))
            }
        }
        // Draft seen from the side: an angle between the axis and the tapered
        // side at the silhouette's right-most base corner.
        for f in (features.supported()?.steps ?? features) where !f.suppressed && !f.isReference && f.revolution == nil && !f.advanced {
            guard let draft = f.draft, abs(draft) > 0.01, abs(dot(f.axis,n)) < 1e-3, let cap = f.draftEnd(), let copy = f.activeCopies.first else { continue }
            let base = f.outline
            guard base.count == cap.count, !base.isEmpty else { continue }
            func view(_ p:P,_ z:Float) -> P { let v = map(f.instancePoint(V(p.x,p.y,z),copy:copy)); return P(v.x,v.y) }
            let axisView = view(base[0],f.endZ)-view(base[0],f.startZ)
            guard length(axisView) > 1e-4 else { continue }
            let up = normalize(axisView), side = P(up.y,-up.x)
            // The base corner furthest out across the axis (on the right side).
            let pick = base.indices.max { dot(view(base[$0],f.startZ),side) < dot(view(base[$1],f.startZ),side) }!
            let b = view(base[pick],f.startZ)
            let arms = [view(base[pick],f.endZ)-b,view(cap[pick],f.endZ)-b]
            cornerNotes.append(Note(at:b,out:normalize(side+up*0.8),text:String(format:"%g° draft",abs(draft)),arms:arms))
        }
        // Face drafts seen from the side (pull and face normal both in the
        // view): note at the drafted face's base, arms along the pull
        // direction and along the tilted face.
        for f in (features.supported()?.steps ?? features) where !f.suppressed {
            guard let d = f.faceDraft, d.valid, abs(dot(d.pull,n)) < 1e-3, abs(dot(d.normal,n)) < 1e-3 else { continue }
            let t = tan(d.degrees * .pi/180)
            let on = faces.filter { face in
                abs(dot(normalize(face.normal),n)) < 0.99 && face.points.allSatisfy { p in abs(dot(p-d.point,d.normal)+(dot(p,d.pull)-d.neutral)*t) < 1e-3 }
            }.flatMap(\.points)
            guard let base = on.min(by:{ dot($0,d.pull) < dot($1,d.pull) }), let top = on.max(by:{ dot($0,d.pull) < dot($1,d.pull) }) else { continue }
            let span = dot(top-base,d.pull)
            guard span > 1e-3 else { continue }
            let tilt = normalize(d.pull-d.normal*t)*(span/cos(d.degrees * .pi/180))
            func flat(_ v:V) -> P { let m = map(v); return P(m.x,m.y) }
            let b = flat(base)
            let arms = [flat(base+d.pull*span)-b,flat(base+tilt)-b]
            let outward = flat(base+d.normal)-b
            cornerNotes.append(Note(at:b,out:normalize(outward+normalize(arms[0])*0.8),text:String(format:"%g° draft",abs(d.degrees)),arms:arms))
        }
        // Revolve cones seen from the side: with the axis in the view plane,
        // the profile at the angle where it forms the right-hand silhouette
        // shows each sloped edge; note its angle to the axis, grouped.
        for f in (features.supported()?.steps ?? features) where !f.suppressed && !f.isReference && f.hole == nil {
            guard let sweep = f.revolution, f.rib == nil, let copy = f.activeCopies.first else { continue }
            let frame = f.revolveFrame
            let local = f.outline.map(frame.local)
            guard local.count >= 3 else { continue }
            func at(_ p:P,_ t:Float) -> P {
                let r:Float = abs(p.x) < 1e-6 ? 0 : p.x
                let q = frame.plane(P(r*cos(t),p.y))
                let v = map(f.instancePoint(V(q.x,q.y,f.offset+r*sin(t)),copy:copy))
                return P(v.x,v.y)
            }
            // Axis direction in the view; skip unless the axis lies in it.
            let axisView = at(P(0,1),0)-at(P(0,0),0)
            guard length(axisView) > 0.999 else { continue }
            let axisDir = normalize(axisView)
            let side:Float = local.contains { $0.x < -1e-4 } ? -1 : 1
            // The angle (within the swept range) whose radial direction lies
            // flattest in the view, preferring the right-hand silhouette.
            let sign:Float = sweep < 0 ? -1 : 1
            let t = (0...Int(abs(sweep).rounded(.down))).map { sign*Float($0)*Float.pi/180 }.max { a,b in
                func score(_ u:Float) -> Float { let r = at(P(side,0),u)-at(P(0,0),u); return length(r)+r.x*0.001 }
                return score(a) < score(b)
            }!
            guard length(at(P(side,0),t)-at(P(0,0),t)) > 0.999 else { continue }
            var groups = [(Int,[(P,P,P)])]()
            for i in local.indices {
                let a = local[i], b = local[(i+1)%local.count]
                let d = b-a
                guard length(d) > 1e-3 else { continue }
                let deg = acos(Swift.min(1,abs(d.y)/length(d)))*180 / .pi   // 0 = along the axis
                guard deg > 0.5, deg < 89.5 else { continue }
                let va = at(a,t), vb = at(b,t)
                let key = Int((deg*10).rounded())
                let along = dot(vb-va,axisDir) >= 0 ? axisDir : -axisDir
                let entry = (va,vb-va,along*length(vb-va))
                if let g = groups.firstIndex(where:{ $0.0 == key }) { groups[g].1.append(entry) } else { groups.append((key,[entry])) }
            }
            for (key,entries) in groups {
                guard let best = entries.max(by:{ $0.0.x+$0.0.y < $1.0.x+$1.0.y }) else { continue }
                let bis = normalize(best.1)+normalize(best.2)
                let out = length(bis) > 1e-4 ? normalize(P(-bis.y,bis.x)*(bis.x < 0 ? -1 : 1)+bis*0.3) : P(1,0)
                cornerNotes.append(Note(at:best.0,out:out,text:(entries.count > 1 ? "\(entries.count)X " : "")+String(format:"%g°",Float(key)/10),arms:[best.1,best.2]))
            }
        }
        // Cap-edge finishes (the start/end face's edges), seen from the side:
        // a note at the top-right-most corner of that cap's silhouette.
        for f in (features.supported()?.steps ?? features) where !f.suppressed && !f.isReference && f.revolution == nil && !f.advanced {
            guard let t = f.treatment, t.start != nil || t.end != nil, abs(dot(f.axis,n)) < 1e-3, let copy = f.activeCopies.first else { continue }
            let outline = f.outline
            guard !outline.isEmpty else { continue }
            for (fin,z) in [(t.end,f.endZ),(t.start,f.startZ)] {
                guard let fin else { continue }
                let other = z == f.endZ ? f.startZ : f.endZ
                let pts = outline.map { p -> (V,V) in (map(f.instancePoint(V(p.x,p.y,z),copy:copy)),map(f.instancePoint(V(p.x,p.y,other),copy:copy))) }
                let mid = pts.reduce(V.zero) { $0+$1.0+$1.1 }/Float(2*pts.count)
                guard let best = pts.max(by:{ ($0.0.x-mid.x)+($0.0.y-mid.y) < ($1.0.x-mid.x)+($1.0.y-mid.y) }) else { continue }
                let out = P(best.0.x-mid.x,best.0.y-mid.y)
                guard length(out) > 1e-4 else { continue }
                let size = fin.kind == .fillet ? "R"+DocumentUnits.note(fin.size) : DocumentUnits.note(fin.size)+" × 45°"
                cornerNotes.append(Note(at:P(best.0.x,best.0.y),out:normalize(out),text:size))
            }
        }
        notes = cornerNotes.isEmpty ? nil : cornerNotes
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

    /// Section A-A: cut at the part's mid-depth (world Y), drop the half
    /// nearer the viewer, cap the cut and hatch it.
    static func section(faces:[Face],at fraction:Float = 0.5) -> Projection? {
        guard !faces.isEmpty, (0.01...0.99).contains(fraction) else { return nil }
        let b = faces.bounds
        let cy = b.low.y+(b.high.y-b.low.y)*fraction
        var kept = [Face]()
        for f in faces {
            let pts = f.points
            var out = [V]()
            for i in pts.indices {
                let a = pts[i], c = pts[(i+1)%pts.count]
                let ia = a.y >= cy, ic = c.y >= cy
                if ia { out.append(a) }
                if ia != ic { out.append(a+(c-a)*((cy-a.y)/(c.y-a.y))) }
            }
            if var g = Face(out,f.id) { g.sourceID = f.sourceID; g.bodySlot = f.bodySlot; kept.append(g) }
        }
        let mesh = SectionMesh(faces:faces,plane:SectionPlane(axis:.front,offset:-cy))
        var caps = [[V]]()
        for k in stride(from:0,to:mesh.triangles.count-5,by:6) {
            var quad = [mesh.triangles[k],mesh.triangles[k+1],mesh.triangles[k+2],mesh.triangles[k+5]]
            guard var g = Face(quad,-1) else { continue }
            if g.normal.y > 0 { quad.reverse(); g = Face(quad,-1)! }
            kept.append(g)
            caps.append(quad)
        }
        var result = Projection(.section,faces:kept)
        result.cut = cy
        // 45° hatching, spacing ~1/30 of the larger view size.
        let spacing = max(result.size.x,result.size.y)/30
        guard spacing > 0 else { return result }
        for quad in caps {
            let poly = quad.map { P($0.x,$0.z) }
            let ds = poly.map { $0.x-$0.y }
            guard let lo = ds.min(), let hi = ds.max() else { continue }
            var c = (lo/spacing).rounded(.up)*spacing
            while c <= hi {
                var hits = [P]()
                for i in poly.indices {
                    let p = poly[i], q = poly[(i+1)%poly.count]
                    let fp = p.x-p.y-c, fq = q.x-q.y-c
                    if (fp > 0) != (fq > 0), fp != fq { hits.append(p+(q-p)*(fp/(fp-fq))) }
                }
                if hits.count >= 2 { result.hatch.append(Stroke2D(a:hits[0],b:hits[1],hidden:false)) }
                c += spacing
            }
        }
        return result
    }

    /// Detail view: the strokes of `source` inside a circle, magnified
    /// about its centre. With no centre given, the busiest area of the
    /// view (most edge ends) is chosen.
    /// SolidWorks Broken-out section on the Front view: a window
    /// (world X/Z, `x0…x1`, `z0…z1`) cut `depth` into the part from the
    /// front, with the exposed floor hatched. Nil when nothing is removed.
    static func brokenOut(faces:[Face],x0:Float,z0:Float,x1:Float,z1:Float,depth:Float) -> Projection? {
        guard !faces.isEmpty, x1-x0 > 0.01, z1-z0 > 0.01, depth > 0.01 else { return nil }
        let b = faces.bounds
        let box = Feature(shape:.rectangle,plane:.front,center:P((x0+x1)/2,(z0+z1)/2),width:x1-x0,height:z1-z0,offset:-(b.low.y+depth),depth:depth+1)
        let tool = box.solid(0).map { f -> Face in var g = f; g.id = -7; return g }
        let cut = combine(faces,tool,cut:true)
        guard !cut.isEmpty, faces.volume-cut.volume > 1e-4 else { return nil }
        var result = Projection(.front,faces:cut)
        let spacing = Swift.max(result.size.x,result.size.y)/30
        guard spacing > 0 else { return nil }
        for f in cut where f.id == -7 && normalize(f.normal).y < -0.9 {
            let poly = f.points.map { P($0.x,$0.z) }
            let ds = poly.map { $0.x-$0.y }
            guard let lo = ds.min(), let hi = ds.max() else { continue }
            var c = (lo/spacing).rounded(.up)*spacing
            while c <= hi {
                var hits = [P]()
                for i in poly.indices {
                    let p = poly[i], q = poly[(i+1)%poly.count]
                    let fp = p.x-p.y-c, fq = q.x-q.y-c
                    if (fp > 0) != (fq > 0), fp != fq { hits.append(p+(q-p)*(fp/(fp-fq))) }
                }
                if hits.count >= 2 { result.hatch.append(Stroke2D(a:hits[0],b:hits[1],hidden:false)) }
                c += spacing
            }
        }
        return result
    }
    /// Auxiliary view: looking square onto faces with `normal`.
    static func auxiliary(faces:[Face],normal:V) -> Projection? {
        guard !faces.isEmpty, length(normal) > 1e-6 else { return nil }
        let n = normalize(normal)
        let u = abs(n.z) < 0.99 ? normalize(cross(V(0,0,1),n)) : V(1,0,0)
        let result = Projection(.auxiliary,faces:faces,axes:(u,cross(n,u),n))
        return result.strokes.isEmpty ? nil : result
    }
    /// Normals of angled flat faces (not square to X, Y or Z), largest
    /// area first, one per direction, for the auxiliary view.
    static func angledNormals(_ faces:[Face]) -> [V] {
        var found = [(V,Float)]()
        let axes = [V(1,0,0),V(0,1,0),V(0,0,1)]
        for f in faces {
            let n = normalize(f.normal)
            guard axes.allSatisfy({ abs(dot($0,n)) < 0.999 }) else { continue }
            let area = f.triangles.reduce(Float(0)) { $0+length(cross($1[1]-$1[0],$1[2]-$1[0]))/2 }
            if let k = found.firstIndex(where:{ dot($0.0,n) > 0.9995 }) { found[k].1 += area } else { found.append((n,area)) }
        }
        // Curved faces give many small directions; keep real flat faces.
        let total = found.reduce(Float(0)) { $0+$1.1 }
        return found.filter { $0.1 > total*0.02 }.sorted { $0.1 > $1.1 }.prefix(8).map(\.0)
    }
    static func detail(of source:Projection,center:P? = nil,radius:Float? = nil,magnify:Float = 2) -> Projection? {
        guard source.size.x > 0 || source.size.y > 0 else { return nil }
        let r = radius ?? max(source.size.x,source.size.y)/6
        var c = center ?? source.center
        if center == nil {
            let n = 6
            var counts = [Int](repeating:0,count:n*n)
            let cell = simd_max(source.size,P(repeating:0.001))/Float(n)
            // Interesting detail = edges that aren't the outer outline
            // (holes, steps, hidden features); circles count extra.
            func onBox(_ s:Stroke2D) -> Bool {
                let lo = source.low, hi = source.high, e: Float = 1e-3
                return (abs(s.a.x-s.b.x) < e && (abs(s.a.x-lo.x) < e || abs(s.a.x-hi.x) < e)) ||
                       (abs(s.a.y-s.b.y) < e && (abs(s.a.y-lo.y) < e || abs(s.a.y-hi.y) < e))
            }
            var interesting = source.strokes.filter { !onBox($0) }
            for circle in source.circles { for _ in 0..<4 { interesting.append(Stroke2D(a:circle.center,b:circle.center,hidden:false)) } }
            for s in interesting {
                let mid = (s.a+s.b)/2
                for p in [s.a,s.b,mid] {
                    let k = simd_clamp((p-source.low)/cell,.zero,P(repeating:Float(n-1)))
                    counts[Int(k.y)*n+Int(k.x)] += 1
                }
            }
            if let best = counts.indices.max(by:{ counts[$0] < counts[$1] }), counts[best] > 0 {
                // Centre on the interesting points within reach of that cell.
                let guess = source.low+cell*P(Float(best%n)+0.5,Float(best/n)+0.5)
                let near = interesting.flatMap { [$0.a,$0.b,($0.a+$0.b)/2] }.filter { length($0-guess) <= r }
                c = near.isEmpty ? guess : near.reduce(.zero,+)/Float(near.count)
            }
        }
        func clip(_ s:Stroke2D) -> Stroke2D? {
            let d = s.b-s.a, f = s.a-c
            let A = dot(d,d), B = 2*dot(f,d), C = dot(f,f)-r*r
            guard A > 1e-12 else { return nil }
            let disc = B*B-4*A*C
            guard disc > 0 else { return nil }
            let q = disc.squareRoot()
            let t0 = max(0,(-B-q)/(2*A)), t1 = min(1,(-B+q)/(2*A))
            guard t1 > t0 else { return nil }
            return Stroke2D(a:c+(s.a+d*t0-c)*magnify,b:c+(s.a+d*t1-c)*magnify,hidden:s.hidden)
        }
        var result = source
        result.view = .detail
        result.strokes = source.strokes.compactMap(clip)
        result.hatch = source.hatch.compactMap(clip)
        result.circles = source.circles.filter { length($0.center-c) < r }.map { Circle(center:c+($0.center-c)*magnify,radius:$0.radius*magnify) }
        result.slots = nil
        result.pitches = nil
        result.notes = nil
        result.boltCircles = nil
        result.low = c-P(repeating:r*magnify)
        result.high = c+P(repeating:r*magnify)
        result.detailCircle = Circle(center:c,radius:r)
        result.magnify = magnify
        result.cut = nil
        return result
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
    func dxf(hidden:Bool,units:DXFDrawing.Units = .mm) -> Data { Self.dxf(strokes+hatch,hidden:hidden,units:units) }
    static func dxf(_ strokes:[Stroke2D],hidden:Bool = false,units:DXFDrawing.Units = .mm) -> Data {
        var text = "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1009\n9\n$INSUNITS\n70\n\(units.rawValue)\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        let k = Float(1/units.scale)
        for s in strokes where hidden || !s.hidden {
            text += "0\nLINE\n8\n\(s.hidden ? "HIDDEN" : "VISIBLE")\n"
            text += String(format:"10\n%.6f\n20\n%.6f\n30\n0\n11\n%.6f\n21\n%.6f\n31\n0\n",s.a.x*k,s.a.y*k,s.b.x*k,s.b.y*k)
        }
        text += "0\nENDSEC\n0\nEOF\n"
        return Data(text.replacingOccurrences(of:"\n",with:"\r\n").utf8)
    }
}

extension Projection {
    /// Whether the segment a→b (a hole's axis) meets any face, ignoring its
    /// first 2% (the entry): a blind hole's floor is hit, a through hole's not.
    static func rayHits(_ faces:[Face],from a:V,to b:V) -> Bool {
        let d = b-a, len = length(d)
        guard len > 1e-5 else { return false }
        let u = d/len
        for f in faces {
            let dn = dot(u,f.normal)
            guard abs(dn) > 1e-4, let o = f.points.first else { continue }
            let t = dot(o-a,f.normal)/dn
            guard t > len*0.02, t <= len*1.001+1e-3 else { continue }
            let p = a+u*t
            // Inside the (planar, convex or not) polygon: winding in its plane.
            let ax = abs(f.normal.x) > abs(f.normal.y) ? (abs(f.normal.x) > abs(f.normal.z) ? 0 : 2) : (abs(f.normal.y) > abs(f.normal.z) ? 1 : 2)
            func flat(_ v:V) -> P { ax == 0 ? P(v.y,v.z) : ax == 1 ? P(v.x,v.z) : P(v.x,v.y) }
            let q = flat(p), poly = f.points.map(flat)
            var inside = false
            for i in poly.indices {
                let s = poly[i], e = poly[(i+1)%poly.count]
                if (s.y > q.y) != (e.y > q.y), q.x < s.x+(e.x-s.x)*(q.y-s.y)/(e.y-s.y) { inside.toggle() }
            }
            if inside { return true }
        }
        return false
    }
}
