import Foundation
import simd

struct Sketch: Codable, Equatable {
    // Radius stays fixed when either endpoint moves. Direction and branch
    // disambiguate the four possible arcs spanning a chord.
    struct Arc: Codable, Equatable {
        var radius:Float
        var clockwise:Bool
        var major:Bool = false
        var tangent:Bool?

        static func through(_ p:P,from a:P,to b:P) -> Arc? {
            let area = Sketch.turn(a,b,p)
            guard abs(area) > 1e-7 else { return nil }
            let u = SIMD2<Double>(a)-SIMD2<Double>(p)
            let v = SIMD2<Double>(b)-SIMD2<Double>(p)
            let r = length(u)*length(v)*length(u-v)/(2*abs(area))
            guard (0.01...10000).contains(r) else { return nil }
            return Arc(radius:Float(r),clockwise:area > 0,major:dot(u,v)>0)
        }

        func geometry(from a:P,to b:P) -> (center:P,sweep:Double)? {
            let d = b-a
            let half = length(d)/2
            guard (0.01...10000).contains(radius),half >= 0.005,
                  half <= radius+max(0.000001,radius.ulp*2) else { return nil }
            let normal = normalize(P(-d.y,d.x))
            let h = sqrt(max(0,(radius-half)*(radius+half)))
            let center = (a+b)/2 + normal*(clockwise == major ? h : -h)
            let angle = 2*asin(min(1,Double(half)/Double(radius)))
            return (center,(clockwise ? -1.0 : 1.0)*(major ? 2*Double.pi-angle : angle))
        }

        func samples(from a:P,to b:P) -> [P]? {
            guard let (center,sweep) = geometry(from:a,to:b) else { return nil }
            // Even subdivisions give an exact midpoint for direct manipulation.
            let steps = max(2,2*Int(ceil(abs(sweep)*12/Double.pi)))
            let v = SIMD2<Double>(a)-SIMD2<Double>(center)
            var result = [a]
            for i in 1..<steps {
                let t = sweep*Double(i)/Double(steps)
                let delta = SIMD2<Double>(v.x*(cos(t)-1)-v.y*sin(t),v.x*sin(t)+v.y*(cos(t)-1))
                result.append(a+P(delta))
            }
            result.append(b)
            return result
        }
    }

    func segment(_ i:Int) -> [P]? {
        guard points.indices.contains(i),edges.indices.contains(i) else { return nil }
        let a = points[i], b = points[(i+1)%points.count]
        guard let arc = edges[i].arc else { return [a,b] }
        return arc.samples(from:a,to:b)
    }

    var sampled:[P]? {
        guard points.count == edges.count else { return nil }
        if !edges.contains(where:{ $0.arc != nil }) { return points }
        var loop = [P]()
        for i in points.indices {
            guard let samples = segment(i) else { return nil }
            loop.append(contentsOf:samples.dropLast())
        }
        return loop
    }

    var cornerIndices:[Int] {
        var index = 0
        return points.indices.map { i in
            defer { index += (segment(i)?.count ?? 2)-1 }
            return index
        }
    }

    func nearestEdge(to point:P,closed:Bool,within range:Float) -> Int? {
        var best = range
        var selected:Int?
        for i in points.indices where closed || i+1 < points.count {
            guard let path = segment(i) else { continue }
            for (a,b) in zip(path,path.dropFirst()) {
                let d = b-a
                let t = min(1,max(0,dot(point-a,d)/max(0.000001,dot(d,d))))
                let error = length(point-a-t*d)
                if error < best { best = error; selected = i }
            }
        }
        return selected
    }

    struct Relation: Codable, Equatable {
        enum Axis: String, Codable, CaseIterable { case free = "Free", horizontal = "Horizontal", vertical = "Vertical" }
        var axis = Axis.free
        var distance: Float?
        var arc: Arc?
        struct Alignment:Codable,Equatable {
            var index:Int
            var perpendicular:Bool
        }
        var fixed:P?
        var angle:Float?
        var equalTo:Int?
        var alignment:Alignment?
    }

