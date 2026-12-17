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

struct Datum: Codable, Equatable {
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
    enum Kind:String,Codable {
        case coincident = "Coincident", distance = "Distance", parallel = "Parallel", concentric = "Concentric"
        /// Faces at 90°, or at `gap` degrees for Angle (orientation only).
        case perpendicular = "Perpendicular", angle = "Angle"
        /// A cylinder (moving: its axis) resting on a plane; `gap` is the radius.
        case tangent = "Tangent"
        /// Face-to-face distance held between `gap` and `gapMax`.
        case limit = "Limit distance"
        /// Mid-planes coincide: a tongue centred in a slot. Both datums are
        /// mid-planes between a picked face and its opposite wall.
        case width = "Width"
        /// Axis parallel and free to slide along `along` within ±`gap` of the
        /// target point (a pin in a slot).
        case slot = "Slot"
    }
    var kind:Kind
    var moving:Datum
    var target:Datum
    var gap:Float = 0
    var gapMax:Float?
    /// Slot direction (target-local), perpendicular to the target normal.
    var along:V?
    init(kind:Kind,moving:Datum,target:Datum,gap:Float = 0,gapMax:Float? = nil,along:V? = nil) {
        self.kind = kind; self.moving = moving; self.target = target; self.gap = gap; self.gapMax = gapMax; self.along = along
    }
    var valid: Bool {
        guard moving.valid && target.valid && abs(gap) <= 50000 else { return false }
        switch kind {
        case .angle: return (0...180).contains(gap) && gapMax == nil
        case .tangent: return gap > 0 && gapMax == nil
        case .limit: return gapMax.map { $0 >= gap && abs($0) <= 50000 } ?? false
        case .slot: return gap > 0 && gapMax == nil && along.map { abs(length($0)-1) < 1e-3 && abs(dot($0,target.normal)) < 1e-3 } ?? false
        default: return gapMax == nil
        }
    }
    // All constraints are expressed in the parent's local coordinates.
    func correction(_ pose:Placement) -> (axis:V,shift:V) {
        let a = moving.transformed(pose)
        let n = target.normal
        let difference = target.point-a.point
        switch kind {
        case .parallel:
            return (dot(n,a.normal) < 0 ? -n : n,.zero)
        case .width:
            return (dot(n,a.normal) < 0 ? -n : n,n*dot(n,difference))
        case .concentric:
            return (dot(n,a.normal) < 0 ? -n : n,difference-n*dot(n,difference))
        case .slot:
            let u = along ?? .zero
            let lateral = difference-n*dot(n,difference)
            let s = -dot(lateral,u)
            let held = Swift.min(Swift.max(s,-gap),gap)
            return (dot(n,a.normal) < 0 ? -n : n,lateral+u*held)
        case .coincident,.distance:
            return (-n,n*(dot(n,difference)+gap))
        case .limit:
            let d = -dot(n,difference)
            let held = Swift.min(Swift.max(d,gap),gapMax ?? gap)
            return (-n,n*(held-d))
        case .tangent:
            // Axis lies parallel to the plane (keeping its heading) at one
            // radius above it.
            var p = a.normal-n*dot(n,a.normal)
            if length(p) < 1e-4 { p = abs(n.x) < 0.9 ? cross(n,V(1,0,0)) : cross(n,V(0,1,0)) }
            return (normalize(p),n*(dot(n,difference)+gap))
        case .perpendicular,.angle:
            // Keep the moving normal's current heading around the target
            // normal and set its tilt to the requested angle.
            let theta = (kind == .perpendicular ? 90 : gap) * .pi/180
            var p = a.normal-n*dot(n,a.normal)
            if length(p) < 1e-4 {
                p = abs(n.x) < 0.9 ? cross(n,V(1,0,0)) : cross(n,V(0,1,0))
            }
            p = normalize(p)
            return (normalize(n*cos(theta)+p*sin(theta)),.zero)
        }
    }
}

