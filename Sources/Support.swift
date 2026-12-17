import simd
import Foundation

struct FaceLink: Codable {
    enum Surface: Codable {
        case start, end, insideStart, insideEnd
        case side(edge:Int, count:Int, shape:Profile, custom:Bool)
    }
    var parent:UUID
    var instance:Int
    var surface:Surface
    var mirrored:Bool?
}

extension Placement {
    static func basis(origin:V,x:V,z:V) -> Placement {
        let normal = normalize(z)
        let y = normalize(cross(normal,x))
        let u = cross(y,normal)
        let rotation = simd_quatf(simd_float3x3(columns:(u,y,normal)))
        return Placement(translation:origin,orientation:rotation.vector)
    }
    static func angled(on plane:Plane,origin:V,angles:V) -> Placement {
        var pose = Placement.basis(origin:origin,x:plane.map(V(1,0,0)),z:plane.map(V(0,0,1)))
        var local = Placement()
        local.move(by:.zero,degrees:angles)
        pose.orientation = (pose.rotation*local.rotation).vector
        return pose
    }
}

extension Feature {
    func translated(by delta:V) -> Feature? {
        guard !advanced,boolean == nil,revolution == nil,
              delta.x.isFinite,delta.y.isFinite,delta.z.isFinite else { return nil }
        var next = self
        next.center += P(dot(delta,u),dot(delta,v))
        next.offset += dot(delta,axis)
        return next.valid ? next : nil
    }
    func settingFaceDistance(from reference:V,to moving:V,normal:V,distance:Float) -> Feature? {
        guard distance.isFinite,(0...5000).contains(distance),
              abs(length(normal)-1)<0.0001 else { return nil }
        let current = dot(moving-reference,normal)
        let sign:Float = current < 0 ? -1 : 1
        return translated(by:normal*(sign*distance-current))
    }

    /// SolidWorks "At angle" plane: this plane turned by `degrees` about a
    /// hinge line lying in it, parallel to its local X (or Y with `aboutY`)
    /// at `hinge` mm from the origin along the other axis. The result is a
    /// standalone reference plane through the hinge line.
    func angledPlane(degrees:Float,hinge:Float,aboutY:Bool) -> Feature? {
        guard degrees.isFinite, hinge.isFinite, abs(degrees) <= 180, abs(hinge) <= 5000 else { return nil }
        let a = degrees*Float.pi/180
        let localTurn = simd_quatf(angle:a,axis:aboutY ? V(0,1,0) : V(1,0,0))
        let basis = simd_quatf(simd_float3x3(columns:(plane.map(V(1,0,0)),plane.map(V(0,1,0)),plane.map(V(0,0,1)))))
        let base = frame?.rotation ?? simd_quatf(angle:0,axis:V(0,0,1))
        let hingePoint = map(aboutY ? V(hinge,0,offset) : V(0,hinge,offset))
        var next = Feature(plane:plane)
        next.frame = Placement(translation:hingePoint,orientation:simd_normalize(base*basis*localTurn*basis.inverse).vector)
        next.offset = 0
        next.planeOnly = true
        next.uid = UUID()
        return next.valid ? next : nil
    }