    var points: [P] = []
    var edges: [Relation] = []

    init(_ points: [P] = []) {
        self.points = points
        edges = Array(repeating: Relation(), count: points.count)
    }

    // Relation i belongs to the segment from i to i+1, including the closing segment.
    mutating func append(_ point: P) {
        if !edges.isEmpty { edges[edges.count-1] = Relation(fixed:edges[edges.count-1].fixed) }
        points.append(point)
        edges.append(Relation())
    }

    mutating func remove(_ index: Int) {
        let prior = (index+edges.count-1)%edges.count
        remapLinks { j in j == index || j == prior ? nil : (j>index ? j-1 : j) }
        points.remove(at:index)
        edges.remove(at:index)
        if !edges.isEmpty {
            let j = (index+edges.count-1)%edges.count
            edges[j] = Relation(fixed:edges[j].fixed)
        }
    }

    enum LinkKind:String,CaseIterable { case equal = "Equal length", parallel = "Parallel", perpendicular = "Perpendicular" }

    func vector(_ i:Int) -> P { points[(i+1)%points.count]-points[i] }

    func linked(_ i:Int,to ref:Int,kind:LinkKind) -> Sketch? {
        guard edges.indices.contains(i),edges.indices.contains(ref),i != ref,
              points.count == edges.count,edges[i].arc == nil,edges[ref].arc == nil else { return nil }
        var next = self
        if kind == .equal {
            next.edges[i].distance = nil
            next.edges[i].equalTo = ref
        } else {
            next.edges[i].angle = nil
            next.edges[i].axis = .free
            next.edges[i].alignment = .init(index:ref,perpendicular:kind == .perpendicular)
        }
        // Prefer to leave the reference edge alone when first applying a link.
        let anchors:Set<Int> = [ref,(ref+1)%points.count]
        let pin = anchors.contains((i+1)%points.count) ? ref : i
        return next.solved(pin:pin,at:points[pin],anchors:anchors)
    }

    func angled(_ i:Int,degrees:Float) -> Sketch? {
        guard edges.indices.contains(i),edges.count == points.count,edges[i].arc == nil,
              degrees.isFinite,abs(degrees)<=360 else { return nil }
        var next = self
        next.edges[i].angle = degrees
        next.edges[i].axis = .free
        next.edges[i].alignment = nil
        return next.solved(pin:i,at:points[i])
    }

    mutating func remapLinks(_ transform:(Int)->Int?) {
        for i in edges.indices {
            edges[i].equalTo = edges[i].equalTo.flatMap(transform)
            if var link = edges[i].alignment {
                if let j = transform(link.index) {
                    link.index = j
                    edges[i].alignment = link
                } else { edges[i].alignment = nil }
            }
        }
    }

    private var referencesValid:Bool {
        guard edges.count == points.count else { return false }
        for (i,rule) in edges.enumerated() {
            if let angle = rule.angle, !angle.isFinite || abs(angle)>360 || rule.arc != nil { return false }
            if rule.angle != nil && rule.alignment != nil { return false }
            if (rule.angle != nil || rule.alignment != nil) && rule.axis != .free { return false }
            if rule.distance != nil && rule.equalTo != nil { return false }
            for j in [rule.equalTo,rule.alignment?.index].compactMap({$0}) {
                guard edges.indices.contains(j),i != j,rule.arc == nil,edges[j].arc == nil else { return false }
            }
        }
        return true
    }

