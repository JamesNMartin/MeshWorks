import Foundation
import simd

typealias V = SIMD3<Float>
typealias P = SIMD2<Float>
let tolerance: Float = 0.0001

struct Face {
    var points: [V]
    var normal: V
    var id: Int
    var sourceID: Int?
    var bodySlot = 0
    init?(_ points: [V], _ id: Int) {
        guard points.count >= 3 else { return nil }
        var n = V.zero
        for i in 2..<points.count {
            n += cross(points[i-1]-points[0], points[i]-points[0])
        }
        guard length(n) > 1e-7 else { return nil }
        self.points = points
        self.normal = normalize(n)
        self.id = id
    }
    mutating func flip() {
        points.reverse()
        normal = -normal
    }
    var triangles: [[V]] {
        (2..<points.count).map { [points[0],points[$0-1],points[$0]] }
    }
}

// Convex polygons split by oriented boundary planes. The back leaf is solid.
final class BSP {
    var plane: Face?
    var surfaces = [Face]()
    var front: BSP?
    var back: BSP?
    init(_ faces: [Face]) { build(faces) }

    func split(_ faces: [Face], clipping: Bool,skipFirst:Bool = false) -> ([Face],[Face]) {
        guard let plane else { return (faces,[]) }
        var a = [Face](), b = [Face]()
        let normal = plane.normal,origin = plane.points[0]
        var distances = [Float]()
        for f in faces.dropFirst(skipFirst ? 1 : 0) {
            // Most polygons pass intact. Reuse one buffer per partition.
            distances.removeAll(keepingCapacity:true)
            var positive = false, negative = false
            for p in f.points {
                let d = dot(normal,p-origin)
                distances.append(d)
                if d>tolerance { positive = true }
                else if d < -tolerance { negative = true }
            }
            if !positive && !negative {
                if !clipping { surfaces.append(f) }
                else if dot(f.normal,plane.normal) > 0 { a.append(f) }
                else { b.append(f) }
            } else if !positive { b.append(f) }
            else if !negative { a.append(f) }
            else {
                var x = [V](), y = [V]()
                for i in f.points.indices {
                    let j = (i+1)%f.points.count
                    let d = distances[i], e = distances[j], p = f.points[i]
                    if d >= -tolerance { x.append(p) }
                    if d <= tolerance { y.append(p) }
                    if (d > tolerance && e < -tolerance) || (d < -tolerance && e > tolerance) {
                        let q = p + (f.points[j]-p)*(d/(d-e))
                        x.append(q)
                        y.append(q)
                    }
                }
                if var left = Face(x,f.id) { left.sourceID = f.sourceID; a.append(left) }
                if var right = Face(y,f.id) { right.sourceID = f.sourceID; b.append(right) }
            }
        }
        return (a,b)
    }
    // Curved features can create very deep trees. Use explicit stacks
    // so rebuilding on a worker thread does not exhaust its call stack.
    func build(_ faces: [Face]) {
        guard !faces.isEmpty else { return }
        var jobs = [(self,faces)]
        while let (node,batch) = jobs.popLast() {
            let newPlane = node.plane == nil
            if newPlane {
                let splitter = batch[0]
                node.plane = splitter
                node.surfaces.append(splitter)
            }
            let (a,b) = node.split(batch,clipping:false,skipFirst:newPlane)
            if !a.isEmpty {
                if node.front == nil { node.front = BSP([]) }
                jobs.append((node.front!,a))
            }
            if !b.isEmpty {
                if node.back == nil { node.back = BSP([]) }
                jobs.append((node.back!,b))
            }
        }
    }
    private func visit(_ action:(BSP)->Void) {
        var nodes = [self]
        while let node = nodes.popLast() {
            action(node)
            if let back = node.back { nodes.append(back) }
            if let front = node.front { nodes.append(front) }
        }
    }
    func invert() {
        visit { node in
            for i in node.surfaces.indices { node.surfaces[i].flip() }
            node.plane?.flip()
            (node.front,node.back) = (node.back,node.front)
        }
    }
    func outside(_ faces: [Face]) -> [Face] {
        var result = [Face]()
        var jobs = [(self,faces)]
        while let (node,batch) = jobs.popLast() {
            let (a,b) = node.split(batch,clipping:true)
            if !b.isEmpty, let child = node.back { jobs.append((child,b)) }
            if !a.isEmpty {
                if let child = node.front { jobs.append((child,a)) }
                else { result.append(contentsOf:a) }
            }
        }
        return result
    }
    func clip(to other: BSP) {
        visit { $0.surfaces = other.outside($0.surfaces) }
    }
    var all: [Face] {
        var result = [Face]()
        visit { result.append(contentsOf:$0.surfaces) }
        return result
    }
    deinit {
        var nodes = [BSP]()
        if let front { nodes.append(front) }
        if let back { nodes.append(back) }
        while let node = nodes.popLast() {
            if let child = node.front { nodes.append(child) }
            if let child = node.back { nodes.append(child) }
            node.front = nil
            node.back = nil
        }
    }

}

