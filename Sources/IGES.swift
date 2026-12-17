import Foundation
import simd

/// IGES 5.3 writer: model edges (or any 3D segments) as Type 110 lines,
/// millimetres, in the fixed 80-column Start/Global/Directory/Parameter/
/// Terminate layout. Widely readable by CAD/CAM as wireframe.
enum IGES {
    static func lines(_ segments:[(V,V)],name:String = "MeshWorks",date:Date = Date()) -> Data {
        func pad(_ s:String,_ section:Character,_ n:Int) -> String {
            let body = s.count > 72 ? String(s.prefix(72)) : s.padding(toLength:72,withPad:" ",startingAt:0)
            return body + String(section) + String(format:"%7d",n)
        }
        func h(_ s:String) -> String { "\(s.count)H\(s)" }
        func real(_ x:Float) -> String {
            var t = String(format:"%.6f",Double(x))
            while t.hasSuffix("0") { t.removeLast() }
            return t == "-0." ? "0." : t
        }
        let safe = String(name.unicodeScalars.filter { $0.isASCII && $0 != "," && $0 != ";" }.map(Character.init))
        let stamp: String = {
            let f = DateFormatter(); f.locale = Locale(identifier:"en_US_POSIX"); f.timeZone = TimeZone(identifier:"UTC"); f.dateFormat = "yyyyMMdd.HHmmss"
            return f.string(from:date)
        }()
        var out = [String]()
        out.append(pad("MeshWorks IGES export: model edges as lines (mm).","S",1))
        // Global section: comma-delimited, ';' terminated, wrapped at 72.
        let maxCoord = segments.flatMap { [abs($0.0).max(),abs($0.1).max()] }.max() ?? 1
        let global = ["1H,","1H;",h(safe),h(safe+".igs"),h("MeshWorks"),h("MeshWorks 1.0"),"32","38","6","308","15",h(safe),
                      "1.","2",h("MM"),"1","0.1",h(stamp),"0.0001",real(max(maxCoord,1)),h(""),h(""),"11","0",h(stamp)].joined(separator:",")+";"
        var g = 0, chunk = Substring(global)
        while !chunk.isEmpty { g += 1; out.append(pad(String(chunk.prefix(72)),"G",g)); chunk = chunk.dropFirst(72) }
        // Directory + parameter data.
        var directory = [String](), parameters = [String]()
        for (k,s) in segments.enumerated() {
            let pLine = parameters.count+1
            let record = "110,\(real(s.0.x)),\(real(s.0.y)),\(real(s.0.z)),\(real(s.1.x)),\(real(s.1.y)),\(real(s.1.z));"
            var pieces = [String](), rest = Substring(record)
            while !rest.isEmpty { pieces.append(String(rest.prefix(64))); rest = rest.dropFirst(64) }
            let dLine = 2*k+1
            for piece in pieces {
                let body = piece.padding(toLength:64,withPad:" ",startingAt:0)+String(format:"%8d",dLine)
                parameters.append(body+"P"+String(format:"%7d",parameters.count+1))
            }
            func field(_ v:Int) -> String { String(format:"%8d",v) }
            directory.append(["     110",field(pLine),field(0),field(0),field(0),field(0),field(0),field(0),"00000000"].joined()+"D"+String(format:"%7d",dLine))
            directory.append(["     110",field(0),field(0),field(pieces.count),field(0),"        ","        ","    LINE",field(0)].joined()+"D"+String(format:"%7d",dLine+1))
        }
        out += directory
        out += parameters
        out.append(pad(String(format:"S%7dG%7dD%7dP%7d",1,g,directory.count,parameters.count),"T",1))
        return Data((out.joined(separator:"\n")+"\n").utf8)
    }
}

extension Array where Element == Face {
    /// Visible model edges (feature edges between non-coplanar faces).
    func iges(name:String = "MeshWorks") -> Data { IGES.lines(boundaries(),name:name) }
}

