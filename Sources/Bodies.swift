import Foundation
import simd

extension UUID {
    // Older documents implicitly route all operations to the first solid.
    static let primarySolid = UUID(uuid:(0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0))
}

struct BodyBoolean:Codable {
    enum Operation:String,Codable,CaseIterable {
        case union = "Union", subtract = "Subtract", intersect = "Intersect"
    }
    var operation:Operation
    var tool:UUID
    var keepTool = false
    /// Indent: subtract the tool grown outward by this clearance (mm).
    var clearance:Float? = nil
}

extension Array where Element == Face {
    /// Grow a closed body outward by `d`: each vertex moves so every distinct
    /// face plane around it shifts by `d` (least squares over those normals,
    /// exact where three planes meet, as at box corners).
    func grown(by d:Float) -> [Face] {
        guard d != 0 else { return self }
        func key(_ p:V) -> SIMD3<Int32> { SIMD3<Int32>((p*10000).rounded(.toNearestOrAwayFromZero)) }
        let moves = offsetMoves(by:d)
        return compactMap { f in
            guard var g = Face(f.points.map { $0+(moves[key($0)] ?? .zero) },f.id) else { return nil }
            g.sourceID = f.sourceID; g.bodySlot = f.bodySlot
            return g
        }
    }
    /// Per-vertex move so every distinct face plane at the vertex shifts by d.
    func offsetMoves(by d:Float) -> [SIMD3<Int32>:V] {
        func key(_ p:V) -> SIMD3<Int32> { SIMD3<Int32>((p*10000).rounded(.toNearestOrAwayFromZero)) }
        var normals = [SIMD3<Int32>:[V]]()
        for f in self {
            let n = normalize(f.normal)
            for p in f.points where normals[key(p)]?.contains(where:{ dot($0,n) > 0.9999 }) != true {
                normals[key(p),default:[]].append(n)
            }
        }
        var moves = [SIMD3<Int32>:V]()
        for (k,ns) in normals {
            // Solve (ΣnnT) δ = Σ n·d; regularise for edges/flat points.
            var m = simd_float3x3(0), rhs = V.zero
            for n in ns { m += simd_float3x3(columns:(n*n.x,n*n.y,n*n.z)); rhs += n*d }
            let avg = normalize(ns.reduce(V.zero,+))
            let eps:Float = 1e-5
            m += simd_float3x3(diagonal:V(repeating:eps))
            rhs += avg*d*eps
            var delta = m.inverse*rhs
            if !(delta.x.isFinite && delta.y.isFinite && delta.z.isFinite) || length(delta) > abs(d)*20 { delta = avg*d }
            moves[k] = delta
        }
        return moves
    }
}

extension Feature {
    var bodyID:UUID { body ?? .primarySolid }
    var createsBody:Bool { body != nil && body == uid }
}

struct BodyLayout {
    var order = [UUID]()
    var consumed = Set<UUID>()
    var suppressed = Set<UUID>()
    var inactive = Set<Int>()
    var available:[UUID] { order.filter { !consumed.contains($0) && !suppressed.contains($0) } }
    func name(_ id:UUID) -> String {
        guard let i = order.firstIndex(of:id) else { return "Main body" }
        return "Body \(i+1)"
    }

    mutating func add(_ step:Feature,index:Int) -> Bool {
        let id = step.bodyID
        if step.uid == .primarySolid || consumed.contains(id) { return false }
        if step.createsBody {
            guard !step.cut,step.boolean == nil,!order.contains(id) else { return false }
            order.append(id)
            if inactive.contains(index) { suppressed.insert(id) }
        } else if id == .primarySolid && step.boolean == nil {
            if !step.cut && !order.contains(id) && !inactive.contains(index) { order.append(id) }
        } else if !order.contains(id) { return false }
        if suppressed.contains(id) { inactive.insert(index) }
        if let op = step.boolean {
            guard id != op.tool,order.contains(op.tool),!consumed.contains(op.tool) else { return false }
            if suppressed.contains(op.tool) { inactive.insert(index) }
            if !inactive.contains(index) && !op.keepTool { consumed.insert(op.tool) }
        }
        return true
    }
}

func commonSolid(_ lhs:[Face],_ rhs:[Face]) -> [Face] {
    guard !lhs.isEmpty,!rhs.isEmpty else { return [] }
    let a = lhs.bounds,b = rhs.bounds
    guard (simd_min(a.high,b.high)-simd_max(a.low,b.low)).min() > tolerance else { return [] }
    let left = BSP(lhs),right = BSP(rhs)
    left.invert()
    right.clip(to:left)
    right.invert()
    left.clip(to:right)
    right.clip(to:left)
    left.build(right.all)
    left.invert()
    return left.all
}

struct BodyResult {
    var solids = [UUID:[Face]]()
    var order = [UUID]()
    var errors = [Int:String]()
    var ids:[UUID] { order.filter { solids[$0]?.isEmpty == false } }
    var faces:[Face] {
        let keys = ids
        if keys.count == 1,let first = keys.first,first == .primarySolid { return solids[first] ?? [] }
        var result = [Face]()
        for id in keys {
            let slot = order.firstIndex(of:id) ?? 0
            for var face in solids[id] ?? [] {
                face.bodySlot = slot
                result.append(face)
            }
        }
        return result
    }
}

extension Array where Element == Feature {
    func rebuildBodies() -> BodyResult { rebuildBodies(after:0,startingWith:BodyResult()) }