func combine(_ lhs: [Face], _ rhs: [Face], cut: Bool) -> [Face] {
    if lhs.isEmpty { return cut ? [] : rhs }
    if rhs.isEmpty { return lhs }
    let l = lhs.bounds, r = rhs.bounds
    if (l.high + V(repeating:tolerance) - r.low).min() < 0 ||
       (r.high + V(repeating:tolerance) - l.low).min() < 0 {
        return cut ? lhs : lhs + rhs
    }
    let a = BSP(lhs), b = BSP(rhs)
    if cut { a.invert() }
    a.clip(to:b)
    b.clip(to:a)
    b.invert()
    b.clip(to:a)
    b.invert()
    a.build(b.all)
    if cut { a.invert() }
    return a.all
}

enum Plane: String, Codable, CaseIterable {
    case top = "Top", front = "Front", right = "Right"
    func map(_ p: V) -> V {
        switch self {
        case .top: p
        case .front: V(p.x,-p.z,p.y)
        case .right: V(p.z,p.x,p.y)
        }
    }
}
enum Profile: String, Codable, CaseIterable {
    case rectangle = "Rectangle", circle = "Circle", slot = "Slot", hexagon = "Hexagon"
}
struct MirrorPlane: Codable {
    var plane:Plane
    var offset:Float = 0
    var faceNormal:V?
    var normal:V { faceNormal ?? plane.map(V(0,0,1)) }
    var name:String { faceNormal == nil ? plane.rawValue : "Face" }
    var valid:Bool { abs(offset) <= 50000 && abs(length(normal)-1) < 0.0001 }
    func direction(_ v:V) -> V { v-2*dot(v,normal)*normal }
    func point(_ p:V) -> V { p-2*(dot(p,normal)-offset)*normal }
}

struct Feature: Codable {
    var shape = Profile.rectangle
    var plane = Plane.top
    var center = P.zero
    var width: Float = 60
    var height: Float = 40
    var offset: Float = 0
    var depth: Float = 10
    var cut = false
    var suppressed = false
    var angle: Float = 0
    var count = 1
    var spacing: Float = 20
    // Optional so existing part documents retain their original extrusions.
    var revolution: Float?
    var patternArc: Float?
    var sketch: Sketch?
    enum Extent: String, Codable, CaseIterable {
        case blind = "Blind", symmetric = "Mid plane", through = "Through all"
    }
    var endCondition: Extent?
    var treatment: EdgeTreatment?
    var label: String?
    var loft: [LoftSection]?
    var sweepPath: SweepPath?
    var uid: UUID?
    var frame: Placement?
    var support: FaceLink?
    var mirror: MirrorPlane?
    var shell: Shell?
    var body:UUID?
    var boolean:BodyBoolean?
    var material:SolidMaterial?
    var hole:HoleSpec?
    var draft:Float?
    var patternLayout:PatternLayout?
    var axis: V { direction(V(0,0,1)) }
    var startZ: Float { endCondition == .symmetric ? offset-depth/2 : offset }
    var endZ: Float { startZ + depth }

