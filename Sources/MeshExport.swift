import Foundation
import simd

/// Indexed mesh built from tessellated faces. Vertices that coincide to
/// 1e-4 mm are welded so slicers receive a connected, manifold-friendly mesh.
struct IndexedMesh {
    var vertices = [SIMD3<Float>]()
    var triangles = [SIMD3<UInt32>]()
    /// Convex planar loops (after T-junction splits) plus pinhole patches;
    /// together they cover the same closed surface as `triangles`.
    var polygons = [[UInt32]]()
    /// Input face index of each triangle (−1: a pinhole patch).
    var triangleFaces = [Int]()

    init(_ faces:[Face]) {
        // Points closer than `tolerance` share a vertex. Searching the 27
        // neighbouring cells keeps near-equal points from splitting across a cell border.
        let tolerance: Float = 1e-4
        var lookup = [SIMD3<Int64>:[UInt32]]()
        func index(_ p:SIMD3<Float>) -> UInt32 {
            let key = SIMD3<Int64>((SIMD3<Double>(p)/Double(tolerance)).rounded(.down))
            for dx in -1...1 { for dy in -1...1 { for dz in -1...1 {
                for i in lookup[key &+ SIMD3(Int64(dx),Int64(dy),Int64(dz))] ?? [] where simd_distance(vertices[Int(i)],p) <= tolerance { return i }
            } } }
            let i = UInt32(vertices.count)
            vertices.append(p)
            lookup[key,default:[]].append(i)
            return i
        }
        // Weld each face into an index loop, dropping repeated corners.
        var loops = [[UInt32]](), loopFaces = [Int]()
        loops.reserveCapacity(faces.count)
        for (fi,f) in faces.enumerated() {
            var loop = [UInt32]()
            for p in f.points {
                let i = index(p)
                if loop.last != i { loop.append(i) }
            }
            while loop.count > 1 && loop.first == loop.last { loop.removeLast() }
            if loop.count >= 3 { loops.append(loop); loopFaces.append(fi) }
        }
        // Boolean results meet at T-junctions: a vertex of one face lies inside
        // an edge of its neighbour. Split such edges so every edge is paired.
        var directed = Set<SIMD2<UInt32>>()
        for loop in loops { for k in loop.indices { directed.insert(SIMD2(loop[k],loop[(k+1)%loop.count])) } }
        var open = Set<UInt32>()
        for e in directed where !directed.contains(SIMD2(e.y,e.x)) { open.insert(e.x); open.insert(e.y) }
        // Sorted by x so each edge only scans candidates inside its x range.
        let candidates = open.sorted { vertices[Int($0)].x < vertices[Int($1)].x }
        let xs = candidates.map { Double(vertices[Int($0)].x) }
        func lowerBound(_ x:Double) -> Int {
            var lo = 0, hi = xs.count
            while lo < hi { let mid = (lo+hi)/2; if xs[mid] < x { lo = mid+1 } else { hi = mid } }
            return lo
        }
        for li in loops.indices {
            let loop = loops[li]
            var split = [UInt32](), changed = false
            for k in loop.indices {
                let a = loop[k], b = loop[(k+1)%loop.count]
                split.append(a)
                guard !directed.contains(SIMD2(b,a)) else { continue }
                let pa = SIMD3<Double>(vertices[Int(a)]), d = SIMD3<Double>(vertices[Int(b)])-pa
                let len2 = simd_length_squared(d)
                guard len2 > 1e-12 else { continue }
                var inside = [(Double,UInt32)]()
                let x0 = min(pa.x,pa.x+d.x)-1e-3, x1 = max(pa.x,pa.x+d.x)+1e-3
                var j = lowerBound(x0)
                while j < xs.count && xs[j] <= x1 {
                    let c = candidates[j]
                    j += 1
                    guard c != a && c != b else { continue }
                    let v = SIMD3<Double>(vertices[Int(c)])-pa
                    let t = simd_dot(v,d)/len2
                    guard t > 1e-6 && t < 1-1e-6 else { continue }
                    if simd_length_squared(v-d*t) < 1e-8 { inside.append((t,c)) }
                }
                if !inside.isEmpty {
                    changed = true
                    split += inside.sorted { $0.0 < $1.0 }.map(\.1)
                }
            }
            if changed { loops[li] = split }
            polygons.append(loops[li])
            let before = triangles.count
            emit(loops[li],fanFromCentroid:changed)
            triangleFaces += Array(repeating:loopFaces[li],count:triangles.count-before)
        }
        closePinholes()
        // Boolean round-off can leave microscopic cracks. Chain the remaining
        // open edges into loops and fill only loops far below print resolution.
        func closePinholes() {
            var count = [SIMD2<UInt32>:Int]()
            for t in triangles { for e in [SIMD2(t.x,t.y),SIMD2(t.y,t.z),SIMD2(t.z,t.x)] { count[e,default:0] += 1 } }
            var next = [UInt32:UInt32]()
            for (e,n) in count where n == 1 && count[SIMD2(e.y,e.x)] == nil {
                // A hole is walked opposite to its border, so the patch uses reversed edges.
                guard next[e.y] == nil else { return }
                next[e.y] = e.x
            }
            var seen = Set<UInt32>()
            for start in next.keys where !seen.contains(start) {
                var loop = [start]
                seen.insert(start)
                var cur = start
                while let n = next[cur], n != start, loop.count < 64 {
                    guard !seen.contains(n) else { loop = []; break }
                    loop.append(n); seen.insert(n); cur = n
                }
                guard loop.count >= 3, next[cur] == start else { continue }
                var perimeter: Float = 0
                for k in loop.indices { perimeter += simd_distance(vertices[Int(loop[k])],vertices[Int(loop[(k+1)%loop.count])]) }
                guard perimeter < 0.05 else { continue }
                for k in 2..<loop.count {
                    triangles.append(SIMD3(loop[0],loop[k-1],loop[k]))
                    triangleFaces.append(-1)
                    polygons.append([loop[0],loop[k-1],loop[k]])
                }
            }
        }
        func emit(_ loop:[UInt32],fanFromCentroid:Bool) {
            if fanFromCentroid {
                // Faces are convex, so the corner average is strictly inside and
                // fanning from it never creates zero-area slivers along split edges.
                let c = UInt32(vertices.count)
                vertices.append(loop.reduce(SIMD3<Float>.zero) { $0 + vertices[Int($1)] }/Float(loop.count))
                for k in loop.indices { triangles.append(SIMD3(c,loop[k],loop[(k+1)%loop.count])) }
            } else {
                for k in 2..<loop.count { triangles.append(SIMD3(loop[0],loop[k-1],loop[k])) }
            }
        }
    }