    fileprivate func rebuildBodies(after prefix:Int,startingWith base:BodyResult) -> BodyResult {
        guard let resolved = supported() else { return BodyResult(errors:[0:"Missing or reordered body or face reference."]) }
        var result = base
        result.order = resolved.layout.order
        for i in resolved.steps.indices.dropFirst(prefix) where !resolved.inactive.contains(i) {
            let source = resolved.steps[i]
            let id = source.bodyID
            if let parent = source.sheetParent, resolved.steps.contains(where:{ $0.uid == parent && $0.sheet?.flattened == true }) { continue }
            var target = result.solids.removeValue(forKey:id) ?? []
            if let op = source.bodyOp {
                let from = op.source == id ? target : result.solids[op.source] ?? []
                if from.isEmpty { result.errors[i] = "That body has no solid." }
                else if op.kind == .scale {
                    let scaled = op.scaled(from,id:i)
                    if op.source == id { target = scaled } else { result.solids[op.source] = scaled }
                } else if op.kind == .delete {
                    if op.source == id { target = [] } else { result.solids[op.source] = [] }
                } else {
                    for copy in op.copies(from,id:i) where !copy.isEmpty { target = target.isEmpty ? copy : combine(target,copy,cut:false) }
                }
                result.solids[id] = target
                continue
            }
            if let mf = source.moveFace {
                if target.isEmpty { result.errors[i] = "Move Face needs a solid before it." }
                else if let moved = mf.apply(target,id:i) { target = moved }
                else { result.errors[i] = "Only a flat face can be moved, and not further than through the part." }
                result.solids[id] = target
                continue
            }
            if let del = source.deleteFace {
                if target.isEmpty { result.errors[i] = "Delete Face needs a solid before it." }
                else if let healed = del.apply(target,id:i) { target = healed }
                else { result.errors[i] = "That face can't be deleted and filled: its openings must be flat." }
                result.solids[id] = target
                continue
            }
            if let draft = source.faceDraft {
                if target.isEmpty { result.errors[i] = "Draft needs a solid before it." }
                else { target = draft.apply(target) }
                result.solids[id] = target
                continue
            }
            if let split = source.splitBody {
                if let (behind,front) = split.apply(result.solids[split.source] ?? []) {
                    result.solids[split.source] = behind
                    target = front.map { var f = $0; f.sourceID = f.sourceID ?? f.id; f.id = i; return f }
                } else { result.errors[i] = "The plane doesn't cut through that body." }
                result.solids[id] = target
                continue
            }
            if let move = source.bodyMove {
                if let from = move.copyOf {
                    let original = result.solids[from] ?? []
                    if original.isEmpty { result.errors[i] = "Copy needs a body with a solid." }
                    else { target = move.apply(original).map { var f = $0; f.sourceID = f.sourceID ?? f.id; f.id = i; return f } }
                } else if target.isEmpty { result.errors[i] = "Move needs a solid before it." }
                else { target = move.apply(target) }
                result.solids[id] = target
                continue
            }
            if let flex = source.flex {
                if target.isEmpty { result.errors[i] = "Flex needs a solid before it." }
                else { target = flex.apply(target) }
                result.solids[id] = target
                continue
            }
            if let op = source.boolean {
                guard !target.isEmpty,let input = result.solids[op.tool],!input.isEmpty else {
                    result.solids[id] = target
                    result.errors[i] = "Both inputs must contain a solid."
                    continue
                }
                // Tool surfaces on the result select the Boolean history step.
                // Keep source provenance for mates even when the tool is retained.
                let tool = input.map { face -> Face in
                    var copy = face
                    copy.sourceID = face.sourceID ?? face.id
                    copy.id = i
                    return copy
                }
                let combined:[Face]
                switch op.operation {
                case .union: combined = combine(target,tool,cut:false)
                case .subtract: combined = combine(target,op.clearance.map { tool.grown(by:$0) } ?? tool,cut:true)
                case .intersect: combined = commonSolid(target,tool)
                }
                if combined.isEmpty || combined.volume <= 0.00001 {
                    result.errors[i] = "The operation would leave no solid. Check the overlap and target."
                } else if op.operation == .subtract && abs(combined.volume-target.volume) < 0.00001 {
                    result.errors[i] = "The tool does not remove material from this body."
                } else {
                    target = combined
                    if !op.keepTool { result.solids.removeValue(forKey:op.tool) }
                }
            } else {
                let f = source.resolved(against:target)
                if f.contours?.isEmpty == false { f.combineRegions(i,into:&target) }
                else if f.thin != nil, let loop = f.thinLoop {
                    var g = f
                    g.thin = nil
                    g.contours = [loop]
                    g.combineRegions(i,into:&target)
                }
                else { f.combineInstances(i,into:&target) }
                for tab in f.sheetTabFeatures where tab.valid { tab.combineInstances(i,into:&target) }
                for extra in f.mountingBossFeatures where extra.valid { extra.combineInstances(i,into:&target) }
                for cut in f.sheetCutFeatures where cut.valid { cut.combineInstances(i,into:&target) }
                // A side flange is fused after its sheet's flat cuts, so cut
                // it again where it overlaps them (as SolidWorks would).
                if let parent = source.sheetParent, let sheetStep = resolved.steps.first(where:{ $0.uid == parent }) {
                    for cut in sheetStep.sheetCutFeatures where cut.valid { cut.combineInstances(i,into:&target) }
                }
            }
            result.solids[id] = target
        }
        return result
    }
    var bodyLayout:BodyLayout { supported()?.layout ?? BodyLayout() }
}

struct SolidMaterial:Codable,Equatable {
    var name:String
    var density:Double // g/cm³
    var valid:Bool { density.isFinite && density > 0 && density <= 1000 }
    static let samples = [
        SolidMaterial(name:"Aluminum",density:2.70),
        SolidMaterial(name:"Steel",density:7.85),
        SolidMaterial(name:"Brass",density:8.50),
        SolidMaterial(name:"Titanium",density:4.51),
        SolidMaterial(name:"ABS",density:1.04),
        SolidMaterial(name:"PLA",density:1.24)
    ]
}

extension Array where Element == Feature {
    func material(for id:UUID) -> SolidMaterial? {
        first { $0.bodyID == id && $0.material?.valid == true }?.material
    }
    mutating func assign(_ material:SolidMaterial?,to id:UUID) {
        guard material?.valid != false,let root = firstIndex(where:{ $0.bodyID == id && !$0.cut && $0.boolean == nil }) else { return }
        for i in indices where self[i].bodyID == id { self[i].material = nil }
        self[root].material = material
    }
}

typealias D3 = SIMD3<Double>

struct SolidMeasure {
    let volume,area:Double
    let centroid,low,high:D3
    let moments:D3 // volume moments of inertia at centroid, mm⁵
    init?(_ faces:[Face]) {
        guard !faces.isEmpty else { return nil }
        let bounds = faces.bounds
        low = D3(bounds.low)
        high = D3(bounds.high)
        let origin = (low+high)/2
        var first = D3.zero,second = D3.zero
        var total = 0.0,surface = 0.0
        // Signed tetrahedra around a nearby reference preserve cavity orientation
        // and avoid subtracting large world coordinates in the inertia integral.
        for face in faces {
            let a = D3(face.points[0])-origin
            for i in 2..<face.points.count {
                let b = D3(face.points[i-1])-origin,c = D3(face.points[i])-origin
                surface += length(cross(b-a,c-a))/2
                let v = dot(a,cross(b,c))/6
                total += v
                let sum = a+b+c
                first += sum*(v/4)
                let squares = a*a+b*b+c*c
                second += (squares+sum*sum)*(v/20)
            }
        }
        guard abs(total)>1e-10,total.isFinite,surface.isFinite else { return nil }
        let center = first/total
        centroid = origin+center
        volume = abs(total)
        area = surface
        let variance = simd_max(second/total-center*center,D3.zero)
        moments = D3(variance.y+variance.z,variance.x+variance.z,variance.x+variance.y)*volume
    }
}