    var valid: Bool {
        guard referencesValid, triangles != nil else { return false }
        for i in points.indices {
            let d = vector(i)
            let rule = edges[i]
            if let fixed = rule.fixed, !(length(fixed-points[i]) <= 0.0001) { return false }
            if rule.arc?.tangent == true && !tangentAtBothEnds(i) { return false }
            if rule.axis == .horizontal && abs(d.y) > 0.002 { return false }
            if rule.axis == .vertical && abs(d.x) > 0.002 { return false }
            if let l = rule.distance, !(0.01...10000).contains(l) || abs(length(d)-l) > 0.002 { return false }
            if let j = rule.equalTo, abs(length(d)-length(vector(j))) > 0.002 { return false }
            if let a = rule.angle, length(normalize(d)-Self.unit(a)) > 0.0001 { return false }
            if let link = rule.alignment {
                let u = normalize(d),v = normalize(vector(link.index))
                let error = link.perpendicular ? dot(u,v) : dot(u,P(-v.y,v.x))
                if abs(error)>0.0001 { return false }
            }
        }
        return true
    }

    private static func unit(_ degrees:Float) -> P {
        let a = Double(degrees)*Double.pi/180
        return P(Float(cos(a)),Float(sin(a)))
    }

    // Solve pair constraints in both directions. Shared endpoints contribute
    // once with their combined gradient, and pinned vertices never move.
    private mutating func projectLink(_ i:Int,_ k:Int,alignment:Relation.Alignment?,pins:Set<Int>) -> Float {
        let a = vector(i),b = vector(k)
        let la = length(a),lb = length(b)
        guard min(la,lb)>tolerance else { return .infinity }
        let u = a/la,v = b/lb
        let ga,gb:P
        let error:Float
        if let alignment {
            let reference = alignment.perpendicular ? P(-v.y,v.x) : v
            var angle = atan2(dot(u,P(-reference.y,reference.x)),dot(u,reference))
            if angle > .pi/2 { angle -= .pi }
            if angle < -.pi/2 { angle += .pi }
            error = angle
            ga = P(-u.y,u.x)/la
            gb = P(v.y,-v.x)/lb
        } else {
            error = la-lb
            ga = u
            gb = -v
        }
        var gradient = [Int:P]()
        gradient[i,default:.zero] -= ga
        gradient[(i+1)%points.count,default:.zero] += ga
        gradient[k,default:.zero] -= gb
        gradient[(k+1)%points.count,default:.zero] += gb
        let movable = gradient.keys.filter { !pins.contains($0) }.sorted()
        let norm = movable.reduce(Float.zero) { $0+length_squared(gradient[$1]!) }
        if norm>1e-14 {
            for j in movable { points[j] -= gradient[j]!*(error/norm) }
        }
        return abs(error)*(alignment == nil ? 1 : max(1,min(la,lb)))
    }

    func solved(pin:Int,at target:P,anchors:Set<Int> = []) -> Sketch? {
        guard points.indices.contains(pin),referencesValid else { return nil }
        var pins = anchors
        pins.insert(pin)
        var copy = self
        copy.points[pin] = target
        for i in edges.indices {
            if let p = edges[i].fixed {
                if i == pin && length(target-p)>tolerance { return nil }
                copy.points[i] = p
                pins.insert(i)
            }
        }
        for _ in 0..<200 {
            var residual:Float = 0
            for i in points.indices {
                let rule = edges[i]
                let j = (i+1)%points.count
                if rule.axis != .free || rule.distance != nil || rule.angle != nil {
                    let delta = copy.vector(i)
                    var desired = delta
                    if rule.axis == .horizontal { desired.y = 0 }
                    if rule.axis == .vertical { desired.x = 0 }
                    if let angle = rule.angle { desired = Self.unit(angle)*length(delta) }
                    if let l = rule.distance {
                        if length(desired) < tolerance {
                            desired = rule.axis == .vertical ? P(0,1) : P(1,0)
                        }
                        desired = normalize(desired)*l
                    }
                    let change = desired-delta
                    residual = max(residual,length(change))
                    if !pins.contains(j) { copy.points[j] += pins.contains(i) ? change : change/2 }
                    if !pins.contains(i) { copy.points[i] -= pins.contains(j) ? change : change/2 }
                }
                if let ref = rule.equalTo {
                    residual = max(residual,copy.projectLink(i,ref,alignment:nil,pins:pins))
                }
                if let link = rule.alignment {
                    residual = max(residual,copy.projectLink(i,link.index,alignment:link,pins:pins))
                }
            }
            if residual < tolerance { break }
        }
        return copy.valid ? copy : nil
    }