    /// Edges used by exactly two triangles in opposite directions mean the mesh is closed.
    var isClosed: Bool {
        var count = [SIMD2<UInt32>:Int]()
        for t in triangles {
            for (a,b) in [(t.x,t.y),(t.y,t.z),(t.z,t.x)] { count[SIMD2(a,b),default:0] += 1 }
        }
        return count.allSatisfy { edge,n in n == 1 && count[SIMD2(edge.y,edge.x)] == 1 }
    }
}

private func number(_ x:Float) -> String {
    let s = String(format:"%.5f",Double(x))
    var t = s
    while t.hasSuffix("0") { t.removeLast() }
    if t.hasSuffix(".") { t.removeLast() }
    return t == "-0" ? "0" : t
}

extension Array where Element == Face {
    /// Wavefront OBJ in millimetres.
    func obj(name:String = "MeshWorks") -> Data {
        let mesh = IndexedMesh(self)
        var out = "# MeshWorks OBJ export, units: mm\no \(name.replacingOccurrences(of:"\n",with:" "))\n"
        out.reserveCapacity(mesh.vertices.count*30+mesh.triangles.count*20)
        for v in mesh.vertices { out += "v \(number(v.x)) \(number(v.y)) \(number(v.z))\n" }
        for t in mesh.triangles { out += "f \(t.x+1) \(t.y+1) \(t.z+1)\n" }
        return Data(out.utf8)
    }