struct MassReport {
    struct Row {
        let name:String
        let shape:SolidMeasure
        let material:SolidMaterial?
        var mass:Double? { material.flatMap { $0.valid ? $0.density*shape.volume/1000 : nil } }
    }
    let rows:[Row]
    let volume,area:Double
    let size,center:D3
    let mass:Double?
    let inertia:D3?
    init?(_ rows:[Row]) {
        guard let base = rows.first else { return nil }
        self.rows = rows
        let volume = rows.reduce(0) { $0+$1.shape.volume }
        self.volume = volume
        area = rows.reduce(0) { $0+$1.shape.area }
        let lo = rows.reduce(base.shape.low) { simd_min($0,$1.shape.low) }
        let hi = rows.reduce(base.shape.high) { simd_max($0,$1.shape.high) }
        size = hi-lo
        let weighted = rows.allSatisfy { $0.mass != nil }
        let total = weighted ? rows.compactMap(\.mass).reduce(0,+) : volume
        mass = weighted ? total : nil
        var sum = D3.zero
        for row in rows {
            let weight = weighted ? (row.mass ?? 0) : row.shape.volume
            sum += row.shape.centroid*weight
        }
        let center = sum/total
        self.center = center
        var tensor = D3.zero
        for row in rows {
            guard let m = row.mass else { continue }
            let d = row.shape.centroid-center
            let shift = D3(repeating:dot(d,d))-d*d
            tensor += (row.shape.moments/row.shape.volume+shift)*m
        }
        inertia = weighted ? tensor : nil
    }
    var csv:String {
        var output = "Body,Material,Density_g_cm3,Volume_mm3,Area_mm2,Mass_g,Center_kind,X_mm,Y_mm,Z_mm,SizeX_mm,SizeY_mm,SizeZ_mm,Ixx_g_mm2,Iyy_g_mm2,Izz_g_mm2\r\n"
        func line(_ name:String,_ material:SolidMaterial?,_ data:MassReport) -> String {
            func num(_ x:Double?) -> String { x.map { String($0) } ?? "" }
            func quoted(_ value:String) -> String {
                let safe = "=+-@".contains(value.first ?? " ") ? "'"+value : value
                return "\""+safe.replacingOccurrences(of:"\"",with:"\"\"")+"\""
            }
            var fields = [quoted(name),quoted(material?.name ?? ""),num(material?.density),num(data.volume),num(data.area),num(data.mass),data.mass == nil ? "Volume" : "Mass"]
            for i in 0..<3 { fields.append(num(data.center[i])) }
            for i in 0..<3 { fields.append(num(data.size[i])) }
            for i in 0..<3 { fields.append(num(data.inertia?[i])) }
            return fields.joined(separator:",")+"\r\n"
        }
        for row in rows {
            if let data = MassReport([row]) { output += line(row.name,row.material,data) }
        }
        if rows.count>1 { output += line("Total",nil,self) }
        return output
    }
}

extension Feature {
    // A disjoint union is just the concatenation of its closed shells.
    // Feed these to the BSP together to avoid splitting the whole model
    // again for each cut. Flush on touching bounds or large input meshes.
    func combineInstances(_ index:Int,into target:inout [Face]) {
        if patternCells.count == 1 && mirror == nil {
            target = combine(target,solid(index),cut:cut)
            return
        }
        var pending = [Face]()
        var boxes = [(low:V,high:V)]()
        func flush() {
            guard !pending.isEmpty else { return }
            target = combine(target,pending,cut:cut)
            pending = []
            boxes.removeAll(keepingCapacity:true)
        }
        instances { copy,reflected in
            let shell = solid(index,copy:copy,mirrored:reflected)
            guard !shell.isEmpty else { return }
            let bounds = shell.bounds
            if pending.count+shell.count>2048 || boxes.contains(where:{ box in
                let overlap = simd_min(bounds.high,box.high)-simd_max(bounds.low,box.low)
                return overlap.min() >= -tolerance
            }) { flush() }
            pending.append(contentsOf:shell)
            boxes.append(bounds)
        }
        flush()
    }
}

// Owned by one edit session and accessed only on the serial model worker.
// Dependencies can only point backward. Keep the unchanged history prefix
// while still resolving all links and rebuilding every downstream feature.
final class BodyPreview: @unchecked Sendable {
    // All mutable state is confined to this lock. Snapshot arrays are values.
    private let lock = NSLock()
    private let before,after:[Feature]
    private var cached:BodyResult?
    init(part:[Feature],editing:Int?) {
        let index = editing ?? part.count
        before = Array(part.prefix(index))
        after = Array(part.dropFirst(index+1))
    }
    func render(_ replacement:Feature?) -> BodyResult {
        let base = lock.withLock { () -> BodyResult in
            if let cached { return cached }
            let result = before.rebuildBodies()
            if result.solids.values.reduce(0,{ $0+$1.count })<=50000 { cached = result }
            return result
        }
        guard let replacement else { return base }
        let history = before+[replacement]+after
        return history.rebuildBodies(after:before.count,startingWith:base)
    }
}

extension Array where Element == Feature {
    /// Solid bodies that exist before step `index` (all steps when nil), in
    /// creation order with their Design Tree names: Up to body targets.
    func bodies(before index:Int?) -> [(id:UUID,name:String)] {
        let end = Swift.min(index ?? count, count)
        var ids = [UUID]()
        for step in self[0..<end] where !step.isReference && !step.cut && step.boolean == nil && !ids.contains(step.bodyID) { ids.append(step.bodyID) }
        // Same names as the tree's Bodies menu and the editor captions.
        let layout = Array(self[0..<end]).bodyLayout
        return ids.map { ($0,layout.name($0)) }
    }
}

extension Array where Element == Face {
    /// Faces smoothly connected to face `start` (shared edges whose normals
    /// differ by less than ~12°, same feature id): a picked "face" that may
    /// be made of many facets.
    func smoothPatch(from start:Int) -> [Face] {
        guard indices.contains(start) else { return [] }
        func key(_ p:V) -> SIMD3<Int32> { SIMD3<Int32>((p*10000).rounded(.toNearestOrAwayFromZero)) }
        var byEdge = [[SIMD3<Int32>]:[Int]]()
        for (i,f) in enumerated() {
            for k in f.points.indices {
                let a = key(f.points[k]), b = key(f.points[(k+1)%f.points.count])
                byEdge[[a,b].sorted { ($0.x,$0.y,$0.z) < ($1.x,$1.y,$1.z) },default:[]].append(i)
            }
        }
        var seen:Set<Int> = [start], queue = [start]
        while let i = queue.popLast() {
            let f = self[i]
            for k in f.points.indices {
                let a = key(f.points[k]), b = key(f.points[(k+1)%f.points.count])
                for j in byEdge[[a,b].sorted { ($0.x,$0.y,$0.z) < ($1.x,$1.y,$1.z) }] ?? [] where !seen.contains(j) {
                    if self[j].id == f.id && dot(normalize(self[j].normal),normalize(f.normal)) > 0.977 { seen.insert(j); queue.append(j) }
                }
            }
        }
        return seen.sorted().map { self[$0] }
    }
    /// Thicken an open patch into a closed solid: the patch offset by `t`
    /// along its (smoothed) normals, the original reversed underneath, and
    /// walls along the patch's boundary. Negative `t` thickens inward.
    func thickened(by t:Float,id:Int) -> [Face]? {
        guard !isEmpty, t.isFinite, abs(t) >= 0.01 else { return nil }
        func key(_ p:V) -> SIMD3<Int32> { SIMD3<Int32>((p*10000).rounded(.toNearestOrAwayFromZero)) }
        let moves = offsetMoves(by:t)
        func moved(_ p:V) -> V { p+(moves[key(p)] ?? .zero) }
        var out = [Face]()
        var edges = [(V,V)]()
        var count = [[SIMD3<Int32>]:Int]()
        for f in self {
            let top = t > 0 ? f.points.map(moved) : f.points
            let bottom = t > 0 ? f.points : f.points.map(moved)
            if let g = Face(top,id) { out.append(g) }
            if let g = Face(bottom.reversed(),id) { out.append(g) }
            for k in f.points.indices {
                let a = f.points[k], b = f.points[(k+1)%f.points.count]
                count[[key(a),key(b)],default:0] += 1
                edges.append((a,b))
            }
        }
        // Boundary edges: used once, with no reverse twin. The wall runs
        // a→b on the lower sheet so it faces outward.
        for (a,b) in edges where count[[key(b),key(a)]] == nil && count[[key(a),key(b)]] == 1 {
            let lo = t > 0 ? (a,b) : (moved(a),moved(b)), hi = t > 0 ? (moved(a),moved(b)) : (a,b)
            if let g = Face([lo.0,lo.1,hi.1,hi.0],id) { out.append(g) }
        }
        return out.volume > 0 ? out : nil
    }
}

