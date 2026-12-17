import Foundation
import simd

/// Sheet metal base flange: an open centerline path becomes a sheet of
/// `thickness` with inside bend `radius` at every corner. The path is the
/// sheet's mid-plane. The flat length uses the K-factor bend allowance.
struct SheetMetal: Codable, Equatable {
    var path:[P]
    var thickness:Float
    var radius:Float
    var kFactor:Float = 0.44
    /// 180° fold at the start or end: leg folded back toward `side`
    /// (+1 = the sketch's left of the travel direction, −1 = right).
    struct Hem: Codable, Equatable {
        var atEnd:Bool
        var length:Float
        var radius:Float
        var side:Float = 1
    }
    var hems:[Hem]? = nil
    /// Side flanges recorded for the flat pattern (leg, height, top edge).
    struct SideTab: Codable, Equatable { var leg:Int; var height:Float; var top:Bool }
    var sideTabs:[SideTab]? = nil
    /// Cuts drawn on the flat pattern (DXF coordinates: x along the blank
    /// from its start, y across 0…width). Each must lie within one straight.
    var flatCuts:[[P]]? = nil
    /// Flat tab length beyond the blank edge for a 90° side flange: the
    /// bend starts r + t inside the edge (mid-plane), so tab = BA + h − 2(r + t).
    func sideTabLength(_ height:Float) -> Float { Float.pi/2*(radius+kFactor*thickness)+height-2*(radius+thickness) }
    /// Show the flat pattern in the model instead of the folded sheet.
    var flattened:Bool? = nil