    /// 3D Manufacturing Format package (a ZIP of XML parts) in millimetres.
    /// `colors`: step index → appearance colour, written as 3MF base
    /// materials (slicers show them; uncoloured faces use the default).
    func threeMF(name:String = "MeshWorks",colors:[Int:V] = [:]) -> Data {
        let mesh = IndexedMesh(self)
        var palette = [V](), slot = [Int](repeating:0,count:mesh.triangles.count)
        if !colors.isEmpty {
            for (k,fi) in mesh.triangleFaces.enumerated() where fi >= 0 {
                let f = self[fi]
                guard let c = colors[f.id] ?? f.sourceID.flatMap({ colors[$0] }) else { continue }
                if let j = palette.firstIndex(of:c) { slot[k] = j+1 } else { palette.append(c); slot[k] = palette.count }
            }
        }
        func hex(_ c:V) -> String {
            let q = simd_clamp(c,V(repeating:0),V(repeating:1))*255
            return String(format:"#%02X%02X%02X",Int(q.x.rounded()),Int(q.y.rounded()),Int(q.z.rounded()))
        }
        let safe = name.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;")
            .replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;")
        var model = """
        <?xml version="1.0" encoding="UTF-8"?>
        <model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
        <metadata name="Application">MeshWorks</metadata>
        <metadata name="Title">\(safe)</metadata>
        <resources>

        """
        if !palette.isEmpty {
            model += "<basematerials id=\"2\"><base name=\"Default\" displaycolor=\"#9EA8B8\"/>"
            for (j,c) in palette.enumerated() { model += "<base name=\"Appearance \(j+1)\" displaycolor=\"\(hex(c))\"/>" }
            model += "</basematerials>\n"
        }
        model += "<object id=\"1\" type=\"model\" name=\"\(safe)\"\(palette.isEmpty ? "" : " pid=\"2\" pindex=\"0\"")><mesh><vertices>\n"
        model.reserveCapacity(mesh.vertices.count*50+mesh.triangles.count*40)
        for v in mesh.vertices { model += "<vertex x=\"\(number(v.x))\" y=\"\(number(v.y))\" z=\"\(number(v.z))\"/>\n" }
        model += "</vertices><triangles>\n"
        for (k,t) in mesh.triangles.enumerated() {
            model += slot[k] == 0 ? "<triangle v1=\"\(t.x)\" v2=\"\(t.y)\" v3=\"\(t.z)\"/>\n" : "<triangle v1=\"\(t.x)\" v2=\"\(t.y)\" v3=\"\(t.z)\" pid=\"2\" p1=\"\(slot[k])\"/>\n"
        }
        model += "</triangles></mesh></object></resources>\n<build><item objectid=\"1\"/></build>\n</model>\n"
        let types = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>
        </Types>
        """
        let rels = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Target="/3D/3dmodel.model" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>
        </Relationships>
        """
        return StoredZip.archive([("[Content_Types].xml",Data(types.utf8)),("_rels/.rels",Data(rels.utf8)),("3D/3dmodel.model",Data(model.utf8))])
    }
}