/// Face fillet between two planar faces (not necessarily sharing an edge):
/// a rolling ball of `radius` touching both planes. A concave corner gets
/// material added; a convex one is rounded off. Runs along the planes'
/// intersection over the length both faces cover.
enum FaceFillet {
    /// Axis, circle and covered arc of a cylinder patch (normals square to
    /// the axis), or nil.
    static func fitCylinder(_ points:[V],_ normals:[V]) -> (axis:V,base:V,R:Float,e1:V,e2:V,full:Bool,start:Float,sweep:Float)? {
        guard points.count >= 6, normals.count >= 3 else { return nil }
        let units = normals.map { normalize($0) }
        var m = simd_float3x3(0)
        for u in units { m += simd_float3x3(rows:[u*u.x,u*u.y,u*u.z]) }
        let inv = (m+simd_float3x3(diagonal:V(repeating:1e-3))).inverse
        var axis = normalize(V(0.31,0.57,0.76))
        for _ in 0..<40 { let w = inv*axis; guard simd_length(w) > 1e-12, w.x.isFinite else { return nil }; axis = normalize(w) }
        guard units.allSatisfy({ abs(dot($0,axis)) < 0.05 }) else { return nil }
        let (e1,e2) = Cam.basis(axis)
        let q = points.map { P(dot($0,e1),dot($0,e2)) }
        var mm = simd_double3x3(0), rhs = SIMD3<Double>(0,0,0)
        for p in q {
            let row = SIMD3<Double>(Double(p.x),Double(p.y),1), z = Double(p.x*p.x+p.y*p.y)
            mm += simd_double3x3(rows:[row*row.x,row*row.y,row*row.z]); rhs += row*z
        }
        guard abs(mm.determinant) > 1e-9 else { return nil }
        let sol = mm.inverse*rhs
        let c2 = P(Float(sol.x/2),Float(sol.y/2))
        let R = sqrt(Swift.max(0,Float(sol.z)+simd_length_squared(c2)))
        guard R > 0.1, q.allSatisfy({ abs(simd_length($0-c2)-R) < Swift.max(0.05,R*0.03) }) else { return nil }
        let angles = q.map { atan2($0.y-c2.y,$0.x-c2.x) }.sorted()
        let gaps = zip(angles,angles.dropFirst()).map { $1-$0 }+[angles[0]+2*Float.pi-angles[angles.count-1]]
        guard let widest = gaps.indices.max(by:{ gaps[$0] < gaps[$1] }) else { return nil }
        let full = gaps[widest] < Float.pi/6
        return (axis,e1*c2.x+e2*c2.y,R,e1,e2,full,full ? 0 : angles[(widest+1)%angles.count],full ? 2*Float.pi : 2*Float.pi-gaps[widest])
    }
    /// Two cylinders meeting (a tee, a pin into a tube): the branch is the
    /// thinner one; round it, each line along its side meets the other
    /// cylinder where the corner is solved between the two side normals.
    static func cylindersFeature(a pointsA:[V],normalsA:[V],pickA:V,normalA:V,b pointsB:[V],normalsB:[V],pickB:V,normalB:V,radius r:Float) -> Feature? {
        guard r > 0, r < 1000, var A = fitCylinder(pointsA,normalsA), var B = fitCylinder(pointsB,normalsB) else { return nil }
        var pa = pickA, pb = pickB, na = normalA, nb = normalB
        if B.R > A.R { swap(&A,&B); swap(&pa,&pb); swap(&na,&nb) }
        guard abs(dot(A.axis,B.axis)) < 0.97, B.R < A.R*0.98 else { return nil }
        func radialA(_ p:V) -> V { let d = p-A.base; return d-A.axis*dot(d,A.axis) }
        let outA: Float = dot(na,radialA(pa)) > 0 ? 1 : -1
        let outB: Float = { let d = pb-B.base; return dot(nb,d-B.axis*dot(d,B.axis)) > 0 ? 1 : -1 }()
        let sPick = dot(pb-B.base,B.axis)
        func station(_ t:Float) -> (X:V,nA:V,nB:V)? {
            let radial = B.e1*cos(t)+B.e2*sin(t)
            let p0 = B.base+radial*B.R
            // |radialA(p0 + axisB·s)| = R_A: a quadratic in s.
            let u = radialA(p0), w = B.axis-A.axis*dot(B.axis,A.axis)
            let qa = dot(w,w), qb = 2*dot(u,w), qc = dot(u,u)-A.R*A.R
            let disc = qb*qb-4*qa*qc
            guard qa > 1e-6, disc >= 0 else { return nil }
            let roots = [(-qb+sqrt(disc))/(2*qa),(-qb-sqrt(disc))/(2*qa)]
            let s = roots.min { abs($0-sPick) < abs($1-sPick) }!
            let X = p0+B.axis*s
            return (X,normalize(radialA(X))*outA,radial*outB)
        }
        // Concave or convex, decided at the station nearest the first tap.
        let probes = (0..<72).compactMap { k in station(B.start+B.sweep*Float(k)/72) }
        guard let s0 = probes.min(by:{ simd_length($0.X-pa) < simd_length($1.X-pa) }) else { return nil }
        let concave = dot(pa-s0.X,s0.nB) > 0
        let sigma: Float = concave ? 1 : -1
        let count = Swift.max(8,Int((B.sweep/(Float.pi/48)).rounded(.up)))
        var rings = [[V]]()
        for k in 0...(B.full ? count-1 : count) {
            guard let (X,n1,n2) = station(B.start+B.sweep*Float(k)/Float(count)) else { return nil }
            let c = dot(n1,n2)
            guard abs(c) < 0.985 else { return nil }
            let C = X+(n1+n2)*(sigma*r/(1+c))
            let t1 = C-n1*(sigma*r), t2 = C-n2*(sigma*r)
            let a = t1-C, b = t2-C
            let ang = acos(Swift.max(-1,Swift.min(1,dot(normalize(a),normalize(b)))))
            let ax = normalize(cross(a,b))
            var ring = [concave ? X : X+normalize(X-C)*0.2, concave ? t1 : t1+n1*0.2]
            for j in 1..<12 { ring.append(C+simd_quatf(angle:ang*Float(j)/12,axis:ax).act(a)) }
            ring.append(concave ? t2 : t2+n2*0.2)
            rings.append(ring)
        }
        return meshFeature(rings,closed:B.full,cut:!concave,radius:r)
    }
    /// Joins section rings into a closed, outward mesh feature.
    static func meshFeature(_ rings:[[V]],closed full:Bool,cut:Bool,radius r:Float) -> Feature? {
        guard rings.count >= 2 else { return nil }
        var tris = [[V]]()
        let w = rings[0].count
        for k in 0..<(full ? rings.count : rings.count-1) {
            let A = rings[k], B = rings[(k+1)%rings.count]
            for j in 0..<w { let j2 = (j+1)%w; tris.append([A[j],A[j2],B[j2]]); tris.append([A[j],B[j2],B[j]]) }
        }
        if !full {
            for (ring,flip) in [(rings[0],true),(rings[rings.count-1],false)] {
                for j in 1..<(w-1) { tris.append(flip ? [ring[0],ring[j+1],ring[j]] : [ring[0],ring[j],ring[j+1]]) }
            }
        }
        let volume = tris.reduce(Float(0)) { $0+dot($1[0],cross($1[1],$1[2]))/6 }
        if volume < 0 { tris = tris.map { [$0[0],$0[2],$0[1]] } }
        var f = Feature()
        f.mesh = tris
        f.cut = cut
        f.uid = UUID()
        f.label = String(format:"Face fillet R%g",r)
        return f.valid ? f : nil
    }
    /// A flat face meeting a cylinder at any tilt: the corner is solved at
    /// stations round the (elliptical) meeting curve, each in the plane
    /// across the curve, and the sections are joined into a closed mesh
    /// (added when concave, cut when convex). Full or partial cylinders.
    static func tiltedFeature(plane:[V],planePick:V,planeNormal:V,cylinder:[V],cylinderNormals:[V],cylinderPick:V,cylinderNormal:V,radius r:Float) -> Feature? {
        let n = normalize(planeNormal)
        guard r > 0, r < 1000, plane.count >= 3, cylinder.count >= 6, cylinderNormals.count >= 3,
              plane.allSatisfy({ abs(dot($0-planePick,n)) < 0.05 }) else { return nil }
        // Axis: a cone's normals all make the same angle with it (a
        // cylinder's 90°), so their tips lie in a plane square to it: the
        // smallest spread of the normals about their mean.
        let units = cylinderNormals.map { normalize($0) }
        let mean = units.reduce(V.zero,+)/Float(units.count)
        var m = simd_float3x3(0)
        for v in units { let u = v-mean; m += simd_float3x3(rows:[u*u.x,u*u.y,u*u.z]) }
        // Smallest eigenvector of Σ n nᵀ, by inverse iteration.
        let inv = (m+simd_float3x3(diagonal:V(repeating:1e-3))).inverse
        var axis = normalize(V(0.31,0.57,0.76))
        for _ in 0..<40 { let w = inv*axis; guard simd_length(w) > 1e-12, w.x.isFinite else { return nil }; axis = normalize(w) }
        // Every normal at the same angle to the axis (a true cylinder or cone).
        let along = dot(mean,axis)
        guard units.allSatisfy({ abs(dot($0,axis)-along) < 0.05 }) else { return nil }
        if dot(axis,n) < 0 { axis = -axis }
        let tilt = dot(axis,n)
        guard tilt > 0.26 else { return nil }   // within ~75° of square to the face
        // Square cases use the exact revolved version.
        if tilt > 0.9998 { return nil }
        let (e1,e2) = Cam.basis(axis)
        let q = cylinder.map { P(dot($0,e1),dot($0,e2)) }
        var mm = simd_double3x3(0), rhs = SIMD3<Double>(0,0,0)
        for p in q {
            let row = SIMD3<Double>(Double(p.x),Double(p.y),1), z = Double(p.x*p.x+p.y*p.y)
            mm += simd_double3x3(rows:[row*row.x,row*row.y,row*row.z]); rhs += row*z
        }
        guard abs(mm.determinant) > 1e-9 else { return nil }
        let sol = mm.inverse*rhs
        let c2 = P(Float(sol.x/2),Float(sol.y/2))
        // Radius as a line along the axis (sloped for a cone).
        let hs = cylinder.map { dot($0,axis) }, rs = q.map { simd_length($0-c2) }
        let hm = hs.reduce(0,+)/Float(hs.count), rm = rs.reduce(0,+)/Float(rs.count)
        let shh = zip(hs,hs).map { ($0-hm)*($1-hm) }.reduce(0,+)
        let slope = shh < 1e-4 ? 0 : zip(hs,rs).map { ($0-hm)*($1-rm) }.reduce(0,+)/shh
        guard rm > 0.1, abs(slope) < 3, zip(hs,rs).allSatisfy({ abs(rm+slope*($0-hm)-$1) < Swift.max(0.05,rm*0.03) }) else { return nil }
        let angles = q.map { atan2($0.y-c2.y,$0.x-c2.x) }.sorted()
        let gaps = zip(angles,angles.dropFirst()).map { $1-$0 }+[angles[0]+2*Float.pi-angles[angles.count-1]]
        guard let widest = gaps.indices.max(by:{ gaps[$0] < gaps[$1] }) else { return nil }
        let full = gaps[widest] < Float.pi/6
        let start = full ? 0 : angles[(widest+1)%angles.count]
        let sweep = full ? 2*Float.pi : 2*Float.pi-gaps[widest]
        let base = e1*c2.x+e2*c2.y
        let outward: Float = { let d = cylinderPick-base; return dot(cylinderNormal,d-axis*dot(d,axis)) > 0 ? 1 : -1 }()
        // Point on the side where it meets the face, and the side's normal.
        func station(_ t:Float) -> (X:V,N:V) {
            let radial = e1*cos(t)+e2*sin(t)
            let r0 = rm-slope*hm
            let h = dot(planePick-base-radial*r0,n)/(tilt+slope*dot(radial,n))
            return (base+axis*h+radial*(r0+slope*h),normalize(radial-axis*slope)*outward)
        }
        // Concave or convex, decided where the flat face was tapped.
        let near = (0..<72).map { start+sweep*Float($0)/72 }.min { simd_length(station($0).X-planePick) < simd_length(station($1).X-planePick) }!
        let s0 = station(near)
        let concave = dot(planePick-s0.X,s0.N) > 0
        let sigma: Float = concave ? 1 : -1
        let count = Swift.max(8,Int((sweep/(Float.pi/48)).rounded(.up)))
        let arcSteps = 12
        var rings = [[V]]()
        for k in 0...(full ? count-1 : count) {
            let (X,n2) = station(start+sweep*Float(k)/Float(count))
            let c = dot(n,n2)
            guard abs(c) < 0.985 else { return nil }
            let C = X+(n+n2)*(sigma*r/(1+c))
            let t1 = C-n*(sigma*r), t2 = C-n2*(sigma*r)
            let a = t1-C, b = t2-C
            let ang = acos(Swift.max(-1,Swift.min(1,dot(normalize(a),normalize(b)))))
            let ax = normalize(cross(a,b))
            var ring = [concave ? X : X+normalize(X-C)*0.2, concave ? t1 : t1+n*0.2]
            for j in 1..<arcSteps { ring.append(C+simd_quatf(angle:ang*Float(j)/Float(arcSteps),axis:ax).act(a)) }
            ring.append(concave ? t2 : t2+n2*0.2)
            rings.append(ring)
        }
        var tris = [[V]]()
        let w = rings[0].count
        for k in 0..<(full ? rings.count : rings.count-1) {
            let A = rings[k], B = rings[(k+1)%rings.count]
            for j in 0..<w { let j2 = (j+1)%w; tris.append([A[j],A[j2],B[j2]]); tris.append([A[j],B[j2],B[j]]) }
        }
        if !full {
            for (ring,flip) in [(rings[0],true),(rings[rings.count-1],false)] {
                for j in 1..<(w-1) { tris.append(flip ? [ring[0],ring[j+1],ring[j]] : [ring[0],ring[j],ring[j+1]]) }
            }
        }
        // Outward winding: positive enclosed volume.
        let volume = tris.reduce(Float(0)) { $0+dot($1[0],cross($1[1],$1[2]))/6 }
        if volume < 0 { tris = tris.map { [$0[0],$0[2],$0[1]] } }
        var f = Feature()
        f.mesh = tris
        f.cut = !concave
        f.uid = UUID()
        f.label = String(format:"Face fillet R%g",r)
        return f.valid ? f : nil
    }
    /// A flat face meeting a cylinder whose axis is along the flat face's
    /// normal (a boss on a plate, a hole through it): the planar corner
    /// solved in the (radius, height) section and revolved about the axis.
    /// Full cylinders only.
    static func cylinderFeature(plane:[V],planePick:V,planeNormal:V,cylinder:[V],cylinderPick:V,cylinderNormal:V,radius r:Float) -> Feature? {
        let a = normalize(planeNormal)
        guard r > 0, r < 1000, plane.count >= 3, cylinder.count >= 6,
              plane.allSatisfy({ abs(dot($0-planePick,a)) < 0.05 }) else { return nil }
        // The cylinder's circle, seen along the axis (least-squares fit).
        let (bu,bv) = Cam.basis(a)
        let q = cylinder.map { P(dot($0,bu),dot($0,bv)) }
        var m = simd_double3x3(0), rhs = SIMD3<Double>(0,0,0)
        for p in q {
            let row = SIMD3<Double>(Double(p.x),Double(p.y),1), z = Double(p.x*p.x+p.y*p.y)
            m += simd_double3x3(rows:[row*row.x,row*row.y,row*row.z]); rhs += row*z
        }
        guard abs(m.determinant) > 1e-9 else { return nil }
        let sol = m.inverse*rhs
        let c2 = P(Float(sol.x/2),Float(sol.y/2))
        // Radius as a straight line in height: constant for a cylinder,
        // sloped for a cone (a drafted boss, a countersink).
        let hs = cylinder.map { dot($0,a) }, rs = q.map { simd_length($0-c2) }
        let hm = hs.reduce(0,+)/Float(hs.count), rm = rs.reduce(0,+)/Float(rs.count)
        let shh = zip(hs,hs).map { ($0-hm)*($1-hm) }.reduce(0,+)
        let slope = shh < 1e-4 ? 0 : zip(hs,rs).map { ($0-hm)*($1-rm) }.reduce(0,+)/shh
        guard abs(slope) < 3, zip(hs,rs).allSatisfy({ abs(rm+slope*($0-hm)-$1) < Swift.max(0.05,rm*0.03) }) else { return nil }
        // The angles the patch covers: a full turn (no gap over 30°) or the
        // arc from the end of its widest gap round to its start.
        let angles = q.map { atan2($0.y-c2.y,$0.x-c2.x) }.sorted()
        let gaps = zip(angles,angles.dropFirst()).map { $1-$0 }+[angles[0]+2*Float.pi-angles[angles.count-1]]
        guard let widest = gaps.indices.max(by:{ gaps[$0] < gaps[$1] }) else { return nil }
        let full = gaps[widest] < Float.pi/6
        let arcStart = angles[(widest+1)%angles.count], arcEnd = angles[widest]
        let sweepDegrees = full ? 360 : (2*Float.pi-gaps[widest])*180/Float.pi
        guard sweepDegrees > 5 else { return nil }
        let h0 = dot(planePick,a)
        let R = rm+slope*(h0-hm)
        guard R > 0.1 else { return nil }
        let origin = bu*c2.x+bv*c2.y+a*h0
        // Section frame: x = distance from the axis, z = height above the face.
        func section(_ p:V) -> V { let d = p-origin, h = dot(d,a); return V(simd_length(d-a*h),0,h) }
        let outward: Float = dot(cylinderNormal,cylinderPick-origin-a*dot(cylinderPick-origin,a)) > 0 ? 1 : -1
        let p1 = section(planePick), p2 = section(cylinderPick)
        // The same rolling-ball corner as two flat faces, in the section.
        // The side's line in the section is x = R + slope·z.
        let n1 = V(0,0,1), n2 = normalize(V(outward,0,-outward*slope))
        let c = dot(n1,n2)
        let X = V(R,0,0)
        let concave = dot(p1-X,n2) > 0
        let sigma:Float = concave ? 1 : -1
        let C = X+(n1+n2)*(sigma*r/(1+c))
        let t1 = C-n1*(sigma*r), t2 = C-n2*(sigma*r)
        _ = p2
        // Arc t1 → t2 about C the short way, in the x–z plane.
        let a0 = atan2(t1.z-C.z,t1.x-C.x)
        var da = atan2(t2.z-C.z,t2.x-C.x)-a0
        if da > Float.pi { da -= 2*Float.pi } else if da < -Float.pi { da += 2*Float.pi }
        var region = [X,t1]
        let steps = Swift.max(4,Int((abs(da)/(Float.pi/24)).rounded(.up)))
        for k in 1..<steps {
            let t = a0+da*Float(k)/Float(steps)
            region.append(C+V(cos(t),0,sin(t))*r)
        }
        region.append(t2)
        if !concave {
            // Cutting tools overshoot so no sliver is left.
            let out = normalize(X-C)*0.2
            region[0] = X+out; region[1] = t1+n1*0.2; region[region.count-1] = t2+n2*0.2
        }
        guard region.allSatisfy({ $0.x > 0.01 }) else { return nil }
        // Sketch y = the axis, x = radial; revolve about sketch Y. A partial
        // ring starts at whichever arc end makes the revolve turn across the
        // patch (checked against the arc's middle direction).
        func make(_ startAngle:Float) -> Feature? {
            var f = Feature(plane:.top)
            let ux = bu*cos(startAngle)+bv*sin(startAngle), uz = normalize(cross(ux,a))
            f.frame = Placement.basis(origin:origin,x:ux,z:uz)
            guard dot(f.frame!.rotation.act(V(0,1,0)),a) > 0.999 else { return nil }
            f.sketch = Sketch(region.map { P($0.x,$0.z) })
            f.revolution = sweepDegrees
            f.depth = 10
            return f
        }
        var chosen = full ? make(0) : nil
        if !full {
            let mid = arcStart+(2*Float.pi-gaps[widest])/2
            let midDir = bu*cos(mid)+bv*sin(mid)
            for start in [arcStart,arcEnd] {
                guard let g = make(start) else { continue }
                let pts = [g].rebuild().flatMap(\.points)
                guard !pts.isEmpty else { continue }
                let c = pts.reduce(V.zero,+)/Float(pts.count)-origin
                if dot(c-a*dot(c,a),midDir) > 0 { chosen = g; break }
            }
        }
        guard var f = chosen else { return nil }
        f.cut = !concave
        f.uid = UUID()
        f.label = String(format:"Face fillet R%g",r)
        return f.valid ? f : nil
    }
    static func feature(face1:[V],pick1:V,normal1:V,face2:[V],pick2:V,normal2:V,radius r:Float) -> Feature? {
        let n1 = normalize(normal1), n2 = normalize(normal2)
        let c = dot(n1,n2)
        guard r > 0, r < 1000, abs(c) < 0.985, !face1.isEmpty, !face2.isEmpty else { return nil }
        let L = normalize(cross(n1,n2))
        let d1 = dot(n1,pick1), d2 = dot(n2,pick2)
        let X = ((d1-d2*c)*n1+(d2-d1*c)*n2)/(1-c*c)
        // Concave when face 1 runs away from the corner along +n2 (into free space beside face 2).
        let concave = dot(pick1-X,n2) > 0
        let sigma:Float = concave ? 1 : -1
        let C = X+(n1+n2)*(sigma*r/(1+c))
        let t1 = C-n1*(sigma*r), t2 = C-n2*(sigma*r)
        // Overlap of both faces along the corner line.
        let s1 = face1.map { dot($0-X,L) }, s2 = face2.map { dot($0-X,L) }
        let lo = max(s1.min()!,s2.min()!), hi = min(s1.max()!,s2.max()!)
        guard hi-lo > 0.01 else { return nil }
        // Arc from t1 to t2 about C, the short way.
        let a = t1-C, b = t2-C
        let sweep = acos(max(-1,min(1,dot(normalize(a),normalize(b)))))
        let steps = max(2,Int((sweep/(Float.pi/24)).rounded(.up)))
        let axis = normalize(cross(a,b))
        var region = [X,t1]
        for k in 1..<steps {
            let q = simd_quatf(angle:sweep*Float(k)/Float(steps),axis:axis)
            region.append(C+q.act(a))
        }
        region.append(t2)
        // Cutting tools overshoot the faces a little so no sliver is left.
        if !concave {
            let out = normalize(X-C)*0.2
            region[0] = X+out
            region[1] = t1+n1*0.2
            region[region.count-1] = t2+n2*0.2
        }
        var f = Feature(plane:.top)
        let u = normalize(t1-X)
        let pad:Float = concave ? 0 : 0.2
        let origin = X+L*(lo-pad)
        f.frame = Placement.basis(origin:origin,x:u,z:L)
        let ax = f.frame!.rotation.act(V(1,0,0)), ay = f.frame!.rotation.act(V(0,1,0))
        f.sketch = Sketch(region.map { p in P(dot(p-X,ax),dot(p-X,ay)) })
        f.depth = hi-lo+2*pad
        f.cut = !concave
        f.uid = UUID()
        f.label = String(format:"Face fillet R%g",r)
        return f.valid ? f : nil
    }
}

