import UIKit

extension Editor {
    func beginLoft(_ draft:Feature? = nil) {
        var base = draft ?? Feature(plane:plane,width:40,height:32,depth:36)
        var end = LoftSection(base)
        end.offset += base.depth
        if end.sketch == nil {
            end.width *= 0.6
            end.height *= 0.6
        }
        base.loft = [end]
        base.endCondition = .blind
        if let direct { direct.convert(base) }
        else { edit(base) }
    }
    func beginSweep(_ draft:Feature? = nil) {
        var base = draft ?? Feature(shape:.circle,plane:plane,width:8,height:8)
        let length = max(35,max(base.width,base.height)*1.6)
        let height = base.depth < 0 ? -length : length
        base.sweepPath = SweepPath(points:[.zero,V(0,0,height),V(length,0,height)])
        base.endCondition = .blind
        if let direct { direct.convert(base) }
        else { edit(base) }
    }
}

extension Feature {
    func railGuides(active:Int) -> [Viewport.Guide] {
        var lines = [Viewport.Guide]()
        func line(_ a:V,_ b:V,_ station:Int) {
            lines.append(.init(a:map(a),b:map(b),group:station,highlighted:active == station))
        }
        func ring(_ points:[V],_ station:Int) {
            for i in points.indices { line(points[i],points[(i+1)%points.count],station) }
        }
        if loft != nil {
            for i in 0..<stationCount {
                let f = profile(at:i)
                ring(f.outline.map { V($0.x,$0.y,f.offset) },i)
            }
        } else if let path = sweepPath {
            if let first = sweepRings()?.first { ring(first,0) }
            let origin = pathOrigin
            for i in 1..<path.points.count {
                let a = origin+path.points[i-1], b = origin+path.points[i]
                let mid = (a+b)/2
                line(a,mid,i)
                line(mid,b,i+1)
            }
            for (i,p) in path.points.enumerated() {
                for axis in [V(1,0,0),V(0,1,0),V(0,0,1)] {
                    line(origin+p-axis,origin+p+axis,i+1)
                }
            }
        }
        return lines
    }
}
