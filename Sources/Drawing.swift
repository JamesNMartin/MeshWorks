import Foundation
import CoreGraphics
import CoreText
import simd

struct Drawing {
    enum Paper:String,CaseIterable,Codable {
        case a4 = "A4",a3 = "A3",letter = "Letter"
        var size:P {
            switch self { case .a4: P(297,210); case .a3: P(420,297); case .letter: P(279.4,215.9) }
        }
    }
    struct Callout: Codable {
        var view: DrawingView
        var circle: Projection.Circle
        var position:P
    }
    var callouts = [Callout]()
    /// SolidWorks BOM table + auto balloons (assembly drawings).
    struct BOMItem: Codable, Equatable {
        var item:Int
        var name:String
        var quantity:Int
        /// World points of the visible instances; the balloon points at the first.
        var anchors:[V]
    }
    var bom = [BOMItem]()
    var showsBOM = true
    var balloons = true
    /// Table rows that fit on the sheet; the rest go on BOM sheets.
    static let bomRowsOnSheet = 8
    /// Sheet position of each balloon: (item, anchor on the part, balloon
    /// centre), on the isometric view (else the first view).
    func balloonPlacements() -> [(item:Int,anchor:P,center:P)] {
        guard balloons, !bom.isEmpty, let layout = layouts.first(where:{ $0.projection.view == .iso }) ?? layouts.first else { return [] }
        let (u,v,_) = layout.projection.view.axes
        let view = layout.projection
        let half = view.size*layout.scale/2
        var used = [P]()
        return bom.compactMap { row in
            guard let w = row.anchors.first else { return nil }
            let anchor = layout.sheet(P(dot(w,u),dot(w,v)))
            var d = anchor-layout.origin
            if length(d) < 0.01 { d = P(1,1) }
            d = normalize(d)
            // Out past the view's edge, nudged apart from earlier balloons.
            var center = layout.origin+d*(length(half)+7)
            for _ in 0..<8 where used.contains(where:{ length($0-center) < 8 }) { center += P(-d.y,d.x)*8 }
            used.append(center)
            return (row.item,anchor,center)
        }
    }
    /// GD&T and notes, stacked under their view's label.
    struct Annotation: Codable, Equatable {
        enum Kind: String, Codable, CaseIterable {
            case datum = "Datum feature"
            case flatness = "Flatness", straightness = "Straightness", circularity = "Circularity", cylindricity = "Cylindricity"
            case parallelism = "Parallelism", perpendicularity = "Perpendicularity", angularity = "Angularity"
            case position = "Position", concentricity = "Concentricity", profile = "Profile of a surface", runout = "Circular runout"
            case finish = "Surface finish", note = "Note"
            var symbol: String {
                switch self {
                case .datum,.note: ""
                case .flatness: "⏥"; case .straightness: "⏤"; case .circularity: "○"; case .cylindricity: "⌭"
                case .parallelism: "∥"; case .perpendicularity: "⊥"; case .angularity: "∠"
                case .position: "⌖"; case .concentricity: "◎"; case .profile: "⌓"; case .runout: "↗"
                case .finish: "√"
                }
            }
            /// Orientation, location and runout tolerances need a datum.
            var needsDatum: Bool { [.parallelism,.perpendicularity,.angularity,.position,.concentricity,.runout].contains(self) }
            var isFrame: Bool { ![.datum,.finish,.note].contains(self) }
        }
        var kind: Kind
        var view: DrawingView
        /// Tolerance (mm), datum letter, Ra value (µm) or note text.
        var value: String
        /// Datum references for a feature control frame, e.g. ["A","B"].
        var datums: [String] = []
        /// Leader target in the view's coordinates (nil = no leader).
        var anchor: P?
        var valid: Bool {
            if let anchor, !(anchor.x.isFinite && anchor.y.isFinite && abs(anchor).max() < 100000) { return false }
            let v = value.trimmingCharacters(in:.whitespaces)
            switch kind {
            case .datum: return v.count == 1 && v.first!.isLetter && v.first!.isUppercase && datums.isEmpty
            case .note: return !v.isEmpty && v.count <= 120 && datums.isEmpty
            case .finish: return Float(v).map { $0 > 0 && $0 <= 100 } == true && datums.isEmpty
            default:
                guard let t = Float(v), t > 0, t <= 100, datums.count <= 3,
                      datums.allSatisfy({ $0.count == 1 && $0.first!.isUppercase }) else { return false }
                return !kind.needsDatum || !datums.isEmpty
            }
        }
    }
    var annotations = [Annotation]()
    var centers = true
    struct Dimension: Codable {
        var view: DrawingView
        var a:P
        var b:P
        var offset:Float
    }
    struct Layout {
        var projection:Projection
        var origin:P
        var scale:Float
        func sheet(_ p:P) -> P { origin+(p-projection.center)*scale }
    }
    static let units:Float = 72/25.4
    var name:String
    var views:[Projection]
    var paper = Paper.a4
    var hidden = true
    var overall = true
    /// Auto-dimension hole positions (baseline from the view's lower-left corner).
    var holePositions = false
    var dimensions = [Dimension]()
    /// The part's custom properties (PartNo, Description, Revision feed the title block).
    var properties = CustomProperties()
    /// Picked angle dimensions: two edges of one view (view coordinates).
    struct AngleDimension: Codable, Equatable {
        var view: DrawingView
        var a:[P]
        var b:[P]
    }
    var angles = [AngleDimension]()
    /// The angle between the two edges' lines, at their intersection, with
    /// arms toward each edge's far end; nil for parallel edges.
    static func angleNote(_ d:AngleDimension) -> Projection.Note? {
        guard d.a.count == 2, d.b.count == 2 else { return nil }
        let u = d.a[1]-d.a[0], v = d.b[1]-d.b[0]
        let den = u.x*v.y-u.y*v.x
        guard length(u) > 1e-4, length(v) > 1e-4, abs(den) > 1e-4*length(u)*length(v) else { return nil }
        let w = d.b[0]-d.a[0]
        let x = d.a[0]+u*((w.x*v.y-w.y*v.x)/den)
        func arm(_ e:[P]) -> P { length(e[0]-x) > length(e[1]-x) ? e[0]-x : e[1]-x }
        let a1 = arm(d.a), a2 = arm(d.b)
        guard length(a1) > 1e-4, length(a2) > 1e-4 else { return nil }
        let deg = acos(Swift.max(-1,Swift.min(1,dot(normalize(a1),normalize(a2)))))*180 / .pi
        let bis = normalize(a1)+normalize(a2)
        let out = length(bis) > 1e-4 ? normalize(bis) : normalize(P(-a1.y,a1.x))
        return Projection.Note(at:x,out:out,text:String(format:"%.1f°",deg),arms:[a1,a2])
    }
    /// The visible edge of a view nearest a sheet point (view coordinates).
    func nearestEdge(_ sheet:P,within range:Float,view:DrawingView? = nil) -> (DrawingView,[P])? {
        var result:(DrawingView,[P])?
        var best = range
        for layout in layouts where layout.projection.view != .iso && (view == nil || view == layout.projection.view) {
            for s in layout.projection.strokes where !s.hidden {
                let a = layout.sheet(s.a), b = layout.sheet(s.b), d = b-a
                let l2 = dot(d,d)
                guard l2 > 1e-6 else { continue }
                let t = Swift.max(0,Swift.min(1,dot(sheet-a,d)/l2))
                let dist = length(a+d*t-sheet)
                if dist < best { best = dist; result = (layout.projection.view,[s.a,s.b]) }
            }
        }
        return result
    }
    var revision = "A"
    var precision = 2
    var holeRows = [HoleSchedule.Row]()
    var showsHoleSchedule = true
    /// Section A-A, shown in the isometric view's place when enabled.
    var section: Projection?
    var showsSection = false
    /// Detail B of the front view, in the isometric slot when enabled
    /// (Section A-A wins if both are on).
    var detail: Projection?
    var showsDetail = false
    /// Auxiliary view square to an angled face, in the isometric slot.
    var auxiliary: Projection?
    var showsAuxiliary = false
    /// Break view of the Top and Front views: the part between these
    /// fractions of its X length is taken out.
    var breakRange: [Float]?
    /// Broken-out section: replaces the Front view when set.
    var brokenOut: Projection?
    var shown:[Projection] {
        let base = unbrokenShown
        guard let r = breakRange, r.count == 2 else { return base }
        return base.map { p in
            guard p.view == .top || p.view == .front else { return p }
            return p.broken(from:p.low.x+p.size.x*r[0],to:p.low.x+p.size.x*r[1]) ?? p
        }
    }
    private var unbrokenShown:[Projection] {
        guard let brokenOut else { return withoutBrokenOut }
        return withoutBrokenOut.map { $0.view == .front ? brokenOut : $0 }
    }
    private var withoutBrokenOut:[Projection] {
        if showsSection, let section { return views.filter { $0.view != .iso } + [section] }
        if showsDetail, let detail { return views.filter { $0.view != .iso } + [detail] }
        if showsAuxiliary, let auxiliary { return views.filter { $0.view != .iso } + [auxiliary] }
        return views
    }
    var layouts:[Layout] {
        let size = paper.size
        let width = (size.x-16)/2, height = (size.y-35)/2
        let maxSize = shown.reduce(P.zero) { simd_max($0,$1.size) }
        let limit = min((width-36)/max(maxSize.x,0.001),(height-26)/max(maxSize.y,0.001))
        let scales:[Float] = [100,50,25,20,10,5,4,2,1,0.5,0.4,0.25,0.2,0.1,0.05,0.04,0.02,0.01,0.005,0.001]
        let scale = scales.first(where:{ $0 <= limit }) ?? limit
        return shown.map { view in
            let corner = view.view == .iso || view.view == .section || view.view == .detail
            let column:Float = view.view == .right || corner ? 1 : 0
            let row:Float = view.view == .top || corner ? 1 : 0
            let origin = P(8+width*(column+0.5),28+height*(row+0.5))
            return Layout(projection:view,origin:origin,scale:scale)
        }
    }
    func nearest(_ sheet:P,within range:Float,view:DrawingView? = nil) -> (DrawingView,P,P)? {
        var result: (DrawingView,P,P)?
        var best = range
        for layout in layouts where layout.projection.view != .iso && (view == nil || view == layout.projection.view) {
            for circle in layout.projection.circles {
                let p = layout.sheet(circle.center)
                let d = length(p-sheet)
                if d < best { best = d; result = (layout.projection.view,circle.center,p) }
            }
            for line in layout.projection.strokes where hidden || !line.hidden {
                for p in [line.a,line.b] {
                    let projected = layout.sheet(p)
                    let d = length(projected-sheet)
                    if d < best { best = d; result = (layout.projection.view,p,projected) }
                }
            }
        }
        return result
    }