    static func turn(_ a:P,_ b:P,_ c:P) -> Double {
        let u = SIMD2<Double>(b)-SIMD2<Double>(a)
        let v = SIMD2<Double>(c)-SIMD2<Double>(a)
        return u.x*v.y-u.y*v.x
    }
    var signedArea: Double {
        guard let points = sampled else { return 0 }
        return points.indices.reduce(0) { $0 + Self.turn(.zero,points[$1],points[($1+1)%points.count])/2 }
    }

    // Validate a simple loop, then ear-clip it into convex caps for BSP.
    var triangles: [[Int]]? {
        guard let points = sampled else { return nil }
        let n = points.count
        guard n >= 3, points.allSatisfy({abs($0).max() <= 5000 && $0.x.isFinite && $0.y.isFinite}) else { return nil }
        let epsilon = 1e-7
        for i in 0..<n {
            let a = points[i], b = points[(i+1)%n]
            guard length(b-a) >= 0.01, abs(Self.turn(a,b,points[(i+2)%n])) > epsilon else { return nil }
            for j in (i+1)..<n where j != i+1 && !(i == 0 && j == n-1) {
                let c = points[j], d = points[(j+1)%n]
                let lo = simd_max(simd_min(a,b),simd_min(c,d))
                let hi = simd_min(simd_max(a,b),simd_max(c,d))
                if (hi-lo).min() < 0 { continue }
                if Self.turn(a,b,c)*Self.turn(a,b,d) <= 0 && Self.turn(c,d,a)*Self.turn(c,d,b) <= 0 { return nil }
            }
        }
        var loop = Array(points.indices)
        if signedArea < 0 { loop.reverse() }
        var result = [[Int]]()
        while loop.count >= 3 {
            var ear: Int?
            for i in loop.indices {
                let a = loop[(i+loop.count-1)%loop.count], b = loop[i], c = loop[(i+1)%loop.count]
                guard Self.turn(points[a],points[b],points[c]) > epsilon else { continue }
                let occupied = loop.contains { j in
                    j != a && j != b && j != c &&
                    Self.turn(points[a],points[b],points[j]) >= -epsilon &&
                    Self.turn(points[b],points[c],points[j]) >= -epsilon &&
                    Self.turn(points[c],points[a],points[j]) >= -epsilon
                }
                if occupied { continue }
                result.append([a,b,c])
                ear = i
                break
            }
            guard let ear else { return nil }
            loop.remove(at:ear)
        }
        return result
    }
}