extension Array where Element == Face {
    /// USDZ (Apple AR Quick Look, Reality Composer, Blender): one mesh in
    /// millimetres, Z up, flat face normals and a plain grey material.
    /// `colors`: step index → appearance colour; faces of each colour get
    /// their own mesh and material (default grey for the rest).
    func usdz(name:String = "MeshWorks",colors:[Int:V] = [:],decals:[Decal] = []) -> Data {
        func colorOf(_ f:Face) -> V? { colors[f.id] ?? f.sourceID.flatMap { colors[$0] } }
        var groups = [(color:V?,faces:[Face])]()
        for f in self {
            let c = colorOf(f)
            if let k = groups.firstIndex(where:{ $0.color == c }) { groups[k].faces.append(f) } else { groups.append((c,[f])) }
        }
        groups.sort { ($0.color == nil ? 0 : 1) < ($1.color == nil ? 0 : 1) }
        func v(_ p:V) -> String { "(\(number(p.x)),\(number(p.y)),\(number(p.z)))" }
        let prim = String(name.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : "_" }).prefix(40)
        let root = prim.isEmpty || prim.first!.isNumber ? "Part_"+prim : String(prim)
        var usda = """
        #usda 1.0
        (
            defaultPrim = "\(root)"
            metersPerUnit = 0.001
            upAxis = "Z"
        )

        def Xform "\(root)" (
            kind = "component"
        )
        {

        """
        for (k,group) in groups.enumerated() {
            var index = [SIMD3<Int32>:Int](), points = [V](), corners = [Int](), normals = [V]()
            func key(_ p:V) -> SIMD3<Int32> { SIMD3<Int32>((p*10000).rounded(.toNearestOrAwayFromZero)) }
            for f in group.faces {
                let n = normalize(f.normal)
                for t in f.triangles {
                    for p in t {
                        let q = key(p)
                        if let i = index[q] { corners.append(i) } else { index[q] = points.count; corners.append(points.count); points.append(p) }
                        normals.append(n)
                    }
                }
            }
            let suffix = k == 0 ? "" : "_\(k)"
            let c = group.color ?? V(0.62,0.66,0.72)
            usda += """
                def Mesh "Body\(suffix)" (
                    prepend apiSchemas = ["MaterialBindingAPI"]
                )
                {
                    uniform bool doubleSided = 0
                    int[] faceVertexCounts = [\([String](repeating:"3",count:corners.count/3).joined(separator:","))]
                    int[] faceVertexIndices = [\(corners.map(String.init).joined(separator:","))]
                    point3f[] points = [\(points.map(v).joined(separator:","))]
                    normal3f[] normals = [\(normals.map(v).joined(separator:","))] (
                        interpolation = "faceVarying"
                    )
                    uniform token subdivisionScheme = "none"
                    rel material:binding = </\(root)/Material\(suffix)>
                }

                def Material "Material\(suffix)"
                {
                    token outputs:surface.connect = </\(root)/Material\(suffix)/Surface.outputs:surface>

                    def Shader "Surface"
                    {
                        uniform token info:id = "UsdPreviewSurface"
                        color3f inputs:diffuseColor = \(v(c).replacingOccurrences(of:",",with:", "))
                        float inputs:metallic = 0.15
                        float inputs:roughness = 0.45
                        token outputs:surface
                    }
                }

            """
        }
        // Decals: their trimmed triangles with texture coordinates and a
        // material reading the packaged PNG (alpha cut out).
        var assets = [(String,Data)]()
        for (k,decal) in decals.enumerated() {
            let mesh = decal.mesh(on:self)
            guard !mesh.isEmpty else { continue }
            let file = "decal_\(k).png"
            assets.append((file,decal.png))
            func st(_ t:SIMD2<Float>) -> String { "(\(number(t.x)),\(number(1-t.y)))" }
            let n = normalize(decal.normal)
            usda += """
                def Mesh "Decal_\(k)" (
                    prepend apiSchemas = ["MaterialBindingAPI"]
                )
                {
                    uniform bool doubleSided = 0
                    int[] faceVertexCounts = [\([String](repeating:"3",count:mesh.count/3).joined(separator:","))]
                    int[] faceVertexIndices = [\((0..<mesh.count).map(String.init).joined(separator:","))]
                    point3f[] points = [\(mesh.map { v($0.p) }.joined(separator:","))]
                    normal3f[] normals = [\([String](repeating:v(n),count:mesh.count).joined(separator:","))] (
                        interpolation = "faceVarying"
                    )
                    texCoord2f[] primvars:st = [\(mesh.map { st($0.uv) }.joined(separator:","))] (
                        interpolation = "faceVarying"
                    )
                    uniform token subdivisionScheme = "none"
                    rel material:binding = </\(root)/DecalMaterial_\(k)>
                }

                def Material "DecalMaterial_\(k)"
                {
                    token outputs:surface.connect = </\(root)/DecalMaterial_\(k)/Surface.outputs:surface>

                    def Shader "Surface"
                    {
                        uniform token info:id = "UsdPreviewSurface"
                        color3f inputs:diffuseColor.connect = </\(root)/DecalMaterial_\(k)/Image.outputs:rgb>
                        float inputs:opacity.connect = </\(root)/DecalMaterial_\(k)/Image.outputs:a>
                        float inputs:opacityThreshold = 0.03
                        float inputs:roughness = 0.5
                        token outputs:surface
                    }

                    def Shader "Coords"
                    {
                        uniform token info:id = "UsdPrimvarReader_float2"
                        string inputs:varname = "st"
                        float2 outputs:result
                    }

                    def Shader "Image"
                    {
                        uniform token info:id = "UsdUVTexture"
                        asset inputs:file = @\(file)@
                        float2 inputs:st.connect = </\(root)/DecalMaterial_\(k)/Coords.outputs:result>
                        token inputs:wrapS = "clamp"
                        token inputs:wrapT = "clamp"
                        float3 outputs:rgb
                        float outputs:a
                    }
                }

            """
        }
        usda += "}\n"
        usda.reserveCapacity(0)
        return StoredZip.archive([("model.usda",Data(usda.utf8))]+assets,align:64)
    }
}

