import Foundation
import simd

struct Placement: Codable {
    var translation = V.zero
    var orientation = SIMD4<Float>(0,0,0,1)
    var rotation: simd_quatf { simd_normalize(simd_quatf(vector:orientation)) }
    var valid: Bool {
        (0.999...1.001).contains(length(orientation)) &&
        translation.x.isFinite && translation.y.isFinite && translation.z.isFinite && abs(translation).max() <= 50000
    }
    func point(_ p:V) -> V { rotation.act(p)+translation }
    func followed(by other:Placement) -> Placement {
        Placement(translation:other.point(translation),orientation:(other.rotation*rotation).vector)
    }
    var inverse:Placement {
        Placement(translation:rotation.inverse.act(-translation),orientation:rotation.inverse.vector)
    }
    mutating func move(by delta:V,degrees:V) {
        translation += delta
        let a = degrees*(Float.pi/180)
        let qx = simd_quatf(angle:a.x,axis:V(1,0,0))
        let qy = simd_quatf(angle:a.y,axis:V(0,1,0))
        let qz = simd_quatf(angle:a.z,axis:V(0,0,1))
        orientation = simd_normalize(qz*qy*qx*rotation).vector
    }
}

struct Datum: Codable {
    var point: V
    var normal: V
    func transformed(_ pose:Placement) -> Datum {
        Datum(point:pose.point(point),normal:pose.rotation.act(normal))
    }
    var valid: Bool {
        (0.999...1.001).contains(length(normal)) && length(point) < 100000
    }
}

struct Mate: Codable {
    enum Kind:String,Codable { case coincident = "Coincident", distance = "Distance", parallel = "Parallel", concentric = "Concentric" }
    var kind:Kind
    var moving:Datum
    var target:Datum
    var gap:Float = 0
    var valid: Bool { moving.valid && target.valid && abs(gap) <= 50000 }
    // All constraints are expressed in the parent's local coordinates.
    func correction(_ pose:Placement) -> (axis:V,shift:V) {
        let a = moving.transformed(pose)
        let n = target.normal
        let difference = target.point-a.point
        switch kind {
        case .parallel:
            return (dot(n,a.normal) < 0 ? -n : n,.zero)
        case .concentric:
            return (dot(n,a.normal) < 0 ? -n : n,difference-n*dot(n,difference))
        case .coincident,.distance:
            return (-n,n*(dot(n,difference)+gap))
        }
    }
}

struct Component: Codable {
    var id = UUID()
    var name:String
    var features:[Feature]
    var placement = Placement()
    var parent:UUID?
    var mates:[Mate] = []
    var hidden = false
    var fixed = false

    // Project onto the active face and axis constraints, preserving free
    // translations and spin. Only accept a solution satisfying every mate.
    mutating func solve() -> Bool {
        guard mates.allSatisfy(\.valid) else { return false }
        var pose = placement
        for _ in 0..<80 {
            for mate in mates {
                let reference = mate.moving.transformed(pose)
                let axis = mate.correction(pose).axis
                let adjustment = simd_quatf(from:reference.normal,to:axis)
                pose.orientation = simd_normalize(adjustment*pose.rotation).vector
                pose.translation += reference.point-pose.point(mate.moving.point)
                pose.translation += mate.correction(pose).shift
            }
            if pose.valid && satisfies(pose) {
                placement = pose
                return true
            }
        }
        return false
    }
    func satisfies(_ pose:Placement) -> Bool {
        mates.allSatisfy { mate in
            let delta = mate.correction(pose)
            return length(delta.shift) < 0.002 && length(mate.moving.transformed(pose).normal-delta.axis) < 0.0002
        }
    }