extension IGES {
    enum ReadError: LocalizedError, Equatable {
        case notIGES, nothingFlat
        var errorDescription: String? {
            switch self {
            case .notIGES: "That file isn't an IGES file MeshWorks can read."
            case .nothingFlat: "The IGES file has no flat lines or arcs to use as a profile. MeshWorks reads IGES lines and arcs lying in one XY plane; surfaces and solids aren't supported yet."
            }
        }
    }
    /// Lines (110) and circular arcs (100) in the file's first XY plane,
    /// rewritten as DXF text so the DXF profile importer can use them.
    /// Entities with a transformation, in parametric space, or in another
    /// plane are skipped and counted.
    static func profileDXF(_ data:Data) throws -> (dxf:String,ignored:Int) {
        guard data.count <= 4*1024*1024, let text = String(data:data,encoding:.ascii) ?? String(data:data,encoding:.isoLatin1) else { throw ReadError.notIGES }
        let records = text.replacingOccurrences(of:"\r",with:"").split(separator:"\n").map(String.init).filter { $0.count >= 73 }
        func section(_ c:Character) -> [String] { records.filter { $0[$0.index($0.startIndex,offsetBy:72)] == c } }
        func cols(_ s:String,_ a:Int,_ b:Int) -> String {
            let chars = Array(s); return String(chars[min(a,chars.count)..<min(b,chars.count)]).trimmingCharacters(in:.whitespaces)
        }
        let directory = section("D"), parameters = section("P")
        guard !directory.isEmpty, directory.count % 2 == 0, !parameters.isEmpty else { throw ReadError.notIGES }
        // Global: delimiter and unit flag (parameter 14).
        let global = section("G").map { cols($0,0,72) }.joined()
        var delimiter: Character = ","
        if global.hasPrefix("1H"), global.count > 2 { delimiter = global[global.index(global.startIndex,offsetBy:2)] }
        var fields = [String](), current = "", i = global.startIndex
        while i < global.endIndex {
            // Hollerith strings: <n>H<chars>
            if current.allSatisfy(\.isNumber), !current.isEmpty, global[i] == "H", let n = Int(current) {
                let start = global.index(after:i)
                let end = global.index(start,offsetBy:n,limitedBy:global.endIndex) ?? global.endIndex
                current = String(global[start..<end]); i = end; continue
            }
            if global[i] == delimiter || global[i] == ";" { fields.append(current); current = ""; if global[i] == ";" { break } }
            else { current.append(global[i]) }
            i = global.index(after:i)
        }
        let unitFlag = fields.count > 13 ? Int(fields[13].trimmingCharacters(in:.whitespaces)) ?? 2 : 2
        let insunits = [1:1,2:4,6:6,10:5][unitFlag] ?? 4
        // Parameter text per directory line.
        var params = [Int:String]()
        for line in parameters {
            guard let d = Int(cols(line,64,72)) else { continue }
            params[d,default:""] += String(Array(line)[0..<min(64,line.count)])
        }
        func numbers(_ d:Int) -> [Double]? {
            guard let raw = params[d], let end = raw.firstIndex(of:";") else { return nil }
            let parts = raw[..<end].split(separator:delimiter,omittingEmptySubsequences:false).map { $0.trimmingCharacters(in:.whitespaces).replacingOccurrences(of:"D",with:"E") }
            let values = parts.dropFirst().map { Double($0) }
            return values.contains(where:{ $0 == nil || !$0!.isFinite }) ? nil : values.map { $0! }
        }
        var out = "0\nSECTION\n2\nHEADER\n9\n$INSUNITS\n70\n\(insunits)\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        var plane: Double?, used = 0, ignored = 0
        func onPlane(_ zs:[Double]) -> Bool {
            if plane == nil { plane = zs[0] }
            return zs.allSatisfy { abs($0-plane!) < 1e-6*max(1,abs(plane!)) }
        }
        for k in stride(from:0,to:directory.count,by:2) {
            let line = directory[k]
            guard let type = Int(cols(line,0,8)), type == 110 || type == 100 else { continue }
            let transform = Int(cols(line,48,56)) ?? 0
            let status = cols(line,64,72).padding(toLength:8,withPad:"0",startingAt:0)
            let use = Int(String(Array(status)[4..<6])) ?? 0
            guard transform == 0, use != 5, let v = numbers(k+1) else { ignored += 1; continue }
            func f(_ x:Double) -> String { String(format:"%.9g",x) }
            if type == 110, v.count >= 6, onPlane([v[2],v[5]]) {
                out += "0\nLINE\n8\nIGES\n10\n\(f(v[0]))\n20\n\(f(v[1]))\n11\n\(f(v[3]))\n21\n\(f(v[4]))\n"
                used += 1
            } else if type == 100, v.count >= 7, onPlane([v[0]]) {
                let c = (v[1],v[2]), r = hypot(v[3]-c.0,v[4]-c.1)
                guard r > 0 else { ignored += 1; continue }
                let a0 = atan2(v[4]-c.1,v[3]-c.0)*180/Double.pi, a1 = atan2(v[6]-c.1,v[5]-c.0)*180/Double.pi
                if hypot(v[5]-v[3],v[6]-v[4]) < 1e-9*max(1,r) {
                    out += "0\nCIRCLE\n8\nIGES\n10\n\(f(c.0))\n20\n\(f(c.1))\n40\n\(f(r))\n"
                } else {
                    out += "0\nARC\n8\nIGES\n10\n\(f(c.0))\n20\n\(f(c.1))\n40\n\(f(r))\n50\n\(f(a0))\n51\n\(f(a1))\n"
                }
                used += 1
            } else { ignored += 1 }
        }
        guard used > 0 else { throw ReadError.nothingFlat }
        return (out+"0\nENDSEC\n0\nEOF\n",ignored)
    }
}