/// Minimal ZIP writer using the "stored" method (no compression), which every
/// 3MF reader accepts. Keeps the app free of third-party dependencies.
enum StoredZip {
    private static let table: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }
    static func crc32(_ data:Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in data { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }
    /// `align`: pad each local header's extra field so file data starts on
    /// that byte boundary (USDZ needs 64).
    static func archive(_ entries:[(String,Data)],align:Int = 0) -> Data {
        var out = Data(), central = Data()
        func u16(_ x:Int,_ d:inout Data) { var v = UInt16(x).littleEndian; withUnsafeBytes(of:&v) { d.append(contentsOf:$0) } }
        func u32(_ x:UInt32,_ d:inout Data) { var v = x.littleEndian; withUnsafeBytes(of:&v) { d.append(contentsOf:$0) } }
        for (name,data) in entries {
            let offset = UInt32(out.count), crc = crc32(data), path = Data(name.utf8)
            u32(0x04034b50,&out); u16(20,&out); u16(0,&out); u16(0,&out); u16(0,&out); u16(0x21,&out)
            u32(crc,&out); u32(UInt32(data.count),&out); u32(UInt32(data.count),&out)
            var pad = 0
            if align > 1 {
                pad = (align-(Int(offset)+30+path.count)%align)%align
                if pad > 0 && pad < 4 { pad += align }
            }
            u16(path.count,&out); u16(pad,&out); out.append(path)
            if pad > 0 { u16(0x1986,&out); u16(pad-4,&out); out.append(Data(count:pad-4)) }
            out.append(data)
            u32(0x02014b50,&central); u16(20,&central); u16(20,&central); u16(0,&central); u16(0,&central)
            u16(0,&central); u16(0x21,&central); u32(crc,&central); u32(UInt32(data.count),&central); u32(UInt32(data.count),&central)
            u16(path.count,&central); u16(0,&central); u16(0,&central); u16(0,&central); u16(0,&central)
            u32(0,&central); u32(offset,&central); central.append(path)
        }
        let start = UInt32(out.count)
        out.append(central)
        u32(0x06054b50,&out); u16(0,&out); u16(0,&out); u16(entries.count,&out); u16(entries.count,&out)
        u32(UInt32(central.count),&out); u32(start,&out); u16(0,&out)
        return out
    }
}