    var valid:Bool {
        guard (2...60).contains(path.count), (0.1...50).contains(thickness), (0...500).contains(radius), (0...1).contains(kFactor),
              path.allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0).max() <= 5000 }) else { return false }
        for h in hems ?? [] {
            guard (0.1...5000).contains(h.length), (0.05...50).contains(h.radius), abs(h.side) == 1 else { return false }
        }
        if let hems, Set(hems.map(\.atEnd)).count != hems.count { return false }
        for i in 0..<(path.count-1) where length(path[i+1]-path[i]) < 0.01 { return false }
        // Each straight part must leave room for the bends at its ends.
        return straights.allSatisfy { $0 > -1e-4 } && foldedOutline != nil
    }
    var midRadius:Float { radius+thickness/2 }
    /// Bend angles (radians, 0…π) at the interior corners.
    var bends:[Float] {
        guard path.count > 2 else { return [] }
        return (1..<(path.count-1)).map { i in
            let u = normalize(path[i]-path[i-1]), v = normalize(path[i+1]-path[i])
            return acos(max(-1,min(1,dot(u,v))))
        }
    }
    /// Setback at each corner: tangent length of the mid-plane arc.
    var setbacks:[Float] { bends.map { midRadius*tan($0/2) } }
    /// Straight (flat) length of each segment after the bends.
    var straights:[Float] {
        let s = setbacks
        return (0..<(path.count-1)).map { i in
            length(path[i+1]-path[i]) - (i > 0 ? s[i-1] : 0) - (i < s.count ? s[i] : 0)
        }
    }
    /// Bend allowance θ·(R + K·t) per bend.
    var allowances:[Float] { bends.map { $0*(radius+kFactor*thickness) } }
    func hemAllowance(_ h:Hem) -> Float { Float.pi*(h.radius+kFactor*thickness) }
    var flatLength:Float { straights.reduce(0,+)+allowances.reduce(0,+)+(hems ?? []).reduce(0) { $0+hemAllowance($1)+$1.length } }

    /// Mid-plane path with corners rounded (arcs sampled every ≤10°).
    var rounded:[P] {
        guard path.count > 2 else { return path }
        var out = [path[0]]
        let s = setbacks
        for i in 1..<(path.count-1) {
            let u = normalize(path[i]-path[i-1]), v = normalize(path[i+1]-path[i])
            let a = path[i]-u*s[i-1], b = path[i]+v*s[i-1]
            let theta = bends[i-1]
            if theta < 1e-4 || midRadius < 1e-4 { out.append(path[i]); continue }
            let turn: Float = u.x*v.y-u.y*v.x > 0 ? 1 : -1
            let normal = P(-u.y,u.x)*turn
            let c = a+normal*midRadius
            let n = max(2,Int((theta/(Float.pi/18)).rounded(.up)))
            for k in 0...n {
                let ang = theta*Float(k)/Float(n)*turn
                let r = a-c
                out.append(c+P(r.x*cos(ang)-r.y*sin(ang),r.x*sin(ang)+r.y*cos(ang)))
            }
            _ = b
        }
        out.append(path[path.count-1])
        var clean = [P]()
        for q in out where clean.last.map({ length($0-q) > 1e-4 }) ?? true { clean.append(q) }
        return withHems(clean)
    }
    /// Append each hem's half-turn and returning leg to the mid path.
    private func withHems(_ mid:[P]) -> [P] {
        var result = mid
        for h in hems ?? [] {
            let rm = h.radius+thickness/2
            // Travel direction away from the sheet at this end.
            let end = h.atEnd ? result[result.count-1] : result[0]
            let d = normalize(h.atEnd ? result[result.count-1]-result[result.count-2] : result[0]-result[1])
            let n = P(-d.y,d.x)*h.side
            let c = end+n*rm
            var turn = [P]()
            for k in 1...18 {
                let t = Float.pi*Float(k)/18
                // From end (angle pointing −n from c) half way round to c+n·rm.
                let r = -n*cos(t)+d*sin(t)
                turn.append(c+r*rm)
            }
            turn.append(c+n*rm-d*h.length)
            if h.atEnd { result += turn } else { result = turn.reversed()+result }
        }
        return result
    }
    /// Closed sheet cross-section (mid-path offset ±t/2).
    var outline:[P]? { flattened == true ? flatOutline : foldedOutline }
    /// Flat blank cross-section: the flat length laid from the start of the
    /// path along its first leg, thickness centred on it.
    var flatOutline:[P]? {
        guard path.count >= 2 else { return nil }
        let d = normalize(path[1]-path[0]), n = P(-d.y,d.x)*(thickness/2)
        let a = path[0], b = path[0]+d*flatLength
        return [a-n,b-n,b+n,a+n]
    }
    var foldedOutline:[P]? {
        let mid = rounded
        guard mid.count >= 2 else { return nil }
        func normal(_ i:Int) -> P {
            let d = i == 0 ? mid[1]-mid[0] : i == mid.count-1 ? mid[i]-mid[i-1] : normalize(mid[i+1]-mid[i])+normalize(mid[i]-mid[i-1])
            let n = normalize(P(-d.y,d.x))
            // Miter for straight joins: keep the wall thickness constant.
            if i > 0 && i < mid.count-1 {
                let e = normalize(P(-(mid[i]-mid[i-1]).y,(mid[i]-mid[i-1]).x))
                return n/max(dot(n,e),0.2)
            }
            return n
        }
        let h = thickness/2
        let left = mid.indices.map { mid[$0]+normal($0)*h }, right = mid.indices.map { mid[$0]-normal($0)*h }
        let loop = left+right.reversed()
        return Sketch(loop).triangles == nil ? nil : loop
    }

    /// Edge flange: a new leg of `length` bent by `degrees` (1…150, positive
    /// = counter-clockwise in the sketch) at the start or end of the sheet.
    func addingFlange(atEnd:Bool,degrees:Float,length legLength:Float) -> SheetMetal? {
        guard path.count >= 2, (1...150).contains(abs(degrees)), (0.1...5000).contains(legLength) else { return nil }
        var next = self
        let a = Float(degrees)*Float.pi/180
        func rotate(_ d:P,_ t:Float) -> P { P(d.x*cos(t)-d.y*sin(t),d.x*sin(t)+d.y*cos(t)) }
        if atEnd {
            let d = normalize(path[path.count-1]-path[path.count-2])
            next.path.append(path[path.count-1]+rotate(d,a)*legLength)
        } else {
            // Walking the path backwards from the start, turn the same way.
            let d = normalize(path[0]-path[1])
            next.path.insert(path[0]+rotate(d,-a)*legLength,at:0)
        }
        return next.valid ? next : nil
    }

    /// Flat pattern DXF (mm): blank outline and bend centre lines.
    func flatDXF(width:Float) -> Data {
        var text = "0\nSECTION\n2\nHEADER\n9\n$INSUNITS\n70\n4\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        func line(_ a:P,_ b:P,_ layer:String) {
            text += "0\nLINE\n8\n\(layer)\n10\n\(a.x)\n20\n\(a.y)\n11\n\(b.x)\n21\n\(b.y)\n"
        }
        let L = flatLength
        line(P(0,0),P(L,0),"OUTLINE"); line(P(L,0),P(L,width),"OUTLINE"); line(P(L,width),P(0,width),"OUTLINE"); line(P(0,width),P(0,0),"OUTLINE")
        var x:Float = 0
        let s = straights, a = allowances
        if let h = hems?.first(where:{ !$0.atEnd }) {
            x += h.length
            line(P(x+hemAllowance(h)/2,0),P(x+hemAllowance(h)/2,width),"BEND")
            x += hemAllowance(h)
        }
        for i in a.indices {
            x += s[i]
            line(P(x+a[i]/2,0),P(x+a[i]/2,width),"BEND")
            x += a[i]
        }
        if let h = hems?.first(where:{ $0.atEnd }) {
            x += s.last ?? 0
            line(P(x+hemAllowance(h)/2,0),P(x+hemAllowance(h)/2,width),"BEND")
        }
        for loop in flatCuts ?? [] { for j in loop.indices { line(loop[j],loop[(j+1)%loop.count],"OUTLINE") } }
        // Side-flange tabs past the top (y = width) or bottom (y = 0) edge.
        let startHem = hems?.first(where:{ !$0.atEnd }).map { $0.length+hemAllowance($0) } ?? 0
        for tab in sideTabs ?? [] where s.indices.contains(tab.leg) {
            let x0 = startHem+(0..<tab.leg).reduce(Float(0)) { $0+s[$1]+a[$1] }, x1 = x0+s[tab.leg]
            let len = sideTabLength(tab.height)
            guard len > 0 else { continue }
            let y0:Float = tab.top ? width : 0, y1 = tab.top ? width+len : -len
            line(P(x0,y0),P(x0,y1),"OUTLINE"); line(P(x0,y1),P(x1,y1),"OUTLINE"); line(P(x1,y1),P(x1,y0),"OUTLINE")
            let bend = tab.top ? width-radius-thickness+Float.pi/4*(radius+kFactor*thickness) : radius+thickness-Float.pi/4*(radius+kFactor*thickness)
            line(P(x0,bend),P(x1,bend),"BEND")
        }
        text += "0\nENDSEC\n0\nEOF\n"
        return Data(text.utf8)
    }
}