// A closed Pencil stroke is interpreted in sketch coordinates. Preserve
// straight-drag tools by returning nil for every open or ambiguous stroke.
extension Feature {
    func traced(_ points:[P],snap:Bool) -> Feature? {
        guard points.count >= 10,let first = points.first,let last = points.last else { return nil }
        let lo = points.reduce(first,simd_min), hi = points.reduce(first,simd_max)
        let size = hi-lo
        guard size.min() > 0.5, length(last-first) < 0.19*size.min() else { return nil }
        let center = (lo+hi)/2
        let samples = points.map { ($0-center)*2/size }
        let areaRatio = abs(Sketch(samples).signedArea)*0.25
        guard (0.16...1.05).contains(areaRatio) else { return nil }
        func snapped(_ p:P) -> P { snap ? p.rounded(.toNearestOrAwayFromZero) : p }
        var result = self
        if size.max()/size.min() < 1.22 && (0.66...0.86).contains(areaRatio) &&
            samples.allSatisfy({abs(length($0)-1) < 0.18}) {
            result.shape = .circle
            result.center = snapped(center)
            let diameter = (size.x+size.y)/2
            result.width = snap ? max(1,diameter.rounded()) : diameter
        } else if areaRatio > 0.87 && samples.allSatisfy({ abs($0).max() > 0.75 }) {
            result.shape = .rectangle
            result = result.drawn(from:snapped(lo),to:snapped(hi))
        } else {
            // Split at the farthest sample, then simplify each open half.
            guard let pivot = points.indices.max(by:{ length(points[$0]-first) < length(points[$1]-first) }) else { return nil }
            var keep = Set([0,pivot])
            var stack = [(0,pivot),(pivot,points.count-1)]
            while let (a,b) = stack.popLast() {
                let d = points[b]-points[a]
                var maximum = size.min()*0.035
                var best: Int?
                for j in (a+1)..<b {
                    let t = max(0,min(1,dot(points[j]-points[a],d)/max(dot(d,d),0.000001)))
                    let error = length(points[j]-points[a]-d*t)
                    if error > maximum { best = j; maximum = error }
                }
                if let j = best {
                    keep.insert(j)
                    guard keep.count <= 40 else { return nil }
                    stack += [(a,j),(j,b)]
                }
            }
            var loop = keep.sorted().map { snapped(points[$0]) }
            while loop.count >= 3 {
                let n = loop.count
                guard let i = loop.indices.first(where:{ abs(Sketch.turn(loop[($0+n-1)%n],loop[$0],loop[($0+1)%n])) < 0.00001 }) else { break }
                loop.remove(at:i)
            }
            result.sketch = Sketch(loop)
            result.center = .zero
            result.angle = 0
        }
        return result.valid ? result : nil
    }
}

extension Sketch {
    // The sketch and solid editors share a dimension operation. For a line
    // the start vertex is pinned as the solver adjusts connected segments.
    func driving(_ index:Int,to value:Float,radius:Bool) -> Sketch? {
        guard edges.indices.contains(index),points.indices.contains(index),
              (0.01...10000).contains(value) else { return nil }
        var next = self
        if radius {
            if edges[index].arc?.tangent == true { return replacingCorner(index,kind:.fillet,size:value) }
            guard edges[index].arc != nil else { return nil }
            next.edges[index].arc?.radius = value
        } else {
            guard next.edges[index].equalTo == nil else { return nil }
            next.edges[index].distance = value
        }
        return next.solved(pin:index,at:points[index])
    }
}

extension Sketch {
    // A corner fillet retains tangency to both neighboring straight edges.
    // A radius edit slides both endpoints along those edges. Reconstruct
    // the original corner from the two tangent lines, without accumulating
    // an extra point or silently releasing an existing length constraint.
    func tangentCorner(_ i:Int) -> P? {
        let n = points.count
        guard n >= 4,edges.count == n,points.indices.contains(i),edges[i].arc?.tangent == true else { return nil }
        let j = (i+1)%n, prior = (i+n-1)%n
        guard edges[prior].arc == nil,edges[j].arc == nil else { return nil }
        let a = points[i], b = points[j]
        let incoming = a-points[prior], outgoing = points[(j+1)%n]-b
        let cross = Self.turn(.zero,incoming,outgoing)
        guard abs(cross) > 1e-7 else { return nil }
        let t = Float(Self.turn(.zero,b-a,outgoing)/cross)
        guard t > 0 else { return nil }
        let corner = a+incoming*t
        return dot(b-corner,outgoing) > 0 ? corner : nil
    }