/// ISO 10303-21 (STEP AP214) export as manifold solid B-reps: planar faces
/// bounded by shared straight edges, one closed shell per connected body.
extension Array where Element == Face {
    func step(name:String = "MeshWorks",date:Date = Date()) -> Data {
        let mesh = IndexedMesh(self)
        let safe = String(name.unicodeScalars.filter { $0.isASCII && $0 != "'" && $0 != "\\" }.map(Character.init))
        var lines = [String]()
        var next = 1
        @discardableResult func add(_ entity:String) -> Int {
            lines.append("#\(next)=\(entity);")
            next += 1
            return next-1
        }
        func real(_ x:Float) -> String {
            var s = String(format:"%.6f",Double(x))
            while s.hasSuffix("0") { s.removeLast() }
            if s == "-0." { s = "0." }
            return s
        }
        func triple(_ v:SIMD3<Float>) -> String { "(\(real(v.x)),\(real(v.y)),\(real(v.z)))" }

        // Connected bodies: union-find over polygons sharing a vertex.
        var parent = [Int](0..<mesh.vertices.count)
        func find(_ x:Int) -> Int { var x = x; while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }; return x }
        for poly in mesh.polygons { for v in poly.dropFirst() { parent[find(Int(v))] = find(Int(poly[0])) } }
        var shells = [Int:[[UInt32]]]()
        for poly in mesh.polygons { shells[find(Int(poly[0])),default:[]].append(poly) }

        let context = add("APPLICATION_CONTEXT('automotive design')")
        add("APPLICATION_PROTOCOL_DEFINITION('international standard','automotive_design',2000,#\(context))")
        let productContext = add("PRODUCT_CONTEXT('',#\(context),'mechanical')")
        let product = add("PRODUCT('\(safe)','\(safe)','',(#\(productContext)))")
        add("PRODUCT_RELATED_PRODUCT_CATEGORY('part',$,(#\(product)))")
        let formation = add("PRODUCT_DEFINITION_FORMATION('','',#\(product))")
        let definitionContext = add("PRODUCT_DEFINITION_CONTEXT('part definition',#\(context),'design')")
        let definition = add("PRODUCT_DEFINITION('design','',#\(formation),#\(definitionContext))")
        let shape = add("PRODUCT_DEFINITION_SHAPE('','',#\(definition))")
        let length = add("(LENGTH_UNIT() NAMED_UNIT(*) SI_UNIT(.MILLI.,.METRE.))")
        let angle = add("(NAMED_UNIT(*) PLANE_ANGLE_UNIT() SI_UNIT($,.RADIAN.))")
        let solidAngle = add("(NAMED_UNIT(*) SI_UNIT($,.STERADIAN.) SOLID_ANGLE_UNIT())")
        let uncertainty = add("UNCERTAINTY_MEASURE_WITH_UNIT(LENGTH_MEASURE(1.E-04),#\(length),'distance_accuracy_value','confusion accuracy')")
        let geometry = add("(GEOMETRIC_REPRESENTATION_CONTEXT(3) GLOBAL_UNCERTAINTY_ASSIGNED_CONTEXT((#\(uncertainty))) GLOBAL_UNIT_ASSIGNED_CONTEXT((#\(length),#\(angle),#\(solidAngle))) REPRESENTATION_CONTEXT('Context3D','3D context'))")
        let origin = add("CARTESIAN_POINT('',(0.,0.,0.))")
        let axisZ = add("DIRECTION('',(0.,0.,1.))")
        let axisX = add("DIRECTION('',(1.,0.,0.))")
        let world = add("AXIS2_PLACEMENT_3D('',#\(origin),#\(axisZ),#\(axisX))")