extension Sketch {
    /// Open sketch centerlines chained into one path (nil if they branch or gap).
    var chainedPath:[P]? {
        guard var rest = construction?.filter({ $0.reference != true }), !rest.isEmpty else { return nil }
        var chain = [rest[0].a,rest[0].b]
        rest.removeFirst()
        while !rest.isEmpty {
            var found = false
            for (k,c) in rest.enumerated() {
                if length(c.a-chain.last!) < 0.01 { chain.append(c.b) }
                else if length(c.b-chain.last!) < 0.01 { chain.append(c.a) }
                else if length(c.b-chain.first!) < 0.01 { chain.insert(c.a,at:0) }
                else if length(c.a-chain.first!) < 0.01 { chain.insert(c.b,at:0) }
                else { continue }
                rest.remove(at:k); found = true; break
            }
            if !found { return nil }
        }
        return chain
    }
}

extension SheetMetal {
    /// Side-edge flange on leg `leg`: a 90° bend up from the sheet's top
    /// (z = width) or bottom (z = 0) edge, `height` out to `side` (±1, left
    /// or right of the leg's direction), along the leg's straight part.
    /// Returns an extrusion on a plane across the leg (plane coordinates of
    /// the base sheet; `plane`/`offset` are the sheet's).
    func sideFlange(leg:Int,height:Float,top:Bool,side:Float,width:Float,plane:Plane,offset:Float) -> Feature? {
        guard path.indices.dropLast().contains(leg), (0.5...5000).contains(height), abs(side) == 1, width > thickness else { return nil }
        let s = setbacks
        let a = path[leg], b = path[leg+1]
        let d = normalize(b-a), n = P(-d.y,d.x)
        let start = a+d*(leg > 0 ? s[leg-1] : 0), end = b-d*(leg < s.count ? s[leg] : 0)
        let run = length(end-start)
        guard run > 0.5 else { return nil }
        // Section across the leg: x = n, y = extrusion axis (0…width).
        let reach = radius+thickness+0.5
        let edge = top ? width-thickness/2 : thickness/2
        let inward:Float = top ? -1 : 1
        let section = SheetMetal(path:[P(0,edge+inward*reach),P(0,edge),P(side*(height-thickness/2),edge)],thickness:thickness,radius:radius,kFactor:kFactor)
        guard section.valid, let loop = section.foldedOutline else { return nil }
        var f = Feature(plane:plane)
        let origin = plane.map(V(start.x,start.y,offset))
        f.frame = Placement.basis(origin:origin,x:plane.map(V(n.x,n.y,0)),z:plane.map(V(d.x,d.y,0)))
        f.sketch = Sketch(loop)
        f.depth = run
        f.uid = UUID()
        f.label = "Side flange"
        return f.valid ? f : nil
    }
}