    func replacingCorner(_ i:Int,kind:Finish.Kind,size:Float) -> Sketch? {
        let n = points.count
        guard n >= 3,points.indices.contains(i),edges.count == n,(0.01...5000).contains(size) else { return nil }
        let prior = (i+n-1)%n
        let resizing = edges[i].arc?.tangent == true
        let out = resizing ? (i+1)%n : i
        guard edges[prior].arc == nil,edges[out].arc == nil,
              edges[prior].distance == nil, edges[out].distance == nil else { return nil }
        guard let corner = resizing ? tangentCorner(i) : points[i] else { return nil }
        let prev = points[prior]-corner, following = points[(out+1)%n]-corner
        let a = normalize(prev), b = normalize(following)
        let halfAngle = acos(min(1,max(-1,dot(a,b))))/2
        guard halfAngle > 0.0001, halfAngle < Float.pi/2-0.0001 else { return nil }
        let setback = kind == .fillet ? size/tan(halfAngle) : size
        guard setback < min(length(prev),length(following))-0.01 else { return nil }
        var result = self
        let incomingEnd = corner+a*setback, outgoingStart = corner+b*setback
        if !resizing {
            guard edges[i].fixed == nil else { return nil }
            result.remapLinks { $0 >= i ? $0+1 : $0 }
            result.points.insert(outgoingStart,at:i+1)
            result.edges.insert(.init(),at:i)
        } else { result.points[out] = outgoingStart }
        result.points[i] = incomingEnd
        if kind == .fillet {
            result.edges[i].arc = Arc(radius:size,clockwise:Self.turn(.zero,a,b)>0,tangent:true)
        } else { result.edges[i].arc = nil }
        return result.valid ? result : nil
    }

    func tangentAtBothEnds(_ i:Int) -> Bool {
        guard tangentCorner(i) != nil,let arc = edges[i].arc,!arc.major else { return false }
        let n = points.count,j = (i+1)%n
        guard let circle = arc.geometry(from:points[i],to:points[j]) else { return false }
        let before = normalize(points[i]-points[(i+n-1)%n])
        let after = normalize(points[(j+1)%n]-points[j])
        func tangent(_ p:P) -> P {
            let v = normalize(p-circle.center)
            return P(-v.y,v.x)*(arc.clockwise ? -1 : 1)
        }
        return length(before-tangent(points[i])) < 0.002 && length(after-tangent(points[j])) < 0.002
    }
}

extension Sketch {
    // A Pencil drag starts the loop or continues its last endpoint.
    // The preview and the committed stroke share the very same snapping.
    func stroke(from start:P,to tip:P,scale:Float,infer:Bool) -> (sketch:Sketch,closed:Bool)? {
        guard scale>0,points.count == edges.count else { return nil }
        var next = self
        if points.isEmpty { next.append(start) }
        guard let a = next.points.last,let first = next.points.first,length(a-start)*scale<=16 else { return nil }
        let delta = tip-a
        guard length(delta)*scale>=5 else { return nil }
        let closing = next.points.count>=3 && length(tip-first)*scale<=14
        var b = closing ? first : tip
        var axis = Relation.Axis.free
        if infer {
            let band = closing ? tolerance : min(8/scale,length(delta)*0.08)
            if abs(b.y-a.y)<=band { b.y = a.y; axis = .horizontal }
            else if abs(b.x-a.x)<=band { b.x = a.x; axis = .vertical }
        }
        let index = next.points.count-1
        if !closing { next.append(b) }
        next.edges[index].axis = axis
        if closing && !next.valid { return nil }
        return (next,closing)
    }
}

extension Sketch {
    func scaled(by factor:Float) -> Sketch? {
        guard valid,factor.isFinite,(0.01...100).contains(factor),let samples = sampled,!samples.isEmpty else { return nil }
        let low = samples.reduce(P(repeating:.infinity)) { simd_min($0,$1) }
        let high = samples.reduce(P(repeating:-.infinity)) { simd_max($0,$1) }
        let center = (low+high)/2
        var next = self
        for i in points.indices {
            let position = center+(points[i]-center)*factor
            if edges[i].fixed != nil && length(position-points[i]) > 0.0001 { return nil }
            next.points[i] = position
            if let radius = edges[i].arc?.radius { next.edges[i].arc?.radius = radius*factor }
            if let distance = edges[i].distance { next.edges[i].distance = distance*factor }
        }
        return next.valid ? next : nil
    }

