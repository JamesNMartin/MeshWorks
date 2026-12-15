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
            var target = result.solids.removeValue(forKey:id) ?? []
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
                case .subtract: combined = combine(target,tool,cut:true)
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
                f.combineInstances(i,into:&target)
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
        if count == 1 && patternRows == 1 && mirror == nil {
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