    func pdf() throws -> Data {
        let size = paper.size
        let scale = CGFloat(Self.units)
        var page = CGRect(x:0,y:0,width:CGFloat(size.x)*scale,height:CGFloat(size.y)*scale)
        let data = NSMutableData()
        guard let sink = CGDataConsumer(data:data),
              let c = CGContext(consumer:sink,mediaBox:&page,[kCGPDFContextTitle:name,kCGPDFContextCreator:"MeshWorks"] as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        c.beginPDFPage(nil)
        c.scaleBy(x:scale,y:scale)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        let ink = CGColor(red:0.08,green:0.15,blue:0.22,alpha:1)
        let blue = CGColor(red:0.06,green:0.32,blue:0.60,alpha:1)
        let gray = CGColor(red:0.36,green:0.43,blue:0.50,alpha:1)
        let light = CGColor(red:0.70,green:0.76,blue:0.81,alpha:1)
        func point(_ p:P) -> CGPoint { CGPoint(x:CGFloat(p.x),y:CGFloat(p.y)) }
        func drawCircle(_ center:P,_ radius:Float,_ color:CGColor,_ width:CGFloat) {
            c.setStrokeColor(color)
            c.setLineWidth(width)
            c.setLineDash(phase:0,lengths:[])
            c.strokeEllipse(in:CGRect(x:CGFloat(center.x-radius),y:CGFloat(center.y-radius),width:CGFloat(2*radius),height:CGFloat(2*radius)))
        }
        func stroke(_ a:P,_ b:P,color:CGColor,width:CGFloat) {
            c.setLineWidth(width)
            c.setStrokeColor(color)
            c.move(to:point(a)); c.addLine(to:point(b)); c.strokePath()
        }
        func text(_ string:String,_ at:P,_ height:CGFloat,_ color:CGColor,bold:Bool = false,center:Bool = false,angle:Float = 0,limit:CGFloat = 200,backed:Bool = false) {
            let font = CTFontCreateWithName((bold ? "HelveticaNeue-Bold" : "HelveticaNeue") as CFString,height,nil)
            let attrs:[NSAttributedString.Key:Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String):font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):color
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string:string,attributes:attrs))
            let width = CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil))
            c.saveGState()
            c.translateBy(x:CGFloat(at.x),y:CGFloat(at.y))
            c.rotate(by:CGFloat(angle))
            if width > limit { c.scaleBy(x:limit/width,y:1) }
            let x = center ? -width/2 : 0
            if backed {
                c.setFillColor(CGColor(gray:1,alpha:1))
                c.fill(CGRect(x:x-0.8,y:-height*0.58,width:width+1.6,height:height*1.16))
            }
            c.textMatrix = .identity
            c.textPosition = CGPoint(x:x,y:-height*0.34)
            CTLineDraw(line,c)
            c.restoreGState()
        }
        func measure(_ string:String,_ height:CGFloat) -> Float {
            let font = CTFontCreateWithName("HelveticaNeue" as CFString,height,nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string:string,attributes:[NSAttributedString.Key(kCTFontAttributeName as String):font]))
            return Float(CTLineGetTypographicBounds(line,nil,nil,nil))
        }
        func dimension(_ a:P,_ b:P,_ amount:Float,_ offset:Float) {
            guard length(b-a) > 0.01 else { return }
            let u = normalize(b-a), v = P(-u.y,u.x)
            let sign:Float = offset < 0 ? -1 : 1
            let x = a+offset*v, y = b+offset*v
            for p in [a,b] { stroke(p+v*sign,p+v*(offset+sign*1.4),color:blue,width:0.17) }
            let short = length(x-y) < 15
            stroke(x-u*(short ? 4 : 0),y+u*(short ? 4 : 0),color:blue,width:0.2)
            for (tip,d) in [(x,u),(y,-u)] {
                let tail = tip+d*(short ? -2 : 2)
                c.setFillColor(blue)
                c.move(to:point(tip)); c.addLine(to:point(tail+v*0.42)); c.addLine(to:point(tail-v*0.42)); c.fillPath()
            }
            var angle = atan2(u.y,u.x)
            if angle > Float.pi/2+0.0001 { angle -= .pi }
            if angle < -.pi/2 { angle += .pi }
            let label = String(format:"%.*f",precision,DocumentUnits.current.toDisplay(mm:Double(amount)))
            text(label,(x+y)/2+v*(short ? sign*2.5 : 0),3,blue,bold:true,center:true,angle:angle,backed:true)
        }

        let w = size.x, h = size.y
        c.setStrokeColor(ink)
        c.setLineWidth(0.35)
        c.stroke(CGRect(x:6,y:6,width:CGFloat(w-12),height:CGFloat(h-12)))
        stroke(P(6,26),P(w-6,26),color:ink,width:0.35)
        let arranged = layouts
        let factor = arranged.first?.scale ?? 1
        let ratio = factor >= 1 ? String(format:"%g : 1",factor) : String(format:"1 : %g",1/factor)
        let schedulePages = showsHoleSchedule ? (holeRows.count+19)/20 : 0
        let bomOverflow = showsBOM ? max(0,bom.count-Self.bomRowsOnSheet) : 0
        let bomPages = (bomOverflow+19)/20
        let titles = [("PROJECT",properties.titleLine.map { name+" · "+$0 } ?? name),("PROJECTION","Third angle"),("SCALE",ratio),("UNITS",DocumentUnits.current.length.symbol),("REV",properties["Revision"] ?? revision),("SHEET","1 / \(1+schedulePages+bomPages)")]
        let breaks:[Float] = [6,w-148,w-106,w-77,w-53,w-30,w-6]
        for (i,cell) in titles.enumerated() {
            let left = breaks[i]
            if i > 0 { stroke(P(left,6),P(left,26),color:gray,width:0.22) }
            text(cell.0,P(left+3,21),2.4,blue,bold:true)
            text(cell.1,P(left+3,13),i == 0 ? 5 : 3.6,ink,bold:true,limit:CGFloat(breaks[i+1]-left-6))
        }
        let midY = 28+(h-35)/2
        stroke(P(w/2-2,midY),P(w/2+2,midY),color:light,width:0.18)
        stroke(P(w/2,midY-2),P(w/2,midY+2),color:light,width:0.18)
        for layout in arranged {
            let view = layout.projection
            let o = layout.origin
            let half = view.size*layout.scale/2
            let lo = o-half, hi = o+half
            let left = o.x-(w-16)/4+4
            let top = o.y+(h-35)/4-5
            text(view.view.rawValue.uppercased(),P(left,top),2.8,gray,bold:true)
            for concealed in [true,false] {
                if concealed && (!hidden || view.view == .iso || view.view == .section) { continue }
                c.setStrokeColor(concealed ? gray : ink)
                c.setLineWidth(concealed ? 0.2 : 0.38)
                c.setLineDash(phase:0,lengths:concealed ? [2,1] : [])
                for line in view.strokes where line.hidden == concealed && length(line.b-line.a)*layout.scale >= 0.035 {
                    c.move(to:point(layout.sheet(line.a)))
                    c.addLine(to:point(layout.sheet(line.b)))
                }
                c.strokePath()
            }
            c.setLineDash(phase:0,lengths:[])
            if !view.hatch.isEmpty {
                c.setStrokeColor(ink)
                c.setLineWidth(0.15)
                for line in view.hatch {
                    c.move(to:point(layout.sheet(line.a)))
                    c.addLine(to:point(layout.sheet(line.b)))
                }
                c.strokePath()
            }
            // Cutting-plane line A-A across the top view, arrows toward the
            // kept half (looking from the front).
            if view.view == .top, showsSection, let y = section?.cut {
                let a = layout.sheet(P(view.low.x,y))-P(4,0), b = layout.sheet(P(view.high.x,y))+P(4,0)
                c.setStrokeColor(blue)
                c.setLineWidth(0.3)
                c.setLineDash(phase:0,lengths:[6,1.5,1,1.5])
                c.move(to:point(a)); c.addLine(to:point(b)); c.strokePath()
                c.setLineDash(phase:0,lengths:[])
                for end in [a,b] {
                    let tip = end+P(0,4)
                    stroke(end,tip,color:blue,width:0.3)
                    stroke(tip,tip+P(-1,-1.4),color:blue,width:0.3)
                    stroke(tip,tip+P(1,-1.4),color:blue,width:0.3)
                    text("A",end+P(-1,-4),3,blue,bold:true)
                }
            }
            // Detail B: its boundary circle, and the matching circle + label
            // on the front view it magnifies.
            if let circle = view.detailCircle {
                drawCircle(layout.sheet(circle.center),circle.radius*view.magnify*layout.scale,ink,0.25)
            }
            if view.view == .front, shown.contains(where:{ $0.view == .detail }), let circle = detail?.detailCircle {
                let mid = layout.sheet(circle.center), rr = circle.radius*layout.scale
                drawCircle(mid,rr,blue,0.3)
                text("B",mid+P(rr*0.75+1,rr*0.75+1),3,blue,bold:true)
            }
            // GD&T: feature control frames, datum symbols, finish and notes.
            var row: Float = 0
            for note in annotations where note.view == view.view {
                let y = top-7-row*8
                row += 1
                var x = left
                func cell(_ string:String,_ minWidth:Float) {
                    let w = max(minWidth,measure(string,3.2)+3)
                    c.setStrokeColor(ink); c.setLineWidth(0.25)
                    c.stroke(CGRect(x:CGFloat(x),y:CGFloat(y-2.6),width:CGFloat(w),height:5.2))
                    text(string,P(x+w/2,y),3.2,ink,center:true)
                    x += w
                }
                switch note.kind {
                case .datum:
                    cell(note.value,5.2)
                    let tip = P(left+2.6,y-2.6)
                    c.setFillColor(ink)
                    c.beginPath(); c.move(to:point(tip)); c.addLine(to:point(tip+P(-1.6,-2.4))); c.addLine(to:point(tip+P(1.6,-2.4))); c.closePath(); c.fillPath()
                case .finish:
                    text("√",P(x,y),4.2,ink)
                    text("Ra "+note.value,P(x+3.4,y+1.6),2.6,ink)
                case .note:
                    text(note.value,P(x,y),3,ink,limit:CGFloat((w-16)/2-12))
                default:
                    cell(note.kind.symbol,6)
                    cell((note.kind == .position || note.kind == .concentricity ? "⌀" : "")+note.value,10)
                    for d in note.datums { cell(d,5.2) }
                }
                // Leader from the left of the annotation to its target.
                if let anchor = note.anchor {
                    let target = layout.sheet(anchor)
                    let start = note.kind == .datum ? P(left+2.6,y-5) : (target.x > x ? P(x,y) : P(left,y))
                    stroke(start,target,color:ink,width:0.2)
                    if note.kind != .datum, length(target-start) > 2 {
                        let u = normalize(target-start), n = P(-u.y,u.x)
                        c.setFillColor(ink)
                        c.beginPath(); c.move(to:point(target)); c.addLine(to:point(target-u*2+n*0.6)); c.addLine(to:point(target-u*2-n*0.6)); c.closePath(); c.fillPath()
                    }
                }
            }
            if centers {
                var marked = [P]()
                for circle in view.circles {
                    if marked.contains(where:{ length($0-circle.center)<0.001 }) { continue }
                    marked.append(circle.center)
                    let mid = layout.sheet(circle.center)
                    let arm = min(2.5,circle.radius*layout.scale*0.6)
                    for axis in [P(0,1),P(1,0)] {
                        stroke(mid-axis*arm,mid+axis*arm,color:blue,width:0.16)
                    }
                }
            }
            for label in callouts where label.view == view.view {
                let center = layout.sheet(label.circle.center)
                let elbow = layout.sheet(label.position)
                let delta = elbow-center
                guard length(delta) > 0.001 else { continue }
                let ray = normalize(delta)
                let normal = P(-ray.y,ray.x)
                let tip = center+ray*label.circle.radius*layout.scale
                let sign:Float = ray.x < 0 ? -1 : 1
                stroke(tip,elbow,color:blue,width:0.2)
                stroke(elbow,elbow+P(sign*4,0),color:blue,width:0.2)
                c.setFillColor(blue)
                c.move(to:point(tip))
                c.addLine(to:point(tip+ray*2+normal*0.45))
                c.addLine(to:point(tip+ray*2-normal*0.45))
                c.fillPath()
                text(String(format:"Ø%.*f",precision,DocumentUnits.current.toDisplay(mm:Double(label.circle.radius*2))),elbow+P(sign*12,0),3,blue,bold:true,center:true,backed:true)
            }
            if overall {
                if view.view == .top {
                    dimension(lo,P(hi.x,lo.y),view.size.x+view.breakShift,-7)
                    dimension(lo,P(lo.x,hi.y),view.size.y,8)
                } else if view.view == .front {
                    dimension(lo,P(lo.x,hi.y),view.size.y,8)
                }
            }
            let anglesHere = (holePositions && view.view != .iso ? (view.notes ?? []).filter { $0.arms != nil } : [])+angles.filter { $0.view == view.view }.compactMap(Drawing.angleNote)
            for note in anglesHere {
                    // Angle: an arc between the two edges, the value beyond it.
                    let tip = layout.sheet(note.at), arms = note.arms!.map { normalize($0) }
                    let r:Float = Swift.min(6,Swift.max(1.5,0.6*Swift.min(length(note.arms![0]),length(note.arms![1]))*layout.scale))
                    var a0 = atan2(arms[0].y,arms[0].x), a1 = atan2(arms[1].y,arms[1].x)
                    var sweep = a1-a0
                    while sweep > .pi { sweep -= 2 * .pi }
                    while sweep < -.pi { sweep += 2 * .pi }
                    a1 = a0+sweep
                    var last = tip+P(cos(a0),sin(a0))*r
                    for i in 1...16 {
                        let t = a0+(a1-a0)*Float(i)/16
                        let next = tip+P(cos(t),sin(t))*r
                        stroke(last,next,color:blue,width:0.2); last = next
                    }
                    // Value outside the corner on a short leader.
                    let elbow = tip+note.out*7
                    let sign:Float = elbow.x < tip.x ? -1 : 1
                    stroke(tip,elbow,color:blue,width:0.2)
                    stroke(elbow,elbow+P(sign*4,0),color:blue,width:0.2)
                    text(note.text,elbow+P(sign*(4+Float(note.text.count)*0.9),0),3,blue,bold:true,center:true,backed:true)
            }
            if holePositions && view.view != .iso {
                for note in view.notes ?? [] where note.arms == nil {
                    // Leader from the corner outward, a short shelf, then the text.
                    let tip = layout.sheet(note.at)
                    let elbow = layout.sheet(note.at+note.out*(7/Swift.max(layout.scale,0.001)))
                    let sign:Float = elbow.x < tip.x ? -1 : 1
                    stroke(tip,elbow,color:blue,width:0.2)
                    stroke(elbow,elbow+P(sign*4,0),color:blue,width:0.2)
                    text(note.text,elbow+P(sign*(4+Float(note.text.count)*0.9),0),3,blue,bold:true,center:true,backed:true)
                }
                for dim in Drawing.holePositionDimensions(view)+Drawing.slotSizeDimensions(view)+Drawing.stepDimensions(view)+Drawing.patternDimensions(view) {
                    dimension(layout.sheet(dim.a),layout.sheet(dim.b),view.trueLength(dim.a,dim.b),dim.offset*layout.scale)
                }
            }
            for dim in dimensions where dim.view == view.view {
                dimension(layout.sheet(dim.a),layout.sheet(dim.b),view.trueLength(dim.a,dim.b),dim.offset*layout.scale)
            }
        }
        // BOM table (top right, under the border) and balloons.
        if showsBOM, !bom.isEmpty {
            let cols:[(String,Float)] = [("ITEM",11),("PART NAME",42),("QTY",10)]
            let tw = cols.reduce(0) { $0+$1.1 }, left = w-6-tw, top = h-6
            let shown = bom.prefix(Self.bomRowsOnSheet)
            let rows = shown.count+(bomOverflow > 0 ? 1 : 0)
            let bottom = top-5-Float(rows)*5.2
            c.setFillColor(CGColor(gray:1,alpha:1))
            c.fill(CGRect(x:CGFloat(left),y:CGFloat(bottom),width:CGFloat(tw),height:CGFloat(top-bottom)))
            c.setStrokeColor(ink); c.setLineWidth(0.3)
            c.stroke(CGRect(x:CGFloat(left),y:CGFloat(bottom),width:CGFloat(tw),height:CGFloat(top-bottom)))
            var x = left
            for (label,width) in cols { text(label,P(x+1.2,top-3.7),2.3,blue,bold:true); x += width }
            stroke(P(left,top-5),P(w-6,top-5),color:ink,width:0.25)
            for (k,row) in shown.enumerated() {
                let y = top-5-Float(k+1)*5.2
                x = left
                for (j,value) in ["\(row.item)",row.name,"\(row.quantity)"].enumerated() {
                    text(value,P(x+1.2,y+2.0),2.7,ink,limit:CGFloat(cols[j].1-2.4)); x += cols[j].1
                }
                stroke(P(left,y),P(w-6,y),color:light,width:0.12)
            }
            if bomOverflow > 0 { text("+\(bomOverflow) more on BOM sheet",P(left+1.2,bottom+2.0),2.4,gray) }
            var cx = left
            for (_,width) in cols.dropLast() { cx += width; stroke(P(cx,bottom),P(cx,top),color:gray,width:0.15) }
        }
        for b in balloonPlacements() {
            let r:Float = 3.4
            let d = b.center-b.anchor
            let edge = length(d) > r ? b.center-normalize(d)*r : b.center
            stroke(b.anchor,edge,color:ink,width:0.2)
            c.setFillColor(ink)
            c.fillEllipse(in:CGRect(x:CGFloat(b.anchor.x-0.6),y:CGFloat(b.anchor.y-0.6),width:1.2,height:1.2))
            c.setFillColor(CGColor(gray:1,alpha:1))
            let circle = CGRect(x:CGFloat(b.center.x-r),y:CGFloat(b.center.y-r),width:CGFloat(2*r),height:CGFloat(2*r))
            c.fillEllipse(in:circle)
            c.setStrokeColor(ink); c.setLineWidth(0.3); c.strokeEllipse(in:circle)
            text("\(b.item)",b.center-P(0,1.1),3.2,ink,bold:true,center:true)
        }
        c.endPDFPage()
        for pageIndex in 0..<bomPages {
            c.beginPDFPage(nil)
            c.scaleBy(x:scale,y:scale)
            let w = size.x, h = size.y
            c.setStrokeColor(ink); c.setLineWidth(0.35)
            c.stroke(CGRect(x:6,y:6,width:CGFloat(w-12),height:CGFloat(h-12)))
            text(name,P(12,h-17),6,ink,bold:true,limit:CGFloat(w-24))
            text("BILL OF MATERIALS",P(12,h-26),4,blue,bold:true)
            stroke(P(12,h-31),P(w-12,h-31),color:ink,width:0.3)
            for (label,x) in [("ITEM",Float(12)),("PART NAME",Float(32)),("QTY",w-40)] { text(label,P(x+1,h-38),2.6,blue,bold:true) }
            stroke(P(12,h-41),P(w-12,h-41),color:light,width:0.2)
            let start = Self.bomRowsOnSheet+pageIndex*20
            for (offset,row) in bom[start..<min(start+20,bom.count)].enumerated() {
                let y = h-47-Float(offset)*7.1
                text("\(row.item)",P(13,y),3,ink); text(row.name,P(33,y),3,ink,limit:CGFloat(w-80)); text("\(row.quantity)",P(w-39,y),3,ink)
                stroke(P(12,y-3),P(w-12,y-3),color:light,width:0.12)
            }
            text("SHEET \(2+pageIndex) / \(1+schedulePages+bomPages)",P(w-47,15),2.7,ink,bold:true)
            c.endPDFPage()
        }
        if schedulePages > 0 {
            func number(_ value:Float?,length:Bool = true) -> String {
                value.map { String(format:"%.*f",precision,length ? DocumentUnits.current.toDisplay(mm:Double($0)) : Double($0)) } ?? "—"
            }
            let columns:[(String,Float)] = [("ID",10),("TYPE",29),("POSITION X / Y / Z",69),("AXIS X / Y / Z",56),("BORE",19),("HEAD",19),("SEAT",19),("DEPTH",24),("TAP",20)]
            for pageIndex in 0..<schedulePages {
                c.beginPDFPage(nil)
                c.scaleBy(x:scale,y:scale)
                let w = size.x, h = size.y
                c.setStrokeColor(ink)
                c.setLineWidth(0.35)
                c.stroke(CGRect(x:6,y:6,width:CGFloat(w-12),height:CGFloat(h-12)))
                text(name,P(12,h-17),6,ink,bold:true,limit:CGFloat(w-24))
                text("HOLE SCHEDULE",P(12,h-26),4,blue,bold:true)
                text("All coordinates in \(DocumentUnits.current.length.symbol) · world axes",P(w-74,h-26),2.6,gray)
                stroke(P(12,h-31),P(w-12,h-31),color:ink,width:0.3)
                let columnScale = (w-24)/265
                var x:Float = 12
                for (label,width) in columns {
                    text(label,P(x+1,h-38),2.45,blue,bold:true,limit:CGFloat(width*columnScale-2))
                    x += width*columnScale
                }
                stroke(P(12,h-41),P(w-12,h-41),color:light,width:0.2)
                let start = pageIndex*20
                for (offset,row) in holeRows[start..<min(start+20,holeRows.count)].enumerated() {
                    let y = h-47-Float(offset)*7.1
                    let id = "\(row.step).\(row.copy+1)\(row.mirrored ? "M" : "")"
                    let pos = [row.center.x,row.center.y,row.center.z].map { number($0) }.joined(separator:" / ")
                    let axis = [row.direction.x,row.direction.y,row.direction.z].map { number($0,length:false) }.joined(separator:" / ")
                    let kind = row.thread?.rawValue ?? row.kind.rawValue
                    let tap = row.thread == nil ? "—" : (row.tapDepth.map { number($0) } ?? "THRU")
                    let values = [id,kind,pos,axis,number(row.bore),number(row.head),number(row.seat),row.depth.map { number($0) } ?? "THRU",tap]
                    x = 12
                    for (index,value) in values.enumerated() {
                        let width = columns[index].1*columnScale
                        text(value,P(x+1,y),3,ink,limit:CGFloat(width-2))
                        x += width
                    }
                    stroke(P(12,y-3),P(w-12,y-3),color:light,width:0.12)
                }
                text("Active circular cuts · patterned and mirrored instances included",P(12,15),2.5,gray)
                text("SHEET \(pageIndex+2+bomPages) / \(1+schedulePages+bomPages)",P(w-47,15),2.7,ink,bold:true)
                c.endPDFPage()
            }
        }
        c.closePDF()
        return data as Data
    }
}