/// SolidWorks mates inside a part (Move/Copy Body with mate constraints):
/// tap a face on the body to move, then a face on another body; the first
/// body turns and slides the least it can to satisfy the mate, saved as a
/// Body-Move step.
enum BodyMate {
    enum Kind: String, CaseIterable {
        case coincident = "Coincident", distance = "Distance", parallel = "Parallel", concentric = "Concentric"
        case perpendicular = "Perpendicular", angle = "Angle"
        /// A round face (picked first) resting on a flat one.
        case tangent = "Tangent"
    }
    /// A picked face: a plane (point, outward normal) or, for a curved face
    /// that fits a cylinder, its axis (`axis`, through `center`).
    struct Pick {
        var point: V
        var normal: V
        var axis: V?
        var center: V?
        var radius: Float?
        var isCylinder: Bool { axis != nil }
    }
    /// The face at `start` and the faces smoothly joined to it.
    static func pick(_ faces:[Face],start:Int,hit:V) -> Pick {
        let n = normalize(faces[start].normal)
        let patch = faces.smoothPatch(from:start)
        let normals = patch.map { normalize($0.normal) }
        if normals.contains(where:{ dot($0,n) < 0.995 }),
           let c = FaceFillet.fitCylinder(patch.flatMap(\.points),normals), c.R > 1e-3 {
            let axis = normalize(c.axis)
            let base = c.base+axis*dot(hit-c.base,axis)
            return Pick(point:hit,normal:n,axis:axis,center:base,radius:c.R)
        }
        return Pick(point:hit,normal:n)
    }
    static func kinds(_ a:Pick,_ b:Pick) -> [Kind] {
        switch (a.isCylinder,b.isCylinder) {
        case (true,true): return [.concentric]
        case (false,false): return [.coincident,.distance,.parallel,.perpendicular,.angle]
        case (true,false): return [.tangent]
        default: return []
        }
    }
    /// Turn taking direction `u` onto `v` (axis, degrees).
    static func turn(_ u:V,_ v:V) -> (axis:V,degrees:Float) {
        let c = Swift.max(-1,Swift.min(1,dot(normalize(u),normalize(v))))
        if c > 1-1e-6 { return (V(0,0,1),0) }
        if c < -1+1e-6 { return (Cam.basis(u).0,180) }
        return (normalize(cross(u,v)),acos(c)*180/Float.pi)
    }
    /// The move that puts `moving` against `target`, or nil when the mate
    /// doesn't fit these faces or already holds.
    /// `distance` is mm for Distance and degrees for Angle.
    static func move(_ moving:Pick,to target:Pick,kind:Kind,distance:Float = 0) -> BodyMove? {
        guard kinds(moving,target).contains(kind), distance.isFinite, abs(distance) <= 50000 else { return nil }
        if kind == .angle, !(0...180).contains(distance) { return nil }
        /// The part of `d` square to `n` (any square direction if none).
        func across(_ d:V,_ n:V) -> V {
            let p = d-n*dot(d,n)
            return length(p) > 1e-4 ? normalize(p) : Cam.basis(n).0
        }
        let t: V, from: V, pivot: V
        switch kind {
        case .concentric:
            guard let a = moving.axis, let b = target.axis, let c = moving.center else { return nil }
            from = a; t = dot(a,b) >= 0 ? b : -b; pivot = c
        case .parallel:
            from = moving.normal; t = dot(moving.normal,target.normal) >= 0 ? target.normal : -target.normal; pivot = moving.point
        case .coincident,.distance:
            from = moving.normal; t = -target.normal; pivot = moving.point
        case .perpendicular,.angle:
            let theta = (kind == .perpendicular ? 90 : distance)*Float.pi/180
            from = moving.normal; t = normalize(target.normal*cos(theta)+across(moving.normal,target.normal)*sin(theta)); pivot = moving.point
        case .tangent:
            guard let a = moving.axis, let c = moving.center else { return nil }
            from = a; t = across(a,target.normal); pivot = c
        }
        let (axis,degrees) = turn(from,t)
        let translation: V
        switch kind {
        case .concentric:
            let d = target.center!-pivot
            translation = d-t*dot(d,t)
        case .parallel,.perpendicular,.angle:
            translation = .zero
        case .tangent:
            let n = target.normal
            translation = n*(dot(n,target.point-pivot)+(moving.radius ?? 0))
        case .coincident,.distance:
            let n = target.normal
            translation = n*(dot(n,target.point-pivot)+(kind == .distance ? distance : 0))
        }
        let m = BodyMove(translation:length(translation) < 1e-5 ? .zero : translation,axis:axis,angle:abs(degrees) < 1e-4 ? 0 : degrees,pivot:pivot)
        return m.valid ? m : nil
    }
}