    func resolved(against faces:[Face]) -> Feature {
        guard endCondition == .through, revolution == nil, !faces.isEmpty else { return self }
        let z = axis
        let base = origin
        var z0 = Float.infinity, z1 = -Float.infinity
        for face in faces {
            for p in face.points {
                let d = dot(p-base,z)
                z0 = min(z0,d)
                z1 = max(z1,d)
                if let mirror {
                    let reflected = dot(mirror.point(p)-base,z)
                    z0 = min(z0,reflected)
                    z1 = max(z1,reflected)
                }
            }
        }
        var copy = self
        copy.endCondition = .blind
        if let hole {
            // Keep the head on the picked face. Extend the pilot in the
            // drilling direction only and allow it to clear the last surface.
            let reach = depth < 0 ? offset-z0 : z1-offset
            copy.depth = (depth < 0 ? -1 : 1)*max(hole.shoulder(width)+1,reach+1)
            return copy
        }
        copy.offset = min(z0,z1)-1
        copy.depth = abs(z1-z0)+2
        return copy
    }

    func resizing(to magnitude:Float, fromStart:Bool) -> Feature? {
        guard boolean == nil,!advanced, magnitude >= 0.01, revolution == nil, endCondition != .through else { return nil }
        var next = self
        next.depth = depth < 0 ? -magnitude : magnitude
        if fromStart && endCondition != .symmetric { next.offset = endZ-next.depth }
        return next.valid ? next : nil
    }
    var name: String {
        if let label, !label.isEmpty { return label }
        if let boolean { return boolean.operation.rawValue }
        let repeats = patternCells.count > 1 ? " × \(activeCopies.count)" : ""
        if let hole { return (hole.thread?.rawValue ?? hole.kind.rawValue+" · Ø"+String(width))+repeats }
        let kind = shell != nil ? "Shell " : loft != nil ? "Loft " : sweepPath != nil ? "Sweep " : revolution == nil ? "" : "Revolved "
        return kind + (cut ? "Cut" : "Boss") + " · " + (sketch == nil ? shape.rawValue : "Sketch") + repeats
    }
    var extent: String {
        if let boolean { return boolean.keepTool ? "Keep tool" : "Consume tool" }
        if let loft { return "\(loft.count+1) sections" }
        if let sweepPath { return String(format:"%.2f mm path",sweepPath.distance) }
        if let revolution { return "\(revolution)°" }
        if endCondition == .through { return "Through all" }
        return "\(depth) mm"
    }
    var outline: [P] {
        let x = width/2, y = height/2
        var result = [P]()
        switch shape {
        case .rectangle: result = [P(-x,-y),P(x,-y),P(x,y),P(-x,y)]
        case .slot:
            if x == y {
                for i in 0..<48 {
                    let t = Float.pi*Float(i)/24
                    result.append(P(x*cos(t),x*sin(t)))
                }
                break
            }
            for side in 0...1 {
                for i in 0...24 {
                    let t = Float.pi*(Float(i)/24 + Float(side) - 0.5)
                    let shift = side == 0 ? x-y : y-x
                    result.append(P(shift+y*cos(t),y*sin(t)))
                }
            }
        case .circle,.hexagon:
            let n = shape == .hexagon ? 6 : 48
            for i in 0..<n {
                let t = 2*Float.pi*Float(i)/Float(n)
                result.append(P(x*cos(t),x*sin(t)))
            }
        }
        if let sketch { result = sketch.sampled ?? sketch.points }
        let t = angle * .pi/180
        return result.map { center + P(cos(t)*$0.x-sin(t)*$0.y,sin(t)*$0.x+cos(t)*$0.y) }
    }
    func solid(_ id:Int,copy:Int = 0,mirrored:Bool = false) -> [Face] {
        let result = sourceSolid(id,copy:copy)
        guard mirrored, let mirror else { return result }
        // Reflection changes handedness. Restore outward winding for the BSP.
        return result.map { source in
            var face = source
            face.points = source.points.reversed().map(mirror.point)
            face.normal = mirror.direction(source.normal)
            return face
        }
    }
    private func sourceSolid(_ id:Int,copy:Int) -> [Face] {
        let path = outline
        let caps: [[Int]]
        if let sketch {
            guard let triangles = sketch.triangles else { return [] }
            caps = triangles
        } else { caps = [Array(path.indices)] }
        let clockwise = (sketch?.signedArea ?? 1) < 0
        let transform = instanceTransform(copy:copy)
        func world(_ p: V) -> V { transform(p) }
        if shell != nil { return shellSolid(id,world:world) }
        if advanced { return railSolid(id,world:world) }
        if treatment != nil || draft != nil || hole != nil { return finishedSolid(id,world:world) }
        if let sweep = revolution {
            // Rotate the profile about local Y. Reuse the first ring at
            // 360° so there is no floating-point gap along the seam.
            let segments = Int(ceil(abs(sweep)/7.5))
            let full = abs(sweep) == 360
            let sign: Float = sweep < 0 ? -1 : 1
            let side: Float = path.contains(where: { $0.x < -tolerance }) ? -1 : 1
            func section(_ step: Int) -> [V] {
                let t = Float(step)*sweep*Float.pi/(180*Float(segments))
                return path.map { p in
                    let r: Float = abs(p.x) < tolerance ? 0 : p.x
                    return world(V(r*cos(t),p.y,offset+r*sin(t)))
                }
            }
            var result = [Face]()
            func emit(_ points: [V]) {
                if var f = Face(points,id) {
                    if side*sign < 0 { f.flip() }
                    result.append(f)
                }
            }
            let first = section(0)
            if !full { for cap in caps { emit(cap.reversed().map { first[$0] }) } }
            var prev = first
            for step in 1...segments {
                let next = full && step == segments ? first : section(step)
                for i in path.indices {
                    let j = (i+1)%path.count
                    var polygon = [prev[i],prev[j]]
                    if prev[j] != next[j] { polygon.append(next[j]) }
                    if prev[i] != next[i] { polygon.append(next[i]) }
                    if clockwise { polygon.reverse() }
                    emit(polygon)
                }
                prev = next
            }
            if !full { for cap in caps { emit(cap.map { prev[$0] }) } }
            return result
        }
        func ring(_ z: Float) -> [V] {
            path.map { world(V($0.x,$0.y,z)) }
        }
        let low = ring(min(startZ,endZ)), high = ring(max(startZ,endZ))
        var faces: [Face?] = []
        for cap in caps {
            faces.append(Face(cap.reversed().map { low[$0] },id))
            faces.append(Face(cap.map { high[$0] },id))
        }
        for i in path.indices {
            let j = (i+1)%path.count
            var side = [low[i],low[j],high[j],high[i]]
            if clockwise { side.reverse() }
            faces.append(Face(side,id))
        }
        return faces.compactMap { $0 }
    }
}
extension Array where Element == Feature {
    func rebuild() -> [Face] { rebuildBodies().faces }
}
extension Array where Element == Face {
    var bounds: (low:V,high:V) {
        var low = V(repeating:.infinity), high = -low
        for f in self {
            for p in f.points {
                low = simd_min(low,p)
                high = simd_max(high,p)
            }
        }
        return (low,high)
    }
    var volume: Float {
        var v: Double = 0
        for f in self {
            for t in f.triangles { v += dot(SIMD3<Double>(t[0]),cross(SIMD3<Double>(t[1]),SIMD3<Double>(t[2])))/6 }
        }
        return Float(abs(v))
    }
    func stl() -> Data {
        var data = Data(count:80)
        func append<T>(_ x:T) { Swift.withUnsafeBytes(of:x) { data.append(contentsOf:$0) } }
        append(UInt32(reduce(0) { $0 + $1.points.count-2 }))
        for f in self {
            for t in f.triangles {
                for v in [f.normal]+t { append(v.x); append(v.y); append(v.z) }
                append(UInt16(0))
            }
        }
        return data
    }
}