extension SheetMetal {
    /// Flat-pattern x range of each straight (DXF coordinates).
    var straightRanges:[ClosedRange<Float>] {
        let s = straights, a = allowances
        var x = hems?.first(where:{ !$0.atEnd }).map { $0.length+hemAllowance($0) } ?? 0
        return s.indices.map { k in
            defer { x += s[k]+(k < a.count ? a[k] : 0) }
            return x...(x+s[k])
        }
    }
    /// Leg of the straight that holds the whole loop, or nil when it crosses a bend.
    func straight(holding loop:[P]) -> Int? {
        guard let lo = loop.map(\.x).min(), let hi = loop.map(\.x).max() else { return nil }
        return straightRanges.firstIndex { $0.lowerBound <= lo && hi <= $0.upperBound }
    }
}

extension SheetMetal {
    /// Flat-x range of each hem (turn plus returning leg).
    func hemRange(_ h:Hem) -> ClosedRange<Float>? {
        guard let r = straightRanges.last else { return nil }
        let span = hemAllowance(h)+h.length
        return h.atEnd ? r.upperBound...(r.upperBound+span) : 0...span
    }
    /// Mid-plane point and tangent (direction of increasing flat x) inside a hem.
    private func hemFolded(_ h:Hem,at x:Float) -> (point:P,tangent:P)? {
        guard let range = hemRange(h), range.contains(x), path.count >= 2 else { return nil }
        let rm = h.radius+thickness/2, A = hemAllowance(h), R = h.radius+kFactor*thickness
        let end = h.atEnd ? path[path.count-1] : path[0]
        let d = normalize(h.atEnd ? path[path.count-1]-path[path.count-2] : path[0]-path[1])
        let n = P(-d.y,d.x)*h.side
        let c = end+n*rm
        // Distance travelled from the sheet's end into the hem.
        let s = h.atEnd ? x-range.lowerBound : range.upperBound-x
        let sense:Float = h.atEnd ? 1 : -1
        if s <= A {
            let t = Swift.min(Float.pi,s/R)
            return (c+(-n*cos(t)+d*sin(t))*rm,(n*sin(t)+d*cos(t))*sense)
        }
        return (c+n*rm-d*(s-A),-d*sense)
    }
    /// Mid-plane point and tangent (sketch-plane 2D) at flat-pattern x on the
    /// folded sheet, hems included.
    func folded(at x:Float) -> (point:P,tangent:P)? {
        for h in hems ?? [] { if let range = hemRange(h), range.contains(x), let at = hemFolded(h,at:x) {
            // A shared end point belongs to the sheet, not the hem.
            if (h.atEnd && x == range.lowerBound) || (!h.atEnd && x == range.upperBound) { break }
            return at
        } }
        let r = straightRanges, s = setbacks, b = bends
        for k in r.indices {
            let d = normalize(path[k+1]-path[k])
            let start = path[k]+d*(k > 0 ? s[k-1] : 0)
            if r[k].contains(x) { return (start+d*(x-r[k].lowerBound),d) }
            if k < b.count, x > r[k].upperBound, x < r[k+1].lowerBound {
                let e = normalize(path[k+2]-path[k+1])
                let turn:Float = d.x*e.y-d.y*e.x >= 0 ? 1 : -1
                let t1 = path[k+1]-d*s[k]
                let center = t1+P(-d.y,d.x)*(midRadius*turn)
                let phi = min(b[k],(x-r[k].upperBound)/(radius+kFactor*thickness))*turn
                func rot(_ v:P) -> P { P(cos(phi)*v.x-sin(phi)*v.y,sin(phi)*v.x+cos(phi)*v.y) }
                return (center+rot(t1-center),rot(d))
            }
        }
        return nil
    }
    /// Flat-x slabs that pieces of a cut are split into: each straight, and
    /// ≈7.5° steps through each bend (slightly overlapping).
    var cutSlabs:[ClosedRange<Float>] {
        let r = straightRanges
        var out = [ClosedRange<Float>]()
        // A hem: steps through its turn, then its returning leg.
        func hemSlabs(_ h:Hem) -> [ClosedRange<Float>] {
            guard let range = hemRange(h) else { return [] }
            // Steps no narrower than ~0.6 mm of flat length (so the 0.2 mm
            // overlap between pieces stays small), at most 7.5° each.
            let A = hemAllowance(h), n = Swift.max(4,Swift.min(24,Int(A/0.6)))
            let turnLo = h.atEnd ? range.lowerBound : range.upperBound-A
            var turn = (0..<n).map { j in (turnLo+A*Float(j)/Float(n))...(turnLo+A*Float(j+1)/Float(n)) }
            let leg = h.atEnd ? (turnLo+A)...range.upperBound : range.lowerBound...turnLo
            if h.atEnd { turn.append(leg); return turn }
            return [leg]+turn
        }
        if let h = hems?.first(where:{ !$0.atEnd }) { out += hemSlabs(h) }

        for k in r.indices {
            out.append(r[k])
            if k+1 < r.count {
                let lo = r[k].upperBound, hi = r[k+1].lowerBound
                let n = max(1,Int((bends[k]/(Float.pi/24)).rounded(.up)))
                for j in 0..<n { out.append((lo+(hi-lo)*Float(j)/Float(n))...(lo+(hi-lo)*Float(j+1)/Float(n))) }
            }
        }
        if let h = hems?.first(where:{ $0.atEnd }) { out += hemSlabs(h) }
        return out
    }
}