    func reflected(acrossX:Bool) -> Sketch? {
        guard valid else { return nil }
        var next = self
        for i in edges.indices {
            let p = points[i]
            next.points[i] = acrossX ? P(p.x,-p.y) : P(-p.x,p.y)
            if let arc = edges[i].arc { next.edges[i].arc?.clockwise = !arc.clockwise }
            if let angle = edges[i].angle {
                let reflected = acrossX ? -angle : 180-angle
                next.edges[i].angle = reflected.truncatingRemainder(dividingBy:360)
            }
        }
        return next.valid ? next : nil
    }

    // Offset the analytic lines and circles, then intersect neighboring
    // supports. Keep the original branch of each arc and the loop topology.
    private struct SupportCurve {
        typealias XY = SIMD2<Double>
        let origin:XY
        let direction:XY
        let radius:Double?
        static func normal(_ v:XY) -> XY { XY(-v.y,v.x) }
        func joint(with other:SupportCurve,near p:XY) -> XY? {
            let delta = other.origin-origin
            let base,axis:XY
            let h2:Double
            if let r = radius,let s = other.radius {
                let d = length(delta)
                if d<1e-7 {
                    guard abs(r-s)<1e-7,length(p-origin)>1e-8 else { return nil }
                    return origin+normalize(p-origin)*r
                }
                let x = (r*r-s*s+d*d)/(2*d)
                base = origin+delta*(x/d)
                axis = Self.normal(delta/d)
                h2 = r*r-x*x
            } else if let r = radius {
                axis = other.direction
                base = other.origin-axis*dot(delta,axis)
                h2 = r*r-length_squared(origin-base)
            } else if other.radius != nil {
                return other.joint(with:self,near:p)
            } else {
                let n = Self.normal(other.direction)
                let denominator = dot(direction,n)
                guard abs(denominator)>1e-10 else { return nil }
                return origin+direction*(dot(delta,n)/denominator)
            }
            guard h2 >= -1e-8 else { return nil }
            let step = axis*sqrt(max(0,h2))
            return dot(p-base,axis)>=0 ? base+step : base-step
        }
    }

    func offsetLoop(_ amount:Float) -> Sketch? {
        guard valid,amount.isFinite,abs(amount)<=5000 else { return nil }
        if amount == 0 { return self }
        let ccw = signedArea>0
        var next = self
        var curves = [SupportCurve]()
        for i in edges.indices {
            if let arc = edges[i].arc {
                guard let circle = arc.geometry(from:points[i],to:points[(i+1)%points.count]) else { return nil }
                let r = arc.radius+(arc.clockwise == ccw ? -amount : amount)
                guard (0.01...10000).contains(r) else { return nil }
                next.edges[i].arc?.radius = r
                curves.append(SupportCurve(origin:.init(circle.center),direction:.zero,radius:Double(r)))
            } else {
                let d = normalize(SIMD2<Double>(vector(i)))
                let move = SupportCurve.normal(d)*Double(ccw ? -amount : amount)
                curves.append(SupportCurve(origin:SIMD2<Double>(points[i])+move,direction:d,radius:nil))
            }
        }
        for i in edges.indices {
            let prev = (i+edges.count-1)%edges.count
            let point:SIMD2<Double>
            if edges[i].arc?.tangent == true || edges[prev].arc?.tangent == true {
                let line = curves[i].radius == nil ? curves[i] : curves[prev]
                let circle = curves[i].radius == nil ? curves[prev] : curves[i]
                point = line.origin+line.direction*dot(circle.origin-line.origin,line.direction)
            } else {
                guard let joint = curves[prev].joint(with:curves[i],near:.init(points[i])) else { return nil }
                point = joint
            }
            next.points[i] = P(point)
        }
        for i in edges.indices {
            if let arc = next.edges[i].arc {
                guard let circle = arc.geometry(from:next.points[i],to:next.points[(i+1)%edges.count]),
                      length(circle.center-P(curves[i].origin))<0.002 else { return nil }
            } else if dot(vector(i),next.vector(i))<=0 { return nil }
        }
        guard next.valid,(next.signedArea>0) == ccw else { return nil }
        return next
    }
}