// Group collinear segments before comparing normals. A Boolean split may
// leave multiple short segments along one unsplit neighboring polygon.
private struct LineKey: Hashable {
    let direction: SIMD3<Int32>
    let origin: SIMD3<Int32>
}
private struct Interval {
    var direction: V
    var origin: V
    var events: [(t:Float,index:Int,enter:Bool)] = []
}

struct SurfaceNormals {
    private var byPoint: [SIMD3<Int32>:[V]] = [:]
    private static func key(_ p:V) -> SIMD3<Int32> {
        SIMD3<Int32>((p*10000).rounded(.toNearestOrAwayFromZero))
    }
    init(_ faces:[Face]) {
        for face in faces {
            for p in face.points {
                let k = Self.key(p)
                if byPoint[k]?.contains(where:{ dot($0,face.normal) > 0.999999 }) != true {
                    byPoint[k,default:[]].append(face.normal)
                }
            }
        }
    }
    func at(_ p:V, on face:Face) -> V {
        guard let normals = byPoint[Self.key(p)], normals.count > 1 else { return face.normal }
        var sum = V.zero
        for normal in normals where dot(normal,face.normal) > 0.977 { sum += normal }
        return length_squared(sum) > 0.01 ? normalize(sum) : face.normal
    }
}

extension Array where Element == Face {
    func boundaries(viewDirection:V? = nil,merge:Bool = false) -> [(V,V)] {
        var lines = [LineKey:Interval]()
        for (index,f) in enumerated() {
            for i in f.points.indices {
                let p = f.points[i], q = f.points[(i+1)%f.points.count]
                guard length(q-p) > tolerance else { continue }
                var d = normalize(q-p)
                let axis = abs(d.x) > 0.001 ? d.x : (abs(d.y) > 0.001 ? d.y : d.z)
                if axis < 0 { d = -d }
                let o = p-dot(p,d)*d
                let k = LineKey(direction:SIMD3<Int32>((d*1000).rounded(.toNearestOrAwayFromZero)),
                                origin:SIMD3<Int32>((o*100).rounded(.toNearestOrAwayFromZero)))
                let u = lines[k]?.direction ?? d
                let a = dot(p,u), b = dot(q,u)
                lines[k,default:Interval(direction:d,origin:o)].events.append((Swift.min(a,b),index,true))
                lines[k]?.events.append((Swift.max(a,b),index,false))
            }
        }
        var edges = [(V,V)]()
        for line in lines.values {
            var active = Set<Int>()
            let startIndex = edges.count
            var previous: Float?
            for (t,index,enter) in line.events.sorted(by:{ $0.t < $1.t }) {
                if let start = previous, t-start > 0.001, let first = active.first {
                    let visible = active.count == 1 || active.contains { i in
                        if let viewDirection {
                            let a = dot(self[first].normal,viewDirection)
                            let b = dot(self[i].normal,viewDirection)
                            if (a > 0.00001) != (b > 0.00001) { return true }
                        }
                        return self[i].id != self[first].id || dot(self[i].normal,self[first].normal) < 0.977
                    }
                    if visible {
                        let a = line.origin+start*line.direction,b = line.origin+t*line.direction
                        if merge,edges.count>startIndex,length(edges[edges.count-1].1-a)<tolerance {
                            edges[edges.count-1].1 = b
                        } else { edges.append((a,b)) }
                    }
                }
                if enter { active.insert(index) } else { active.remove(index) }
                previous = t
            }
        }
        return edges
    }
}

