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
extension Plane {
    /// Inverse of `map` (the maps are rotations).
    func unmap(_ p: V) -> V {
        switch self {
        case .top: p
        case .front: V(p.x,p.z,-p.y)
        case .right: V(p.y,p.z,p.x)
        }
    }
}
enum Profile: String, Codable, CaseIterable {
    case rectangle = "Rectangle", circle = "Circle", slot = "Slot", hexagon = "Hexagon", ellipse = "Ellipse"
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
    /// Revolve about this sketch centerline instead of the plane's vertical axis.
    var revolveAxis: Int?
    /// Wrap: radius of a cylinder whose axis runs along the sketch's local
    /// Y, touching the sketch plane at local x = 0. The profile is bent
    /// around it (arc length = sketch x) and raised (boss) or sunk (cut)
    /// by `depth` along the radius.
    var wrap: Float?
    /// Wrap onto a cone: half-angle in degrees (radius grows along the
    /// sketch's +Y by sin of it; `wrap` is the radius at sketch y = 0).
    var wrapTaper: Float?
    /// Wrap onto a sphere of radius `wrap` touching the sketch plane at
    /// the sketch origin (distances from the origin are kept).
    var wrapSphere: Bool?
    /// Scribe projected along the sketch normal onto the model built so
    /// far (SolidWorks Split Line · Projection): works on any face.
    var scribeProject: Bool?
    /// Emboss (depth > 0) or deboss (cut) projected along the sketch normal
    /// onto the model before it, standing along each face's normal: works
    /// on any face, freeform included.
    var embossProject: Bool?
    /// Resolved only (never saved): the model's triangles this step projects onto.
    var projectionTarget: ProjectionTarget?
    /// SolidWorks Scribe: the sketch is drawn onto the cylinder (with
    /// `wrap`) or its plane as lines only; it adds no solid.
    var scribe: Bool?
    /// Dome: height of a smooth rise over the extrusion's far cap; zero at
    /// the outline, full height at the point farthest from it.
    var dome: Float?
    /// Sheet metal base flange this extrusion was made from (flat pattern, edits).
    var sheet: SheetMetal?
    /// Weldment member profile (the solid sweep of a structural member).
    var weld: WeldProfile?
    /// Flex step: deforms the body built by the steps before it.
    var flex: Flex?
    /// Sketch Picture: a reference image on a sketch step (tracing only).
    var picture: SketchPicture?
    /// Reference axis, point or coordinate system step (no geometry).
    var refGeometry: RefGeometry?
    /// Full-round fillet on the end face of a rectangular extrusion: the face
    /// becomes a half-cylinder across the shorter side.
    var fullRound: Bool?
    /// Surface step: an open sheet from this sketch's centerline path.
    var surface: SurfaceSpec?
    /// Side flange: the sheet step it belongs to (hidden while that sheet is flattened).
    var sheetParent: UUID?
    /// Draft step on one planar face of the body.
    var faceDraft: FaceDraft?
    /// 3D sketch: a polyline in model space (reference geometry for sweeps
    /// and structural members).
    var sketch3D: [V]?
    /// Sweep path taken from this 3D sketch step (re-resolved on rebuild).
    var pathRef: UUID?
    /// Sketch fillet radius at every corner of the 3D sketch (arcs).
    var sketch3DRadius: Float?
    /// The 3D sketch is a smooth spline through its points (not lines).
    var sketch3DSpline: Bool?
    /// Spline handles: [start direction, end direction] (zero = free).
    var sketch3DHandles: [V]?
    /// Handle strength per point (SolidWorks handle weighting): scales how
    /// far a handle's direction carries; 1 = the default.
    var sketch3DHandleWeights: [Float]?
    /// 3-point arcs: each index is an inner point the path curves through,
    /// on a circular arc from the point before it to the point after it.
    var sketch3DArcs: [Int]?
    /// 3D sketch relations per line: "X", "Y" or "Z" (Along X/Y/Z) or "".
    var sketch3DAlong: [String]?
    /// On-face relations: point index → the face's plane [x,y,z, nx,ny,nz]
    /// (a point on it and its normal, taken when the relation was made).
    var sketch3DOnFace: [Int:[Float]]?
    /// The feature whose face an On-face point was put on: with it the
    /// relation follows that face when the model changes.
    var sketch3DOnFaceRef: [Int:UUID]?
    /// Imported body (STL / faceted STEP): outward triangles in part space.
    var mesh: [[V]]?
    /// Imported surface body: triangles that don't close into a solid
    /// (shown two-sided like other surfaces; Knit can close it).
    var surfaceMesh: [[V]]?
    /// Rib: thickness of a wall built along the sketch's centerlines
    /// (chained end to end) and extruded normal to the sketch plane.
    var rib: Float?
    /// Parallel-to-sketch rib: the wall grows this far within the sketch
    /// plane from the path (sign = side) and `rib` is its thickness about
    /// the plane (stored as a symmetric depth). nil = normal to the sketch.
    var ribReach: Float?
    /// Thin Feature: wall thickness measured inward from the profile.
    var thin: Float?
    /// Target body of an Up to body end condition.
    var upToBody: UUID?
    var patternArc: Float?
    var sketch: Sketch?
    enum Extent: String, Codable, CaseIterable {
        case blind = "Blind", symmetric = "Mid plane", through = "Through all"
        case upToVertex = "Up to vertex", upToSurface = "Up to surface", offsetFromSurface = "Offset from surface"
        /// Stops at the first face of an earlier solid in the extrude direction.
        case upToNext = "Up to next"
        /// Stops at the first face of one chosen body (`upToBody`).
        case upToBody = "Up to body"
        var isUpTo: Bool { self == .upToVertex || self == .upToSurface || self == .offsetFromSurface }
    }
    /// Target of an Up to vertex / surface end condition. Depth is
    /// recomputed from it whenever the history resolves.
    struct UpTo: Codable {
        var face: FaceLink?
        var point: V?
        var distance: Float?
    }
    var endCondition: Extent?
    var upTo: UpTo?
    /// SolidWorks Direction 2: blind depth on the other side of the sketch plane.
    var depth2: Float?
    /// Direction 2 end condition: nil/Blind or Up to next (depth2 resolved).
    var endCondition2: Extent?
    var treatment: EdgeTreatment?
    var label: String?
    var loft: [LoftSection]?
    /// Boundary: blend the loft sections smoothly (Catmull-Rom through
    /// every section) instead of straight between neighbours.
    var boundary: Bool?
    /// Guide curve for a loft: (half-width along local X, height Z) points.
    var guide: [P]?
    /// Second guide: (half-depth along local Y, height Z) points.
    var guideY: [P]?
    /// Direction 2 curves (SolidWorks Boundary): earlier 3D sketches the
    /// loft's surface passes through, between its first and last sections.
    var guideRefs: [UUID]?
    /// Helix/spiral curve (SolidWorks Insert → Curve → Helix and Spiral):
    /// a 3D sketch whose points are generated from these values.
    var helix: Helix?
    /// Move/Copy Body: moves the step's body, or (copyOf set, on a step that
    /// creates its own body) copies that body and moves the copy.
    var bodyMove: BodyMove?
    /// SolidWorks Mounting Boss: this circle extrusion plus a centre hole
    /// and triangular gussets round its foot.
    var mountingBoss: MountingBoss?
    /// SolidWorks Snap Hook: the sizes this extrusion's profile was made
    /// from (re-applied on edit).
    var snapHook: SnapHook?
    /// SolidWorks Delete Face (Delete and Fill): removes the face at a point
    /// and closes each opening it leaves with a flat patch.
    var deleteFace: DeleteFace?
    /// SolidWorks Move Face (offset) / Shapr3D push-pull on a flat face.
    var moveFace: MoveFace?
    /// SolidWorks/Shapr3D appearance: colour (RGB 0–1) of this step's faces.
    var appearance: V?
    /// SolidWorks body tools: Mirror body, Linear/Circular pattern of a
    /// body, Delete body.
    var bodyOp: BodyOp?
    /// SolidWorks Sensor: watches a measured value (no geometry).
    var sensor: Sensor?
    /// SolidWorks/Shapr3D Decal: an image on a face (display only).
    var decal: Decal?
    /// SolidWorks Split: cuts body `source` with a plane; the source keeps
    /// the side behind the normal and this step's new body gets the side in
    /// front of it.
    var splitBody: SplitBody?
    /// Resolved only (never saved): those curves in the loft's local frame.
    var guideCurves: GuideCurves?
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
    // Design-tree sketches: a sketch-only step holds a profile and creates no
    // geometry. Features that link to it through `profile` take their
    // profile from that step on every rebuild, so editing it updates them.
    var sketchOnly:Bool?
    var profile:UUID?
    /// Further closed loops of the same sketch, in plane coordinates. Loops
    /// inside an odd number of others are holes; even depth adds material.
    var contours:[Sketch]?
    /// Extra loops that cross or touch each other or the outline.
    var contoursCross: Bool {
        guard contours?.isEmpty == false else { return false }
        let outlines = regionLoops.map(\.feature.outline)
        for i in outlines.indices { for j in outlines.indices where j > i { if Feature.loopsCross(outlines[i],outlines[j]) { return true } } }
        return false
    }
    /// Reference-plane step (no geometry), and a step's link to one. A
    /// linked step takes plane, frame and offset from it on every rebuild.
    var planeOnly:Bool?
    var planeRef:UUID?
    /// For a plane on a reference plane: distance from that parent plane.
    var planeDistance:Float?
    /// A plane at an angle to its parent (`planeRef`): [degrees, hinge
    /// offset, 1 = hinge along Y / 0 = along X]; re-derived on rebuild.
    var planeAngle:[Float]?
    var isPlane:Bool { planeOnly == true }
    /// Global variables step and per-step dimension bindings (name → expression).
    var variables:[Variable]?
    /// Configurations live on the equations step.
    var configurations:[Configuration]?
    var activeConfiguration:String?
    /// Default values of plain dimensions that some configuration changes.
    var dimensionDefaults:[String:Double]?
    var bindings:[String:String]?
    /// Millimetres per unit for this step's equation lengths (its bindings):
    /// the document's length unit when they were entered, like SolidWorks.
    /// nil = millimetres.
    var bindingUnit:Float?
    var isEquations:Bool { variables != nil }
    var isReference:Bool { decal != nil || sensor != nil || isSketch || isPlane || isEquations || refGeometry != nil || surface != nil || surfaceMesh != nil || sketch3D != nil }
    var isSketch:Bool { sketchOnly == true }
    var axis: V { direction(V(0,0,1)) }
    var startZ: Float { endCondition == .symmetric ? offset-depth/2 : offset-(depth < 0 ? -1 : 1)*(depth2 ?? 0) }
    var endZ: Float { endCondition == .symmetric ? offset+depth/2 : offset+depth }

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
            copy.depth = (depth < 0 ? -1 : 1)*max(hole.shoulder(width)+hole.stackLength+1,reach+1)
            if hole.isAdvanced { copy.hole?.farOvershoot = abs(copy.depth)-reach }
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
        if isSketch { return "Sketch · " + (sketch == nil ? shape.rawValue : "Lines") }
        if isPlane { return "Plane" }
        if let refGeometry { return refGeometry.kind }
        if let surfaceName { return surfaceName }
        if let sensor { return "Sensor - "+sensor.kind.rawValue }
        if isEquations { return "Equations" }
        if let mesh { return "Imported body · \(mesh.count) triangles" }
        if let boolean { return boolean.operation.rawValue }
        let repeats = patternCells.count > 1 ? " × \(activeCopies.count)" : ""
        if let hole { return (hole.thread?.rawValue ?? hole.kind.rawValue+" · Ø"+String(width))+repeats }
        let kind = shell != nil ? "Shell " : loft != nil ? (boundary == true ? "Boundary " : "Loft ") : sweepPath != nil ? "Sweep " : revolution == nil ? "" : "Revolved "
        return kind + (cut ? "Cut" : "Boss") + " · " + (sketch == nil ? shape.rawValue : "Sketch") + repeats
    }
    var extent: String {
        if mesh != nil { return "Imported" }
        if let boolean { return boolean.keepTool ? "Keep tool" : "Consume tool" }
        if let loft { return "\(loft.count+1) sections" }
        if let sweepPath { return String(format:"%.2f mm path",sweepPath.distance) }
        if let revolution { return "\(revolution)°" }
        if endCondition == .through { return "Through all" }
        let second = depth2.map { String(format:" + %.1f mm", $0) } ?? ""
        if let e = endCondition, e.isUpTo || e == .symmetric || e == .upToNext || e == .upToBody { return e.rawValue+String(format:" (%.1f mm)",abs(depth))+second }
        return "\(depth) mm"+second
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
        case .ellipse:
            for i in 0..<72 {
                let t = 2*Float.pi*Float(i)/72
                result.append(P(x*cos(t),y*sin(t)))
            }
        case .circle,.hexagon:
            let n = shape == .hexagon ? 6 : 48
            for i in 0..<n {
                let t = 2*Float.pi*Float(i)/Float(n)
                result.append(P(x*cos(t),x*sin(t)))
            }
        }
        if rib != nil { result = ribOutline ?? [] }
        else if let sketch { result = sketch.sampled ?? sketch.points }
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
        if let mesh { return mesh.compactMap { Face($0,id) } }
        if scribe == true { return [] }
        let path = outline
        let caps: [[Int]]
        // A rib caps its own wall outline, not the sketch's closed loop.
        let capSketch = rib != nil ? ribOutline.map { Sketch($0) } : sketch
        if rib != nil && capSketch == nil { return [] }
        if let capSketch {
            guard let triangles = capSketch.triangles else { return [] }
            caps = triangles
        } else { caps = [Array(path.indices)] }
        let clockwise = (capSketch?.signedArea ?? 1) < 0
        let transform = instanceTransform(copy:copy)
        func world(_ p: V) -> V { transform(p) }
        if shell != nil { return shellSolid(id,world:world) }
        if advanced { return railSolid(id,world:world) }
        if fullRound == true { return fullRoundSolid(id,world:world) }
        if treatment != nil || draft != nil || hole != nil { return finishedSolid(id,world:world) }
        if let sweep = revolution {
            // Rotate the profile about local Y (or the chosen centerline,
            // as a proper rotation so winding is kept). Reuse the first ring
            // at 360° so there is no floating-point gap along the seam.
            let frame = revolveFrame
            let path = path.map(frame.local)
            let segments = Int(ceil(abs(sweep)/7.5))
            let full = abs(sweep) == 360
            let sign: Float = sweep < 0 ? -1 : 1
            let side: Float = path.contains(where: { $0.x < -tolerance }) ? -1 : 1
            func section(_ step: Int) -> [V] {
                let t = Float(step)*sweep*Float.pi/(180*Float(segments))
                return path.map { p in
                    let r: Float = abs(p.x) < tolerance ? 0 : p.x
                    let q = frame.plane(P(r*cos(t),p.y))
                    return world(V(q.x,q.y,offset+r*sin(t)))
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
        if let radius = wrap { return wrappedSolid(id,radius:radius,path:path,caps:caps,clockwise:clockwise,world:world) }
        if embossProject == true, let target = projectionTarget, !target.tris.isEmpty {
            // Each sketch point: the face below it, raised along its normal.
            var cache = [SIMD2<Float>:(V,V)]()
            let n = simd_normalize(axis)
            let size = path.reduce((P(repeating:.infinity),P(repeating:-.infinity))) { (simd_min($0.0,$1),simd_max($0.1,$1)) }
            // Radius 20+ keeps the pieces ≥ 2.4 mm: much finer pieces
            // break the boolean against faceted faces.
            return wrappedSolid(id,radius:Swift.max(20,length(size.1-size.0)/2),path:path,caps:caps,clockwise:clockwise,world:world) { p,h in
                let hit: (V,V)
                if let c = cache[p] { hit = c }
                else {
                    hit = target.hit(map(V(p.x,p.y,offset)),along:n) ?? (map(V(p.x,p.y,offset)),n)
                    cache[p] = hit
                }
                return hit.0+hit.1*h
            }
        }
        if let rise = dome { return domedSolid(id,rise:rise,path:path,caps:caps,clockwise:clockwise,world:world) }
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
extension Feature {
    /// Flat (x, y, height above the sketch plane) → bent around the cylinder.
    func wrapPoint(_ p:V,radius:Float) -> V {
        if wrapSphere == true {
            let rho = simd_length(P(p.x,p.y)), r = radius+p.z
            guard rho > 1e-7 else { return V(0,0,offset+p.z) }
            let t = rho/radius, s = sin(t)/rho
            return V(r*s*p.x,r*s*p.y,offset-radius+r*cos(t))
        }
        guard let taper = wrapTaper, taper != 0 else {
            let r = radius+p.z, t = p.x/radius
            return V(r*sin(t),p.y,offset-radius+r*cos(t))
        }
        // Cone: sketch y runs along the slant line, x around the circle at
        // that height (true length), z along the cone's normal.
        let a = taper * .pi/180, ca = cos(a), sa = sin(a)
        let rc = radius+p.y*sa, t = p.x/rc
        let r = rc+p.z*ca
        return V(r*sin(t),p.y*ca-p.z*sa,offset-radius+r*cos(t))
    }
    /// Smallest cone radius under the sketch (the radius for a cylinder).
    func wrapMinRadius(_ pts:[P]) -> Float {
        guard let wrap else { return 0 }
        guard let taper = wrapTaper, taper != 0 else { return wrap }
        let sa = sin(taper * .pi/180)
        return pts.map { wrap+$0.y*sa }.min() ?? wrap
    }
    fileprivate func domedSolid(_ id:Int,rise:Float,path:[P],caps:[[Int]],clockwise:Bool,world:(V)->V) -> [Face] {
        let lo = Swift.min(startZ,endZ), hi = Swift.max(startZ,endZ)
        let size = path.reduce((P(repeating:.infinity),P(repeating:-.infinity))) { (simd_min($0.0,$1),simd_max($0.1,$1)) }
        let step = Swift.max(0.3,length(size.1-size.0)/30)
        func clearance(_ q:P) -> Float {
            path.indices.map { i -> Float in
                let a = path[i], b = path[(i+1)%path.count], d = b-a
                let t = Swift.max(0,Swift.min(1,dot(q-a,d)/Swift.max(dot(d,d),1e-9)))
                return length(a+d*t-q)
            }.min() ?? 0
        }
        // Farthest interior distance, from the cap triangles' sample points.
        var reach:Float = 1e-6
        var cache = [SIMD2<Int32>:Float]()
        func key(_ q:P) -> SIMD2<Int32> { SIMD2(Int32((q.x*1000).rounded()),Int32((q.y*1000).rounded())) }
        func distance(_ q:P) -> Float {
            if let d = cache[key(q)] { return d }
            let d = clearance(q); cache[key(q)] = d; return d
        }
        var triangles = [[P]]()
        for cap in caps {
            for t in Swift.stride(from:0,to:cap.count-2,by:1) {
                let a = path[cap[0]], b = path[cap[t+1]], c = path[cap[t+2]]
                let k = Swift.max(1,Swift.min(30,Int(ceil(Swift.max(length(b-a),length(c-b),length(a-c))/step))))
                func at(_ i:Int,_ j:Int) -> P { a+(b-a)*(Float(i)/Float(k))+(c-a)*(Float(j)/Float(k)) }
                for i in 0..<k {
                    for j in 0..<(k-i) {
                        triangles.append([at(i,j),at(i+1,j),at(i,j+1)])
                        if i+j < k-1 { triangles.append([at(i+1,j),at(i+1,j+1),at(i,j+1)]) }
                    }
                }
            }
        }
        for tri in triangles { for q in tri { reach = Swift.max(reach,distance(q)) } }
        func top(_ q:P) -> Float {
            let u = Swift.min(distance(q)/reach,1)
            return hi+rise*(1-(1-u)*(1-u)).squareRoot()
        }
        var faces = [Face?]()
        for tri in triangles {
            faces.append(Face(tri.reversed().map { world(V($0.x,$0.y,lo)) },id))
            faces.append(Face(tri.map { world(V($0.x,$0.y,top($0))) },id))
        }
        for i in path.indices {
            let p = path[i], q = path[(i+1)%path.count]
            let n = Swift.max(1,Swift.min(60,Int(ceil(length(q-p)/step))))
            for s in 0..<n {
                let u = p+(q-p)*(Float(s)/Float(n)), v = p+(q-p)*(Float(s+1)/Float(n))
                var side = [world(V(u.x,u.y,lo)),world(V(v.x,v.y,lo)),world(V(v.x,v.y,hi)),world(V(u.x,u.y,hi))]
                if clockwise { side.reverse() }
                faces.append(Face(side,id))
            }
        }
        return faces.compactMap { $0 }
    }
    fileprivate func wrappedSolid(_ id:Int,radius:Float,path:[P],caps:[[Int]],clockwise:Bool,world:(V)->V,projected:((P,Float)->V)? = nil) -> [Face] {
        // A projected emboss sinks 0.2 into the part so its base isn't
        // coplanar with the faces it stands on.
        let lo = Swift.min(0,depth)-(projected != nil && !cut ? 0.2 : 0), hi = Swift.max(0,depth)+(cut ? 0.2 : 0)
        let step = Swift.max(0.4,radius*0.12)
        func bend(_ p:P,_ h:Float) -> V { projected?(p,h) ?? world(wrapPoint(V(p.x,p.y,h),radius:radius)) }
        var faces = [Face?]()
        // One split count for every cap triangle and wall, so shared edges
        // get the same points (different counts leave gaps once bent).
        var longest: Float = 0
        for cap in caps {
            for t in Swift.stride(from:0,to:cap.count-2,by:1) {
                let a = path[cap[0]], b = path[cap[t+1]], c = path[cap[t+2]]
                longest = Swift.max(longest,length(b-a),length(c-b),length(a-c))
            }
        }
        for i in path.indices { longest = Swift.max(longest,length(path[(i+1)%path.count]-path[i])) }
        let k = Swift.max(1,Swift.min(24,Int(ceil(longest/step))))
        // Caps: split each triangle into k×k so the curve follows the drum.
        for cap in caps {
            for t in Swift.stride(from:0,to:cap.count-2,by:1) {
                let a = path[cap[0]], b = path[cap[t+1]], c = path[cap[t+2]]
                func at(_ i:Int,_ j:Int) -> P { a+(b-a)*(Float(i)/Float(k))+(c-a)*(Float(j)/Float(k)) }
                for i in 0..<k {
                    for j in 0..<(k-i) {
                        var tris = [[at(i,j),at(i+1,j),at(i,j+1)]]
                        if i+j < k-1 { tris.append([at(i+1,j),at(i+1,j+1),at(i,j+1)]) }
                        for tri in tris {
                            faces.append(Face(tri.reversed().map { bend($0,lo) },id))
                            faces.append(Face(tri.map { bend($0,hi) },id))
                        }
                    }
                }
            }
        }
        // Walls: each outline edge in short pieces.
        for i in path.indices {
            let p = path[i], q = path[(i+1)%path.count]
            let n = k
            for s in 0..<n {
                let u = p+(q-p)*(Float(s)/Float(n)), v = p+(q-p)*(Float(s+1)/Float(n))
                var side = [bend(u,lo),bend(v,lo),bend(v,hi),bend(u,hi)]
                if clockwise { side.reverse() }
                faces.append(Face(side,id))
            }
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
                        // A crease, or a seam between bodies. Coplanar faces from
                        // different features merge, as in SolidWorks: no line.
                        let d = dot(self[i].normal,self[first].normal)
                        return d < 0.977 || (self[i].id != self[first].id && (d < 0.9999 || self[i].bodySlot != self[first].bodySlot))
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
        if let decal { return decal.valid && sensor == nil && variables == nil && !isSketch && !isPlane && sketch == nil && mesh == nil && boolean == nil }
        if let sensor { return sensor.valid && variables == nil && !isSketch && !isPlane && sketch == nil && mesh == nil && boolean == nil }
        if isEquations {
            guard !isSketch, !isPlane, boolean == nil, hole == nil, body == nil, bindings == nil, let variables else { return false }
            return (try? variables.values()) != nil && configurationsValid
        }
        if configurations != nil || activeConfiguration != nil || dimensionDefaults != nil { return false }
        if let picture, !picture.valid { return false }
        if fullRound == true {
            guard shape == .rectangle, sketch == nil, contours == nil, treatment == nil, draft == nil, hole == nil, shell == nil, revolution == nil,
                  !advanced, thin == nil, rib == nil, mesh == nil, wrap == nil, dome == nil, endCondition == nil, depth2 == nil, !isSketch, !isPlane,
                  abs(depth) > min(width,height)/2+0.01, min(width,height) > 0.02 else { return false }
        }
        if let surfaceMesh {
            return (1...400_000).contains(surfaceMesh.count) && surfaceMesh.allSatisfy({ $0.count == 3 && $0.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && abs($0).max() < 50000 } }) &&
                surface == nil && mesh == nil && !isSketch && !isPlane && sketch == nil && boolean == nil && profile == nil && refGeometry == nil && sketch3D == nil
        }
        if let surface {
            return surface.valid && !isSketch && !isPlane && boolean == nil && mesh == nil && sketch?.chainedPath != nil && refGeometry == nil
        }
        if let refGeometry {
            return refGeometry.valid && !isSketch && !isPlane && !isEquations && boolean == nil && mesh == nil && sketch == nil && flex == nil
        }
        if let sketch3D {
            return sketch3D.count >= 2 && sketch3D.count <= 200 && sketch3D.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && length($0) < 50000 }) &&
                zip(sketch3D,sketch3D.dropFirst()).allSatisfy({ length($1-$0) > 0.01 }) &&
                (sketch3DRadius.map { $0 > 0 && sketch3DSpline != true && SweepPath(points:sketch3D,radius:$0).stations != nil } ?? true) &&
                (sketch3DSpline != true || SweepPath(points:Feature.spline3D(sketch3D,handles:Feature.spreadHandles(sketch3DHandles,count:sketch3D.count),weights:sketch3DHandleWeights)).stations != nil) &&
                (sketch3DHandleWeights.map { $0.count == sketch3D.count && $0.allSatisfy { (0.1...10).contains($0) } && sketch3DHandles != nil } ?? true) &&
                (sketch3DArcs.map { arcs in !arcs.isEmpty && sketch3DSpline != true && sketch3DRadius == nil && Set(arcs).count == arcs.count &&
                    arcs.allSatisfy { k in k >= 1 && k < sketch3D.count-1 && !arcs.contains(k+1) && Feature.arc3D(sketch3D[k-1],sketch3D[k],sketch3D[k+1]) != nil } } ?? true) &&
                (sketch3DHandles.map { ($0.count == 2 || $0.count == sketch3D.count) && $0.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && length($0) < 1e6 } && sketch3DSpline == true } ?? true) &&
                (sketch3DAlong.map { $0.count == sketch3D.count-1 && $0.enumerated().allSatisfy { k,r in ["","X","Y","Z"].contains(r) || Feature.modelDirection(r) != nil || ((r.hasPrefix("P") || r.hasPrefix("N")) && Int(r.dropFirst()).map { $0 >= 1 && $0 < sketch3D.count && $0 != k+1 } == true) } && Feature.along(sketch3D,$0).enumerated().allSatisfy { length($1-sketch3D[$0]) < 1e-3 } } ?? true) &&
                (sketch3DOnFace.map { faces in !faces.isEmpty && faces.allSatisfy { k,v in sketch3D.indices.contains(k) && v.count >= 6 && (v.count == 6 || Feature.faceRegion(decoding:v) != nil) && v.allSatisfy(\.isFinite) && length(V(v[3],v[4],v[5])) > 1e-6 &&
                    abs(dot(sketch3D[k]-V(v[0],v[1],v[2]),normalize(V(v[3],v[4],v[5])))) < 1e-3 } } ?? true) && surface == nil && refGeometry == nil && boolean == nil && mesh == nil && sketch == nil && flex == nil && faceDraft == nil
        }
        if let bodyOp { return bodyOp.valid && !isSketch && !isPlane && boolean == nil && mesh == nil && sketch == nil && bodyMove == nil && moveFace == nil && splitBody == nil && (bodyOp.kind != .delete || body == nil) }
        if let moveFace { return moveFace.valid && !isSketch && !isPlane && boolean == nil && mesh == nil && sketch == nil && flex == nil && faceDraft == nil && bodyMove == nil && deleteFace == nil }
        if let deleteFace { return deleteFace.valid && !isSketch && !isPlane && boolean == nil && mesh == nil && sketch == nil && flex == nil && faceDraft == nil && bodyMove == nil }
        if let faceDraft { return faceDraft.valid && flex == nil && !isSketch && !isPlane && boolean == nil && mesh == nil }
        if let flex { return flex.valid && !isSketch && !isPlane && boolean == nil && mesh == nil && bodyMove == nil }
        if let snapHook, !snapHook.valid { return false }
        if let mountingBoss, !(mountingBoss.valid && shape == .circle && sketch == nil && !cut && depth > 0 && count == 1 && revolution == nil && loft == nil && sweepPath == nil && mountingBoss.hole < width-0.2 && mountingBoss.holeDepth <= depth) { return false }
        if let splitBody { return splitBody.valid && createsBody && splitBody.source != uid && !isSketch && !isPlane && boolean == nil && mesh == nil && sketch == nil && bodyMove == nil && flex == nil }
        if let bodyMove { return bodyMove.valid && !isSketch && !isPlane && boolean == nil && mesh == nil && sketch == nil && (bodyMove.copyOf == nil ? !createsBody : createsBody && bodyMove.copyOf != uid) }
        if (wrapTaper != nil || wrapSphere != nil) && wrap == nil { return false }
        if scribeProject != nil && (scribe != true || wrap != nil) { return false }
        if let helix, !helix.valid || sketch3D == nil || sketch3DSpline != nil || sketch3DArcs != nil || sketch3DAlong != nil || sketch3DOnFace != nil || sketch3DRadius != nil { return false }
        if let guideRefs, guideRefs.isEmpty || guideRefs.count > 4 || loft == nil { return false }
        if embossProject != nil {
            guard embossProject == true, wrap == nil, scribe != true, depth != 0, abs(depth) <= 100, revolution == nil, hole == nil, shell == nil,
                  draft == nil, treatment == nil, !advanced, thin == nil, rib == nil, mesh == nil, count == 1, patternLayout?.points == nil, mirror == nil,
                  endCondition == nil, depth2 == nil, !isSketch, !isPlane, contours == nil else { return false }
        }
        if wrapSphere == true {
            guard let wrap, wrapTaper == nil, outline.allSatisfy({ simd_length($0) <= wrap*Float.pi/2*0.95 }) else { return false }
        }
        if let wrap {
            let rmin = wrapMinRadius(outline)
            guard wrap.isFinite, (1...5000).contains(wrap), wrapTaper.map({ $0.isFinite && abs($0) <= 60 }) ?? true, rmin > 0.5,
                  depth != 0, abs(depth) < rmin, revolution == nil, hole == nil, shell == nil,
                  draft == nil, treatment == nil, !advanced, thin == nil, rib == nil, mesh == nil, count == 1, patternLayout?.points == nil, mirror == nil,
                  endCondition == nil, depth2 == nil, !isSketch, !isPlane, contours == nil,
                  wrapSphere == true || outline.allSatisfy({ abs($0.x) <= Float.pi*wrapMinRadius([$0])*0.98 }) else { return false }
        }
        if let sheet, !sheet.valid || sketch == nil || cut { return false }
        if let dome {
            guard dome.isFinite, dome > 0, dome <= 5000, depth > 0, !cut, wrap == nil, revolution == nil, hole == nil, shell == nil,
                  draft == nil, treatment == nil, !advanced, thin == nil, rib == nil, mesh == nil, endCondition == nil, depth2 == nil,
                  !isSketch, !isPlane, contours == nil else { return false }
        }
        if let mesh {
            guard (4...400_000).contains(mesh.count), mesh.allSatisfy({ $0.count == 3 && $0.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && abs($0).max() < 50000 } }),
                  !isSketch, !isPlane, profile == nil, sketch == nil, contours == nil, hole == nil, revolution == nil, shell == nil, draft == nil,
                  treatment == nil, thin == nil, rib == nil, !advanced, count == 1, patternLayout?.points == nil, mirror == nil, bindings == nil, endCondition == nil, depth2 == nil else { return false }
            return true
        }
        if isPlane {
            return !isSketch && boolean == nil && hole == nil && !advanced && revolution == nil && shell == nil &&
                mirror == nil && profile == nil && (planeRef == nil || support == nil) && (planeDistance == nil) == (planeRef == nil) && (planeAngle.map { $0.count == 3 && $0.allSatisfy(\.isFinite) && abs($0[0]) <= 180 && abs($0[1]) <= 5000 && planeRef != nil } ?? true) && abs(planeDistance ?? 0) <= 5000 && body == nil && !cut && contours == nil &&
                frame?.valid != false && abs(offset) <= 5000
        }
        if isSketch {
            guard boolean == nil,hole == nil,!advanced,revolution == nil,shell == nil,mirror == nil,treatment == nil,
                  draft == nil,profile == nil,body == nil,!cut,count == 1,patternLayout?.points == nil else { return false }
            if frame?.valid == false { return false }
            if let sketch, !sketch.valid { return false }
            if contours?.contains(where:{ !$0.valid }) == true || contoursCross { return false }
            return [width,height,offset,center.x,center.y,angle].allSatisfy { abs($0) <= 5000 } &&
                width >= 0.01 && height >= 0.01 && (shape != .slot || width >= height)
        }
        if !holeValid || (draft != nil && draftEnd() == nil) { return false }
        if createsBody && (cut || boolean != nil) { return false }
        if let boolean {
            return boolean.tool != bodyID && support == nil && !advanced && !cut && shell == nil && treatment == nil && mirror == nil
        }
        if mirror?.valid == false { return false }
        if frame?.valid == false { return false }
        if endCondition == .through && (!cut || revolution != nil) { return false }
        if let depth2 {
            guard (0.01...5000).contains(depth2), endCondition != .symmetric, endCondition != .through,
                  revolution == nil, hole == nil, draft == nil, !advanced else { return false }
        }
        if let extent = endCondition, extent.isUpTo {
            guard revolution == nil, hole == nil, !advanced, let upTo,
                  extent == .upToVertex ? upTo.point != nil : upTo.face != nil,
                  abs(upTo.distance ?? 0) <= 5000 else { return false }
        } else if upTo != nil { return false }
        if (endCondition == .upToNext || endCondition == .upToBody) && (revolution != nil || hole != nil || advanced) { return false }
        if (endCondition == .upToBody) != (upToBody != nil) { return false }
        if let e2 = endCondition2 {
            guard depth2 != nil, e2 == .blind || e2 == .upToNext else { return false }
        }
        if sketch?.isOpen == true && rib == nil { return false }   // open sketches only drive ribs
        if let sketch, !sketch.valid { return false }
        if let contours {
            guard !contours.contains(where:{ !$0.valid }), !advanced, shell == nil, treatment == nil, hole == nil, draft == nil else { return false }
            // Loops must nest or sit apart: crossing or touching loops make
            // the regions ambiguous.
            if contoursCross { return false }
        }
        if rib != nil {
            // An open sketch also drives a thin revolve (SolidWorks open
            // contour → Thin Feature) about the sketch's vertical axis.
            guard let r = rib, (0.1...100).contains(r), ribOutline != nil, contours == nil, thin == nil, hole == nil,
                  revolution == nil || (ribReach == nil && draft == nil),
                  shell == nil, treatment == nil, !advanced, endCondition != .through else { return false }
            if let reach = ribReach {
                guard (0.1...5000).contains(abs(reach)), endCondition == .symmetric, abs(abs(depth)-r) < 1e-4, draft == nil else { return false }
            }
        }
        if ribReach != nil && rib == nil { return false }
        if let thin {
            guard (0.05...500).contains(thin), contours == nil, revolution == nil, hole == nil, shell == nil, draft == nil, treatment == nil, !advanced, thinLoop != nil else { return false }
        }
        if !railValid { return false }
        if treatment != nil && finishedRings() == nil { return false }
        if shell != nil && shellLoops() == nil { return false }
        guard patternValid else { return false }
        if let sweep = revolution {
            guard (0.01...360).contains(abs(sweep) ) else { return false }
            if let k = revolveAxis {
                guard let lines = sketch?.construction, lines.indices.contains(k), lines[k].length >= 0.01 else { return false }
            }
            let frame = revolveFrame
            let path = outline.map(frame.local)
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
    /// Sketch-driven / fill pattern: plane positions for copies 1…n (the
    /// feature's own origin moves to each). Overrides linear/circular.
    var points:[P]? = nil

    // Preserve the original single-row IDs. A fixed stride prevents a
    // column-count change from silently retargeting a dependent sketch.
    static let stride = 12
    static let limit = 36
}

extension Feature {
    var layoutOptions:PatternLayout { patternLayout ?? PatternLayout() }
    var patternRows:Int { patternArc == nil ? layoutOptions.rows : 1 }
    var patternCells:[Int] {
        if let points = layoutOptions.points { return Array(0...min(points.count,PatternLayout.limit*3)) }
        guard (1...12).contains(count),(1...12).contains(patternRows) else { return [] }
        return (0..<patternRows).flatMap { row in
            (0..<count).map { row*PatternLayout.stride+$0 }
        }
    }
    var activeCopies:[Int] { patternCells.filter { !layoutOptions.skipped.contains($0) } }
    var patternValid:Bool {
        let spec = layoutOptions
        if let points = spec.points {
            return (1...(PatternLayout.limit*3)).contains(points.count) && patternArc == nil
                && points.allSatisfy { $0.x.isFinite && $0.y.isFinite && abs($0.x) <= 5000 && abs($0.y) <= 5000 }
                && spec.skipped.allSatisfy { $0 > 0 && $0 <= points.count }
        }
        guard (1...12).contains(count),(1...12).contains(spec.rows),count*patternRows<=PatternLayout.limit,
              abs(spec.direction)<=360,abs(spec.rowPitch)<=5000,abs(spec.pivot.x)<=5000,abs(spec.pivot.y)<=5000,
              spec.skipped.allSatisfy({ $0>0 && $0<144 }) else { return false }
        if let arc = patternArc { return (0.01...360).contains(abs(arc)) && spec.rows == 1 }
        if spec.fixedSpan && count<2 { return false }
        return spec.rows == 1 || abs(spec.rowPitch)>=0.01
    }
    var patternTitle:String {
        if let points = layoutOptions.points { return "Sketch-driven × \(points.count+1)" }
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
        if let points = spec.points, copy-1 < points.count {
            let o = pathOrigin, t = points[copy-1]
            let shift = V(t.x-o.x,t.y-o.y,0)
            return { [self] in map($0+shift) }
        }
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

/// Reference image placed on a sketch plane (SolidWorks Sketch Picture).
struct SketchPicture: Codable, Equatable {
    var image: Data
    var center: P = .zero
    /// Width in mm; height follows the image's aspect ratio.
    var width: Float = 100
    var opacity: Float = 0.4
    var valid: Bool {
        !image.isEmpty && image.count <= 8_000_000 && width.isFinite && (1...10000).contains(width) &&
        center.x.isFinite && center.y.isFinite && abs(center).max() <= 10000 && (0.05...1).contains(opacity)
    }
}

/// SolidWorks reference geometry: axes, points and coordinate systems.
enum RefGeometry: Codable, Equatable {
    case axis(origin:V,direction:V)
    case point(V)
    case coordinateSystem(Placement)
    static func == (l:RefGeometry,r:RefGeometry) -> Bool {
        switch (l,r) {
        case let (.axis(a,b),.axis(c,d)): return a == c && b == d
        case let (.point(a),.point(b)): return a == b
        case let (.coordinateSystem(a),.coordinateSystem(b)): return a.translation == b.translation && a.orientation == b.orientation
        default: return false
        }
    }
    var kind:String {
        switch self { case .axis: "Axis"; case .point: "Point"; case .coordinateSystem: "Coordinate System" }
    }
    var valid:Bool {
        func ok(_ v:V) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite && abs(v).max() <= 50000 }
        switch self {
        case .axis(let o,let d): return ok(o) && ok(d) && abs(length(d)-1) < 1e-3
        case .point(let p): return ok(p)
        case .coordinateSystem(let pose): return pose.valid
        }
    }
    var detail:String {
        switch self {
        case .axis(let o,let d): return String(format:"Through %.4g, %.4g, %.4g · direction %.3g, %.3g, %.3g",o.x,o.y,o.z,d.x,d.y,d.z)
        case .point(let p): return String(format:"%.4g, %.4g, %.4g",p.x,p.y,p.z)
        case .coordinateSystem(let pose): let t = pose.translation; return String(format:"Origin %.4g, %.4g, %.4g",t.x,t.y,t.z)
        }
    }
    /// Display lines (model mm), `size` sets the glyph scale.
    func lines(size:Float) -> [(V,V)] {
        switch self {
        case .axis(let o,let d): return [(o-d*size*2,o+d*size*2)]
        case .point(let p):
            let r = size*0.08
            return [(p-V(r,0,0),p+V(r,0,0)),(p-V(0,r,0),p+V(0,r,0)),(p-V(0,0,r),p+V(0,0,r))]
        case .coordinateSystem(let pose):
            let o = pose.translation, r = size*0.6
            var out = [(o,pose.point(V(r,0,0))),(o,pose.point(V(0,r,0))),(o,pose.point(V(0,0,r)))]
            // Small tick on X so the axes can be told apart.
            out.append((pose.point(V(r*0.85,-r*0.06,0)),pose.point(V(r,0,0))))
            return out
        }
    }
}

extension Array where Element == Feature {
    /// The model point nearest `from` along ±`along` (Möller–Trumbore).
    static func nearestHit(_ tris:[[V]],from o:V,along d:V) -> V? {
        var best: Float = .infinity
        for t in tris {
            let e1 = t[1]-t[0], e2 = t[2]-t[0], p = simd_cross(d,e2), det = simd_dot(e1,p)
            guard abs(det) > 1e-9 else { continue }
            let inv = 1/det, s = o-t[0], u = simd_dot(s,p)*inv
            guard u >= -1e-5, u <= 1+1e-5 else { continue }
            let q = simd_cross(s,e1), v = simd_dot(d,q)*inv
            guard v >= -1e-5, u+v <= 1+1e-5 else { continue }
            let h = simd_dot(e2,q)*inv
            if abs(h) < abs(best) { best = h }
        }
        return best.isFinite ? o+d*best : nil
    }
    /// Scribe lines in world space (resolved steps), densified so wrapped
    /// lines follow the cylinder.
    func scribeLines(inactive:Set<Int> = []) -> [(V,V)] {
        var out = [(V,V)]()
        for (i,f) in enumerated() where f.scribe == true && !f.suppressed && !inactive.contains(i) {
            var loops = [f.outline]
            if let contours = f.contours { loops += contours.map { $0.sampled ?? $0.points } }
            let projected = f.scribeProject == true && f.wrap == nil
            let target = projected ? Array(self[..<i]).rebuild().flatMap { face -> [[V]] in
                let p = face.points
                return p.count < 3 ? [] : (1..<(p.count-1)).map { [p[0],p[$0],p[$0+1]] }
            } : []
            let n = simd_normalize(f.axis)
            func world(_ p:P) -> V? {
                if let r = f.wrap { return f.map(f.wrapPoint(V(p.x,p.y,0),radius:r)) }
                let w = f.map(V(p.x,p.y,f.offset))
                return projected ? Self.nearestHit(target,from:w,along:n) : w
            }
            for loop in loops where loop.count >= 2 {
                for k in loop.indices {
                    let a = loop[k], b = loop[(k+1)%loop.count]
                    let n = f.wrap == nil && !projected ? 1 : Swift.max(1,Swift.min(64,Int(simd_length(b-a)/0.5)))
                    for j in 0..<n {
                        let p = a+(b-a)*(Float(j)/Float(n)), q = a+(b-a)*(Float(j+1)/Float(n))
                        // Projected: a piece is kept where both ends land.
                        if let wp = world(p), let wq = world(q) { out.append((wp,wq)) }
                    }
                }
            }
        }
        return out
    }
}

/// Triangles (with outward normals) a projected emboss lands on. Kept only
/// on resolved steps: it encodes as nothing and decodes empty.
struct ProjectionTarget: Codable, Equatable {
    var tris: [[V]] = []
    init(_ tris:[[V]]) { self.tris = tris }
    init(from decoder:Decoder) throws { tris = [] }
    func encode(to encoder:Encoder) throws {}
    /// Nearest hit along ±`d` from `o`, and that triangle's normal.
    func hit(_ o:V,along d:V) -> (V,V)? {
        var best: Float = .infinity, normal = V.zero
        for t in tris {
            let e1 = t[1]-t[0], e2 = t[2]-t[0], p = simd_cross(d,e2), det = simd_dot(e1,p)
            guard abs(det) > 1e-9 else { continue }
            let inv = 1/det, s = o-t[0], u = simd_dot(s,p)*inv
            guard u >= -1e-5, u <= 1+1e-5 else { continue }
            let q = simd_cross(s,e1), v = simd_dot(d,q)*inv
            guard v >= -1e-5, u+v <= 1+1e-5 else { continue }
            let h = simd_dot(e2,q)*inv
            if abs(h) < abs(best) { best = h; normal = simd_normalize(simd_cross(e1,e2)) }
        }
        return best.isFinite ? (o+d*best,normal) : nil
    }
}

/// Direction 2 curves in a loft's local frame (resolved steps only; encodes
/// as nothing).
struct GuideCurves: Codable, Equatable {
    var curves: [[V]] = []
    init(_ curves:[[V]]) { self.curves = curves }
    init(from decoder:Decoder) throws { curves = [] }
    func encode(to encoder:Encoder) throws {}
    /// Where a curve crosses local height z (first crossing), if it does.
    static func point(_ c:[V],atZ z:Float) -> V? {
        for (a,b) in zip(c,c.dropFirst()) {
            let lo = Swift.min(a.z,b.z), hi = Swift.max(a.z,b.z)
            guard z >= lo-1e-4, z <= hi+1e-4 else { continue }
            let t = abs(b.z-a.z) < 1e-6 ? 0 : (z-a.z)/(b.z-a.z)
            return a+(b-a)*t
        }
        return nil
    }
}
extension Feature {
    /// World → this feature's local frame (inverse of `map`).
    func toLocal(_ w:V) -> V { plane.unmap(frame?.rotation.inverse.act(w-origin) ?? w) }
}

/// SolidWorks Helix and Spiral: about `axis` through `center`, starting
/// along `start`. Height = pitch × turns; taper widens (+) or narrows (−)
/// the radius along the height. A spiral (flat) grows the radius by the
/// pitch per turn instead of rising.
struct Helix: Codable, Equatable {
    var center: V
    var axis: V
    var start: V
    var radius: Float
    var pitch: Float
    var turns: Float
    var taper: Float = 0
    var clockwise = false
    var spiral = false
    var valid: Bool {
        [center.x,center.y,center.z,radius,pitch,turns,taper].allSatisfy(\.isFinite) && abs(center).max() < 50000 &&
            abs(length(axis)-1) < 1e-3 && abs(dot(axis,start)) < 1e-3 && abs(length(start)-1) < 1e-3 &&
            radius > 0.01 && radius <= 5000 && pitch > 0.01 && pitch <= 5000 && turns > 0.05 && turns <= 100 && abs(taper) < 80 &&
            (spiral || radius+pitch*turns*tan(taper*Float.pi/180) > 0.01)
    }
    /// The curve, 36 points a turn.
    var points: [V] {
        let side = cross(axis,start)*(clockwise ? -1 : 1)
        let n = Swift.max(8,Int((turns*36).rounded(.up)))
        return (0...n).map { k in
            let t = Float(k)/Float(n)*turns, a = t*2*Float.pi
            let h = spiral ? 0 : pitch*t
            let r = spiral ? radius+pitch*t : radius+h*tan(taper*Float.pi/180)
            return center+(start*cos(a)+side*sin(a))*r+axis*h
        }
    }
    /// One point a quarter turn (up to 200) for the 3D sketch row and handles.
    var controlPoints: [V] {
        let all = points
        let step = Swift.max(1,Int((Float(all.count)/199).rounded(.up)),9)
        var out = Swift.stride(from:0,to:all.count,by:step).map { all[$0] }
        if out.last != all.last { out.append(all.last!) }
        return out
    }
}

/// SolidWorks Move/Copy Body: rotate `angle`° about `axis` through `pivot`,
/// then translate.
struct BodyMove: Codable, Equatable {
    var translation = V.zero
    var axis = V(0,0,1)
    var angle: Float = 0
    var pivot = V.zero
    var copyOf: UUID?
    var valid: Bool {
        [translation.x,translation.y,translation.z,pivot.x,pivot.y,pivot.z,angle].allSatisfy(\.isFinite) &&
            abs(translation).max() <= 50000 && abs(pivot).max() <= 50000 && abs(angle) <= 360 &&
            abs(length(axis)-1) < 1e-3 && (length(translation) > 1e-6 || abs(angle) > 1e-6 || copyOf != nil)
    }
    func apply(_ p:V) -> V { simd_quatf(angle:angle*Float.pi/180,axis:axis).act(p-pivot)+pivot+translation }
    func apply(_ faces:[Face]) -> [Face] {
        faces.map { f in
            var g = f
            g.points = f.points.map(apply)
            g.normal = simd_quatf(angle:angle*Float.pi/180,axis:axis).act(f.normal)
            return g
        }
    }
}

/// Mounting boss extras (mm): centre hole and gussets.
struct MountingBoss: Codable, Equatable {
    var hole: Float = 3
    var holeDepth: Float = 8
    var gussets = 4
    var gussetLength: Float = 4
    var gussetHeight: Float = 6
    var gussetThickness: Float = 1.2
    var valid: Bool {
        [hole,holeDepth,gussetLength,gussetHeight,gussetThickness].allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1000 } &&
            (0...12).contains(gussets) && (gussets == 0 || (gussetLength > 0.05 && gussetHeight > 0.05 && gussetThickness > 0.05)) &&
            (hole == 0) == (holeDepth == 0)
    }
}
extension Feature {
    /// The gussets (fused) and the hole (cut) of a mounting boss.
    var mountingBossFeatures: [Feature] {
        guard let mb = mountingBoss else { return [] }
        let R = width/2
        let base = map(V(center.x,center.y,offset))
        let up = normalize(direction(V(0,0,1))), e1 = normalize(direction(V(1,0,0))), e2 = normalize(direction(V(0,1,0)))
        var out = [Feature]()
        for k in 0..<mb.gussets {
            let a = Float(k)/Float(mb.gussets)*2*Float.pi
            let radial = e1*cos(a)+e2*sin(a), tangent = cross(up,radial)
            var g = Feature(plane:.top)
            g.frame = Placement.basis(origin:base,x:radial,z:-tangent)
            g.sketch = Sketch([P(R-0.3,0),P(R+mb.gussetLength,0),P(R-0.3,Swift.min(mb.gussetHeight,depth))])
            g.offset = -mb.gussetThickness/2
            g.depth = mb.gussetThickness
            g.body = body
            out.append(g)
        }
        if mb.hole > 0 {
            var h = Feature(shape:.circle,plane:plane,center:center,width:mb.hole,height:mb.hole,offset:offset+depth+0.01,depth:-(mb.holeDepth+0.01),cut:true)
            h.frame = frame
            h.body = body
            out.append(h)
        }
        return out
    }
}

/// Snap hook: a beam standing `height` on the face at `base` (normal `up`),
/// `thickness` thick, `width` wide, with a hook of `hookDepth` reaching
/// toward `facing` over the top `hookHeight` (catch face flat, lead-in
/// sloped back to the tip).
struct SnapHook: Codable, Equatable {
    var base: V
    var up: V
    var facing: V
    var height: Float = 10
    var thickness: Float = 1.5
    var width: Float = 4
    var hookDepth: Float = 1
    var hookHeight: Float = 2
    var valid: Bool {
        [base.x,base.y,base.z].allSatisfy(\.isFinite) && abs(base).max() < 50000 && abs(length(up)-1) < 1e-3 && abs(length(facing)-1) < 1e-3 && abs(dot(up,facing)) < 1e-3 &&
            [height,thickness,width,hookDepth,hookHeight].allSatisfy { $0.isFinite && $0 > 0.05 && $0 <= 1000 } && hookHeight < height
    }
    var profile: [P] {
        [P(0,-0.2),P(thickness,-0.2),P(thickness,height-hookHeight),P(thickness+hookDepth,height-hookHeight),P(thickness,height),P(0,height)]
    }
    func feature() -> Feature? {
        guard valid else { return nil }
        var f = Feature(plane:.top)
        // Sketch x = toward the hook, y = up; extruded across the width.
        f.frame = Placement.basis(origin:base,x:facing,z:normalize(cross(facing,up)))
        guard dot(f.frame!.rotation.act(V(0,1,0)),up) > 0.999 else { return nil }
        f.sketch = Sketch(profile)
        f.offset = -width/2
        f.depth = width
        f.snapHook = self
        f.label = "Snap hook"
        return f.valid ? f : nil
    }
}

struct SplitBody: Codable, Equatable {
    var point: V
    var normal: V
    var source: UUID
    var valid: Bool { abs(length(normal)-1) < 1e-3 && [point.x,point.y,point.z].allSatisfy(\.isFinite) && abs(point).max() < 50000 }
    /// (behind, in front) of the plane, or nil if the plane misses the body.
    func apply(_ faces:[Face]) -> ([Face],[Face])? {
        guard !faces.isEmpty else { return nil }
        let b = faces.bounds
        let size = Swift.max(1,length(b.high-b.low))*4+abs(dot(point-(b.low+b.high)/2,normal))*2
        var box = Feature(width:size,height:size,offset:0,depth:size)
        let u = abs(normal.z) < 0.9 ? normalize(cross(V(0,0,1),normal)) : V(1,0,0)
        box.frame = Placement.basis(origin:point,x:u,z:normal)
        let half = box.solid(0)
        let front = commonSolid(faces,half), behind = combine(faces,half,cut:true)
        guard front.volume > 1e-4, behind.volume > 1e-4 else { return nil }
        return (behind,front)
    }
}

/// Appearance presets (SolidWorks appearance library, simplified to colours).
enum Appearance {
    static let presets: [(name:String,color:V)] = [
        ("Red",V(0.86,0.20,0.18)),("Orange",V(0.95,0.52,0.13)),("Yellow",V(0.96,0.80,0.20)),
        ("Green",V(0.26,0.66,0.33)),("Blue",V(0.20,0.45,0.85)),("Purple",V(0.55,0.36,0.78)),
        ("Black",V(0.13,0.13,0.15)),("White",V(0.96,0.96,0.96)),("Steel",V(0.56,0.59,0.62)),
        ("Aluminium",V(0.80,0.82,0.85)),("Brass",V(0.80,0.66,0.32)),("Copper",V(0.78,0.45,0.30))
    ]
}
extension Array where Element == Feature {
    /// Step index → appearance colour, clamped to 0–1.
    var appearanceColors: [Int:V] {
        var out = [Int:V]()
        for (i,f) in enumerated() {
            guard let c = f.appearance, c.x.isFinite, c.y.isFinite, c.z.isFinite else { continue }
            out[i] = simd_clamp(c,V(repeating:0),V(repeating:1))
        }
        return out
    }
    /// Colours every step building `body` (SolidWorks body appearance), or
    /// clears them when `color` is nil.
    func settingBodyAppearance(_ body:UUID,_ color:V?) -> [Feature] {
        map { f in
            var g = f
            if f.bodyID == body, !f.isSketch, !f.isPlane { g.appearance = color }
            return g
        }
    }
}

/// SolidWorks Table Driven Pattern: one "X, Y" offset (mm, on the feature's
/// sketch plane, from the feature) per line or separated by ";".
enum PatternTable {
    static func parse(_ text:String) -> [P]? {
        let rows = text.split(whereSeparator:{ $0 == "\n" || $0 == ";" }).map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }
        guard !rows.isEmpty else { return nil }
        var out = [P]()
        for row in rows {
            let parts = row.split(whereSeparator:{ $0 == "," || $0 == " " || $0 == "\t" }).map(String.init).filter { !$0.isEmpty }
            guard parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]), abs(x) <= 50000, abs(y) <= 50000 else { return nil }
            out.append(P(Float(x),Float(y)))
        }
        return out
    }
}