extension BodyMate {
    /// Same-body mate: the step to move for a face made by step `index`,
    /// its sketch when it is drawn from one. Nil when that step is placed
    /// by something else (a face or plane it's attached to) or can't move.
    static func movableStep(_ part:[Feature],index:Int) -> Int? {
        guard part.indices.contains(index) else { return nil }
        var k = index
        if let p = part[k].profile, let s = part.firstIndex(where:{ $0.uid == p }) { k = s }
        let f = part[k]
        guard f.support == nil, f.planeRef == nil, f.mesh == nil, f.bodyMove == nil, f.splitBody == nil,
              f.boolean == nil, f.sketch3D == nil, !f.isPlane, f.surfaceMesh == nil else { return nil }
        return k
    }
    /// `f` with its placement carried by `m` (turn about the pivot, then slide).
    static func moved(_ f:Feature,by m:BodyMove) -> Feature {
        let q = simd_quatf(angle:m.angle*Float.pi/180,axis:m.axis)
        let r = f.frame?.rotation ?? simd_quatf(ix:0,iy:0,iz:0,r:1)
        var g = f
        var frame = Placement()
        frame.translation = q.act(f.origin-m.pivot)+m.pivot+m.translation
        frame.orientation = simd_normalize(q*r).vector
        g.frame = frame
        return g
    }
}

