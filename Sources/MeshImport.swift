import Foundation
import simd

/// Faceted geometry import: STL (binary or ASCII) and STEP files whose
/// faces are planar with straight edges (polygon B-reps such as MeshWorks'
/// own STEP export, or a mesh saved as STEP). Curved STEP surfaces need a
/// full CAD kernel and are refused with a clear reason.
enum MeshImport {
    enum Problem: Error, Equatable {
        case empty, notSTEP, curvedSurfaces(String), facesWithHoles, notClosed, tooLarge, malformed(String)
    }

    // MARK: STL
    static func stl(_ data:Data) throws -> [[V]] {
        if data.count >= 84 {
            let count = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:80,as:UInt32.self) }
            if Int(count) > 0, data.count == 84 + Int(count)*50 {
                guard count <= 2_000_000 else { throw Problem.tooLarge }
                var result = [[V]]()
                result.reserveCapacity(Int(count))
                data.withUnsafeBytes { raw in
                    for t in 0..<Int(count) {
                        let base = 84 + t*50 + 12
                        let p = (0..<3).map { k in V(raw.loadUnaligned(fromByteOffset:base+k*12,as:Float.self),
                                                     raw.loadUnaligned(fromByteOffset:base+k*12+4,as:Float.self),
                                                     raw.loadUnaligned(fromByteOffset:base+k*12+8,as:Float.self)) }
                        result.append(p)
                    }
                }
                return try finish(result)
            }
        }
        guard let text = String(data:data,encoding:.utf8) ?? String(data:data,encoding:.ascii) else { throw Problem.empty }
        var result = [[V]](), loop = [V]()
        for line in text.split(whereSeparator:\.isNewline) {
            let parts = line.split(whereSeparator:\.isWhitespace)
            guard let head = parts.first?.lowercased() else { continue }
            if head == "vertex", parts.count >= 4, let x = Float(parts[1]), let y = Float(parts[2]), let z = Float(parts[3]) { loop.append(V(x,y,z)) }
            else if head == "endloop" { if loop.count >= 3 { result.append(loop) }; loop = [] }
        }
        return try finish(result)
    }

    // MARK: STEP
    struct Entity { var type:String; var args:String }
    static func entities(_ text:String) throws -> [Int:Entity] {
        guard text.contains("ISO-10303-21") else { throw Problem.notSTEP }
        guard let start = text.range(of:"DATA;") else { throw Problem.malformed("no DATA section") }
        let body = text[start.upperBound...]
        var map = [Int:Entity]()
        for raw in body.split(separator:";") {
            let s = raw.trimmingCharacters(in:.whitespacesAndNewlines)
            guard s.hasPrefix("#"), let eq = s.firstIndex(of:"="), let id = Int(s[s.index(after:s.startIndex)..<eq].trimmingCharacters(in:.whitespaces)) else { continue }
            let rhs = s[s.index(after:eq)...].trimmingCharacters(in:.whitespaces)
            if rhs.hasPrefix("(") { map[id] = Entity(type:"COMPLEX",args:rhs); continue }
            guard let open = rhs.firstIndex(of:"(") else { continue }
            map[id] = Entity(type:String(rhs[..<open]).trimmingCharacters(in:.whitespaces).uppercased(),args:String(rhs[open...]))
        }
        return map
    }
    static func refs(_ s:String) -> [Int] {
        var out = [Int](), i = s.startIndex
        while let h = s[i...].firstIndex(of:"#") {
            var j = s.index(after:h)
            while j < s.endIndex, s[j].isNumber { j = s.index(after:j) }
            if let n = Int(s[s.index(after:h)..<j]) { out.append(n) }
            i = j
        }
        return out
    }
    static func numbers(_ s:String) -> [Float] {
        s.split(whereSeparator:{ !"0123456789.-+Ee".contains($0) }).compactMap { Float($0) }
    }
    /// Millimetres per file length unit.
    static func unitScale(_ map:[Int:Entity]) -> Float {
        for e in map.values where e.args.contains("LENGTH_UNIT") || e.type == "COMPLEX" && e.args.contains("LENGTH_UNIT") {
            let a = e.args.uppercased()
            if a.contains("'INCH'") { return 25.4 }
            if a.contains("SI_UNIT(.MILLI.,.METRE.)") { return 1 }
            if a.contains("SI_UNIT(.CENTI.,.METRE.)") { return 10 }
            if a.contains("SI_UNIT($,.METRE.)") { return 1000 }
        }
        return 1
    }
    /// `open`: return the faces as triangles even when they don't close
    /// up (an imported surface body).
    static func step(_ text:String,open:Bool = false) throws -> [[V]] {
        let map = try entities(text)
        let scale = unitScale(map)
        func flag(_ e:Entity) -> Bool { !e.args.replacingOccurrences(of:" ",with:"").hasSuffix(".F.)") }
        func point(_ id:Int) throws -> V {
            guard let e = map[id] else { throw Problem.malformed("missing #\(id)") }
            if e.type == "VERTEX_POINT", let p = refs(e.args).first { return try point(p) }
            guard e.type == "CARTESIAN_POINT" else { throw Problem.malformed("#\(id) is \(e.type)") }
            let n = numbers(e.args.replacingOccurrences(of:"''",with:""))
            guard n.count >= 3 else { throw Problem.malformed("point #\(id)") }
            return V(n[n.count-3],n[n.count-2],n[n.count-1])*scale
        }
        func direction(_ id:Int) throws -> V {
            guard let e = map[id], e.type == "DIRECTION" else { throw Problem.malformed("direction #\(id)") }
            let n = numbers(e.args.replacingOccurrences(of:"''",with:""))
            guard n.count >= 3, length(V(n[n.count-3],n[n.count-2],n[n.count-1])) > 1e-9 else { throw Problem.malformed("direction #\(id)") }
            return normalize(V(n[n.count-3],n[n.count-2],n[n.count-1]))
        }
        /// AXIS2_PLACEMENT_3D → origin, z axis, x axis, y axis.
        func placement(_ id:Int) throws -> (o:V,z:V,x:V,y:V) {
            guard let e = map[id], e.type == "AXIS2_PLACEMENT_3D" else { throw Problem.malformed("placement #\(id)") }
            let r = refs(e.args)
            guard !r.isEmpty else { throw Problem.malformed("placement #\(id)") }
            let o = try point(r[0])
            let z = r.count > 1 ? try direction(r[1]) : V(0,0,1)
            var x = r.count > 2 ? try direction(r[2]) : (abs(z.x) < 0.9 ? V(1,0,0) : V(0,1,0))
            x = x-z*dot(x,z)
            guard length(x) > 1e-6 else { throw Problem.malformed("placement #\(id)") }
            x = normalize(x)
            return (o,z,x,cross(z,x))
        }
        func radius(_ e:Entity) throws -> Float {
            guard let r = numbers(e.args.replacingOccurrences(of:"''",with:"")).last, r > 0 else { throw Problem.malformed("radius") }
            return r*scale
        }
        /// NURBS curve or surface from a simple or complex STEP entity.
        func nurbs(_ id:Int) throws -> NURBS {
            guard let e = map[id] else { throw Problem.malformed("spline #\(id)") }
            let parsed = StepArg.parse(e.args).items
            var parts = [String:[StepArg]]()
            if e.type == "COMPLEX" { for p in parsed { if case .typed(let n,let a) = p { parts[n] = a } } }
            else if e.type.hasSuffix("SURFACE_WITH_KNOTS") {
                guard parsed.count >= 12 else { throw Problem.malformed("spline #\(id)") }
                parts["B_SPLINE_SURFACE"] = Array(parsed[1...7]); parts["B_SPLINE_SURFACE_WITH_KNOTS"] = Array(parsed[8...])
            } else if e.type.hasSuffix("CURVE_WITH_KNOTS") {
                guard parsed.count >= 8 else { throw Problem.malformed("spline #\(id)") }
                parts["B_SPLINE_CURVE"] = Array(parsed[1...5]); parts["B_SPLINE_CURVE_WITH_KNOTS"] = Array(parsed[6...])
            }
            func pts(_ list:[StepArg]) throws -> [V] { try list.map { guard let r = $0.refValue else { throw Problem.malformed("control point") }; return try point(r) } }
            if let b = parts["B_SPLINE_SURFACE"], let k = parts["B_SPLINE_SURFACE_WITH_KNOTS"], b.count >= 3, k.count >= 4,
               let du = b[0].numberValue, let dv = b[1].numberValue, let ku = NURBS.expand(k[0].items,k[2].items), let kv = NURBS.expand(k[1].items,k[3].items) {
                let grid = try b[2].items.map { try pts($0.items) }
                guard let cols = grid.first?.count, cols > 0, grid.allSatisfy({ $0.count == cols }), grid.count*cols <= 40000 else { throw Problem.malformed("spline grid") }
                var w = grid.map { $0.map { _ in Float(1) } }
                if let r = parts["RATIONAL_B_SPLINE_SURFACE"]?.first?.items { w = r.map { $0.items.map { Float($0.numberValue ?? 1) } } }
                guard ku.count == grid.count+Int(du)+1, kv.count == cols+Int(dv)+1, w.count == grid.count, w.allSatisfy({ $0.count == cols }) else { throw Problem.malformed("spline knots") }
                return NURBS(degreeU:Int(du),degreeV:Int(dv),knotsU:ku,knotsV:kv,points:grid,weights:w)
            }
            if let b = parts["B_SPLINE_CURVE"], let k = parts["B_SPLINE_CURVE_WITH_KNOTS"], b.count >= 2, k.count >= 2,
               let d = b[0].numberValue, let ku = NURBS.expand(k[0].items,k[1].items) {
                let cps = try pts(b[1].items)
                var w = cps.map { _ in Float(1) }
                if let r = parts["RATIONAL_B_SPLINE_CURVE"]?.first?.items { w = r.map { Float($0.numberValue ?? 1) } }
                guard cps.count >= 2, cps.count <= 5000, ku.count == cps.count+Int(d)+1, w.count == cps.count else { throw Problem.malformed("spline curve") }
                return NURBS(degreeU:Int(d),degreeV:0,knotsU:ku,knotsV:[0,1],points:cps.map { [$0] },weights:w.map { [$0] })
            }
            throw Problem.curvedSurfaces(e.type)
        }
        /// A profile curve as a function over its parameter range. Lines
        /// take their range from the face boundary.
        func curveFunction(_ id:Int,boundary:[V]) throws -> (ClosedRange<Float>,(Float)->V) {
            guard let c = map[id] else { throw Problem.malformed("curve #\(id)") }
            switch c.type {
            case "LINE":
                let r = refs(c.args)
                guard r.count >= 2, let vec = map[r[1]], let d = refs(vec.args).first else { throw Problem.malformed("line") }
                let o = try point(r[0]), dir = try direction(d)
                let ts = boundary.map { dot($0-o,dir) }
                let span = max((ts.max() ?? 1)-(ts.min() ?? 0),1)
                return (((ts.min() ?? 0)-span*0.05)...((ts.max() ?? 1)+span*0.05),{ o+dir*$0 })
            case "CIRCLE","ELLIPSE":
                guard let pl = refs(c.args).first else { throw Problem.malformed("circle") }
                let frame = try placement(pl)
                let axes = numbers(c.args.replacingOccurrences(of:"''",with:"")).suffix(c.type == "ELLIPSE" ? 2 : 1).map { $0*scale }
                let ra = axes.first ?? 1, rb = axes.last ?? 1
                return (0...(2*Float.pi),{ frame.o+frame.x*(cos($0)*ra)+frame.y*(sin($0)*rb) })
            default:
                let spline = try nurbs(id)
                return (spline.rangeU,{ spline.point($0) })
            }
        }
        func swept(_ id:Int,boundary:[V]) throws -> SweptSurface {
            guard let e = map[id] else { throw Problem.malformed("surface #\(id)") }
            let r = refs(e.args)
            guard r.count >= 2 else { throw Problem.malformed("swept surface #\(id)") }
            if e.type == "SURFACE_OF_LINEAR_EXTRUSION" {
                guard let vec = map[r[1]], let d = refs(vec.args).first else { throw Problem.malformed("extrusion") }
                let dir = try direction(d)
                // Project boundary onto the extrusion direction, then the curve.
                let (range,c) = try curveFunction(r[0],boundary:boundary.map { $0-dir*dot($0,dir) })
                let samples = (0...32).map { dot(c(range.lowerBound+(range.upperBound-range.lowerBound)*Float($0)/32),dir) }
                let ts = boundary.map { dot($0,dir) }
                let lo = (ts.min() ?? 0)-(samples.max() ?? 0), hi = (ts.max() ?? 1)-(samples.min() ?? 0)
                let pad = max(hi-lo,1)*0.05
                return SweptSurface(rangeU:range,rangeV:(lo-pad)...(hi+pad)) { c($0)+dir*$1 }
            }
            guard let axis = map[r[1]], axis.type == "AXIS1_PLACEMENT" else { throw Problem.malformed("revolution axis") }
            let ar = refs(axis.args)
            guard !ar.isEmpty else { throw Problem.malformed("revolution axis") }
            let o = try point(ar[0]), z = ar.count > 1 ? try direction(ar[1]) : V(0,0,1)
            // Lines in a revolved profile: bound them by the boundary's
            // distance along the line, after rotating it into the profile.
            let (range,c) = try curveFunction(r[0],boundary:boundary)
            func rotate(_ p:V,_ a:Float) -> V {
                let q = p-o, along = z*dot(q,z), perp = q-along
                return o+along+perp*cos(a)+cross(z,perp)*sin(a)
            }
            return SweptSurface(rangeU:range,rangeV:0...(2*Float.pi)) { rotate(c($0),$1) }
        }
        /// Spline, swept or offset surface as a (u,v) function.
        func uvSurface(_ id:Int,boundary:[V],depth:Int = 0) throws -> UVSurface {
            guard depth < 4, let e = map[id] else { throw Problem.malformed("surface #\(id)") }
            switch e.type {
            case "SURFACE_OF_LINEAR_EXTRUSION","SURFACE_OF_REVOLUTION": return try swept(id,boundary:boundary)
            case "OFFSET_SURFACE":
                guard let base = refs(e.args).first, let d = numbers(e.args.replacingOccurrences(of:"''",with:"").replacingOccurrences(of:"#\(base)",with:"")).first else { throw Problem.malformed("offset surface") }
                let distance = d*scale
                // Boundary lies on the offset; the base is ~distance away.
                let inner = try uvSurface(base,boundary:boundary,depth:depth+1)
                let range: (ClosedRange<Float>,ClosedRange<Float>)
                if let n = inner as? NURBS { range = (n.rangeU,n.rangeV) }
                else if let w = inner as? SweptSurface { range = (w.rangeU,w.rangeV) }
                else { throw Problem.curvedSurfaces("offset of this surface") }
                return SweptSurface(rangeU:range.0,rangeV:range.1) { u,v in
                    let n = inner.normal(u,v)
                    return inner.point(u,v)+(length(n) > 1e-12 ? normalize(n)*distance : .zero)
                }
            case "B_SPLINE_SURFACE_WITH_KNOTS","COMPLEX": return try nurbs(id)
            default: throw Problem.curvedSurfaces("offset of \(e.type)")
            }
        }
        // Each edge is sampled once (start → end) so neighbouring faces share points.
        var edgeCache = [Int:[V]]()
        func edge(_ id:Int) throws -> [V] {
            if let cached = edgeCache[id] { return cached }
            guard let c = map[id], c.type == "EDGE_CURVE" else { throw Problem.malformed("edge curve #\(id)") }
            let r = refs(c.args)
            guard r.count >= 3 else { throw Problem.malformed("edge curve #\(id)") }
            let a = try point(r[0]), b = try point(r[1])
            var pts = [a,b]
            var curveID = r[2]
            // Surface and seam curves wrap the 3D curve.
            while let c = map[curveID], c.type == "SURFACE_CURVE" || c.type == "SEAM_CURVE", let inner = refs(c.args).first { curveID = inner }
            let closedEdge = length(a-b) < 1e-6
            if let curve = map[curveID], curve.type == "B_SPLINE_CURVE_WITH_KNOTS" || curve.type == "COMPLEX" && curve.args.contains("B_SPLINE_CURVE") {
                let spline = try nurbs(curveID)
                var t0 = spline.project(a,seedU:64).0, t1 = spline.project(b,seedU:64).0
                if closedEdge { t0 = spline.rangeU.lowerBound; t1 = spline.rangeU.upperBound; if !flag(c) { swap(&t0,&t1) } }
                let n = min(200,max(8,4*spline.points.count))
                pts = [a]
                for k in 1..<n { pts.append(spline.point(t0+(t1-t0)*Float(k)/Float(n))) }
                pts.append(b)
            } else if let curve = map[curveID], curve.type != "LINE", curve.type != "POLYLINE" {
                guard curve.type == "CIRCLE" || curve.type == "ELLIPSE", let pl = refs(curve.args).first else { throw Problem.curvedSurfaces(curve.type) }
                let frame = try placement(pl)
                let axes = numbers(curve.args.replacingOccurrences(of:"''",with:"")).suffix(curve.type == "ELLIPSE" ? 2 : 1).map { $0*scale }
                guard axes.allSatisfy({ $0 > 0 }) else { throw Problem.malformed("curve radius") }
                let ra = axes.first!, rb = axes.last!, rad = max(ra,rb)
                func angle(_ p:V) -> Float { atan2(dot(p-frame.o,frame.y)/rb,dot(p-frame.o,frame.x)/ra) }
                let t0 = angle(a), t1 = angle(b)
                var sweep = t1-t0
                if flag(c) { while sweep <= 1e-6 { sweep += 2*Float.pi } } else { while sweep >= -1e-6 { sweep -= 2*Float.pi } }
                if closedEdge || length(a-b) < 1e-6*max(1,rad) { sweep = flag(c) ? 2*Float.pi : -2*Float.pi }
                let n = max(2,Int((abs(sweep)/(Float.pi/18)).rounded(.up)))
                pts = [a]
                for k in 1..<n {
                    let t = t0+sweep*Float(k)/Float(n)
                    pts.append(frame.o+frame.x*(cos(t)*ra)+frame.y*(sin(t)*rb))
                }
                pts.append(b)
            }
            edgeCache[id] = pts
            return pts
        }
        func loop(_ id:Int) throws -> [V] {
            guard let e = map[id] else { throw Problem.malformed("missing loop #\(id)") }
            switch e.type {
            case "POLY_LOOP":
                return try refs(e.args).map(point)
            case "EDGE_LOOP":
                var pts = [V]()
                for oe in refs(e.args) {
                    guard let o = map[oe], o.type == "ORIENTED_EDGE", let ec = refs(o.args).last else { throw Problem.malformed("edge #\(oe)") }
                    var run = try edge(ec)
                    if !flag(o) { run.reverse() }
                    pts += run.dropLast()
                }
                return pts
            default: throw Problem.malformed("loop type \(e.type)")
            }
        }
        var polys = [[V]]()
        for (_,e) in map.sorted(by:{ $0.key < $1.key }) where e.type == "ADVANCED_FACE" || e.type == "FACE_SURFACE" || e.type == "FACE" {
            let r = refs(e.args)
            let inner = e.args.dropFirst().split(separator:")",maxSplits:1).first.map(String.init) ?? ""
            let bounds = refs(inner)
            if e.type != "FACE", let surface = r.last.flatMap({ map[$0] }), !["PLANE","CYLINDRICAL_SURFACE","CONICAL_SURFACE","SPHERICAL_SURFACE","TOROIDAL_SURFACE","B_SPLINE_SURFACE_WITH_KNOTS","COMPLEX","SURFACE_OF_LINEAR_EXTRUSION","SURFACE_OF_REVOLUTION","OFFSET_SURFACE"].contains(surface.type) { throw Problem.curvedSurfaces(surface.type) }
            guard !bounds.isEmpty else { throw Problem.malformed("face without bounds") }
            var loops = [(pts:[V],outer:Bool)]()
            for id in bounds {
                guard let b = map[id], b.type == "FACE_OUTER_BOUND" || b.type == "FACE_BOUND", let l = refs(b.args).first else { throw Problem.malformed("bound") }
                var pts = try loop(l)
                if !flag(b) { pts.reverse() }
                guard pts.count <= 5000 else { throw Problem.tooLarge }
                loops.append((pts,b.type == "FACE_OUTER_BOUND"))
            }
            let sense = e.type == "FACE" ? true : flag(e)
            let surface = e.type == "FACE" ? nil : r.last.flatMap { map[$0] }
            if let surface, let sid = r.last, surface.type == "B_SPLINE_SURFACE_WITH_KNOTS" || surface.type == "COMPLEX" {
                guard surface.type != "COMPLEX" || surface.args.contains("B_SPLINE_SURFACE") else { throw Problem.curvedSurfaces("complex surface") }
                polys += try splineFace(loops.map(\.pts),surface:nurbs(sid),outward:sense)
                continue
            }
            if let surface, let sid = r.last, ["SURFACE_OF_LINEAR_EXTRUSION","SURFACE_OF_REVOLUTION","OFFSET_SURFACE"].contains(surface.type) {
                polys += try splineFace(loops.map(\.pts),surface:uvSurface(sid,boundary:loops.flatMap(\.pts)),outward:sense)
                continue
            }
            if let surface, surface.type != "PLANE" {
                guard let pl = refs(surface.args).first else { throw Problem.malformed("surface") }
                let n = numbers(surface.args.replacingOccurrences(of:"''",with:"")).map { $0 }
                let kind: Revolved
                switch surface.type {
                case "CYLINDRICAL_SURFACE": kind = .cylinder
                case "CONICAL_SURFACE":
                    guard n.count >= 2 else { throw Problem.malformed("cone") }
                    // Semi-angle may be in degrees or radians.
                    var a = n[n.count-1]; if a > 1.6 { a *= Float.pi/180 }
                    kind = .cone(radius:n[n.count-2]*scale,semi:a)
                case "SPHERICAL_SURFACE": kind = .sphere(radius:try radius(surface))
                default:
                    guard n.count >= 2 else { throw Problem.malformed("torus") }
                    kind = .torus(major:n[n.count-2]*scale,minor:n[n.count-1]*scale)
                }
                polys += try revolvedFace(loops.map(\.pts),frame:placement(pl),kind:kind,outward:sense)
                continue
            }
            if let surface, surface.type != "PLANE" { throw Problem.curvedSurfaces(surface.type) }
            if loops.count == 1 && surface == nil { polys.append(loops[0].pts); continue }
            // Planar face, possibly with holes: triangulate in the plane.
            var normal = V.zero
            if let surface, let pl = refs(surface.args).first { normal = try placement(pl).z * (sense ? 1 : -1) }
            else { for i in loops[0].pts.indices { normal += cross(loops[0].pts[i],loops[0].pts[(i+1)%loops[0].pts.count]) } }
            guard length(normal) > 1e-9 else { continue }
            polys += try planarFace(loops,normal:normalize(normal))
        }
        guard !polys.isEmpty else {
            if map.values.contains(where:{ ["CYLINDRICAL_SURFACE","B_SPLINE_SURFACE_WITH_KNOTS","TOROIDAL_SURFACE","SPHERICAL_SURFACE","CONICAL_SURFACE"].contains($0.type) }) { throw Problem.curvedSurfaces("curved") }
            throw Problem.empty
        }
        return open ? try triangles(polys) : try finish(polys)
    }

    /// Ear clipping for a simple (or keyhole-bridged) 2D polygon in CCW
    /// order; returns index triples.
    static func earClip(_ p:[P]) -> [[Int]]? {
        var idx = Array(p.indices), out = [[Int]]()
        func cross2(_ a:P,_ b:P,_ c:P) -> Float { (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x) }
        var guardCount = 0
        while idx.count > 3 {
            guardCount += 1
            if guardCount > 4*p.count*p.count+100 { return nil }
            var clipped = false
            for k in idx.indices {
                let i0 = idx[(k+idx.count-1)%idx.count], i1 = idx[k], i2 = idx[(k+1)%idx.count]
                let a = p[i0], b = p[i1], c = p[i2]
                let area = cross2(a,b,c)
                if area <= 1e-12 { continue }
                var blocked = false
                for j in idx where j != i0 && j != i1 && j != i2 {
                    let q = p[j]
                    if length(q-a) < 1e-7 || length(q-b) < 1e-7 || length(q-c) < 1e-7 { continue }
                    if cross2(a,b,q) >= 0 && cross2(b,c,q) >= 0 && cross2(c,a,q) >= 0 { blocked = true; break }
                }
                if blocked { continue }
                out.append([i0,i1,i2]); idx.remove(at:k); clipped = true; break
            }
            if !clipped {
                // Degenerate leftovers (collinear runs): drop the flattest vertex.
                guard let k = idx.indices.min(by:{ abs(cross2(p[idx[($0+idx.count-1)%idx.count]],p[idx[$0]],p[idx[($0+1)%idx.count]])) < abs(cross2(p[idx[($1+idx.count-1)%idx.count]],p[idx[$1]],p[idx[($1+1)%idx.count]])) }) else { return nil }
                let i0 = idx[(k+idx.count-1)%idx.count], i1 = idx[k], i2 = idx[(k+1)%idx.count]
                let span = max(length(p[i2]-p[i0]),1e-9)
                if abs(cross2(p[i0],p[i1],p[i2]))/span > 1e-3*span+1e-6 { return nil }
                // Keep the vertex (it is shared with a neighbour): emit a sliver.
                out.append([i0,i1,i2])
                idx.remove(at:k)
            }
        }
        if idx.count == 3, cross2(p[idx[0]],p[idx[1]],p[idx[2]]) > 1e-12 { out.append(idx) }
        return out
    }
    static func signedArea(_ p:[P]) -> Float {
        var a:Float = 0
        for i in p.indices { let q = p[(i+1)%p.count]; a += p[i].x*q.y-q.x*p[i].y }
        return a/2
    }
    /// Join holes to the outer loop with zero-width bridges (keyholes).
    static func bridge(outer:[P],holes:[[P]]) -> [P] {
        var poly = outer
        func intersects(_ a:P,_ b:P,_ c:P,_ d:P) -> Bool {
            func o(_ p:P,_ q:P,_ r:P) -> Float { (q.x-p.x)*(r.y-p.y)-(q.y-p.y)*(r.x-p.x) }
            return o(a,b,c)*o(a,b,d) < -1e-12 && o(c,d,a)*o(c,d,b) < -1e-12
        }
        for hole in holes.sorted(by:{ ($0.map(\.x).max() ?? 0) > ($1.map(\.x).max() ?? 0) }) {
            guard let m = hole.indices.max(by:{ hole[$0].x < hole[$1].x }) else { continue }
            let mp = hole[m]
            var best:Int?, bestD = Float.infinity
            for (i,v) in poly.enumerated() {
                let d = length(v-mp)
                guard d < bestD else { continue }
                var clear = true
                for k in poly.indices where !intersects(mp,v,poly[k],poly[(k+1)%poly.count]) == false { clear = false; break }
                if clear { for k in hole.indices where intersects(mp,v,hole[k],hole[(k+1)%hole.count]) { clear = false; break } }
                if clear { best = i; bestD = d }
            }
            guard let i = best else { continue }
            let ring = Array(hole[m...])+Array(hole[...m])
            poly = Array(poly[...i])+ring+Array(poly[i...])
        }
        return poly
    }
    static func planarFace(_ loops:[(pts:[V],outer:Bool)],normal n:V) throws -> [[V]] {
        let u = normalize(abs(n.x) < 0.9 ? cross(n,V(1,0,0)) : cross(n,V(0,1,0))), w = cross(n,u)
        var flat = loops.map { l in l.pts.map { P(dot($0,u),dot($0,w)) } }
        var outerIndex = loops.firstIndex(where:\.outer) ?? 0
        if !loops.contains(where:\.outer) { outerIndex = flat.indices.max { abs(signedArea(flat[$0])) < abs(signedArea(flat[$1])) } ?? 0 }
        var points3 = loops.map(\.pts)
        // Outer CCW, holes CW (seen from the normal).
        for k in flat.indices {
            let ccw = signedArea(flat[k]) > 0
            if ccw != (k == outerIndex) { flat[k].reverse(); points3[k].reverse() }
        }
        var lookup = [SIMD2<Int64>:V]()
        func key(_ p:P) -> SIMD2<Int64> { SIMD2(Int64((p.x*1e5).rounded()),Int64((p.y*1e5).rounded())) }
        for k in flat.indices { for (p,v) in zip(flat[k],points3[k]) { lookup[key(p)] = v } }
        let holes = flat.indices.filter { $0 != outerIndex }.map { flat[$0] }
        let poly = holes.isEmpty ? flat[outerIndex] : bridge(outer:flat[outerIndex],holes:holes)
        guard let tris = earClip(poly) else { throw Problem.facesWithHoles }
        return tris.map { t in t.map { lookup[key(poly[$0])] ?? V.zero } }
    }
    /// Spline face: boundary points projected to (u,v), ear-clipped (holes
    /// bridged), interior edges bisected until short, then oriented by the
    /// surface normal × face sense.
    static func splineFace(_ loops:[[V]],surface:UVSurface,outward:Bool) throws -> [[V]] {
        var uv = loops.map { $0.map { p -> P in let (u,v) = surface.project(p,seedU:24,seedV:24); return P(u,v) } }
        var pts3 = loops
        guard let outer = uv.indices.max(by:{ abs(signedArea(uv[$0])) < abs(signedArea(uv[$1])) }) else { throw Problem.empty }
        for k in uv.indices where (signedArea(uv[k]) > 0) != (k == outer) { uv[k].reverse(); pts3[k].reverse() }
        var lookup = [SIMD2<Int64>:V]()
        func key(_ p:P) -> SIMD2<Int64> { SIMD2(Int64((p.x*1e6).rounded()),Int64((p.y*1e6).rounded())) }
        for k in uv.indices { for (p,v) in zip(uv[k],pts3[k]) { lookup[key(p)] = v } }
        let holes = uv.indices.filter { $0 != outer }.map { uv[$0] }
        let poly = holes.isEmpty ? uv[outer] : bridge(outer:uv[outer],holes:holes)
        guard let clipped = earClip(poly) else { throw Problem.curvedSurfaces("spline face outline") }
        var verts = poly.map { (uv:$0,pos:lookup[key($0)] ?? surface.point($0.x,$0.y)) }
        var tris = clipped
        struct Pair: Hashable { let a:Int, b:Int; init(_ x:Int,_ y:Int) { a = min(x,y); b = max(x,y) } }
        var boundary = Set<Int>()   // indices on the outline never move
        for k in poly.indices { boundary.insert(k) }
        var outline = Set<Pair>()
        for k in poly.indices { outline.insert(Pair(k,(k+1)%poly.count)) }
        let size = verts.map(\.pos).reduce((V(repeating:.infinity),V(repeating:-.infinity))) { (simd_min($0.0,$1),simd_max($0.1,$1)) }
        let target = max(length(size.1-size.0)/12,0.2)
        for _ in 0..<5 {
            var mids = [Pair:Int]()
            for t in tris {
                for e in 0..<3 {
                    let pr = Pair(t[e],t[(e+1)%3])
                    guard !outline.contains(pr), mids[pr] == nil, length(verts[pr.a].pos-verts[pr.b].pos) > target else { continue }
                    let m = (verts[pr.a].uv+verts[pr.b].uv)/2
                    verts.append((m,surface.point(m.x,m.y)))
                    mids[pr] = verts.count-1
                }
            }
            if mids.isEmpty { break }
            var next = [[Int]]()
            for t in tris {
                let m = (0..<3).map { mids[Pair(t[$0],t[($0+1)%3])] }   // m[0] on t0–t1, m[1] on t1–t2, m[2] on t2–t0
                switch m.compactMap({ $0 }).count {
                case 0: next.append(t)
                case 3: next += [[t[0],m[0]!,m[2]!],[m[0]!,t[1],m[1]!],[m[2]!,m[1]!,t[2]],[m[0]!,m[1]!,m[2]!]]
                case 1:
                    let e = m.firstIndex { $0 != nil }!
                    let a = t[e], b = t[(e+1)%3], c = t[(e+2)%3], x = m[e]!
                    next += [[a,x,c],[x,b,c]]
                default:
                    let free = m.firstIndex { $0 == nil }!     // edge (c,a) unsplit after rotation
                    let r = (free+1)%3
                    let a = t[r], b = t[(r+1)%3], c = t[(r+2)%3]
                    let mab = m[r]!, mbc = m[(r+1)%3]!
                    next += [[mab,b,mbc],[a,mab,mbc],[a,mbc,c]]
                }
            }
            tris = next
            if tris.count > 50000 { break }
        }
        // Every triangle keeps the outline's (u,v) winding, so one
        // area-weighted vote decides the flip for the whole face (slivers
        // would vote at random).
        var vote:Float = 0
        for t in tris {
            let p = t.map { verts[$0].pos }
            let c = (verts[t[0]].uv+verts[t[1]].uv+verts[t[2]].uv)/3
            vote += dot(cross(p[1]-p[0],p[2]-p[0]),normalize(surface.normal(c.x,c.y)))
        }
        let flip = (vote > 0) != outward
        return tris.map { t in
            let p = t.map { verts[$0].pos }
            return flip ? [p[0],p[2],p[1]] : p
        }
    }
    enum Revolved { case cylinder, cone(radius:Float,semi:Float), sphere(radius:Float), torus(major:Float,minor:Float) }
    /// Faces of revolution: unwrap to (angle about the axis, height or
    /// section angle), triangulate, then map back to the shared boundary
    /// points. Two full-turn loops become a strip; one full-turn loop is
    /// fanned to the pole or apex.
    static func revolvedFace(_ loops:[[V]],frame f:(o:V,z:V,x:V,y:V),kind:Revolved,outward:Bool) throws -> [[V]] {
        func theta(_ p:V) -> Float { atan2(dot(p-f.o,f.y),dot(p-f.o,f.x)) }
        func height(_ p:V) -> Float { dot(p-f.o,f.z) }
        func radial(_ p:V) -> Float { length((p-f.o)-f.z*height(p)) }
        func second(_ p:V) -> Float {
            switch kind {
            case .cylinder, .cone: return height(p)
            case .sphere(let r): return atan2(height(p),radial(p))*r
            case .torus(let big,let r): return atan2(height(p),radial(p)-big)*r
            }
        }
        func normal(_ p:V) -> V {
            let axial = f.o+f.z*height(p)
            switch kind {
            case .cylinder: return p-axial
            case .cone(_,let semi):
                let out = normalize(p-axial)
                return out*cos(semi)-f.z*sin(semi)
            case .sphere: return p-f.o
            case .torus(let big,_):
                let out = p-axial
                return length(out) > 1e-9 ? p-(axial*0+f.o+normalize(out)*big) : out
            }
        }
        // Sphere/torus: section angle and the surface point at (θ, φ).
        let big: Float? = { switch kind { case .sphere: return 0; case .torus(let b,_): return b; default: return nil } }()
        let small: Float = { switch kind { case .sphere(let r): return r; case .torus(_,let r): return r; default: return 0 } }()
        func phi(_ p:V) -> Float { atan2(height(p),radial(p)-(big ?? 0)) }
        func at(_ t:Float,_ a:Float) -> V {
            let dir = f.x*cos(t)+f.y*sin(t)
            return f.o+dir*((big ?? 0)+small*cos(a))+f.z*(small*sin(a))
        }
        /// Rings between a latitude circle (points `ring`) and section angle `to`.
        func bands(_ ring:[V],to target:Float) -> [[V]] {
            guard big != nil, let first = ring.first else { return [] }
            let from = phi(first)
            var d = target-from
            while d > Float.pi { d -= 2*Float.pi }; while d < -Float.pi { d += 2*Float.pi }
            let steps = max(1,Int((abs(d)/(Float.pi/18)).rounded(.up)))
            return (1..<steps).map { k in ring.map { at(theta($0),from+d*Float(k)/Float(steps)) } }
        }
        func quads(_ a:[V],_ b:[V]) -> [[V]] {
            a.indices.flatMap { i -> [[V]] in
                let j = (i+1)%a.count
                return [[a[i],a[j],b[j]],[a[i],b[j],b[i]]]
            }
        }
        func unwrap(_ l:[V]) -> [Float] {
            var out = [Float](), prev:Float?
            for p in l {
                var t = theta(p)
                if let prev { while t-prev > Float.pi { t -= 2*Float.pi }; while t-prev < -Float.pi { t += 2*Float.pi } }
                out.append(t); prev = t
            }
            return out
        }
        /// A loop that covers a full turn without winding (up the seam, round,
        /// back down the seam) as the two rings either side of the seam.
        func seamSplit(_ l:[V]) -> [[V]]? {
            let ts = unwrap(l+[l[0]])
            guard l.count >= 6, abs(ts.last!-ts.first!) < 0.1 else { return nil }
            let t = Array(ts.dropLast())
            guard let lo = t.min(), let hi = t.max(), hi-lo > 2*Float.pi-0.05 else { return nil }
            let seam = t.map { abs($0-lo) < 1e-3 || abs($0-hi) < 1e-3 }
            // Start just after a seam run, then collect the runs between.
            guard let s0 = seam.indices.first(where:{ seam[$0] && !seam[($0+1)%seam.count] }) else { return nil }
            var rings = [[V]](), current = [V]()
            for k in 1...l.count {
                let i = (s0+k)%l.count
                if seam[i] {
                    if !current.isEmpty { current.append(l[i]); rings.append(current); current = [] }
                } else {
                    if current.isEmpty { current.append(l[(i+l.count-1)%l.count]) }
                    current.append(l[i])
                }
            }
            guard rings.count == 2 else { return nil }
            // One sample per angle: the seam's point appears at both ends.
            return rings.map { r in
                var out = [V]()
                for p in r where !out.contains(where:{ length($0-p) < 1e-5 }) { out.append(p) }
                return out
            }
        }
        let scaleU = max(loops.flatMap { $0.map(radial) }.max() ?? 1,1e-3)
        var tris = [[V]]()
        func fullTurn(_ l:[V]) -> Float {
            let ts = unwrap(l+[l[0]])
            return ts.last!-ts.first!
        }
        if loops.count == 1, abs(abs(fullTurn(loops[0]))-2*Float.pi) < 0.1 {
            // A dome or a cone point: fan to the pole/apex on the side the
            // boundary circles around (counter-clockwise about the surface normal).
            let l = loops[0], up = fullTurn(l) > 0
            let pole: V
            switch kind {
            case .sphere(let r): pole = f.o+f.z*(up ? r : -r)
            case .cone(let r,let semi):
                guard abs(tan(semi)) > 1e-4 else { throw Problem.curvedSurfaces("cone") }
                pole = f.o-f.z*(r/tan(semi))
            default: throw Problem.facesWithHoles
            }
            var last = l
            if big != nil {
                for ring in bands(l,to:up ? Float.pi/2 : -Float.pi/2) { tris += quads(last,ring); last = ring }
            }
            for k in last.indices { tris.append([last[k],last[(k+1)%last.count],pole]) }
        } else if loops.count == 1, let rings = seamSplit(loops[0]) {
            // A band cut open along a seam: its two circles.
            return try revolvedFace(rings,frame:f,kind:kind,outward:outward)
        } else if loops.count == 1 {
            let l = loops[0], ts = unwrap(l)
            var flat = zip(l,ts).map { P($1*scaleU,second($0)) }
            var pts = l
            if signedArea(flat) < 0 { flat.reverse(); pts.reverse() }
            guard let t = earClip(flat) else { throw Problem.curvedSurfaces("surface face") }
            tris = t.map { $0.map { pts[$0] } }
        } else if loops.count == 2 {
            // Two circles: start both at angle 0 and zip by angle.
            func ordered(_ l:[V]) -> [(Float,V)] {
                var ts = unwrap(l)
                if (ts.last ?? 0) < (ts.first ?? 0) { return ordered(l.reversed()) }
                ts = ts.map { t in var x = t.truncatingRemainder(dividingBy:2*Float.pi); if x < 0 { x += 2*Float.pi }; return x }
                return zip(ts,l).sorted { $0.0 < $1.0 }
            }
            var a = ordered(loops[0])
            let b = ordered(loops[1])
            if big != nil, let target = b.first.map({ phi($0.1) }) {
                for ring in bands(a.map(\.1),to:target) { tris += quads(a.map(\.1),ring); a = zip(a.map(\.0),ring).map { ($0,$1) } }
            }
            guard a.count >= 3, b.count >= 3 else { throw Problem.facesWithHoles }
            let A = a+[(a[0].0+2*Float.pi,a[0].1)], B = b+[(b[0].0+2*Float.pi,b[0].1)]
            var i = 0, j = 0
            // Bring each loop's first sample next to the other's.
            if B[0].0 > A[0].0 { while i < a.count && A[i+1].0 <= B[0].0 { tris.append([A[i].1,A[i+1].1,B[0].1]); i += 1 } }
            while i < a.count || j < b.count {
                let ta = i < a.count ? A[i+1].0 : .infinity, tb = j < b.count ? B[j+1].0 : .infinity
                if ta <= tb { tris.append([A[i].1,A[(i+1)%A.count].1,B[j].1]); i += 1 }
                else { tris.append([A[i].1,B[(j+1)%B.count].1,B[j].1]); j += 1 }
            }
        } else { throw Problem.facesWithHoles }
        return tris.compactMap { t in
            let n = cross(t[1]-t[0],t[2]-t[0])
            guard length(n) > 1e-12 else { return nil }
            let c = (t[0]+t[1]+t[2])/3
            return (dot(n,normal(c)) > 0) == outward ? t : [t[0],t[2],t[1]]
        }
    }

    // MARK: Shared
    /// Triangulate, check the shell is closed, orient outward.
    /// Faces whose normals were picked independently (IGES trimmed
    /// surfaces): flip whole faces so neighbours run their shared edges in
    /// opposite directions, then make the enclosed volume positive.
    static func orient(_ groups:[[[V]]]) -> [[V]] {
        func key(_ v:V) -> SIMD3<Int32> { SIMD3(Int32((v.x*1000).rounded()),Int32((v.y*1000).rounded()),Int32((v.z*1000).rounded())) }
        struct E: Hashable { var a:SIMD3<Int32>; var b:SIMD3<Int32> }
        var owners = [E:[Int]]()
        for (g,tris) in groups.enumerated() {
            for t in tris where t.count == 3 {
                for i in 0..<3 {
                    let a = key(t[i]), b = key(t[(i+1)%3])
                    if a != b { owners[E(a:a,b:b),default:[]].append(g) }
                }
            }
        }
        // For each pair of faces: +1 per edge run the same way (one must
        // flip), −1 per edge run opposite (they agree).
        var vote = [Int:[Int:Int]]()
        for (e,gs) in owners {
            for g in Set(gs) {
                for h in Set(owners[e]!) where h != g { vote[g,default:[:]][h,default:0] += 1 }
                for h in Set(owners[E(a:e.b,b:e.a)] ?? []) where h != g { vote[g,default:[:]][h,default:0] -= 1 }
            }
        }
        var flip = [Bool?](repeating:nil,count:groups.count)
        for start in groups.indices where flip[start] == nil {
            flip[start] = false
            var queue = [start]
            while let g = queue.popLast() {
                for (h,score) in vote[g] ?? [:] where flip[h] == nil && score != 0 {
                    flip[h] = score > 0 ? !flip[g]! : flip[g]!
                    queue.append(h)
                }
            }
        }
        var out = [[V]]()
        for (g,tris) in groups.enumerated() { out += flip[g] == true ? tris.map { Array($0.reversed()) } : tris }
        let volume = out.reduce(Float(0)) { $1.count == 3 ? $0 + dot($1[0],cross($1[1],$1[2]))/6 : $0 }
        return volume < 0 ? out.map { Array($0.reversed()) } : out
    }
    static func finish(_ polys:[[V]]) throws -> [[V]] {
        let tris = try triangles(polys)
        return try closed(tris)
    }
    /// Faces as triangles (no closure check).
    static func triangles(_ polys:[[V]]) throws -> [[V]] {
        guard !polys.isEmpty else { throw Problem.empty }
        var tris = [[V]]()
        for p in polys {
            guard p.count >= 3, p.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && abs($0).max() < 50000 }) else { continue }
            if p.count == 3 { tris.append(p); continue }
            var n = V.zero
            for i in p.indices { n += cross(p[i],p[(i+1)%p.count]) }
            guard length(n) > 1e-9 else { continue }
            n = normalize(n)
            let u = normalize(abs(n.x) < 0.9 ? cross(n,V(1,0,0)) : cross(n,V(0,1,0))), w = cross(n,u)
            // Drop vertices lying on a straight run (T-junctions); the
            // closure check splits edges at them again.
            var q = p
            var i = 0
            while q.count > 3 && i < q.count {
                let a = q[(i+q.count-1)%q.count], b = q[i], c = q[(i+1)%q.count]
                if length(cross(b-a,c-b)) < 1e-6*max(1,length(c-a)*length(c-a)) { q.remove(at:i) } else { i += 1 }
            }
            if q.count == 3 { tris.append(q); continue }
            let flat = q.map { P(dot($0,u),dot($0,w)) }
            if let t = Sketch(flat).triangles { for k in t { tris.append(k.map { q[$0] }) }; continue }
            // Last resort for convex faces: a fan.
            for k in 1..<(q.count-1) { tris.append([q[0],q[k],q[k+1]]) }
        }
        guard !tris.isEmpty else { throw Problem.empty }
        guard tris.count <= 400_000 else { throw Problem.tooLarge }
        return tris
    }
    static func closed(_ tris:[[V]]) throws -> [[V]] {
        guard tris.count >= 4 else { throw Problem.empty }
        // Closed: every directed edge is matched by its reverse once
        // T-junctions (a vertex partway along another edge) are split.
        func key(_ v:V) -> SIMD3<Int32> { SIMD3(Int32((v.x*1000).rounded()),Int32((v.y*1000).rounded()),Int32((v.z*1000).rounded())) }
        struct E: Hashable { var a:SIMD3<Int32>; var b:SIMD3<Int32> }
        var balance = [E:Int]()
        var where_ = [SIMD3<Int32>:V]()
        for t in tris {
            for i in 0..<3 {
                let a = key(t[i]), b = key(t[(i+1)%3])
                if a == b { continue }
                where_[a] = t[i]; where_[b] = t[(i+1)%3]
                balance[E(a:a,b:b),default:0] += 1
                balance[E(a:b,b:a),default:0] -= 1
            }
        }
        var open = balance.filter { $0.value > 0 }.map(\.key)
        if !open.isEmpty {
            guard open.count < 200_000 else { throw Problem.notClosed }
            // Split each open edge at open-edge vertices lying on it, then rebalance.
            let candidates = Array(Set(open.flatMap { [$0.a,$0.b] }))
            var split = [E:Int]()
            for e in open {
                let n = balance[e]!
                let pa = where_[e.a]!, pb = where_[e.b]!, d = pb-pa, l2 = length_squared(d)
                var cuts:[(Float,SIMD3<Int32>)] = []
                if l2 > 0 {
                    for c in candidates where c != e.a && c != e.b {
                        let q = where_[c]!, t = dot(q-pa,d)/l2
                        guard t > 1e-5, t < 1-1e-5, length(pa+d*t-q) < 2e-3 else { continue }
                        cuts.append((t,c))
                    }
                }
                var prev = e.a
                for (_,c) in cuts.sorted(by:{ $0.0 < $1.0 }) { split[E(a:prev,b:c),default:0] += n; prev = c }
                split[E(a:prev,b:e.b),default:0] += n
            }
            // Each piece must cancel with its reverse.
            open = split.keys.filter { e in (split[e] ?? 0) != (split[E(a:e.b,b:e.a)] ?? 0) }
            guard open.isEmpty else { throw Problem.notClosed }
        }
        var volume: Float = 0
        for t in tris { volume += dot(t[0],cross(t[1],t[2]))/6 }
        guard abs(volume) > 1e-6 else { throw Problem.notClosed }
        return volume < 0 ? tris.map { $0.reversed() } : tris
    }
}