struct Gear: Codable {
    var driver: UUID
    var driverAxis: Datum
    var axis: Datum
    var ratio: Float
    /// Driver's world orientation when the mate was made.
    var driverBase: SIMD4<Float>
    var valid: Bool { driverAxis.valid && axis.valid && ratio.isFinite && abs(ratio) >= 0.01 && abs(ratio) <= 100 }
}

/// Cam mate with a flat-faced follower: the follower slides along
/// `direction` (world) so its face stays on the cam's outline as the cam
/// turns about `axis` (cam-local).
struct Cam: Codable {
    var driver: UUID
    var axis: Datum
    var direction: V
    /// Cam's extent from its axis in 360 cam-local directions (1° apart).
    var extents: [Float]
    /// Extent along `direction` when the mate was made.
    var base: Float
    var valid: Bool {
        axis.valid && extents.count == 360 && extents.allSatisfy { $0.isFinite } && base.isFinite &&
            abs(length(direction)-1) < 1e-3 && abs(dot(direction,normalize(axis.normal))) < 1e-3 &&
            (roller.map { $0 > 0 && $0 <= 1000 } ?? true) && (offset.map { $0.isFinite && abs($0) <= 1000 } ?? true)
    }
    /// The plane perpendicular to the axis: (u,v).
    static func basis(_ n:V) -> (V,V) {
        let n = normalize(n)
        let u = normalize(abs(n.x) < 0.9 ? cross(n,V(1,0,0)) : cross(n,V(0,1,0)))
        return (u,cross(n,u))
    }
    /// Roller follower radius (nil: flat-faced follower).
    var roller: Float?
    /// Offset follower: the roller's line runs this far to the side of the
    /// axis (SolidWorks offset follower). Nil/0: through the axis.
    var offset: Float?
    /// Name of the cam feature whose faces the follower rides on (nil: the
    /// whole part), shown in the mate list.
    var faces: String?
    /// Extents of `points` (cam-local) from `axis`, every degree. With a
    /// roller, the distance of the roller's centre, on the line from the
    /// axis in that direction, when it just touches the points.
    static func extents(of points:[V],axis:Datum,roller:Float? = nil,offset:Float = 0) -> [Float] {
        let (u,v) = basis(axis.normal)
        let flat = points.map { p -> P in let q = p-axis.point; return P(dot(q,u),dot(q,v)) }
        return (0..<360).map { k in
            let a = Float(k) * .pi/180, d = P(cos(a),sin(a)), side = P(-d.y,d.x)
            guard let r = roller else { return flat.map { $0.x*d.x+$0.y*d.y }.max() ?? 0 }
            return flat.compactMap { p -> Float? in
                let off = p.x*side.x+p.y*side.y-offset
                guard abs(off) <= r else { return nil }
                return p.x*d.x+p.y*d.y+(r*r-off*off).squareRoot()
            }.max() ?? r
        }
    }
    /// Points of `faces` with their edges sampled about every `step` mm.
    static func outline(_ faces:[Face],step:Float = 0.5) -> [V] {
        var out = [V]()
        for f in faces {
            for (a,b) in zip(f.points,f.points.dropFirst()+[f.points[0]]) {
                let n = max(1,min(200,Int(length(b-a)/step)))
                for k in 0..<n { out.append(a+(b-a)*(Float(k)/Float(n))) }
            }
        }
        return out
    }
    /// Extent in a cam-local direction (projected onto the cam plane).
    func extent(local d:V) -> Float {
        let (u,v) = Cam.basis(axis.normal)
        var deg = atan2(dot(d,v),dot(d,u))*180 / .pi
        if deg < 0 { deg += 360 }
        let k = Int(deg) % 360, t = deg-floor(deg)
        return extents[k]*(1-t)+extents[(k+1)%360]*t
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
    /// Gear mate: this (free) component spins about `axis` (local) by
    /// −ratio × the driver's spin about its own axis since `driverBase`.
    var gear: Gear?
    /// Cam mate: this (free) component is pushed along by a cam.
    var cam: Cam?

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

    /// The plane halfway between a picked flat face (local coordinates)
    /// and its opposite wall, as used by the Width mate. A wall facing it
    /// across a gap (a slot) wins; otherwise the back of the material (a
    /// tab). Nil when the part has no such opposite wall.
    func midplane(from face:Datum,facing prefer:Bool? = nil) -> Datum? {
        let n = face.normal
        var facing: Float?, backing: Float?
        for f in features.rebuild() where dot(f.normal,n) < -0.9999 {
            let d = dot(f.points[0]-face.point,n)
            guard abs(d) > 0.01, f.points.allSatisfy({ abs(dot($0-face.point,n)-d) < 0.001 }) else { continue }
            if d > 0 { if facing.map({ d < $0 }) ?? true { facing = d } }
            else if backing.map({ d > $0 }) ?? true { backing = d }
        }
        let choice = prefer == nil ? (facing ?? backing) : prefer! ? facing : backing
        guard let best = choice else { return nil }
        return Datum(point:face.point+n*(best/2),normal:n)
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

extension Component {
    /// Reference geometry usable in mates (component-local datums): axes
    /// (concentric) and coordinate-system planes.
    var referenceDatums:[(name:String,datum:Datum,axis:Bool)] {
        var out = [(name:String,datum:Datum,axis:Bool)]()
        for (k,f) in features.enumerated() where !f.suppressed {
            let name = f.label ?? "Reference \(k+1)"
            switch f.refGeometry {
            case .axis(let o,let d)?: out.append((name,Datum(point:o,normal:normalize(d)),true))
            case .coordinateSystem(let pose)?:
                for (plane,n) in [("XY",V(0,0,1)),("YZ",V(1,0,0)),("ZX",V(0,1,0))] {
                    out.append((name+" "+plane,Datum(point:pose.translation,normal:pose.rotation.act(n)),false))
                }
            default: break
            }
        }
        return out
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
        // Gear mates: the driven (free) part spins with its driver.
        for part in parts {
            guard let gear = part.gear, gear.valid, part.parent == nil, let driver = resolved[gear.driver],
                  parts.first(where:{ $0.id == gear.driver })?.gear?.driver != part.id else { continue }
            let axisA = driver.rotation.act(gear.driverAxis.normal)
            let delta = driver.rotation*simd_quatf(vector:gear.driverBase).inverse
            var theta = 2*atan2(dot(delta.imag,axisA),delta.real)
            if theta > .pi { theta -= 2 * .pi } else if theta < -.pi { theta += 2 * .pi }
            let pose = part.placement
            let axisB = pose.rotation.act(gear.axis.normal), pivot = pose.point(gear.axis.point)
            let spin = simd_quatf(angle:-gear.ratio*theta,axis:normalize(axisB))
            resolved[part.id] = Placement(translation:pivot+spin.act(pose.translation-pivot),orientation:simd_normalize(spin*pose.rotation).vector)
        }
        // Cam mates (after gears, so a geared cam drives its follower).
        for part in parts {
            guard let cam = part.cam, cam.valid, part.parent == nil, part.gear == nil, let driver = resolved[cam.driver],
                  parts.first(where:{ $0.id == cam.driver })?.cam?.driver != part.id else { continue }
            let rise = cam.extent(local:driver.rotation.inverse.act(cam.direction))-cam.base
            var pose = resolved[part.id] ?? part.placement
            pose.translation += cam.direction*rise
            resolved[part.id] = pose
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
    /// Gear part i (free, unmated) to part j: i turns −ratio × j's spin.
    mutating func gear(_ i:Int,to j:Int,axis:Datum,driverAxis:Datum,ratio:Float) -> Bool {
        guard i != j, parts.indices.contains(i), parts.indices.contains(j), parts[i].parent == nil, !parts[i].fixed,
              parts[j].gear?.driver != parts[i].id, let world = poses() else { return false }
        let gear = Gear(driver:parts[j].id,driverAxis:driverAxis,axis:axis,ratio:ratio,driverBase:world[j].orientation)
        guard gear.valid else { return false }
        var next = self
        next.parts[i].gear = gear
        guard next.poses() != nil else { return false }
        self = next
        return true
    }
    /// Cam mate: part i (free, unmated, not geared) follows the outline of
    /// part j turning about `axis` (j-local), sliding along world `direction`.
    mutating func cam(_ i:Int,to j:Int,axis:Datum,direction:V,roller:Float? = nil,feature:Int? = nil,offset:Float = 0) -> Bool {
        guard i != j, parts.indices.contains(i), parts.indices.contains(j), parts[i].parent == nil, !parts[i].fixed, parts[i].gear == nil,
              parts[j].cam?.driver != parts[i].id, axis.valid, let world = poses() else { return false }
        let n = normalize(world[j].rotation.act(axis.normal))
        let flat = direction-n*dot(direction,n)
        guard length(flat) > 1e-3 else { return false }
        let d = normalize(flat)
        guard roller.map({ $0 > 0 && $0 <= 1000 }) ?? true else { return false }
        guard offset.isFinite, abs(offset) <= 1000, offset == 0 || roller != nil else { return false }
        // Picked cam faces: only the faces one feature of the cam made.
        let all = parts[j].features.rebuild()
        let faces = feature.map { k in all.filter { $0.id == k } } ?? all
        let points = roller == nil ? faces.flatMap(\.points) : Cam.outline(faces)
        guard !points.isEmpty else { return false }
        var cam = Cam(driver:parts[j].id,axis:axis,direction:d,extents:Cam.extents(of:points,axis:axis,roller:roller,offset:offset),base:0,roller:roller)
        cam.offset = offset == 0 ? nil : offset
        cam.faces = feature.flatMap { k in parts[j].features.indices.contains(k) ? (parts[j].features[k].label ?? "Feature \(k+1)") : nil }
        cam.base = cam.extent(local:world[j].rotation.inverse.act(d))
        guard cam.valid else { return false }
        var next = self
        next.parts[i].cam = cam
        guard next.poses() != nil else { return false }
        self = next
        return true
    }
    /// Motion study: world poses as part i turns `degrees` about the world
    /// X, Y or Z direction (through its origin) in `steps` steps; geared parts follow.
    func motionFrames(_ i:Int,axis:Plane,degrees:Float,steps:Int) -> [[Placement]]? {
        guard parts.indices.contains(i), !parts[i].fixed, parts[i].parent == nil, (1...720).contains(steps), degrees.isFinite else { return nil }
        let dir:V = axis == .top ? V(0,0,1) : axis == .front ? V(0,1,0) : V(1,0,0)
        var frames = [[Placement]]()
        for k in 0...steps {
            var next = self
            next.parts[i].placement.move(by:.zero,degrees:dir*(degrees*Float(k)/Float(steps)))
            guard let world = next.poses() else { return nil }
            frames.append(world)
        }
        return frames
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
    /// Drawing BOM rows: identical parts grouped (same rule as the CSV),
    /// with a world anchor (bounding-box centre) per visible instance for
    /// balloons.
    func bomItems() -> [Drawing.BOMItem] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let world = poses()
        var order = [Data]()
        var items = [Data:Drawing.BOMItem]()
        for (i,part) in parts.enumerated() {
            guard let key = try? encoder.encode(part.features) else { continue }
            if items[key] == nil { order.append(key); items[key] = Drawing.BOMItem(item:order.count,name:part.name,quantity:0,anchors:[]) }
            items[key]?.quantity += 1
            if !part.hidden, let world {
                let faces = part.features.rebuild()
                if !faces.isEmpty { let b = faces.bounds; items[key]?.anchors.append(world[i].point((b.low+b.high)/2)) }
            }
        }
        return order.compactMap { items[$0] }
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