struct BodyOp: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case mirror = "Mirror", linear = "Linear pattern", circular = "Circular pattern", delete = "Delete", scale = "Scale" }
    var kind: Kind
    var source: UUID
    /// Mirror: a point on the plane. Circular: a point on the axis.
    var point = V.zero
    /// Mirror: plane normal. Linear: direction. Circular: axis.
    var direction = V(0,0,1)
    /// Pattern: instances including the original (2–100).
    var count = 2
    /// Linear: spacing (mm). Circular: angle between instances (°).
    var spacing: Float = 10
    /// Scale: X, Y, Z factors about `point` (nil: about the body's centre).
    var factors: V?
    var aboutCentre: Bool?
    var valid: Bool {
        guard abs(length(direction)-1) < 1e-3, [point.x,point.y,point.z,spacing].allSatisfy(\.isFinite), length(point) < 100000 else { return false }
        switch kind {
        case .linear: return (2...100).contains(count) && spacing != 0 && abs(spacing) <= 5000
        case .circular: return (2...100).contains(count) && spacing != 0 && abs(spacing) <= 360
        case .scale: return factors.map { f in [f.x,f.y,f.z].allSatisfy { $0.isFinite && $0 >= 0.001 && $0 <= 1000 } } ?? false
        default: return true
        }
    }
    /// The copies of `faces` this step adds (mirror: one; pattern: count−1).
    func copies(_ faces:[Face],id:Int) -> [[Face]] {
        func relabel(_ f:Face,_ pts:[V]) -> Face? {
            guard var g = Face(pts,id) else { return nil }
            g.sourceID = f.sourceID ?? f.id
            return g
        }
        switch kind {
        case .delete,.scale: return []
        case .mirror:
            let n = normalize(direction)
            return [faces.compactMap { f in relabel(f,f.points.reversed().map { $0-2*dot($0-point,n)*n }) }]
        case .linear:
            return (1..<count).map { k in
                let t = normalize(direction)*spacing*Float(k)
                return faces.compactMap { f in relabel(f,f.points.map { $0+t }) }
            }
        case .circular:
            return (1..<count).map { k in
                let q = simd_quatf(angle:spacing*Float(k)*Float.pi/180,axis:normalize(direction))
                return faces.compactMap { f in relabel(f,f.points.map { q.act($0-point)+point }) }
            }
        }
    }
}