extension Drawing {
    /// SolidWorks-style auto-dimensions: one horizontal and one vertical
    /// baseline dimension from the view's lower-left corner to each distinct
    /// hole-centre X and Y, stacked outward.
    /// Front and right views: the height of every intermediate level (a
    /// visible horizontal edge at least 5% of the view wide) from the bottom,
    /// stacked on the view's right.
    static func stepDimensions(_ view:Projection) -> [Dimension] {
        guard view.view == .front || view.view == .right else { return [] }
        let lo = view.low, hi = view.high, span = Swift.max(view.size.x,view.size.y)
        var levels = [Float]()
        for s in view.strokes where !s.hidden && abs(s.a.y-s.b.y) < 1e-3 && abs(s.b.x-s.a.x) >= 0.05*view.size.x {
            let y = s.a.y
            guard y > lo.y+0.01, y < hi.y-0.01, !levels.contains(where:{ abs($0-y) < 0.01 }) else { continue }
            levels.append(y)
        }
        let base = span*0.12, step = span*0.07
        return levels.sorted().enumerated().map { k,y in Dimension(view:view.view,a:P(hi.x,lo.y),b:P(hi.x,y),offset:-(base+step*Float(k))) }
    }
    /// One pitch dimension per patterned round feature (between its first
    /// two copies).
    static func patternDimensions(_ view:Projection) -> [Dimension] {
        // Outside the part on its top/right side (the hole position stacks
        // use the bottom and left), one row per pitch.
        let corners = [view.low,view.high,P(view.low.x,view.high.y),P(view.high.x,view.low.y)]
        let span = Swift.max(view.size.x,view.size.y)
        // The same pitch in the same direction is dimensioned once.
        var unique = [[P]]()
        for pair in view.pitches ?? [] where !unique.contains(where:{ u in
            abs(length(u[1]-u[0])-length(pair[1]-pair[0])) < 0.01 && abs(abs(dot(normalize(u[1]-u[0]),normalize(pair[1]-pair[0])))-1) < 1e-4 }) { unique.append(pair) }
        return unique.enumerated().map { k,pair in
            let d = normalize(pair[1]-pair[0]), perp = P(-d.y,d.x)
            let sign:Float = perp.x+perp.y >= 0 ? 1 : -1
            let m = (pair[0]+pair[1])/2
            let reach = corners.map { dot($0-m,perp*sign) }.max() ?? 0
            return Dimension(view:view.view,a:pair[0],b:pair[1],offset:sign*(reach+span*(0.08+0.07*Float(k))))
        }
    }
    /// Each slot's overall length (end to end along it) and width.
    static func slotSizeDimensions(_ view:Projection) -> [Dimension] {
        (view.slots ?? []).flatMap { s -> [Dimension] in
            let across = P(-s.axis.y,s.axis.x)
            return [Dimension(view:view.view,a:s.center-s.axis*(s.length/2),b:s.center+s.axis*(s.length/2),offset:s.width/2+4),
                    Dimension(view:view.view,a:s.center-across*(s.width/2)+s.axis*(s.length/2),b:s.center+across*(s.width/2)+s.axis*(s.length/2),offset:-4)]
        }
    }
    static func holePositionDimensions(_ view:Projection) -> [Dimension] {
        let lo = view.low, span = Swift.max(view.size.x,view.size.y)
        func distinct(_ values:[Float],from base:Float) -> [Float] {
            var out = [Float]()
            for v in values.sorted() where abs(v-base) > 0.01 && !out.contains(where:{ abs($0-v) < 0.01 }) { out.append(v) }
            return out
        }
        // Holes on a bolt circle are located by the circle (its centre is
        // dimensioned instead), as in SolidWorks.
        let bolts = view.boltCircles ?? []
        let centres = view.circles.map(\.center).filter { c in !bolts.contains { abs(length(c-$0.center)-$0.radius) < 0.01 } }+bolts.map(\.center)+(view.slots ?? []).map(\.center)
        let xs = distinct(centres.map(\.x),from:lo.x), ys = distinct(centres.map(\.y),from:lo.y)
        let base = span*0.12, step = span*0.07
        return xs.enumerated().map { k,x in Dimension(view:view.view,a:lo,b:P(x,lo.y),offset:-(base+step*Float(k))) }
             + ys.enumerated().map { k,y in Dimension(view:view.view,a:lo,b:P(lo.x,y),offset:base+step*Float(k)) }
    }
}
