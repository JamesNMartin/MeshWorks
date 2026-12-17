import UIKit
import simd

/// Small shaded isometric previews of parts for the project browser,
/// drawn on the CPU (no Metal context needed) and cached on disk keyed by
/// the file's modification date, so each part is rendered once per edit.
enum Thumbnails {
    private static let queue = DispatchQueue(label:"MeshWorks.thumbnails",qos:.utility)
    private static let memory = NSCache<NSString,UIImage>()
    private static var directory: URL {
        let d = FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("Thumbnails",isDirectory:true)
        try? FileManager.default.createDirectory(at:d,withIntermediateDirectories:true)
        return d
    }
    private static func key(_ url:URL,_ modified:Date) -> String {
        var h = Hasher()
        h.combine(url.standardizedFileURL.path)
        return String(format:"%016llx-%.0f",UInt64(bitPattern:Int64(h.finalize())),modified.timeIntervalSince1970*1000)
    }
    /// Calls back on the main queue with a preview, or nil when the part
    /// has no solid (or can't be read).
    static func image(for url:URL,modified:Date,scale:CGFloat,completion:@escaping(UIImage?)->Void) {
        let k = key(url,modified)
        if let hit = memory.object(forKey:k as NSString) { completion(hit); return }
        queue.async {
            let file = directory.appendingPathComponent(k+".png")
            var image = UIImage(contentsOfFile:file.path).flatMap { $0.cgImage.map { UIImage(cgImage:$0,scale:scale,orientation:.up) } }
            if image == nil,
               let data = try? Data(contentsOf:url),
               let part = try? JSONDecoder().decode([Feature].self,from:data) {
                let faces = part.rebuild()
                image = render(faces,size:CGSize(width:160,height:110),scale:scale)
                if let png = image?.pngData() { try? png.write(to:file,options:.atomic) }
            }
            if let image { memory.setObject(image,forKey:k as NSString) }
            DispatchQueue.main.async { completion(image) }
        }
    }

    static func render(_ faces:[Face],size:CGSize,scale:CGFloat) -> UIImage? {
        guard !faces.isEmpty else { return nil }
        // Isometric from front-right-top (Top = XY, Z up; Front faces -Y).
        let eye = normalize(V(1,-1,1))
        let forward = -eye
        let right = normalize(cross(forward,V(0,0,1)))
        let up = cross(right,forward)
        let light = normalize(V(0.35,-0.55,1))
        var lo = CGPoint(x:CGFloat.infinity,y:.infinity), hi = CGPoint(x:-CGFloat.infinity,y:-CGFloat.infinity)
        var visible:[(depth:Float,points:[CGPoint],shade:CGFloat)] = []
        for f in faces where dot(f.normal,eye) > 1e-4 {
            let pts = f.points.map { CGPoint(x:CGFloat(dot($0,right)),y:CGFloat(-dot($0,up))) }
            for p in pts { lo.x = min(lo.x,p.x); lo.y = min(lo.y,p.y); hi.x = max(hi.x,p.x); hi.y = max(hi.y,p.y) }
            let depth = f.points.reduce(Float(0)) { $0 + dot($1,eye) }/Float(f.points.count)
            visible.append((depth,pts,CGFloat(0.58+0.42*max(0,dot(f.normal,light)))))
        }
        guard !visible.isEmpty, hi.x > lo.x || hi.y > lo.y else { return nil }
        visible.sort { $0.depth < $1.depth }
        let margin: CGFloat = 8
        let fit = min((size.width-2*margin)/max(hi.x-lo.x,1e-3),(size.height-2*margin)/max(hi.y-lo.y,1e-3))
        let offset = CGPoint(x:(size.width-(hi.x-lo.x)*fit)/2-lo.x*fit,y:(size.height-(hi.y-lo.y)*fit)/2-lo.y*fit)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size:size,format:format).image { ctx in
            let c = ctx.cgContext
            c.setLineJoin(.round)
            c.setLineWidth(0.6)
            for v in visible {
                let color = UIColor(red:0.70*v.shade,green:0.75*v.shade,blue:0.83*v.shade+0.05,alpha:1).cgColor
                c.beginPath()
                for (i,p) in v.points.enumerated() {
                    let q = CGPoint(x:p.x*fit+offset.x,y:p.y*fit+offset.y)
                    if i == 0 { c.move(to:q) } else { c.addLine(to:q) }
                }
                c.closePath()
                c.setFillColor(color)
                c.setStrokeColor(color)   // hide seams between triangles
                c.drawPath(using:.fillStroke)
            }
        }
    }
}