    // Recover the nearest original bore or boss axis, including pattern copies.
    func cylinder(at hit:Datum,feature index:Int) -> Datum? {
        guard features.indices.contains(index) else { return nil }
        let f = features[index]
        guard f.shape == .circle, f.draft == nil, f.sketch == nil, !f.advanced, f.revolution == nil else { return nil }
        var best = Float.infinity
        var result: Datum?
        f.instances { i,reflected in
            let source = f.instancePoint(V(f.center.x,f.center.y,0),copy:i)
            let c = reflected ? f.mirror!.point(source) : source
            let axis = reflected ? f.mirror!.direction(f.axis) : f.axis
            guard abs(dot(hit.normal,axis)) < 0.001 else { return }
            let radial = hit.point-c-dot(hit.point-c,axis)*axis
            var error = abs(length(radial)-f.width/2)
            if let hole = f.hole,hole.kind == .counterbore { error = min(error,abs(length(radial)-hole.diameter/2)) }
            if error < best && error <= f.width*0.002+0.002 && abs(dot(normalize(radial),hit.normal)) > 0.99 {
                best = error
                result = Datum(point:c,normal:axis)
            }
        }
        return result
    }
}

struct Assembly: Codable {
    var parts:[Component] = []

    func poses() -> [Placement]? {
        let ids = parts.map(\.id)
        guard Set(ids).count == parts.count else { return nil }
        var resolved = [UUID:Placement]()
        while resolved.count < parts.count {
            let before = resolved.count
            for part in parts where resolved[part.id] == nil {
                guard part.placement.valid else { return nil }
                if let id = part.parent {
                    guard let parent = resolved[id] else { continue }
                    let world = part.placement.followed(by:parent)
                    guard world.valid else { return nil }
                    resolved[part.id] = world
                } else { resolved[part.id] = part.placement }
            }
            if resolved.count == before { return nil }
        }
        return ids.compactMap { resolved[$0] }
    }
    var valid:Bool {
        poses() != nil && parts.allSatisfy {
            !$0.features.isEmpty && $0.features.supported() != nil && $0.features.allSatisfy(\.valid) &&
            ($0.parent == nil) == $0.mates.isEmpty && (!$0.fixed || $0.parent == nil) &&
            $0.mates.allSatisfy(\.valid) && $0.satisfies($0.placement)
        }
    }
    mutating func constrain(_ i:Int,to j:Int,by mate:Mate) -> Bool {
        guard i != j,parts.indices.contains(i),parts.indices.contains(j),!parts[i].fixed,
              let world = poses() else { return false }
        var next = self
        if let parent = parts[i].parent {
            guard parent == parts[j].id else { return false }
        } else {
            next.parts[i].placement = world[i].followed(by:world[j].inverse)
            next.parts[i].parent = parts[j].id
        }
        next.parts[i].mates.append(mate)
        guard next.parts[i].solve(), next.poses() != nil else { return false }
        self = next
        return true
    }
    mutating func release(_ i:Int) {
        guard let world = poses() else { return }
        parts[i].placement = world[i]
        parts[i].parent = nil
        parts[i].mates = []
    }
    mutating func remove(_ i:Int) {
        for j in parts.indices where parts[j].parent == parts[i].id { release(j) }
        parts.remove(at:i)
    }
    mutating func move(_ i:Int,by delta:V,degrees:V) -> Bool {
        guard !parts[i].fixed else { return false }
        var next = self
        next.parts[i].placement.move(by:delta,degrees:degrees)
        guard next.parts[i].solve(), next.poses() != nil else { return false }
        self = next
        return true
    }
    mutating func linearPattern(_ i:Int,count:Int,step:V) -> Bool {
        guard parts.indices.contains(i),(2...12).contains(count),step.x.isFinite,step.y.isFinite,step.z.isFinite,
              length(step) >= 0.01,let world = poses() else { return false }
        var next = self
        for copy in 1..<count {
            var part = parts[i]
            part.id = UUID()
            part.name = parts[i].name+" \(copy+1)"
            part.placement = world[i]
            part.placement.translation += step*Float(copy)
            part.parent = nil
            part.mates = []
            part.fixed = false
            part.hidden = false
            guard part.placement.valid else { return false }
            next.parts.append(part)
        }
        guard next.valid else { return false }
        self = next
        return true
    }
    mutating func circularPattern(_ i:Int,count:Int,arc:Float,axis plane:Plane,pivot:V,rotate:Bool) -> Bool {
        guard parts.indices.contains(i),(2...12).contains(count),arc.isFinite,(0.01...360).contains(abs(arc)),
              pivot.x.isFinite,pivot.y.isFinite,pivot.z.isFinite,
              let world = poses() else { return false }
        let axis = plane.map(V(0,0,1))
        let radial = world[i].translation-pivot
        guard length(radial-axis*dot(radial,axis)) >= 0.01 else { return false }
        let intervals = abs(arc) == 360 ? count : count-1
        var next = self
        for copy in 1..<count {
            let angle = arc*Float(copy)*Float.pi/(180*Float(intervals))
            let rotation = simd_quatf(angle:angle,axis:axis)
            var part = parts[i]
            part.id = UUID()
            part.name = parts[i].name+" \(copy+1)"
            part.placement = world[i]
            part.placement.translation = pivot+rotation.act(radial)
            if rotate { part.placement.orientation = simd_normalize(rotation*world[i].rotation).vector }
            part.parent = nil
            part.mates = []
            part.fixed = false
            part.hidden = false
            guard part.placement.valid else { return false }
            next.parts.append(part)
        }
        guard next.valid else { return false }
        self = next
        return true
    }
    func rebuild() -> [Face] {
        guard let world = poses() else { return [] }
        var result = [Face]()
        for (i,part) in parts.enumerated() where !part.hidden {
            let pose = world[i]
            for face in part.features.rebuild() {
                var transformed = face
                transformed.sourceID = face.sourceID ?? face.id
                transformed.id = i
                transformed.normal = pose.rotation.act(face.normal)
                transformed.points = face.points.map { pose.point($0) }
                result.append(transformed)
            }
        }
        return result
    }
    func billOfMaterials() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var order = [Data]()
        var items = [Data:(String,Int)]()
        for part in parts {
            let key = try encoder.encode(part.features)
            if items[key] == nil { order.append(key); items[key] = (part.name,0) }
            items[key]?.1 += 1
        }
        var csv = "Item,Part,Quantity\r\n"
        for (i,key) in order.enumerated() {
            guard let (name,count) = items[key] else { continue }
            let safe = "=+-@\t\r".contains(name.first ?? " ") ? "'"+name : name
            csv += "\(i+1),\"\(safe.replacingOccurrences(of:"\"",with:"\"\""))\",\(count)\r\n"
        }
        return csv
    }
}