/// Parsed IGES records: directory entries and numeric parameters by DE number.
struct IGESFile {
    struct Entry { var type:Int; var transform:Int; var form:Int }
    var entries = [Int:Entry]()
    var params = [Int:[Double]]()
    var scale:Float = 1

    init(_ data:Data) throws {
        guard data.count <= 32*1024*1024, let text = String(data:data,encoding:.ascii) ?? String(data:data,encoding:.isoLatin1) else { throw MeshImport.Problem.notSTEP }
        let records = text.replacingOccurrences(of:"\r",with:"").split(separator:"\n").map { Array($0.utf8) }.filter { $0.count >= 73 }
        func section(_ c:UInt8) -> [[UInt8]] { records.filter { $0[72] == c } }
        func cols(_ s:[UInt8],_ a:Int,_ b:Int) -> String { String(decoding:s[min(a,s.count)..<min(b,s.count)],as:UTF8.self).trimmingCharacters(in:.whitespaces) }
        let directory = section(68), parameters = section(80) // D, P
        guard !directory.isEmpty, directory.count % 2 == 0 else { throw MeshImport.Problem.notSTEP }
        let global = section(71).flatMap { $0[0..<72] }
        var delimiter = UInt8(44)
        if global.count > 2, global[0] == 49, global[1] == 72 { delimiter = global[2] }
        func split(_ chars:[UInt8]) -> [String] {
            var out = [String](), current = [UInt8](), i = 0
            while i < chars.count {
                let c = chars[i]
                if c == 72, !current.isEmpty, current.allSatisfy({ $0 >= 48 && $0 <= 57 || $0 == 32 }), let n = Int(String(decoding:current,as:UTF8.self).trimmingCharacters(in:.whitespaces)) {
                    let end = min(chars.count,i+1+n)
                    current = Array(chars[(i+1)..<end]); i = end
                    out.append("H:"+String(decoding:current,as:UTF8.self)); current = []
                    // Skip to the delimiter after the string.
                    while i < chars.count, chars[i] != delimiter, chars[i] != 59 { i += 1 }
                    if i < chars.count, chars[i] == 59 { break }
                    i += 1; continue
                }
                if c == delimiter || c == 59 {
                    out.append(String(decoding:current,as:UTF8.self).trimmingCharacters(in:.whitespaces)); current = []
                    if c == 59 { break }
                } else { current.append(c) }
                i += 1
            }
            return out
        }
        let g = split(global)
        let unit = g.count > 13 ? Int(g[13]) ?? 2 : 2
        scale = [1:25.4,2:1,3:1,4:304.8,5:1609344,6:1000,7:1e6,8:0.0254,9:0.001,10:10,11:0.0000254][unit] ?? 1
        var raw = [Int:[UInt8]]()
        for line in parameters {
            guard let d = Int(cols(line,64,72)) else { continue }
            raw[d,default:[]] += line[0..<64]
        }
        for k in stride(from:0,to:directory.count,by:2) {
            let a = directory[k], b = directory[k+1]
            guard let type = Int(cols(a,0,8)), let de = Int(cols(a,73,80)) else { continue }
            entries[de] = Entry(type:type,transform:Int(cols(a,48,56)) ?? 0,form:Int(cols(b,32,40)) ?? 0)
            if let chars = raw[de] {
                let fields = split(chars).dropFirst()
                params[de] = fields.map { Double($0.replacingOccurrences(of:"D",with:"E")) ?? ($0.isEmpty ? 0 : .nan) }
            }
        }
    }
}