    /// Reference plane through three model points (origin at `a`, X toward `b`).
    static func planeThrough(_ a:V,_ b:V,_ c:V) -> Feature? {
        guard [a,b,c].allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && abs($0).max() <= 5000 }) else { return nil }
        let n = cross(b-a,c-a)
        guard length(b-a) > 0.01, length(n) > 1e-4*max(1,length(b-a)*length(c-a)) else { return nil }
        var next = Feature(plane:.top)
        next.frame = Placement.basis(origin:a,x:b-a,z:normalize(n))
        next.offset = 0
        next.planeOnly = true
        next.uid = UUID()
        return next.valid ? next : nil
    }

    /// A model-space line (a reference axis) as a centerline in this sketch
    /// step's own coordinates, `reach` mm each side of the point nearest the
    /// sketch origin. Nil unless the line lies in the sketch plane.
    func centerline(throughAxis o:V,direction d:V,reach:Float = 100) -> Sketch.Centerline? {
        let n = axis, dn = normalize(d)
        let base = map(V(0,0,offset))
        guard abs(dot(dn,n)) < 1e-3, abs(dot(o-base,n)) < 0.01 else { return nil }
        func local(_ p:V) -> P {
            let q = P(dot(p-base,u),dot(p-base,v))-center
            let t = -angle * .pi/180
            return P(cos(t)*q.x-sin(t)*q.y,sin(t)*q.x+cos(t)*q.y)
        }
        let closest = o+dn*dot(base-o,dn)
        let line = Sketch.Centerline(a:local(closest-dn*reach),b:local(closest+dn*reach))
        return line.length > 0.01 ? line : nil
    }

    var planeName:String {
        if support != nil { return "Linked face" }
        return frame == nil ? plane.rawValue : "Custom plane"
    }
    var origin:V { frame?.translation ?? .zero }
    var u:V { direction(V(1,0,0)) }
    var v:V { direction(V(0,1,0)) }
    func direction(_ p:V) -> V {
        let d = plane.map(p)
        return frame?.rotation.act(d) ?? d
    }
    func map(_ p:V) -> V { origin+direction(p) }

    private var controlOutline:[P] {
        let path = outline
        guard let sketch else { return path }
        return sketch.cornerIndices.map { path[$0] }
    }

    func supportFrame(_ link:FaceLink) -> Placement? {
        guard boolean == nil,uid == link.parent, activeCopies.contains(link.instance),
              !advanced, revolution == nil, endCondition != .through else { return nil }
        if link.mirrored == true {
            guard let mirror else { return nil }
            var source = link
            source.mirrored = nil
            guard let pose = supportFrame(source) else { return nil }
            return .basis(origin:mirror.point(pose.translation),x:mirror.direction(pose.rotation.act(V(1,0,0))),
                          z:mirror.direction(pose.rotation.act(V(0,0,1))))
        }
        let transform = instanceTransform(copy:link.instance)
        let sign: Float = (cut ? -1 : 1)*(depth > 0 ? 1 : -1)
        switch link.surface {
        case .start,.end,.insideStart,.insideEnd:
            let z:Float, facing:Float
            let direction:Float = depth > 0 ? 1 : -1
            switch link.surface {
            case .start: z = startZ; facing = -sign
            case .end: z = endZ; facing = sign
            case .insideStart:
                guard let shell,!shell.opening.atStart else { return nil }
                z = startZ+direction*shell.thickness
                facing = sign
            case .insideEnd:
                guard let shell,!shell.opening.atEnd else { return nil }
                z = endZ-direction*shell.thickness
                facing = -sign
            case .side: return nil
            }
            let pivot = sketch == nil ? center : controlOutline.reduce(P.zero,+)/Float(controlOutline.count)
            let anchor = transform(V(pivot.x,pivot.y,z))
            let angleRad = angle*Float.pi/180
            let x = transform(V(cos(angleRad),sin(angleRad),0))-transform(.zero)
            return .basis(origin:anchor,x:x,z:axis*facing)
        case let .side(edge,n,kind,custom):
            let path = controlOutline
            guard path.count == n, path.indices.contains(edge), sketch?.edges[edge].arc == nil, kind == shape, custom == (sketch != nil) else { return nil }
            let a = path[edge], b = path[(edge+1)%n]
            let z = (startZ+endZ)/2
            let p = transform(V(a.x,a.y,z)), q = transform(V(b.x,b.y,z))
            guard length(q-p) > tolerance else { return nil }
            let winding:Float = (sketch?.signedArea ?? 1) < 0 ? -1 : 1
            if let end = draftEnd() {
                let indices = cornerIndices
                let aa = end[indices[edge]],bb = end[indices[(edge+1)%n]]
                let start = transform(V(a.x,a.y,startZ))
                let finish = transform(V(aa.x,aa.y,endZ))
                let mid = (a+b+aa+bb)/4
                let normal = cross(q-p,finish-start)*winding*sign
                return .basis(origin:transform(V(mid.x,mid.y,z)),x:q-p,z:normal)
            }
            let normal = cross(q-p,axis)*winding*(cut ? -1 : 1)
            return .basis(origin:(p+q)/2,x:q-p,z:normal)
        }
    }

    func supportingSketch(hit:V,normal:V,shape requested:Profile) -> Feature? {
        guard boolean == nil,let uid, !advanced, revolution == nil, endCondition != .through else { return nil }
        var candidates:[FaceLink.Surface] = [.start,.end]
        if shell != nil { candidates += [.insideStart,.insideEnd] }
        let path = controlOutline
        if hasCorners || shape == .slot {
            for i in path.indices {
                if sketch?.edges[i].arc != nil { continue }
                // Only the two long straight sides of a slot are planar.
                if sketch == nil && shape == .slot && (path.count != 50 || (i != 24 && i != 49)) { continue }
                candidates.append(.side(edge:i,count:path.count,shape:shape,custom:sketch != nil))
            }
        }
        var best:Feature?
        var distance = Float.infinity
        instances { copy,reflected in
            for surface in candidates {
                let link = FaceLink(parent:uid,instance:copy,surface:surface,mirrored:reflected)
                guard let pose = supportFrame(link),pose.valid else { continue }
                let z = pose.rotation.act(V(0,0,1))
                let delta = hit-pose.translation
                guard dot(z,normal) > 0.99999, abs(dot(z,delta)) < 0.002 else { continue }
                let d = length(delta)
                if d < distance {
                    best = Feature(shape:requested,frame:pose,support:link)
                    distance = d
                }
            }
        }
        return best
    }
}