extension BodyOp {
    /// SolidWorks Scale: the body stretched by `factors` about `point`
    /// (or its bounding-box centre).
    func scaled(_ faces:[Face],id:Int) -> [Face] {
        let f = factors ?? V(1,1,1)
        let b = faces.bounds
        let c = aboutCentre == true ? (b.low+b.high)/2 : point
        return faces.compactMap { face in
            guard var g = Face(face.points.map { c+($0-c)*f },face.id) else { return nil }
            g.sourceID = face.sourceID; g.bodySlot = face.bodySlot
            return g
        }
    }
}

/// SolidWorks Sensor: a measured value of the whole part (all solid bodies)
/// compared with a limit; it alerts when the value goes past it.
struct Sensor: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case mass = "Mass", volume = "Volume", area = "Surface area", sizeX = "Size X", sizeY = "Size Y", sizeZ = "Size Z"
        var unit: String { switch self { case .mass: "g"; case .volume: "mm³"; case .area: "mm²"; default: "mm" } }
    }
    var kind: Kind
    /// Alert when the value is above the limit (false: below it).
    var above = true
    var limit: Double
    var valid: Bool { limit.isFinite && abs(limit) <= 1e12 }
    /// The measured value, or nil (mass of a body with no material, or no solid).
    func value(_ steps:[Feature]) -> Double? {
        let r = steps.rebuildBodies()
        let solids = r.ids.compactMap { id -> (UUID,[Face])? in
            let f = (r.solids[id] ?? []).filter { $0.bodySlot != Face.surfaceSlot }
            return f.isEmpty ? nil : (id,f)
        }
        guard !solids.isEmpty else { return nil }
        switch kind {
        case .mass:
            var grams = 0.0
            for (id,faces) in solids {
                guard let m = steps.material(for:id) else { return nil }
                grams += Double(faces.volume)/1000*m.density
            }
            return grams
        case .volume: return solids.reduce(0) { $0+Double($1.1.volume) }
        case .area: return solids.reduce(0) { $0+(SolidMeasure($1.1)?.area ?? 0) }
        case .sizeX,.sizeY,.sizeZ:
            let b = solids.flatMap { $0.1 }.bounds
            let d = b.high-b.low
            return Double(kind == .sizeX ? d.x : kind == .sizeY ? d.y : d.z)
        }
    }
    func alerts(_ value:Double) -> Bool { above ? value > limit : value < limit }
    func describe(_ value:Double?) -> String {
        guard let value else { return kind == .mass ? "No material set" : "No solid" }
        let v = String(format:kind == .mass ? "%.1f %@" : "%.2f %@",value,kind.unit)
        return v+(alerts(value) ? "  ⚠ "+(above ? "above " : "below ")+String(format:"%g",limit) : "  ✓ limit "+String(format:"%g",limit))
    }
}
extension Array where Element == Feature {
    /// Step index → (status line, alerting) for every sensor.
    var sensorStatus: [Int:(text:String,alert:Bool)] {
        var out = [Int:(text:String,alert:Bool)]()
        for (i,f) in enumerated() {
            guard let s = f.sensor else { continue }
            let v = s.value(self)
            out[i] = (s.describe(v),v.map(s.alerts) ?? false)
        }
        return out
    }
}