extension IGES {
    /// Closed solid (entity 186) as outward triangles in mm.
    /// `open`: trimmed surfaces as triangles even when they don't close.
    static func solid(_ data:Data,open:Bool = false) throws -> [[V]] {
        let file = try IGESFile(data)
        let scale = file.scale
        func p(_ de:Int) throws -> [Double] {
            guard let v = file.params[de] else { throw MeshImport.Problem.malformed("IGES #\(de)") }
            return v
        }
        func ptr(_ x:Double) -> Int { Int(abs(x).rounded()) }
        /// Apply entity de's transformation chain to a point (or direction).
        func xf(_ de:Int,_ v:V,direction:Bool = false,depth:Int = 0) throws -> V {
            guard depth < 8, let e = file.entries[de], e.transform != 0 else { return v }
            let m = try p(e.transform)
            guard m.count >= 12 else { throw MeshImport.Problem.malformed("transform") }
            let r = m.map { Float($0) }
            var out = V(r[0]*v.x+r[1]*v.y+r[2]*v.z,r[4]*v.x+r[5]*v.y+r[6]*v.z,r[8]*v.x+r[9]*v.y+r[10]*v.z)
            if !direction { out += V(r[3],r[7],r[11])*scale }
            return try xf(e.transform,out,direction:direction,depth:depth+1)
        }
        func point(_ de:Int) throws -> V {
            let v = try p(de)
            guard v.count >= 3 else { throw MeshImport.Problem.malformed("point") }
            return try xf(de,V(Float(v[0]),Float(v[1]),Float(v[2]))*scale)
        }
        func direction(_ de:Int) throws -> V {
            let v = try p(de)
            guard v.count >= 3, length(V(Float(v[0]),Float(v[1]),Float(v[2]))) > 1e-9 else { throw MeshImport.Problem.malformed("direction") }
            return normalize(try xf(de,normalize(V(Float(v[0]),Float(v[1]),Float(v[2]))),direction:true))
        }
        func vertex(_ list:Int,_ i:Int) throws -> V {
            let v = try p(list)
            let k = 1+3*(i-1)
            guard i >= 1, k+2 < v.count else { throw MeshImport.Problem.malformed("vertex") }
            return try xf(list,V(Float(v[k]),Float(v[k+1]),Float(v[k+2]))*scale)
        }
        func nurbs(_ de:Int) throws -> NURBS {
            let v = try p(de)
            guard let type = file.entries[de]?.type else { throw MeshImport.Problem.malformed("spline") }
            if type == 126 {
                guard v.count >= 6 else { throw MeshImport.Problem.malformed("spline") }
                let k = Int(v[0]), m = Int(v[1]), n = k+1
                let base = 6, wBase = base+k+m+2, pBase = wBase+n
                guard k >= 1, m >= 1, n <= 5000, pBase+3*n <= v.count else { throw MeshImport.Problem.malformed("spline") }
                let knots = (0..<(k+m+2)).map { Float(v[base+$0]) }
                let pts = try (0..<n).map { try xf(de,V(Float(v[pBase+3*$0]),Float(v[pBase+3*$0+1]),Float(v[pBase+3*$0+2]))*scale) }
                return NURBS(degreeU:m,degreeV:0,knotsU:knots,knotsV:[0,1],points:pts.map { [$0] },weights:(0..<n).map { [Float(v[wBase+$0])] })
            }
            guard type == 128, v.count >= 9 else { throw MeshImport.Problem.curvedSurfaces("IGES \(type)") }
            let k1 = Int(v[0]), k2 = Int(v[1]), m1 = Int(v[2]), m2 = Int(v[3])
            let nu = k1+1, nv = k2+1
            let s0 = 9, t0 = s0+k1+m1+2, w0 = t0+k2+m2+2, p0 = w0+nu*nv
            guard nu*nv <= 40000, m1 >= 1, m2 >= 1, p0+3*nu*nv <= v.count else { throw MeshImport.Problem.malformed("spline surface") }
            let ku = (0..<(k1+m1+2)).map { Float(v[s0+$0]) }, kv = (0..<(k2+m2+2)).map { Float(v[t0+$0]) }
            var grid = [[V]](repeating:[],count:nu), w = [[Float]](repeating:[],count:nu)
            for i in 0..<nu {
                for j in 0..<nv {
                    let idx = i+nu*j
                    grid[i].append(try xf(de,V(Float(v[p0+3*idx]),Float(v[p0+3*idx+1]),Float(v[p0+3*idx+2]))*scale))
                    w[i].append(Float(v[w0+idx]))
                }
            }
            return NURBS(degreeU:m1,degreeV:m2,knotsU:ku,knotsV:kv,points:grid,weights:w)
        }
        var edgeCache = [Int:[V]]()
        func edge(_ list:Int,_ i:Int) throws -> [V] {
            let key = list*100000+i
            if let c = edgeCache[key] { return c }
            let v = try p(list)
            let k = 1+5*(i-1)
            guard i >= 1, k+4 < v.count else { throw MeshImport.Problem.malformed("edge") }
            let curve = ptr(v[k]), a = try vertex(ptr(v[k+1]),Int(v[k+2])), b = try vertex(ptr(v[k+3]),Int(v[k+4]))
            guard let type = file.entries[curve]?.type else { throw MeshImport.Problem.malformed("edge curve") }
            var pts = [a,b]
            switch type {
            case 110: break
            case 100:
                let c = try p(curve)
                guard c.count >= 7 else { throw MeshImport.Problem.malformed("arc") }
                let center = try xf(curve,V(Float(c[1]),Float(c[2]),Float(c[0]))*scale)
                let x = try xf(curve,V(1,0,0),direction:true), y = try xf(curve,V(0,1,0),direction:true)
                let r = length(V(Float(c[3]-c[1]),Float(c[4]-c[2]),0))*scale
                guard r > 0 else { throw MeshImport.Problem.malformed("arc") }
                func angle(_ q:V) -> Float { atan2(dot(q-center,y),dot(q-center,x)) }
                let t0 = angle(a)
                var sweep = angle(b)-t0
                while sweep <= 1e-6 { sweep += 2*Float.pi }
                if length(a-b) < 1e-5*max(1,r) { sweep = 2*Float.pi }
                let n = max(2,Int((sweep/(Float.pi/18)).rounded(.up)))
                pts = [a]
                for s in 1..<n { let t = t0+sweep*Float(s)/Float(n); pts.append(center+(x*cos(t)+y*sin(t))*r) }
                pts.append(b)
            case 126:
                let spline = try nurbs(curve)
                var u0 = spline.project(a,seedU:64).0, u1 = spline.project(b,seedU:64).0
                if length(a-b) < 1e-6 { u0 = spline.rangeU.lowerBound; u1 = spline.rangeU.upperBound }
                let n = min(200,max(8,4*spline.points.count))
                pts = [a]
                for s in 1..<n { pts.append(spline.point(u0+(u1-u0)*Float(s)/Float(n))) }
                pts.append(b)
            default: throw MeshImport.Problem.curvedSurfaces("IGES curve \(type)")
            }
            edgeCache[key] = pts
            return pts
        }
        func loop(_ de:Int) throws -> [V] {
            let v = try p(de)
            guard let n = v.first.map(Int.init), n >= 1 else { throw MeshImport.Problem.malformed("loop") }
            var pts = [V](), k = 1
            for _ in 0..<n {
                guard k+4 < v.count else { throw MeshImport.Problem.malformed("loop") }
                let type = Int(v[k]), list = ptr(v[k+1]), idx = Int(v[k+2]), forward = Int(v[k+3]) != 0, curves = Int(v[k+4])
                k += 5+2*max(0,curves)
                if type == 1 { continue }
                var run = try edge(list,idx)
                if !forward { run.reverse() }
                pts += run.dropLast()
            }
            return pts
        }
        func frame(_ loc:Int,_ axis:Int,_ ref:Int?) throws -> (o:V,z:V,x:V,y:V) {
            let o = try point(loc), z = axis > 0 ? try direction(axis) : V(0,0,1)
            var x = ref.flatMap { $0 > 0 ? try? direction($0) : nil } ?? (abs(z.x) < 0.9 ? V(1,0,0) : V(0,1,0))
            x = normalize(x-z*dot(x,z))
            return (o,z,x,cross(z,x))
        }
        var polys = [[V]]()
        func face(_ de:Int,outward:Bool) throws {
            let v = try p(de)
            guard v.count >= 3 else { throw MeshImport.Problem.malformed("face") }
            let surf = ptr(v[0]), n = Int(v[1]), outerFirst = Int(v[2]) != 0
            guard n >= 1, v.count >= 3+n else { throw MeshImport.Problem.malformed("face") }
            let loops = try (0..<n).map { (pts:try loop(ptr(v[3+$0])),outer:outerFirst && $0 == 0) }
            polys += try surfaceTriangles(surf,loops,outward:outward)
        }
        /// One bounded surface as triangles, oriented by its own normal
        /// (flipped when `outward` is false).
        func surfaceTriangles(_ surf:Int,_ loops:[(pts:[V],outer:Bool)],outward:Bool) throws -> [[V]] {
            var polys = [[V]]()
            guard let type = file.entries[surf]?.type else { throw MeshImport.Problem.malformed("surface") }
            let s = try p(surf)
            func arg(_ i:Int) -> Double { i < s.count ? s[i] : 0 }
            switch type {
            case 108:
                // Plane as A·x + B·y + C·z = D.
                let raw = V(Float(arg(0)),Float(arg(1)),Float(arg(2)))
                guard length(raw) > 1e-9 else { throw MeshImport.Problem.malformed("plane") }
                let normal = normalize(try xf(surf,normalize(raw),direction:true))
                polys += try MeshImport.planarFace(loops,normal:outward ? normal : -normal)
            case 190:
                let normal = try direction(ptr(arg(1)))
                polys += try MeshImport.planarFace(loops,normal:outward ? normal : -normal)
            case 192:
                polys += try MeshImport.revolvedFace(loops.map(\.pts),frame:frame(ptr(arg(0)),ptr(arg(1)),ptr(arg(3))),kind:.cylinder,outward:outward)
            case 194:
                polys += try MeshImport.revolvedFace(loops.map(\.pts),frame:frame(ptr(arg(0)),ptr(arg(1)),ptr(arg(4))),kind:.cone(radius:Float(arg(2))*scale,semi:Float(arg(3))*Float.pi/180),outward:outward)
            case 196:
                polys += try MeshImport.revolvedFace(loops.map(\.pts),frame:frame(ptr(arg(0)),ptr(arg(2)),ptr(arg(3))),kind:.sphere(radius:Float(arg(1))*scale),outward:outward)
            case 198:
                polys += try MeshImport.revolvedFace(loops.map(\.pts),frame:frame(ptr(arg(0)),ptr(arg(1)),ptr(arg(4))),kind:.torus(major:Float(arg(2))*scale,minor:Float(arg(3))*scale),outward:outward)
            case 128:
                polys += try MeshImport.splineFace(loops.map(\.pts),surface:nurbs(surf),outward:outward)
            default: throw MeshImport.Problem.curvedSurfaces("IGES surface \(type)")
            }
            return polys
        }
        /// A model-space curve (line, arc, spline or composite) as points.
        func curve(_ de:Int,depth:Int = 0) throws -> [V] {
            guard depth < 6, let type = file.entries[de]?.type else { throw MeshImport.Problem.malformed("curve") }
            let c = try p(de)
            switch type {
            case 110:
                guard c.count >= 6 else { throw MeshImport.Problem.malformed("line") }
                return try [V(Float(c[0]),Float(c[1]),Float(c[2])),V(Float(c[3]),Float(c[4]),Float(c[5]))].map { try xf(de,$0*scale) }
            case 100:
                guard c.count >= 7 else { throw MeshImport.Problem.malformed("arc") }
                let z = Float(c[0]), o = P(Float(c[1]),Float(c[2])), a = P(Float(c[3]),Float(c[4])), b = P(Float(c[5]),Float(c[6]))
                let r = length(a-o)
                guard r > 0 else { throw MeshImport.Problem.malformed("arc") }
                let t0 = atan2(a.y-o.y,a.x-o.x)
                var sweep = atan2(b.y-o.y,b.x-o.x)-t0
                while sweep <= 1e-6 { sweep += 2*Float.pi }
                if length(a-b) < 1e-6*max(1,r) { sweep = 2*Float.pi }
                let n = max(2,Int((sweep/(Float.pi/18)).rounded(.up)))
                return try (0...n).map { k in
                    let t = t0+sweep*Float(k)/Float(n)
                    return try xf(de,V(o.x+r*cos(t),o.y+r*sin(t),z)*scale)
                }
            case 126:
                let spline = try nurbs(de)
                let n = min(200,max(8,4*spline.points.count))
                let u0 = spline.rangeU.lowerBound, u1 = spline.rangeU.upperBound
                return (0...n).map { spline.point(u0+(u1-u0)*Float($0)/Float(n)) }
            case 102:
                guard let n = c.first.map(Int.init), n >= 1, c.count >= 1+n else { throw MeshImport.Problem.malformed("composite curve") }
                var out = [V]()
                for k in 0..<n {
                    var run = try curve(ptr(c[1+k]),depth:depth+1)
                    // Components should run end to start; turn one that doesn't.
                    if let last = out.last, let f = run.first, let l = run.last, length(l-last) < length(f-last) { run.reverse() }
                    if let last = out.last, let f = run.first, length(f-last) < 1e-4 { run.removeFirst() }
                    out += run
                }
                return out
            default: throw MeshImport.Problem.curvedSurfaces("IGES curve \(type)")
            }
        }
        /// The surface's own (u, v) → point map, IGES 5.3 parameterisations
        /// (angles in radians, lengths in file units).
        func parametric(_ surf:Int) throws -> ((Float,Float) -> V)? {
            guard let type = file.entries[surf]?.type else { return nil }
            let s = try p(surf)
            func arg(_ i:Int) -> Double { i < s.count ? s[i] : 0 }
            switch type {
            case 128:
                let n = try nurbs(surf)
                return { n.point($0,$1) }
            case 190:
                let f = try frame(ptr(arg(0)),ptr(arg(1)),ptr(arg(2)))
                return { u,v in f.o+(f.x*u+f.y*v)*scale }
            case 192:
                let f = try frame(ptr(arg(0)),ptr(arg(1)),ptr(arg(3))), r = Float(arg(2))*scale
                return { u,v in f.o+(f.x*cos(u)+f.y*sin(u))*r+f.z*v*scale }
            case 194:
                let f = try frame(ptr(arg(0)),ptr(arg(1)),ptr(arg(4))), r = Float(arg(2))*scale, t = tan(Float(arg(3))*Float.pi/180)
                return { u,v in f.o+(f.x*cos(u)+f.y*sin(u))*(r+v*scale*t)+f.z*v*scale }
            case 196:
                let f = try frame(ptr(arg(0)),ptr(arg(2)),ptr(arg(3))), r = Float(arg(1))*scale
                return { u,v in f.o+((f.x*cos(u)+f.y*sin(u))*cos(v)+f.z*sin(v))*r }
            case 198:
                let f = try frame(ptr(arg(0)),ptr(arg(1)),ptr(arg(4))), R = Float(arg(2))*scale, r = Float(arg(3))*scale
                return { u,v in f.o+(f.x*cos(u)+f.y*sin(u))*(R+r*cos(v))+f.z*r*sin(v) }
            default: return nil
            }
        }
        /// Trim loop of a 142 curve on surface, from its model-space curve.
        func curveOnSurface(_ de:Int) throws -> [V] {
            let c = try p(de)
            guard file.entries[de]?.type == 142, c.count >= 4 else { throw MeshImport.Problem.malformed("trim curve") }
            var pts: [V]
            if ptr(c[3]) > 0 { pts = try curve(ptr(c[3])) }
            else if ptr(c[2]) > 0, let at = try parametric(ptr(c[1])) {
                // Only a parameter-space curve: (x, y) are (u, v) on the
                // surface. Unscale: curve() applied model units.
                // Straight runs in (u, v) bend on the surface: subdivide.
                let uv = try curve(ptr(c[2])).map { P($0.x/scale,$0.y/scale) }
                var dense = [P]()
                // Step: 10° of angle on analytic surfaces, 1/24 of the
                // parameter range on splines; planes map straight.
                let kind = file.entries[ptr(c[1])]?.type ?? 0
                var step = Float.pi/18
                if kind == 128, let s = try? nurbs(ptr(c[1])) { step = max(s.rangeU.upperBound-s.rangeU.lowerBound,s.rangeV.upperBound-s.rangeV.lowerBound)/24 }
                for k in uv.indices.dropLast() {
                    let a = uv[k], b = uv[k+1]
                    // Cylinder/cone v is a length: only u (angle) bends there.
                    let bend = kind == 192 || kind == 194 ? abs(b.x-a.x) : length(b-a)
                    let n = kind == 190 ? 1 : max(1,min(36,Int((bend/step).rounded(.up))))
                    for j in 0..<n { dense.append(a+(b-a)*Float(j)/Float(n)) }
                }
                if let l = uv.last { dense.append(l) }
                pts = dense.map { at($0.x,$0.y) }
                // Drop repeats (a seam or a collapsed edge such as a pole).
                pts = pts.enumerated().filter { k,q in k == 0 || length(q-pts[k-1]) > 1e-5 }.map(\.1)
            } else { throw MeshImport.Problem.curvedSurfaces("IGES trim curve without model-space geometry") }
            if pts.count > 2, let f = pts.first, let l = pts.last, length(f-l) < 1e-4 { pts.removeLast() }
            guard pts.count >= 3 else { throw MeshImport.Problem.malformed("trim loop") }
            return pts
        }
        // Trimmed-surface models (144), as most CAD exports write: each
        // surface bounded by its trim loops, then turned to agree.
        let trimmed = file.entries.filter { $0.value.type == 144 }.map(\.key).sorted()
        if !file.entries.values.contains(where: { $0.type == 186 }), !trimmed.isEmpty {
            var groups = [[[V]]]()
            for de in trimmed {
                let v = try p(de)
                guard v.count >= 4 else { throw MeshImport.Problem.malformed("trimmed surface") }
                let surf = ptr(v[0]), natural = Int(v[1]) == 0, inner = Int(v[2])
                var loops = [(pts:[V],outer:Bool)]()
                if natural {
                    // Untrimmed outer boundary: only a spline surface has one.
                    guard file.entries[surf]?.type == 128 else { throw MeshImport.Problem.malformed("untrimmed plane") }
                    let s = try nurbs(surf), n = 24
                    let (u,w) = (s.rangeU,s.rangeV)
                    var ring = [V]()
                    for k in 0..<n { ring.append(s.point(u.lowerBound+(u.upperBound-u.lowerBound)*Float(k)/Float(n),w.lowerBound)) }
                    for k in 0..<n { ring.append(s.point(u.upperBound,w.lowerBound+(w.upperBound-w.lowerBound)*Float(k)/Float(n))) }
                    for k in 0..<n { ring.append(s.point(u.upperBound-(u.upperBound-u.lowerBound)*Float(k)/Float(n),w.upperBound)) }
                    for k in 0..<n { ring.append(s.point(u.lowerBound,w.upperBound-(w.upperBound-w.lowerBound)*Float(k)/Float(n))) }
                    loops.append((ring,true))
                } else { loops.append((try curveOnSurface(ptr(v[3])),true)) }
                for k in 0..<max(0,inner) where 4+k < v.count { loops.append((try curveOnSurface(ptr(v[4+k])),false)) }
                let tris = try surfaceTriangles(surf,loops,outward:true)
                if !tris.isEmpty { groups.append(tris) }
            }
            let oriented = MeshImport.orient(groups)
            return open ? try MeshImport.triangles(oriented) : try MeshImport.finish(oriented)
        }
        let solids = file.entries.filter { $0.value.type == 186 }.map(\.key).sorted()
        guard !solids.isEmpty else { throw MeshImport.Problem.empty }
        for s in solids {
            let v = try p(s)
            guard v.count >= 2 else { throw MeshImport.Problem.malformed("solid") }
            var shells = [(ptr(v[0]),Int(v[1]) != 0)]
            if v.count >= 3 { let n = Int(v[2]); for k in 0..<n where 4+2*k < v.count { shells.append((ptr(v[3+2*k]),Int(v[4+2*k]) != 0)) } }
            for (shell,agrees) in shells {
                let sv = try p(shell)
                guard let n = sv.first.map(Int.init), sv.count >= 1+2*n else { throw MeshImport.Problem.malformed("shell") }
                for k in 0..<n { try face(ptr(sv[1+2*k]),outward:(Int(sv[2+2*k]) != 0) == agrees) }
            }
        }
        return try MeshImport.finish(polys)
    }
}