extension Array where Element == Feature {
    // Resolve in history order. Missing or reordered parents invalidate a
    // commit. Suppression propagates without changing child suppression flags.
    func supported() -> (steps:[Feature],inactive:Set<Int>,layout:BodyLayout)? {
        var steps = self
        var ids = [UUID:Int]()
        var layout = BodyLayout()
        var offSketches = Set<Int>()
        // Global variables first, then each step's bound dimensions.
        var env = [String:Double]()
        var configOff = Set<UUID>()
        var configDims = [UUID:[(String,Double)]]()
        for step in steps where step.isEquations {
            configOff.formUnion(step.activeConfigurationSuppressed)
            for (key,value) in step.configuredDimensions {
                guard let (uid,dimension) = Configuration.parse(key) else { return nil }
                configDims[uid,default:[]].append((dimension,value))
            }
            for v in step.configuredVariables ?? [] {
                guard Expression.isName(v.name), env[v.name] == nil, let value = try? Expression.evaluate(v.expression,env) else { return nil }
                env[v.name] = value
            }
        }
        for i in indices {
            if let uid = steps[i].uid, let dims = configDims[uid] {
                for (key,value) in dims.sorted(by:{ $0.0 < $1.0 }) where steps[i].bindings?[key] == nil {
                    guard let next = steps[i].applying(key,value) else { return nil }
                    steps[i] = next
                }
            }
            if let bindings = steps[i].bindings {
                for (key,text) in bindings.sorted(by:{ $0.key < $1.key }) {
                    let unit = Feature.isLengthBinding(key) ? Double(steps[i].bindingUnit ?? 1) : 1
                    guard let value = try? Expression.evaluate(text,env), let next = steps[i].applying(key,value*unit) else { return nil }
                    steps[i] = next
                }
            }
            if let ref = steps[i].profile {
                // Profile comes from an earlier sketch step; its placement wins.
                guard !steps[i].isSketch,let j = ids[ref],steps[j].isSketch else { return nil }
                let s = steps[j]
                steps[i].shape = s.shape
                steps[i].plane = s.plane
                steps[i].center = s.center
                steps[i].width = s.width
                steps[i].height = s.height
                steps[i].angle = s.angle
                steps[i].sketch = s.sketch
                steps[i].contours = s.contours
                steps[i].frame = s.frame
                steps[i].offset = s.offset
                steps[i].support = nil
                if offSketches.contains(j) { layout.inactive.insert(i) }
            }
            if steps[i].embossProject == true {
                // Projected emboss/deboss: the model before it, as triangles;
                // every outline point must land on it.
                let tris = Array(steps[..<i]).rebuild().flatMap { face -> [[V]] in
                    let p = face.points
                    return p.count < 3 ? [] : (1..<(p.count-1)).map { [p[0],p[$0],p[$0+1]] }
                }
                let target = ProjectionTarget(tris)
                let n = simd_normalize(steps[i].axis)
                guard !tris.isEmpty, steps[i].outline.allSatisfy({ target.hit(steps[i].map(V($0.x,$0.y,steps[i].offset)),along:n) != nil }) else { return nil }
                steps[i].projectionTarget = target
            }
            if steps[i].sketch3D != nil && steps[i].hasModelAnchors {
                // 3D sketch relations to the model follow the faces and
                // edges they were made on (steps before it, already resolved).
                let next = steps[i].followingModel(Array(steps[..<i]).rebuild()) { ids[$0] }
                guard next.valid else { return nil }
                steps[i] = next
            }
            if let refs = steps[i].guideRefs {
                // Direction 2 curves: earlier 3D sketches, in the loft's frame.
                var curves = [[V]]()
                for ref in refs {
                    guard let j = ids[ref], j < i, let path = steps[j].anySweepPath, path.points.count >= 2 else { return nil }
                    curves.append(path.points.map { steps[i].toLocal($0) })
                }
                steps[i].guideCurves = GuideCurves(curves)
            }
            if let ref = steps[i].pathRef {
                // Sweep follows an earlier 3D sketch (after the profile, whose plane it uses).
                guard let j = ids[ref], let source = steps[j].anySweepPath,
                      let path = steps[i].sweepPath(along:source.points,radius:source.radius) else { return nil }
                steps[i].sweepPath = path
            }
            if let ref = steps[i].planeRef {
                // Placed on a reference plane: follow its resolved placement.
                // A plane on a plane stores its offset relative to the parent.
                guard let j = ids[ref],steps[j].isPlane else { return nil }
                let relative = steps[i].isPlane ? steps[i].planeDistance ?? 0 : 0
                if steps[i].isPlane, let angle = steps[i].planeAngle, angle.count == 3 {
                    // At an angle: turn the parent's resolved plane again.
                    var parent = Feature(plane:steps[j].plane)
                    parent.frame = steps[j].frame
                    parent.offset = steps[j].offset
                    guard let turned = parent.angledPlane(degrees:angle[0],hinge:angle[1],aboutY:angle[2] > 0.5) else { return nil }
                    steps[i].plane = turned.plane
                    steps[i].frame = turned.frame
                    steps[i].offset = turned.offset
                } else {
                    steps[i].plane = steps[j].plane
                    steps[i].frame = steps[j].frame
                    steps[i].offset = steps[j].offset+relative
                }
                steps[i].support = nil
            }
            if let link = steps[i].support {
                guard let j = ids[link.parent],let basis = steps[j].supportFrame(link),basis.valid else { return nil }
                steps[i].frame = basis
                if layout.inactive.contains(j) { layout.inactive.insert(i) }
            }
            if let extent = steps[i].endCondition, extent.isUpTo, let target = steps[i].upTo {
                // Up to vertex / surface: depth reaches the target along the
                // extrude axis, measured at the profile center.
                let f = steps[i]
                let c = f.map(V(f.center.x,f.center.y,f.offset))
                var t:Float
                if extent == .upToVertex {
                    guard let point = target.point else { return nil }
                    t = dot(point-c,f.axis)
                } else {
                    guard let link = target.face, let j = ids[link.parent],
                          let pose = steps[j].supportFrame(link), pose.valid else { return nil }
                    let n = pose.rotation.act(V(0,0,1))
                    var o = pose.translation
                    if extent == .offsetFromSurface {
                        let side:Float = dot(c-o,n) < 0 ? -1 : 1
                        o += n*side*(target.distance ?? 0)
                    }
                    let denom = dot(f.axis,n)
                    guard abs(denom) > 0.05 else { return nil }
                    t = dot(o-c,n)/denom
                    if layout.inactive.contains(j) { layout.inactive.insert(i) }
                }
                guard abs(t) >= 0.01, abs(t) <= 5000 else { return nil }
                steps[i].depth = t
            }
            if steps[i].endCondition == .upToNext || steps[i].endCondition2 == .upToNext || steps[i].endCondition == .upToBody {
                // Up to next: the nearest face of an earlier, active solid
                // hit by the extrude axis through the profile center.
                // Direction 1 follows the depth sign; Direction 2 is opposite.
                let f = steps[i]
                let c = f.map(V(f.center.x,f.center.y,f.offset))
                let forward = f.axis*(f.depth < 0 ? -1 : 1)
                func next(_ axis:V,body:UUID? = nil) -> Float? {
                    var best:Float?
                    for j in 0..<i where !layout.inactive.contains(j) && !steps[j].isReference && !steps[j].cut && steps[j].boolean == nil
                        && (body == nil || steps[j].bodyID == body) {
                        for face in steps[j].solid(j) {
                            let denom = dot(axis,face.normal)
                            guard abs(denom) > 0.05 else { continue }
                            let t = dot(face.points[0]-c,face.normal)/denom
                            guard t >= 0.01, t < (best ?? 5000.01), face.contains(c+axis*t) else { continue }
                            best = t
                        }
                    }
                    return best
                }
                if f.endCondition == .upToNext {
                    guard let t = next(forward) else { return nil }
                    steps[i].depth = f.depth < 0 ? -t : t
                }
                if f.endCondition == .upToBody {
                    // Up to body: the nearest face of the chosen body only.
                    guard let body = f.upToBody, let t = next(forward,body:body) else { return nil }
                    steps[i].depth = f.depth < 0 ? -t : t
                }
                if f.endCondition2 == .upToNext {
                    guard let t = next(-forward) else { return nil }
                    steps[i].depth2 = t
                }
            }
            if steps[i].suppressed || steps[i].uid.map(configOff.contains) == true { layout.inactive.insert(i) }
            if steps[i].isReference {
                // Sketches never add geometry. Track whether they are switched off
                // so features built from them follow.
                if layout.inactive.contains(i) { offSketches.insert(i) }
                layout.inactive.insert(i)
            } else {
                guard layout.add(steps[i],index:i) else { return nil }
            }
            if let id = steps[i].uid {
                guard ids[id] == nil else { return nil }
                ids[id] = i
            }
        }
        return (steps,layout.inactive,layout)
    }
}

extension Face {
    /// Whether a point on this face's plane lies inside its polygon.
    func contains(_ p:V) -> Bool {
        let n = simd_abs(normal)
        // Drop the dominant axis and test in 2D (even-odd rule).
        func flat(_ v:V) -> SIMD2<Float> {
            n.x >= n.y && n.x >= n.z ? SIMD2(v.y,v.z) : n.y >= n.z ? SIMD2(v.x,v.z) : SIMD2(v.x,v.y)
        }
        let q = flat(p)
        var inside = false
        var j = points.count-1
        for i in points.indices {
            let a = flat(points[i]), b = flat(points[j])
            if (a.y > q.y) != (b.y > q.y) && q.x < (b.x-a.x)*(q.y-a.y)/(b.y-a.y)+a.x { inside.toggle() }
            j = i
        }
        return inside
    }
}