        var solids = [Int]()
        for key in shells.keys.sorted() {
            guard let polys = shells[key] else { continue }
            var vertexIDs = [UInt32:Int]()
            func vertex(_ v:UInt32) -> Int {
                if let id = vertexIDs[v] { return id }
                let point = add("CARTESIAN_POINT('',\(triple(mesh.vertices[Int(v)])))")
                let id = add("VERTEX_POINT('',#\(point))")
                vertexIDs[v] = id
                return id
            }
            // One EDGE_CURVE per undirected edge; faces use it with a sense.
            var edgeIDs = [SIMD2<UInt32>:Int]()
            func edge(_ a:UInt32,_ b:UInt32) -> (Int,Bool) {
                let key = a < b ? SIMD2(a,b) : SIMD2(b,a)
                if let id = edgeIDs[key] { return (id,a == key.x) }
                let pa = mesh.vertices[Int(key.x)], pb = mesh.vertices[Int(key.y)]
                let d = pb-pa
                let len = simd_length(d)
                let start = add("CARTESIAN_POINT('',\(triple(pa)))")
                let dir = add("DIRECTION('',\(triple(len > 0 ? d/len : SIMD3(1,0,0))))")
                let vector = add("VECTOR('',#\(dir),\(real(Swift.max(len,1e-6))))")
                let line = add("LINE('',#\(start),#\(vector))")
                let id = add("EDGE_CURVE('',#\(vertex(key.x)),#\(vertex(key.y)),#\(line),.T.)")
                edgeIDs[key] = id
                return (id,a == key.x)
            }
            var faces = [Int]()
            for poly in polys {
                let pts = poly.map { mesh.vertices[Int($0)] }
                var n = SIMD3<Float>.zero
                for k in 2..<pts.count { n += simd_cross(pts[k-1]-pts[0],pts[k]-pts[0]) }
                guard simd_length(n) > 1e-12 else { continue }
                n = simd_normalize(n)
                var u = pts[1]-pts[0]
                u -= n*simd_dot(u,n)
                u = simd_length(u) > 1e-9 ? simd_normalize(u) : (abs(n.x) < 0.9 ? simd_normalize(simd_cross(n,SIMD3(1,0,0))) : simd_normalize(simd_cross(n,SIMD3(0,1,0))))
                let oriented = poly.indices.map { k -> Int in
                    let (id,same) = edge(poly[k],poly[(k+1)%poly.count])
                    return add("ORIENTED_EDGE('',*,*,#\(id),\(same ? ".T." : ".F."))")
                }
                let loop = add("EDGE_LOOP('',(\(oriented.map { "#\($0)" }.joined(separator:","))))")
                let bound = add("FACE_OUTER_BOUND('',#\(loop),.T.)")
                let p = add("CARTESIAN_POINT('',\(triple(pts[0])))")
                let z = add("DIRECTION('',\(triple(n)))")
                let x = add("DIRECTION('',\(triple(u)))")
                let placement = add("AXIS2_PLACEMENT_3D('',#\(p),#\(z),#\(x))")
                let plane = add("PLANE('',#\(placement))")
                faces.append(add("ADVANCED_FACE('',(#\(bound)),#\(plane),.T.)"))
            }
            guard !faces.isEmpty else { continue }
            let shell = add("CLOSED_SHELL('',(\(faces.map { "#\($0)" }.joined(separator:","))))")
            solids.append(add("MANIFOLD_SOLID_BREP('Body \(solids.count+1)',#\(shell))"))
        }
        let representation = add("ADVANCED_BREP_SHAPE_REPRESENTATION('\(safe)',(#\(world)\(solids.map { ",#\($0)" }.joined())),#\(geometry))")
        add("SHAPE_DEFINITION_REPRESENTATION(#\(shape),#\(representation))")

        let stamp = ISO8601DateFormatter().string(from:date)
        var out = "ISO-10303-21;\nHEADER;\nFILE_DESCRIPTION(('MeshWorks solid'),'2;1');\n"
        out += "FILE_NAME('\(safe).step','\(stamp)',(''),(''),'MeshWorks','MeshWorks','');\n"
        out += "FILE_SCHEMA(('AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }'));\nENDSEC;\nDATA;\n"
        out += lines.joined(separator:"\n")
        out += "\nENDSEC;\nEND-ISO-10303-21;\n"
        return Data(out.utf8)
    }
}