extension Feature {
    var valid: Bool {
        if !holeValid || (draft != nil && draftEnd() == nil) { return false }
        if createsBody && (cut || boolean != nil) { return false }
        if let boolean {
            return boolean.tool != bodyID && support == nil && !advanced && !cut && shell == nil && treatment == nil && mirror == nil
        }
        if mirror?.valid == false { return false }
        if frame?.valid == false { return false }
        if endCondition == .through && (!cut || revolution != nil) { return false }
        if let sketch, !sketch.valid { return false }
        if !railValid { return false }
        if treatment != nil && finishedRings() == nil { return false }
        if shell != nil && shellLoops() == nil { return false }
        guard patternValid else { return false }
        if let sweep = revolution {
            guard (0.01...360).contains(abs(sweep) ) else { return false }
            let path = outline
            if path.contains(where: { $0.x < -tolerance }) && path.contains(where: { $0.x > tolerance }) { return false }
        }
        let values = [width,height,depth,offset,center.x,center.y,angle,spacing]
        return values.allSatisfy { abs($0) <= 5000 } && width >= 0.01 && height >= 0.01 &&
            abs(depth) >= 0.01 && (1...12).contains(count) && (shape != .slot || width >= height)
    }
}

func readPart(at url: URL) throws -> [Feature] {
    let data = try Data(contentsOf:url)
    let features = try JSONDecoder().decode([Feature].self,from:data)
    guard features.allSatisfy(\.valid),let resolved = features.supported() else { throw CocoaError(.fileReadCorruptFile) }
    return resolved.steps
}