/// Part of a polygon with lo ≤ x ≤ hi (Sutherland–Hodgman).
func clipX(_ poly:[P],_ lo:Float,_ hi:Float) -> [P] {
    func clip(_ pts:[P],_ keep:(P) -> Float) -> [P] {
        var out = [P]()
        for j in pts.indices {
            let a = pts[j], b = pts[(j+1)%pts.count], da = keep(a), db = keep(b)
            if da >= 0 { out.append(a) }
            if (da >= 0) != (db >= 0) { out.append(a+(b-a)*(da/(da-db))) }
        }
        return out
    }
    return clip(clip(poly) { $0.x-lo }) { hi-$0.x }
}

extension Feature {
    /// Through-cuts for this sheet's flat cuts, placed on the folded (or
    /// flattened) sheet. Folded cuts are split per straight and per bend
    /// step, each a small prism normal to the sheet there.
    var sheetCutFeatures:[Feature] {
        guard let sheet, let cuts = sheet.flatCuts, !cuts.isEmpty, sheet.path.count >= 2 else { return [] }
        let width = abs(depth)
        let flat = sheet.flattened == true
        func prism(_ loop:[P],at xm:Float,point:P,tangent:P) -> Feature? {
            sheetPrism(loop,at:xm,point:point,tangent:tangent,cut:true)
        }
        return cuts.flatMap { loop -> [Feature] in
            guard loop.count >= 3, loop.allSatisfy({ (0...width).contains($0.y) }) else { return [] }
            if flat {
                let d = normalize(sheet.path[1]-sheet.path[0])
                return prism(loop,at:0,point:sheet.path[0],tangent:d).map { [$0] } ?? []
            }
            let slabs = sheet.cutSlabs
            return slabs.indices.compactMap { k -> Feature? in
                let slab = slabs[k], pad:Float = 0.2
                let piece = clipX(loop,slab.lowerBound-(k > 0 ? pad : 0),slab.upperBound+(k < slabs.count-1 ? pad : 0))
                guard piece.count >= 3 else { return nil }
                let xm = (slab.lowerBound+slab.upperBound)/2
                guard let at = sheet.folded(at:xm) else { return nil }
                return prism(piece,at:xm,point:at.point,tangent:at.tangent)
            }
        }
    }
    /// Flat tabs for recorded side flanges, shown when the sheet is flattened.
    var sheetTabFeatures:[Feature] {
        guard let sheet, sheet.flattened == true, let tabs = sheet.sideTabs, sheet.path.count >= 2 else { return [] }
        let width = abs(depth), r = sheet.straightRanges
        let d = normalize(sheet.path[1]-sheet.path[0])
        return tabs.compactMap { tab -> Feature? in
            guard r.indices.contains(tab.leg) else { return nil }
            let len = sheet.sideTabLength(tab.height)
            guard len > 0 else { return nil }
            let x0 = r[tab.leg].lowerBound, x1 = r[tab.leg].upperBound
            // Overlap the blank by 0.1 so the union fuses cleanly.
            let y0:Float = tab.top ? width-0.1 : 0.1, y1 = tab.top ? width+len : -len
            return sheetPrism([P(x0,y0),P(x1,y0),P(x1,y1),P(x0,y1)],at:0,point:sheet.path[0],tangent:d,cut:false)
        }
    }
    /// Through-thickness prism on the sheet at flat-x `xm` (cut) or exactly
    /// the sheet's thickness (added material).
    func sheetPrism(_ loop:[P],at xm:Float,point:P,tangent:P,cut:Bool) -> Feature? {
        guard let sheet else { return nil }
        let t = sheet.thickness, up = plane.map(V(0,0,1))
        do {
            let n = P(-tangent.y,tangent.x)
            let base = plane.map(V(point.x,point.y,offset))
            let D = plane.map(V(tangent.x,tangent.y,0)), N = plane.map(V(n.x,n.y,0))
            var f = Feature(plane:.top)
            // A cut reaches a little past both faces, but never as far as a
            // hem layer folded back over the sheet.
            let reach = Swift.min(0.5,(sheet.hems?.map(\.radius).min()).map { Swift.max(0.02,$0*0.8) } ?? 0.5)
            let origin = base-N*(cut ? t/2+reach : t/2)
            f.frame = Placement.basis(origin:origin,x:D,z:N)
            let X = f.frame!.rotation.act(V(1,0,0)), Y = f.frame!.rotation.act(V(0,1,0))
            f.sketch = Sketch(loop.map { q in let w = base+D*(q.x-xm)+up*q.y; return P(dot(w-origin,X),dot(w-origin,Y)) })
            // A cut piece must not look like the step that starts the sheet's
            // body (a cut can't create a body), so it carries no uid.
            f.depth = cut ? t+2*reach : t; f.cut = cut; f.uid = cut ? nil : uid; f.body = body
            return f
        }
    }
}

