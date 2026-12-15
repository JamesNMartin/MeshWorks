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
        for i in indices {
            if let link = steps[i].support {
                guard let j = ids[link.parent],let basis = steps[j].supportFrame(link),basis.valid else { return nil }
                steps[i].frame = basis
                if layout.inactive.contains(j) { layout.inactive.insert(i) }
            }
            if steps[i].suppressed { layout.inactive.insert(i) }
            guard layout.add(steps[i],index:i) else { return nil }
            if let id = steps[i].uid {
                guard ids[id] == nil else { return nil }
                ids[id] = i
            }
        }
        return (steps,layout.inactive,layout)
    }
}