extension Feature {
    static func onFace(_ hit:V,normal:V,shape:Profile) -> Feature? {
        guard length(normal) > 0.99 else { return nil }
        guard let plane = Plane.allCases.first(where:{ abs(dot($0.map(V(0,0,1)),normal)) > 0.999999 }) else {
            let x = abs(normal.z) < 0.98 ? cross(V(0,0,1),normal) : V(1,0,0)
            return Feature(shape:shape,frame:.basis(origin:hit,x:x,z:normal))
        }
        let axis = plane.map(V(0,0,1))
        return Feature(shape:shape,plane:plane,offset:dot(hit,axis),depth:dot(normal,axis) > 0 ? 10 : -10)
    }
    func drawn(from start:P,to end:P) -> Feature {
        var result = self
        let d = abs(end-start)
        result.center = (start+end)/2
        result.width = max(0.1,d.x)
        result.height = max(0.1,d.y)
        if shape == .slot { result.height = min(result.width,result.height) }
        if shape == .circle || shape == .hexagon { result.center = start; result.width = 2*length(d) }
        return result
    }
    func project(_ origin:V,direction:V) -> P? {
        let denominator = dot(axis,direction)
        guard abs(denominator) > 0.05 else { return nil }
        let local = origin-self.origin
        let point = local+direction*((offset-dot(axis,local))/denominator)
        return P(dot(u,point),dot(v,point))
    }
}

struct RulerSegment {
    let a,b:V
    var distance:Float { length(b-a) }
    var direction:V { normalize(b-a) }
    func closest(_ p:V) -> V {
        guard distance>tolerance else { return a }
        return a+direction*max(0,min(distance,dot(p-a,direction)))
    }
    func gap(to edge:RulerSegment) -> RulerSegment {
        // If the common perpendicular leaves either segment the closest
        // finite pair must include at least one endpoint.
        var pairs = [RulerSegment(a:a,b:edge.closest(a)),RulerSegment(a:b,b:edge.closest(b)),
                     RulerSegment(a:closest(edge.a),b:edge.a),RulerSegment(a:closest(edge.b),b:edge.b)]
        if distance>tolerance,edge.distance>tolerance {
            let u = D3(direction),v = D3(edge.direction),w = D3(edge.a)-D3(a)
            let n = cross(u,v),den = dot(n,n)
            if den>1e-14 {
                let s = Float(dot(cross(w,v),n)/den),t = Float(dot(cross(w,u),n)/den)
                if (0...distance).contains(s),(0...edge.distance).contains(t) {
                    pairs.append(RulerSegment(a:a+s*direction,b:edge.a+t*edge.direction))
                }
            }
        }
        return pairs.min { $0.distance<$1.distance }!
    }
    static func angle(_ u:V,_ v:V) -> Float {
        atan2(length(cross(u,v)),abs(dot(u,v)))*180/Float.pi
    }
}

struct PatternLayout:Codable,Equatable {
    var rows = 1
    var rowPitch:Float = 20
    var direction:Float = 0
    var pivot = P.zero
    var keepOrientation = false
    var skipped = Set<Int>()
    var fixedSpan = false
    var stagger = false

    // Preserve the original single-row IDs. A fixed stride prevents a
    // column-count change from silently retargeting a dependent sketch.
    static let stride = 12
    static let limit = 36
}