extension SheetMetal {
    /// Length of the bend path (corner to corner, not the flat length).
    var pathLength:Float { zip(path,path.dropFirst()).reduce(0) { $0+length($1.1-$1.0) } }
    /// SolidWorks Sketched Bend: bend the sheet by `degrees` (±1…150) at
    /// `distance` along the bend path; everything after it turns.
    func bent(at distance:Float,degrees:Float) -> SheetMetal? {
        guard (1...150).contains(abs(degrees)), distance.isFinite else { return nil }
        var walked:Float = 0
        for k in 0..<(path.count-1) {
            let a = path[k], b = path[k+1], l = length(b-a)
            if distance > walked+0.01 && distance < walked+l-0.01 {
                let q = a+(b-a)*((distance-walked)/l)
                let t = degrees*Float.pi/180
                func turn(_ p:P) -> P { let d = p-q; return q+P(d.x*cos(t)-d.y*sin(t),d.x*sin(t)+d.y*cos(t)) }
                var next = self
                next.path = Array(path[0...k])+[q]+path[(k+1)...].map(turn)
                return next.valid ? next : nil
            }
            walked += l
        }
        return nil
    }
    /// SolidWorks Jog: two opposite bends so the rest of the sheet steps
    /// sideways by `offset` (outside, mm) and carries on parallel.
    func jogged(at distance:Float,offset:Float,degrees:Float = 90) -> SheetMetal? {
        guard (1...150).contains(abs(degrees)), offset.isFinite, abs(offset) >= 0.01 else { return nil }
        // Turning towards the offset side; the leg between the bends
        // covers |offset| sideways.
        let t = abs(degrees)*Float.pi/180
        let leg = abs(offset)/sin(t)
        let signed = offset > 0 ? abs(degrees) : -abs(degrees)
        guard let first = bent(at:distance,degrees:signed) else { return nil }
        return first.bent(at:distance+leg,degrees:-signed)
    }
}
