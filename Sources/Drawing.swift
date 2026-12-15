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
    var dimensions = [Dimension]()
    var revision = "A"
    var precision = 2
    var holeRows = [HoleSchedule.Row]()
    var showsHoleSchedule = true
    var layouts:[Layout] {
        let size = paper.size
        let width = (size.x-16)/2, height = (size.y-35)/2
        let maxSize = views.reduce(P.zero) { simd_max($0,$1.size) }
        let limit = min((width-36)/max(maxSize.x,0.001),(height-26)/max(maxSize.y,0.001))
        let scales:[Float] = [100,50,25,20,10,5,4,2,1,0.5,0.4,0.25,0.2,0.1,0.05,0.04,0.02,0.01,0.005,0.001]
        let scale = scales.first(where:{ $0 <= limit }) ?? limit
        return views.map { view in
            let column:Float = view.view == .right || view.view == .iso ? 1 : 0
            let row:Float = view.view == .top || view.view == .iso ? 1 : 0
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
            let label = String(format:"%.*f",precision,amount)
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
        let titles = [("PROJECT",name),("PROJECTION","Third angle"),("SCALE",ratio),("UNITS","mm"),("REV",revision),("SHEET","1 / \(1+schedulePages)")]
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
                if concealed && (!hidden || view.view == .iso) { continue }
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
                text(String(format:"Ø%.*f",precision,label.circle.radius*2),elbow+P(sign*12,0),3,blue,bold:true,center:true,backed:true)
            }
            if overall {
                if view.view == .top {
                    dimension(lo,P(hi.x,lo.y),view.size.x,-7)
                    dimension(lo,P(lo.x,hi.y),view.size.y,8)
                } else if view.view == .front {
                    dimension(lo,P(lo.x,hi.y),view.size.y,8)
                }
            }
            for dim in dimensions where dim.view == view.view {
                dimension(layout.sheet(dim.a),layout.sheet(dim.b),length(dim.b-dim.a),dim.offset*layout.scale)
            }
        }
        c.endPDFPage()
        if schedulePages > 0 {
            func number(_ value:Float?) -> String {
                value.map { String(format:"%.*f",precision,$0) } ?? "—"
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
                text("All coordinates in mm · world axes",P(w-74,h-26),2.6,gray)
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
                    let axis = [row.direction.x,row.direction.y,row.direction.z].map { number($0) }.joined(separator:" / ")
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
                text("SHEET \(pageIndex+2) / \(1+schedulePages)",P(w-47,15),2.7,ink,bold:true)
                c.endPDFPage()
            }
        }
        c.closePDF()
        return data as Data
    }
}