struct Interference {
    let first: Int
    let second: Int
    let volume: Float
}

extension Assembly {
    // Only run exact polygon clipping for pairs whose bounding boxes overlap
    // on every axis. Touching planar faces do not count as interference.
    static func interferences(in faces:[Face]) -> [Interference] {
        let groups = Dictionary(grouping:faces,by: \.id)
        let ids = groups.keys.sorted()
        let boxes = groups.mapValues { $0.bounds }
        var results = [Interference]()
        for (index,i) in ids.enumerated() {
            for j in ids.dropFirst(index+1) {
                guard let a = boxes[i],let b = boxes[j],
                      (simd_min(a.high,b.high)-simd_max(a.low,b.low)).min() > tolerance,
                      let lhs = groups[i],let rhs = groups[j] else { continue }
                let volume = commonSolid(lhs,rhs).volume
                if volume > 0.001 { results.append(Interference(first:i,second:j,volume:volume)) }
            }
        }
        return results
    }

    // Display-only offsets. The stored placements and mate frames stay intact.
    static func exploded(_ faces:[Face]) -> [Face] {
        let groups = Dictionary(grouping:faces,by: \.id)
        guard groups.count > 1 else { return faces }
        let box = faces.bounds
        let middle = (box.low+box.high)/2
        let span = length(box.high-box.low)
        var offsets = [Int:V]()
        for (index,id) in groups.keys.sorted().enumerated() {
            guard let body = groups[id] else { continue }
            let bounds = body.bounds
            let radial = (bounds.low+bounds.high)/2-middle
            let angle = Float(index)*2*Float.pi/Float(groups.count)
            let direction = length(radial) < 0.001 ? V(cos(angle),sin(angle),0) : normalize(radial)
            offsets[id] = radial + direction*(0.4*span)
        }
        return faces.map { face in
            var shifted = face
            let d = offsets[face.id] ?? .zero
            shifted.points = face.points.map { $0+d }
            return shifted
        }
    }
}