extension Feature {
    var layoutOptions:PatternLayout { patternLayout ?? PatternLayout() }
    var patternRows:Int { patternArc == nil ? layoutOptions.rows : 1 }
    var patternCells:[Int] {
        guard (1...12).contains(count),(1...12).contains(patternRows) else { return [] }
        return (0..<patternRows).flatMap { row in
            (0..<count).map { row*PatternLayout.stride+$0 }
        }
    }
    var activeCopies:[Int] { patternCells.filter { !layoutOptions.skipped.contains($0) } }
    var patternValid:Bool {
        let spec = layoutOptions
        guard (1...12).contains(count),(1...12).contains(spec.rows),count*patternRows<=PatternLayout.limit,
              abs(spec.direction)<=360,abs(spec.rowPitch)<=5000,abs(spec.pivot.x)<=5000,abs(spec.pivot.y)<=5000,
              spec.skipped.allSatisfy({ $0>0 && $0<144 }) else { return false }
        if let arc = patternArc { return (0.01...360).contains(abs(arc)) && spec.rows == 1 }
        if spec.fixedSpan && count<2 { return false }
        return spec.rows == 1 || abs(spec.rowPitch)>=0.01
    }
    var patternTitle:String {
        if patternArc != nil { return "Circular" }
        if patternRows > 1 { return "Grid \(count) × \(patternRows)" }
        return "Linear"
    }
    var patternDirection:P {
        let a = Double(layoutOptions.direction)*Double.pi/180
        return P(Float(cos(a)),Float(sin(a)))
    }
    mutating func editPattern(_ change:(inout PatternLayout)->Void) {
        var spec = layoutOptions
        change(&spec)
        patternLayout = spec
    }
    var useSpan:Bool { patternArc == nil && layoutOptions.fixedSpan }
    func resizingPattern(columns:Int,rows:Int) -> Feature? {
        guard (1...12).contains(columns),(1...12).contains(rows),columns*rows<=PatternLayout.limit else { return nil }
        var f = self
        if useSpan {
            guard columns>=2 else { return nil }
            f.spacing = spacing*Float(count-1)/Float(columns-1)
            if rows>1 && patternRows>1 {
                let pitch = layoutOptions.rowPitch*Float(patternRows-1)/Float(rows-1)
                f.editPattern { $0.rowPitch = pitch }
            }
        }
        f.count = columns
        if rows != patternRows { f.editPattern { $0.rows = rows } }
        return f.valid ? f : nil
    }
    func togglingCopy(_ id:Int) -> Feature? {
        guard id != 0,patternCells.contains(id) else { return nil }
        var f = self
        f.editPattern { spec in
            if !spec.skipped.insert(id).inserted { spec.skipped.remove(id) }
        }
        return f
    }

    func instanceTransform(copy:Int) -> (V)->V {
        if copy == 0 { return { [self] in map($0) } }
        let spec = layoutOptions
        if let arc = patternArc {
            let intervals = abs(arc) == 360 ? count : max(count-1,1)
            let a = Double(copy)*Double(arc)*Double.pi/(180*Double(intervals))
            let c = Float(cos(a)),s = Float(sin(a))
            let pivot = spec.pivot
            if spec.keepOrientation {
                let origin = pathOrigin
                let x = origin.x-pivot.x,y = origin.y-pivot.y
                let shift = V(x*(c-1)-y*s,x*s+y*(c-1),0)
                return { [self] in map($0+shift) }
            }
            return { [self] p in
                let x = p.x-pivot.x,y = p.y-pivot.y
                return map(V(pivot.x+x*c-y*s,pivot.y+x*s+y*c,p.z))
            }
        }
        let d = patternDirection
        let col = Float(copy%PatternLayout.stride),row = Float(copy/PatternLayout.stride)
        let stagger:Float = spec.stagger && (copy/PatternLayout.stride)%2 == 1 ? 0.5 : 0
        let delta = d*((col+stagger)*spacing)+P(-d.y,d.x)*(row*spec.rowPitch)
        let shift = V(delta.x,delta.y,0)
        return { [self] in map($0+shift) }
    }
    func instancePoint(_ p:V,copy:Int) -> V { instanceTransform(copy:copy)(p) }
    func instances(_ body:(Int,Bool)->Void) {
        let copies = activeCopies
        for i in copies { body(i,false) }
        if mirror != nil { for i in copies { body(i,true) } }
    }
}

extension Feature {
    var patternLevel:Float { cut || revolution != nil || advanced ? startZ : endZ }
    var patternPivot:V { map(V(layoutOptions.pivot.x,layoutOptions.pivot.y,patternLevel)) }
    func patternAnchor(_ copy:Int) -> V {
        let p = pathOrigin
        return instancePoint(V(p.x,p.y,patternLevel),copy:copy)
    }
}
