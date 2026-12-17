import Foundation
import CoreText
import CoreGraphics
import simd

/// Sketch text: glyph outlines as closed loops in sketch coordinates
/// (baseline centred on the origin, cap height ≈ `height` mm).
enum SketchText {
    static let fonts = ["Helvetica-Bold","Helvetica","Avenir-Heavy","Courier-Bold","Georgia-Bold"]

    static func loops(_ text:String,height:Float,font name:String = "Helvetica-Bold") -> [Sketch] {
        let clean = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 40, height > 0.5, height <= 1000 else { return [] }
        let font = CTFontCreateWithName(name as CFString,100,nil)
        let scale = height/Float(max(CTFontGetCapHeight(font),1))
        let attributed = NSAttributedString(string:clean,attributes:[NSAttributedString.Key(kCTFontAttributeName as String):font])
        let line = CTLineCreateWithAttributedString(attributed)
        let width = Float(CTLineGetTypographicBounds(line,nil,nil,nil))
        var loops = [[P]]()
        for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating:0,count:count), positions = [CGPoint](repeating:.zero,count:count)
            CTRunGetGlyphs(run,CFRange(location:0,length:count),&glyphs)
            CTRunGetPositions(run,CFRange(location:0,length:count),&positions)
            let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            for k in 0..<count {
                var transform = CGAffineTransform(translationX:positions[k].x,y:positions[k].y)
                guard let path = CTFontCreatePathForGlyph(runFont,glyphs[k],&transform) else { continue }
                var current = [P](), last = P.zero
                func flush() {
                    if current.count >= 3 { loops.append(current) }
                    current = []
                }
                func add(_ q:P) { if current.last.map({ length($0-q) > 0.05 }) ?? true { current.append(q) }; last = q }
                path.applyWithBlock { element in
                    let e = element.pointee, pts = e.points
                    func p(_ i:Int) -> P { P(Float(pts[i].x),Float(pts[i].y)) }
                    switch e.type {
                    case .moveToPoint: flush(); add(p(0))
                    case .addLineToPoint: add(p(0))
                    case .addQuadCurveToPoint:
                        let a = last, c = p(0), b = p(1)
                        for s in 1...6 { let t = Float(s)/6; add(a*(1-t)*(1-t)+c*2*(1-t)*t+b*t*t) }
                    case .addCurveToPoint:
                        let a = last, c1 = p(0), c2 = p(1), b = p(2)
                        for s in 1...8 {
                            let t = Float(s)/8, u = 1-t
                            add(a*u*u*u+c1*3*u*u*t+c2*3*u*t*t+b*t*t*t)
                        }
                    case .closeSubpath: flush()
                    @unknown default: break
                    }
                }
                flush()
            }
        }
        // Centre on the origin, scale to mm, drop duplicate closing points.
        return loops.compactMap { loop in
            var pts = loop.map { P(($0.x-width/2)*scale,$0.y*scale) }
            if let f = pts.first, let l = pts.last, length(f-l) < 0.01 { pts.removeLast() }
            guard pts.count >= 3 else { return nil }
            let sketch = Sketch(pts)
            return sketch.triangles == nil ? nil : sketch
        }
    }
}
