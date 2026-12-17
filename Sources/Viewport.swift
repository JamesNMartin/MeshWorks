import MetalKit

private struct Vertex {
    var p: V
    var color: V
    var normal: V = .zero
}
private let shaders = """
#include <metal_stdlib>
using namespace metal;
struct GridOut { float4 position [[position]]; float2 uv; float2 clip; };
vertex GridOut gridVertex(uint i [[vertex_id]],constant float4x4 &grid [[buffer(0)]]) {
    float2 p = i == 0 ? float2(-1,-1) : (i == 1 ? float2(3,-1) : float2(-1,3));
    float2 uv = (grid * float4(p,0,1)).xy;
    return {float4(p,0.999,1),uv,p};
}
fragment float4 gridFragment(GridOut in [[stage_in]]) {
    float2 d = max(fwidth(in.uv),float2(0.000001));
    float2 fine = abs(fract(in.uv+0.5)-0.5)/d;
    float2 coarse = abs(fract(in.uv/5+0.5)-0.5)*5/d;
    float smallLine = 1.0-smoothstep(0.2,1.05,min(fine.x,fine.y));
    float largeLine = 1.0-smoothstep(0.35,1.35,min(coarse.x,coarse.y));
    float fade = 1.0-smoothstep(0.43,1.35,length(in.clip));
    float3 bg = float3(0.925,0.943,0.961);
    float3 base = bg - float3(0.055*smallLine+0.045*largeLine);
    float2 axis = abs(in.uv)/d;
    base = mix(base,float3(0.84,0.55,0.54),1.0-smoothstep(0.25,1.6,axis.y));
    base = mix(base,float3(0.45,0.72,0.62),1.0-smoothstep(0.25,1.6,axis.x));
    return float4(mix(bg,base,fade),1);
}
struct DecalV { float3 p; float2 uv; };
struct DecalOut { float4 pos [[position]]; float2 uv; float slice; };
vertex DecalOut decalVertex(uint i [[vertex_id]], constant float4x4 &m [[buffer(1)]],
                            constant float4 &plane [[buffer(2)]], device const DecalV *v [[buffer(0)]]) {
    return {m*float4(v[i].p,1),v[i].uv,dot(plane,float4(v[i].p,1))};
}
fragment float4 decalFragment(DecalOut in [[stage_in]], texture2d<float> t [[texture(0)]]) {
    if (in.slice > 0.00001) discard_fragment();
    constexpr sampler s(filter::linear,address::clamp_to_edge);
    float4 c = t.sample(s,in.uv);
    if (c.a < 0.03) discard_fragment();
    return c;
}
struct Vertex { float3 p, color, normal; };
struct Out { float4 pos [[position]]; float3 color, normal; float slice; };
vertex Out project(uint i [[vertex_id]], constant float4x4 &m [[buffer(1)]],
                   constant float4 &plane [[buffer(2)]], device const Vertex *vertices [[buffer(0)]]) {
    Vertex v = vertices[i];
    float4 pos = m * float4(v.p,1);
    float3 normal = float3(0);
    if(length_squared(v.normal)>0.1) {
        normal = normalize(float3(dot(v.normal,normalize(float3(m[0].x,m[1].x,m[2].x))),
                                   dot(v.normal,normalize(float3(m[0].y,m[1].y,m[2].y))),
                                   dot(v.normal,normalize(-float3(m[0].z,m[1].z,m[2].z)))));
    } else { pos.z -= 0.000002; }
    return {pos,v.color,normal,dot(plane,float4(v.p,1))};
}
struct ShadeOut { float4 color [[color(0)]]; float depth [[depth(any)]]; };
// Back-facing pixels sit 0.2 mm further away, so where two surfaces
// coincide (a cut wall on a boss wall, touching bodies) the front one
// always wins instead of speckling.
ShadeOut lit(Out v,float4 c) {
    float push = (length_squared(v.normal) > 0.1 && v.normal.z < 0.0) ? 0.000004 : 0.0;
    return {c,v.pos.z+push};
}
fragment ShadeOut shade(Out v [[stage_in]]) {
    if (v.color.x < -2.5) {
        // Zebra stripes from the smooth view-space normal.
        if (v.slice > 0.00001) discard_fragment();
        float3 n = length_squared(v.normal) > 0.1 ? normalize(v.normal) : float3(0,0,1);
        float s = fract((n.y*0.85+n.x*0.35)*7.0);
        return lit(v,s < 0.5 ? float4(0.08,0.08,0.1,1) : float4(0.97,0.97,0.98,1));
    }
    if (v.color.x < 0.0) {
        if (v.color.x < -1.5) return lit(v,float4(0.48,0.20,0.05,1));
        float stripe = fract((v.pos.x+v.pos.y)/26.0);
        float tint = smoothstep(0.05,0.13,abs(stripe-0.5));
        return lit(v,float4(mix(float3(0.91,0.46,0.12),float3(1.0,0.80,0.52),tint),1));
    }
    if (v.slice > 0.00001) discard_fragment();
    if(length_squared(v.normal)<0.1) return lit(v,float4(v.color,1));
    float3 n = normalize(v.normal);
    float3 light = normalize(float3(-0.45,0.72,0.55));
    float diffuse = max(0.0f,dot(n,light));
    float gloss = pow(max(0.0f,dot(n,normalize(light+float3(0,0,1)))),32.0f);
    float rim = pow(1.0f-abs(n.z),3.0f);
    return lit(v,float4(v.color*(0.56+0.46*diffuse)+0.16*gloss+0.07*rim,1));
}
"""

final class Viewport: MTKView, MTKViewDelegate, UIGestureRecognizerDelegate {
    private var pipeline: MTLRenderPipelineState!
    private var gridPipeline: MTLRenderPipelineState!
    private var decalPipeline: MTLRenderPipelineState!
    private var decalDepth: MTLDepthStencilState!
    private var decalDraws:[(MTLBuffer,MTLTexture,Int)] = []
    /// Decals drawn on the model (images on faces).
    var decals:[Decal] = [] { didSet { if oldValue != decals { uploadDecals() } } }
    private func uploadDecals() {
        guard let gpu = device else { return }
        let loader = MTKTextureLoader(device:gpu)
        struct DV { var p:V; var uv:SIMD2<Float> }
        decalDraws = decals.compactMap { d in
            // Trimmed to the faces it sits on (holes and edges cut it).
            let verts = d.mesh(on:faces).map { DV(p:$0.p,uv:$0.uv) }
            guard !verts.isEmpty, let texture = try? loader.newTexture(data:d.png,options:[.SRGB:false,.origin:MTKTextureLoader.Origin.topLeft]),
                  let buffer = gpu.makeBuffer(bytes:verts,length:MemoryLayout<DV>.stride*verts.count) else { return nil }
            return (buffer,texture,verts.count)
        }
        setNeedsDisplay()
    }
    var gridPlane: Plane? { didSet { if oldValue != gridPlane { setNeedsDisplay() } } }
    var showGrid = true { didSet { setNeedsDisplay() } }
    var workingBounds: CGRect? { didSet { if oldValue != workingBounds { setNeedsDisplay() } } }
    private var viewport: CGRect { workingBounds ?? bounds }
    private var cameraPan: P { pan+P(Float(viewport.midX-bounds.midX),Float(bounds.midY-viewport.midY)) }
    private var queue: MTLCommandQueue!
    private var depth: MTLDepthStencilState!
    private var buffer: MTLBuffer?
    private var triangles = 0, total = 0
    private var sectionBuffer:MTLBuffer?
    private var sectionTriangles = 0, sectionCount = 0
    private var clipPlane = SIMD4<Float>.zero
    func showSection(_ plane:SectionPlane?,_ mesh:SectionMesh? = nil) {
        clipPlane = plane?.clip ?? .zero
        sectionBuffer = nil
        if let plane, let mesh {
            var vertices = mesh.triangles.map { Vertex(p:$0,color:V(-1,0,0)) }
            sectionTriangles = vertices.count
            for edge in mesh.edges {
                vertices.append(Vertex(p:plane.world(edge.a),color:V(-2,0,0)))
                vertices.append(Vertex(p:plane.world(edge.b),color:V(-2,0,0)))
            }
            sectionCount = vertices.count
            if !vertices.isEmpty {
                sectionBuffer = device?.makeBuffer(bytes:vertices,length:vertices.count*MemoryLayout<Vertex>.stride,options:.storageModeShared)
            }
        }
        setNeedsDisplay()
    }
    private(set) var edges = [(V,V)]()
    private var normals = SurfaceNormals([])
    private(set) var faces = [Face]()
    private(set) var volume: Float = 0
    func display(_ next:[Face], boundaries:[(V,V)], volume:Float, shading:SurfaceNormals? = nil) {
        normals = shading ?? SurfaceNormals(next)
        faces = next
        edges = boundaries
        self.volume = volume
        upload()
        if !decals.isEmpty { uploadDecals() }
    }
    var selected: Int? { didSet { clearHandle(); upload() } }
    // The editor projects the original feature edges even when the
    // preview has already replaced an edge with a bevel or a round.
    struct Guide {
        var a: V
        var b: V
        var group: Int
        var highlighted: Bool
    }
    var guides: [Guide] = [] {
        didSet {
            let vertices = guides.flatMap { guide -> [Vertex] in
                let color = guide.highlighted ? V(1,0.36,0.04) : V(0,0.39,0.88)
                return [Vertex(p:guide.a,color:color),Vertex(p:guide.b,color:color)]
            }
            dragCount = vertices.count
            dragBuffer = vertices.isEmpty ? nil : device?.makeBuffer(bytes:vertices,length:vertices.count*MemoryLayout<Vertex>.stride,options:.storageModeShared)
            setNeedsDisplay()
        }
    }
    var onGuide: ((Int)->Void)?
    private func pickGuide(_ p:P) {
        let (x,y,z) = axes
        func project(_ v:V) -> P { P(dot(v,x),dot(v,y)) }
        var best: Float = 19
        var front = -Float.infinity
        var id: Int?
        for line in guides {
            let a = project(line.a), delta = project(line.b)-a
            let t = min(1,max(0,dot(p-a,delta)/max(dot(delta,delta),0.000001)))
            let distance = length(p-a-t*delta)*scale
            let depth = dot(line.a+(line.b-line.a)*t,z)
            if distance < best-0.5 || (abs(distance-best) < 0.5 && depth > front) {
                id = line.group
                front = depth
                best = distance
            }
        }
        if let id { onGuide?(id) }
    }
    private var dragBuffer: MTLBuffer?
    private var dragCount = 0
    private let handle = UIButton(type:.system)
    private var resizing: (feature:Feature,anchor:V,fromStart:Bool)?
    private var candidate: Feature?
    var onResize: ((Feature)->Void)?
    var onExact: ((Feature,Bool)->Void)?

    func clearHandle() {
        handle.isHidden = true
        resizing = nil
        candidate = nil
        dragBuffer = nil
        dragCount = 0
        setNeedsDisplay()
    }
    func offerHandle(_ feature: Feature,at hit:V,normal:V) {
        guard feature.boolean == nil,!feature.advanced, feature.revolution == nil, feature.endCondition != .through,
              abs(dot(normal,feature.axis)) > 0.9999 else { return }
        let z = dot(feature.axis,hit-feature.origin)
        let start = abs(z-feature.startZ) < abs(z-feature.endZ)
        guard abs(z-(start ? feature.startZ : feature.endZ)) < 0.005 else { return }
        resizing = (feature,hit,start)
        handle.isHidden = false
        positionHandle()
    }
    private var dragVector: P {
        guard let (f,_,start) = resizing else { return P(0,-1) }
        let (x,y,_) = axes
        let direction = f.axis * ((f.depth < 0) == start ? Float(1) : -1)
        let v = P(dot(x,direction),-dot(y,direction))
        return length(v) < 0.2 ? P(0,-1) : v
    }
    var updateDimensions:(()->Void)?
    /// 3D spline handles shown for dragging: each curve point and its
    /// handle tip (world). Dragging a tip moves it in the screen plane.
    var splineEdit: [(point:V,tip:V)] = [] { didSet { layoutSplineHandles() } }
    var onSplineTip: ((Int,V)->Void)?
    private var splineDots: [UIView] = []
    private let splineLines = CAShapeLayer()
    private var splineDragStart: V?
    private func layoutSplineHandles() {
        while splineDots.count < splineEdit.count {
            let dot = UIView(frame:CGRect(x:0,y:0,width:30,height:30))
            let inner = UIView(frame:CGRect(x:7,y:7,width:16,height:16))
            inner.backgroundColor = .systemOrange; inner.layer.cornerRadius = 8
            inner.layer.borderColor = UIColor.white.cgColor; inner.layer.borderWidth = 2
            inner.isUserInteractionEnabled = false
            dot.addSubview(inner)
            dot.accessibilityLabel = "Spline handle"
            dot.addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(splineDrag)))
            addSubview(dot); splineDots.append(dot)
        }
        while splineDots.count > splineEdit.count { splineDots.removeLast().removeFromSuperview() }
        if splineLines.superlayer == nil {
            splineLines.strokeColor = UIColor.systemOrange.cgColor
            splineLines.lineWidth = 2; splineLines.fillColor = nil
            layer.addSublayer(splineLines)
        }
        let path = UIBezierPath()
        for (k,e) in splineEdit.enumerated() {
            splineDots[k].tag = k
            splineDots[k].center = screen(e.tip)
            path.move(to:screen(e.point)); path.addLine(to:screen(e.tip))
        }
        splineLines.path = path.cgPath
    }
    @objc private func splineDrag(_ g:UIPanGestureRecognizer) {
        guard let k = g.view?.tag, splineEdit.indices.contains(k) else { return }
        switch g.state {
        case .began: splineDragStart = splineEdit[k].tip
        case .changed, .ended:
            guard let start = splineDragStart else { return }
            let t = g.translation(in:self)
            let (x,y,_) = axes
            // Screen right is +x, screen down is −y (see `projected`).
            let tip = start+(x*Float(t.x)-y*Float(t.y))/scale
            splineEdit[k].tip = tip
            if g.state == .ended { splineDragStart = nil; onSplineTip?(k,tip) }
        default:
            if let start = splineDragStart { splineEdit[k].tip = start }
            splineDragStart = nil
        }
    }
    func projected(_ direction:V) -> P {
        let (x,y,_) = axes
        return P(dot(x,direction),-dot(y,direction))*scale
    }
    func screen(_ point:V) -> CGPoint {
        let p = projected(point-focus)+P(cameraPan.x,-cameraPan.y)
        return CGPoint(x:bounds.midX+CGFloat(p.x),y:bounds.midY+CGFloat(p.y))
    }
    private func positionHandle() {
        updateDimensions?()
        guard let (f,anchor,start) = resizing else { return }
        let next = candidate ?? f
        let dz = start ? next.startZ-f.startZ : next.endZ-f.endZ
        let p = anchor+f.axis*dz-focus
        let (x,y,_) = axes
        let screen = P(dot(p,x),-dot(p,y))*scale+P(cameraPan.x,-cameraPan.y)+normalize(dragVector)*45
        handle.center = CGPoint(x:max(viewport.minX+45,min(viewport.maxX-45,bounds.midX+CGFloat(screen.x))),
                                y:max(viewport.minY+22,min(viewport.maxY-22,bounds.midY+CGFloat(screen.y))))
        handle.setTitle(" "+DocumentUnits.current.length(Double(abs(next.depth))),for:.normal)
        handle.imageView?.transform = CGAffineTransform(rotationAngle:CGFloat(atan2(dragVector.y,dragVector.x)))
    }
    @objc private func resizeGesture(_ gesture:UIPanGestureRecognizer) {
        guard let (f,_,start) = resizing else { return }
        if gesture.state == .cancelled || gesture.state == .failed {
            candidate = nil
            dragBuffer = nil
            positionHandle()
            setNeedsDisplay()
            return
        }
        let translation = gesture.translation(in:self)
        let d = P(Float(translation.x),Float(translation.y))
        let v = dragVector
        let delta = dot(v,d)/(scale*dot(v,v))*(f.endCondition == .symmetric ? 2 : 1)
        let raw = abs(f.depth)+delta
        let magnitude = max(0.01,min(5000,snap ? raw.rounded() : raw))
        if let next = f.resizing(to:magnitude,fromStart:start) {
            candidate = next
            var vertices = [Vertex]()
            let color = V(0,0.4,1)
            next.instances { i,reflected in
                let solid = next.solid(0,copy:i,mirrored:reflected)
                for polygon in solid {
                    for j in polygon.points.indices {
                        vertices.append(Vertex(p:polygon.points[j],color:color))
                        vertices.append(Vertex(p:polygon.points[(j+1)%polygon.points.count],color:color))
                    }
                }
            }
            dragCount = vertices.count
            if !vertices.isEmpty {
                dragBuffer = device?.makeBuffer(bytes:vertices,length:vertices.count*MemoryLayout<Vertex>.stride,options:.storageModeShared)
            }
            positionHandle()
            setNeedsDisplay()
        }
        if gesture.state == .ended {
            let result = candidate
            clearHandle()
            if let result { onResize?(result) }
        }
    }
    var sketch: Feature? { didSet { upload() } }
    var snap = true
    var componentColors = false
    /// Evaluate overlays: draft analysis against a pull direction, zebra stripes, or a curvature map.
    enum Analysis: Equatable { case draft(pull:V,degrees:Float), zebra, curvature }
    var analysis: Analysis? { didSet { upload() } }
    var warningIDs = Set<Int>()
    private let colors = [V(0.69,0.76,0.84),V(0.54,0.8,0.69),V(0.79,0.66,0.87),V(0.94,0.75,0.53),V(0.74,0.8,0.88)]
    var wire = false { didSet { upload() } }
    struct LoopOverlay {
        var sketch:Sketch
        var closed: Bool
        var selected: Int?
        var constrained: Set<Int>
    }
    var profileFills:[(points:[V],color:V)] = [] { didSet { upload() } }
    /// Step index → appearance colour (faces made by that step).
    var faceColors:[Int:V] = [:] { didSet { if oldValue != faceColors { upload() } } }
    /// Design-tree sketches not consumed by a feature, drawn as wireframe.
    var sketchLines:[(V,V)] = [] { didSet { upload() } }
    var planeLines:[(V,V)] = [] { didSet { upload() } }
    var overlay: LoopOverlay? { didSet { upload() } }
    var loopGesture: ((UIGestureRecognizer.State,P,Float)->Void)?
    func fitLoop(_ points:[P]) {
        guard let sketch, !points.isEmpty else { fit(); return }
        let lo = points.reduce(points[0], simd_min)
        let hi = points.reduce(points[0], simd_max)
        let mid = (lo+hi)/2
        focus = sketch.map(V(mid.x,mid.y,sketch.offset))
        pan = .zero
        zoom = min(100,78/max(length(hi-lo),1))
        upload()
    }
    var sketchOnFace: ((Int,V,V,Profile)->Feature?)?
    var quickProfile: (() -> Profile)?
    var quickPlane: (() -> Plane)?
    var onLiveSize: ((Feature)->Void)?
    private var trace = [P]()
    private var stroke:(feature:Feature,start:P)?
    func cameraRestore() -> ()->Void {
        let pose = (yaw,pitch,focus,pan,zoom)
        return { [weak self] in
            guard let self else { return }
            (self.yaw,self.pitch,self.focus,self.pan,self.zoom) = pose
            self.setNeedsDisplay()
        }
    }
    func focusOn(_ id:Int) {
        let target = faces.filter { $0.id == id }
        guard !target.isEmpty else { fit(); return }
        let (lo,hi) = target.bounds
        focus = (lo+hi)/2
        zoom = min(100,72/max(length(hi-lo),0.1))
        pan = .zero
        setNeedsDisplay()
    }
    var onFeature: ((Feature)->Void)?
    var onPick: ((Face?,V)->Void)?
    var onSelect: ((Int?,V,V)->Void)?
    var cameraChanged: ((Float,Float)->Void)?
    var isNavigator = false
    func setAngles(_ y:Float,_ p:Float) {
        guard y != yaw || p != pitch else { return }
        yaw = y
        pitch = p
        setNeedsDisplay()
    }
    func look(at n:V) {
        yaw = abs(n.z) > 0.99 ? 0 : atan2(n.x,-n.y)
        pitch = asin(max(-1,min(1,n.z)))
        fit()
    }
    private var yaw: Float = 0.65, pitch: Float = 0.65
    private var pan = P.zero
    private var zoom: Float = 1
    private var focus = V.zero
    private var start: P?
    private var scale: Float { max(0.001,Float(min(viewport.width,viewport.height))/100*zoom) }
    private var axes: (V,V,V) {
        if let sketch { return (sketch.u,sketch.v,sketch.axis) }
        let x = V(cos(yaw),sin(yaw),0)
        let z = V(sin(yaw)*cos(pitch),-cos(yaw)*cos(pitch),sin(pitch))
        return (x,cross(z,x),z)
    }
    func orient(_ plane: Plane? = nil) {
        yaw = plane == nil ? 0.65 : (plane == .right ? .pi/2 : 0)
        pitch = plane == nil ? 0.65 : (plane == .top ? .pi/2 : 0)
        fit()
    }
    func fit(points:[V]) {
        var (lo,hi) = faces.bounds
        for p in points { lo = simd_min(lo,p); hi = simd_max(hi,p) }
        guard length(hi-lo).isFinite else { fit(); return }
        focus = (lo+hi)/2
        pan = .zero
        zoom = min(100,93/max(length(hi-lo),0.1))
        setNeedsDisplay()
    }
    /// Zoom that makes the box's on-screen outline fill 88% of the free
    /// model area (its projection, not its 3D diagonal, so flat parts seen
    /// at an angle aren't shown small).
    private func fittedZoom(_ lo:V,_ hi:V) -> Float {
        let (x,y,_) = axes
        var ex = (Float.infinity,-Float.infinity), ey = ex
        for i in 0..<8 {
            let c = V(i&1 == 0 ? lo.x : hi.x,i&2 == 0 ? lo.y : hi.y,i&4 == 0 ? lo.z : hi.z)
            ex = (min(ex.0,dot(c,x)),max(ex.1,dot(c,x)))
            ey = (min(ey.0,dot(c,y)),max(ey.1,dot(c,y)))
        }
        let w = Float(viewport.width), h = Float(viewport.height)
        guard w > 1, h > 1 else { return min(100,78/max(length(hi-lo),0.1)) }
        let px = min(w*0.88/max(ex.1-ex.0,0.1),h*0.88/max(ey.1-ey.0,0.1))
        return max(0.005,min(100,px*100/min(w,h)))
    }
    func fit() {
        pan = .zero
        let (lo,hi) = faces.bounds
        focus = faces.isEmpty ? (sketch?.origin ?? .zero) : (lo+hi)/2
        zoom = faces.isEmpty ? 1 : fittedZoom(lo,hi)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-MeshWorksZOOM3") { zoom *= 3 }
        #endif
        setNeedsDisplay()
    }

    init(gpu: MTLDevice) throws {
        super.init(frame:.zero,device:gpu)
        handle.frame = CGRect(x:0,y:0,width:126,height:44)
        handle.isHidden = true
        handle.backgroundColor = .systemBlue
        handle.layer.cornerRadius = 14
        handle.titleLabel?.font = .monospacedDigitSystemFont(ofSize:13,weight:.semibold)
        handle.tintColor = .white
        handle.setTitleColor(.white,for:.normal)
        handle.setImage(UIImage(systemName:"arrow.right.circle.fill"),for:.normal)
        handle.accessibilityHint = "Drag to resize or tap to enter extrusion depth"
        handle.addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(resizeGesture)))
        handle.addAction(UIAction { [weak self] _ in
            guard let self, let (f,_,start) = resizing else { return }
            onExact?(f,start)
        },for:.touchUpInside)
        addSubview(handle)
        queue = gpu.makeCommandQueue()
        clearColor = MTLClearColorMake(0.925,0.943,0.961,1)
        depthStencilPixelFormat = .depth32Float
        let lib = try gpu.makeLibrary(source:shaders,options:nil)
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = lib.makeFunction(name:"project")
        desc.fragmentFunction = lib.makeFunction(name:"shade")
        desc.colorAttachments[0].pixelFormat = colorPixelFormat
        desc.depthAttachmentPixelFormat = depthStencilPixelFormat
        pipeline = try gpu.makeRenderPipelineState(descriptor:desc)
        desc.vertexFunction = lib.makeFunction(name:"gridVertex")
        desc.fragmentFunction = lib.makeFunction(name:"gridFragment")
        gridPipeline = try gpu.makeRenderPipelineState(descriptor:desc)
        desc.vertexFunction = lib.makeFunction(name:"decalVertex")
        desc.fragmentFunction = lib.makeFunction(name:"decalFragment")
        desc.colorAttachments[0].isBlendingEnabled = true
        desc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        desc.colorAttachments[0].sourceAlphaBlendFactor = .one
        desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        decalPipeline = try gpu.makeRenderPipelineState(descriptor:desc)
        desc.colorAttachments[0].isBlendingEnabled = false
        let dds = MTLDepthStencilDescriptor()
        dds.depthCompareFunction = .lessEqual
        dds.isDepthWriteEnabled = false
        decalDepth = gpu.makeDepthStencilState(descriptor:dds)
        let ds = MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .lessEqual
        ds.isDepthWriteEnabled = true
        depth = gpu.makeDepthStencilState(descriptor:ds)
        delegate = self
        isPaused = true
        enableSetNeedsDisplay = true
        isMultipleTouchEnabled = true
        let drag = UIPanGestureRecognizer(target:self,action:#selector(moveCamera))
        drag.minimumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target:self,action:#selector(magnify))
        for g in [drag,pinch] as [UIGestureRecognizer] {
            g.delegate = self
            g.allowedTouchTypes = [NSNumber(value:UITouch.TouchType.direct.rawValue)]
            addGestureRecognizer(g)
        }
    }
    required init(coder:NSCoder) { fatalError() }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    @objc private func moveCamera(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in:self)
        if isNavigator { return }
        pan += P(Float(d.x),-Float(d.y))
        g.setTranslation(.zero,in:self)
        setNeedsDisplay()
    }
    @objc private func magnify(_ g: UIPinchGestureRecognizer) {
        if isNavigator { return }
        zoom = min(500,max(0.005,zoom*Float(g.scale)))
        g.scale = 1
        if overlay != nil { upload() }
        setNeedsDisplay()
    }
    private func upload() {
        var v = [Vertex]()
        // Curvature colours: red at radii ≤ 1% of the model's size.
        let tightRadius:Float = analysis == .curvature && !faces.isEmpty ? { let b = faces.bounds; return length(b.high-b.low)*0.01 }() : 1
        if !wire && sketch == nil {
            for f in faces {
                var c = colors[(componentColors ? f.id : f.bodySlot) % colors.count]
                if !componentColors, let a = faceColors[f.id] ?? f.sourceID.flatMap({ faceColors[$0] }) { c = a }
                if isNavigator { c = V(0.93,0.96,1.0) }
                if selected == f.id { c = V(0.22,0.63,1) }
                if warningIDs.contains(f.id) { c = V(1,0.29,0.21) }
                switch analysis {
                case .zebra: c = V(-3,0,0)
                case .curvature: c = Curvature.color(Curvature.of(f,normals:normals),tight:max(0.5,tightRadius))
                case .draft(let pull,let degrees):
                    // Draft = angle of the face away from parallel to the pull.
                    let draft = asin(max(-1,min(1,dot(normalize(f.normal),normalize(pull)))))*180/Float.pi
                    c = draft >= degrees ? V(0.20,0.70,0.32) : draft <= -degrees ? V(0.86,0.24,0.22) : V(0.96,0.78,0.18)
                case nil: break
                }
                for t in f.triangles { for p in t { v.append(Vertex(p:p,color:c,normal:normals.at(p,on:f))) } }
            }
        }
        if sketch != nil {
            for fill in profileFills {
                for p in fill.points { v.append(Vertex(p:p,color:fill.color)) }
            }
        }
        triangles = v.count
        func line(_ a: V,_ b: V,_ c: V) {
            v.append(Vertex(p:a,color:c))
            v.append(Vertex(p:b,color:c))
        }
        for (a,b) in edges { line(a,b,V(0.15,0.23,0.31)) }
        if !isNavigator {
            for (a,b) in sketchLines { line(a,b,V(0.05,0.38,0.95)) }
            for (a,b) in planeLines { line(a,b,V(0.93,0.55,0.12)) }
        }
        if let s = sketch {
            for i in -50...50 {
                let a = Float(i*5)
                let c = V(0.81,0.85,0.89)
                line(s.map(V(-250,a,s.offset)),s.map(V(250,a,s.offset)),i == 0 ? V(0.9,0.25,0.22) : c)
                line(s.map(V(a,-250,s.offset)),s.map(V(a,250,s.offset)),i == 0 ? V(0.1,0.65,0.35) : c)
            }
            if let overlay {
                let pts = overlay.sketch.points
                func point(_ p: P) -> V { s.map(V(p.x,p.y,s.offset)) }
                // Centerlines: long-dash construction geometry.
                for c in overlay.sketch.construction ?? [] {
                    let total = max(c.length,0.001), dash = 9/scale, gap = 5/scale
                    var t:Float = 0
                    while t < total {
                        let a = c.a+(c.b-c.a)*(t/total), b = c.a+(c.b-c.a)*(min(t+dash,total)/total)
                        line(point(a),point(b),c.reference == true ? V(0.55,0.55,0.6) : V(0.85,0.45,0.1))
                        t += dash+gap
                    }
                }
                let blue = V(0,0.32,0.95)
                let orange = V(0.95,0.35,0)
                for i in pts.indices {
                    if (overlay.closed || i+1 < pts.count), let path = overlay.sketch.segment(i) {
                        let color = overlay.selected == i ? orange : (overlay.constrained.contains(i) ? V(0,0.5,0.32) : blue)
                        for (a,b) in zip(path,path.dropFirst()) {
                            let delta = b-a
                            let normal = P(-delta.y,delta.x)/max(length(delta),0.00001)
                            for n in -2...2 {
                                let d = normal*(Float(n)*0.38/scale)
                                line(point(a+d),point(b+d),color)
                            }
                        }
                        if overlay.selected == i {
                            // Spline: a diamond on every through-point to drag;
                            // otherwise the single bend handle at the middle.
                            let handles = overlay.sketch.edges[i].spline ?? [path.count == 2 ? (path[0]+path[1])/2 : path[path.count/2]]
                            for mid in handles {
                                for n in -10...10 {
                                    let h = Float(n)*0.48/scale
                                    let w = 5/scale-abs(h)
                                    line(point(mid+P(-w,h)),point(mid+P(w,h)),orange)
                                }
                            }
                        }
                    }
                    if overlay.sketch.edges[i].fixed != nil {
                        let r:Float = 6/scale
                        let square = [P(-r,-r),P(r,-r),P(r,r),P(-r,r),P(-r,-r)]
                        for (a,b) in zip(square,square.dropFirst()) {
                            line(point(pts[i]+a),point(pts[i]+b),V(0.02,0.15,0.25))
                        }
                    }
                    let r: Float = (i == 0 ? 5 : 3.5)/scale
                    for n in -7...7 {
                        let h = Float(n)/7
                        let w = sqrt(max(0,1-h*h))
                        line(point(pts[i]+P(-w,h)*r),point(pts[i]+P(w,h)*r),i == 0 ? orange : blue)
                    }
                }
            } else if start != nil {
                let pts = s.outline.map { s.map(V($0.x,$0.y,s.offset+0.1)) }
                for i in pts.indices { line(pts[i],pts[(i+1)%pts.count],V(0,0.35,1)) }
            }
        }
        total = v.count
        buffer = v.isEmpty ? nil : device?.makeBuffer(bytes:v,length:v.count*MemoryLayout<Vertex>.stride,options:.storageModeShared)
        setNeedsDisplay()
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { setNeedsDisplay() }
    private var firstFrame = true
    #if DEBUG
    var capture: ((UIImage)->Void)?
    #endif
    func draw(in view: MTKView) {
        guard bounds.width > 0, bounds.height > 0, let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let cmd = queue.makeCommandBuffer(), let enc = cmd.makeRenderCommandEncoder(descriptor:pass) else { return }
        positionHandle()
        if !splineEdit.isEmpty { layoutSplineHandles() }
        if let p = sketch?.plane { cameraChanged?(p == .right ? .pi/2 : 0,p == .top ? .pi/2 : 0) }
        else { cameraChanged?(yaw,pitch) }
        let (x,y,z) = axes
        let w = Float(bounds.width)/2, h = Float(bounds.height)/2
        let a = x*(scale/w), b = y*(scale/h), c = z*(-0.00002)
        var m = simd_float4x4(rows:[
            SIMD4(a,cameraPan.x/w-dot(a,focus)),SIMD4(b,cameraPan.y/h-dot(b,focus)),
            SIMD4(c,0.5-dot(c,focus)),SIMD4(0,0,0,1)])
        if let gridPlane,showGrid,sketch == nil {
            let axis = gridPlane.map(V(0,0,1))
            let cosine = dot(axis,z)
            if abs(cosine) > 0.12 {
                let spacing = pow(Float(10),round(log10(20/scale)))
                func uv(_ p:V) -> SIMD4<Float> {
                    let hit = p-z*(dot(p,axis)/cosine)
                    return SIMD4(dot(hit,gridPlane.map(V(1,0,0)))/spacing,dot(hit,gridPlane.map(V(0,1,0)))/spacing,0,0)
                }
                let origin = focus-(x*cameraPan.x+y*cameraPan.y)/scale
                var grid = simd_float4x4(columns:(uv(x*w/scale),uv(y*h/scale),.zero,uv(origin)))
                enc.setRenderPipelineState(gridPipeline)
                enc.setVertexBytes(&grid,length:MemoryLayout.size(ofValue:grid),index:0)
                enc.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
            }
        }
        if let buffer = buffer ?? dragBuffer {
            enc.setRenderPipelineState(pipeline)
            enc.setVertexBytes(&m,length:MemoryLayout.size(ofValue:m),index:1)
            enc.setVertexBytes(&clipPlane,length:MemoryLayout<SIMD4<Float>>.stride,index:2)
            enc.setVertexBuffer(buffer,offset:0,index:0)
            if sketch == nil { enc.setDepthStencilState(depth) }
            if triangles > 0 { enc.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:triangles) }
            if total > triangles { enc.drawPrimitives(type:.line,vertexStart:triangles,vertexCount:total-triangles) }
            if sketch == nil, !decalDraws.isEmpty {
                enc.setRenderPipelineState(decalPipeline)
                enc.setDepthStencilState(decalDepth)
                for (vb,texture,count) in decalDraws {
                    enc.setVertexBuffer(vb,offset:0,index:0)
                    enc.setFragmentTexture(texture,index:0)
                    enc.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:count)
                }
                enc.setRenderPipelineState(pipeline)
                enc.setDepthStencilState(depth)
            }
            if let sectionBuffer {
                enc.setVertexBuffer(sectionBuffer,offset:0,index:0)
                if sectionTriangles > 0 { enc.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:sectionTriangles) }
                if sectionCount > sectionTriangles { enc.drawPrimitives(type:.line,vertexStart:sectionTriangles,vertexCount:sectionCount-sectionTriangles) }
            }
            if let dragBuffer {
                enc.setDepthStencilState(nil)
                enc.setVertexBuffer(dragBuffer,offset:0,index:0)
                enc.drawPrimitives(type:.line,vertexStart:0,vertexCount:dragCount)
            }
        }
        enc.endEncoding()
        #if DEBUG
        if let capture {
            self.capture = nil
            let texture = drawable.texture
            let width = texture.width, height = texture.height
            let stride = (width*4+255)/256*256
            if let bytes = device?.makeBuffer(length:stride*height,options:.storageModeShared), let blit = cmd.makeBlitCommandEncoder() {
                blit.copy(from:texture,sourceSlice:0,sourceLevel:0,sourceOrigin:.init(x:0,y:0,z:0),sourceSize:.init(width:width,height:height,depth:1),to:bytes,destinationOffset:0,destinationBytesPerRow:stride,destinationBytesPerImage:stride*height)
                blit.endEncoding()
                cmd.addCompletedHandler { _ in
                    DispatchQueue.main.async {
                        let data = Data(bytes:bytes.contents(),count:stride*height)
                        let alpha:CGImageAlphaInfo = self.isNavigator ? .premultipliedFirst : .noneSkipFirst
                        guard let provider = CGDataProvider(data:data as CFData),
                              let cg = CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:stride,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:alpha.rawValue)],provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent) else { return }
                        capture(UIImage(cgImage:cg))
                    }
                }
            }
        }
        #endif
        cmd.present(drawable)
        if firstFrame && total > 0 {
            firstFrame = false
            cmd.addCompletedHandler { result in print("MeshWorks: first frame", result.status.rawValue, result.error as Any) }
        }
        cmd.commit()
    }
    private func position(_ t: UITouch) -> P {
        let p = t.preciseLocation(in:self)
        let (x,y,_) = axes
        let relative = focus-(sketch?.origin ?? .zero)
        let point = (P(Float(p.x-bounds.midX),Float(bounds.midY-p.y))-cameraPan)/scale + P(dot(x,relative),dot(y,relative))
        return sketch != nil && snap ? point.rounded(.toNearestOrAwayFromZero) : point
    }
    #if DEBUG
    #endif
    func measureProjection(_ v:V) -> P { P(dot(v,axes.0),dot(v,axes.1)) }
    var onMeasure:((P)->Void)?
    /// Screen points per model unit at the current zoom, for snap radii.
    var pointsPerUnit:Float { scale }
    /// Projected coordinates and depth toward the viewer, matching onMeasure taps.
    func measureView(_ v:V) -> (P,Float) { let (x,y,z) = axes; return (P(dot(v,x),dot(v,y)),dot(v,z)) }
    func rulerHit(_ p:P,_ edges:[RulerSegment],mode:Int) -> (V,V,RulerSegment?)? {
        if mode == 2 {
            let (face,point) = hitTestModel(p)
            return face.map { (point,$0.normal,nil) }
        }
        let (x,y,z) = axes
        func project(_ v:V) -> P { P(dot(v,x),dot(v,y)) }
        var candidates = [(distance:Float,depth:Float,point:V,edge:RulerSegment?)]()
        func add(_ v:V,_ edge:RulerSegment?) {
            let distance = length(project(v)-p)*scale
            if distance<17 { candidates.append((distance,dot(v,z),v,edge)) }
        }
        for edge in edges {
            if mode == 0 { add(edge.a,nil); add(edge.b,nil); continue }
            let a = project(edge.a),d = project(edge.b)-a
            let t = max(0,min(1,dot(p-a,d)/max(1e-12,dot(d,d))))
            add(edge.a+t*(edge.b-edge.a),edge)
        }
        candidates.sort {
            let a = Int($0.distance*20),b = Int($1.distance*20)
            return a == b ? $0.depth>$1.depth : a<b
        }
        var tested = Set<V>()
        for candidate in candidates where tested.insert(candidate.point).inserted {
            let v = candidate.point
            let (front,hit) = hitTestModel(project(v))
            if front == nil || dot(hit-v,z)<=0.005 { return (v,.zero,candidate.edge) }
        }
        return nil
    }
    private func hitTestModel(_ p:P) -> (Face?,V) {
        let (x,y,z) = axes
        let origin = x*p.x+y*p.y
        var best = -Float.infinity, picked: Face?, point = V.zero
        for f in faces where dot(z,f.normal) > 0.00001 {
            let d = dot(f.points[0]-origin,f.normal)/dot(z,f.normal)
            let hit = origin+d*z
            if dot(clipPlane,SIMD4(hit,1)) > tolerance { continue }
            if d > best && f.points.indices.allSatisfy({ i in
                let a = f.points[i], b = f.points[(i+1)%f.points.count]
                return dot(cross(b-a,hit-a),f.normal) >= -tolerance
            }) { best = d; picked = f; point = hit }
        }
        return (picked,point)
    }
    func measureFace(_ p:P) -> (Face?,V) { hitTestModel(p) }
    private func project(_ p:P,onto f:Feature,raw:Bool = false) -> P? {
        let (x,y,z) = axes
        guard let projected = f.project(x*p.x+y*p.y,direction:z) else { return nil }
        return snap && !raw ? projected.rounded(.toNearestOrAwayFromZero) : projected
    }
    var pencilContact:Bool { active?.type == .pencil }
    private var active: UITouch?
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent?) {
        guard let t = touches.first else { return }
        if active?.type == .pencil { return }
        if active != nil && t.type != .pencil {
            loopGesture?(.cancelled,.zero,scale)
            active = nil; start = nil; upload(); return
        }
        active = t
        start = position(t)
        stroke = nil
        trace.removeAll(keepingCapacity:true)
        if t.type == .pencil, clipPlane == .zero, updateDimensions == nil, sketch == nil, let quickProfile, let start {
            let (face,hit) = hitTestModel(start)
            let f:Feature?
            if let face { f = sketchOnFace?(face.id,hit,face.normal,quickProfile()) ?? Feature.onFace(hit,normal:face.normal,shape:quickProfile()) }
            else { f = Feature(shape:quickProfile(),plane:quickPlane?() ?? .top) }
            if let f,let p = project(start,onto:f) { stroke = (f,p); trace.append(project(start,onto:f,raw:true) ?? p) }
        }
        loopGesture?(.began,position(t),scale)
    }
    override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent?) {
        guard let t = active, touches.contains(t), let start else { return }
        if let loopGesture { loopGesture(.changed,position(t),scale); return }
        if let (f,p) = stroke, let end = project(position(t),onto:f) {
            if let raw = project(position(t),onto:f,raw:true), trace.count < 2048,
               length(raw-(trace.last ?? p))*scale > 0.7 { trace.append(raw) }
            let profile = f.drawn(from:p,to:end)
            let path = profile.outline
            var preview = path.indices.map { i in
                let a = path[i], b = path[(i+1)%path.count]
                return Guide(a:f.map(V(a.x,a.y,f.offset)),b:f.map(V(b.x,b.y,f.offset)),group:0,highlighted:false)
            }
            if trace.count > 2 {
                for i in 1..<trace.count {
                    let a = trace[i-1], b = trace[i]
                    preview.append(Guide(a:f.map(V(a.x,a.y,f.offset)),b:f.map(V(b.x,b.y,f.offset)),group:0,highlighted:true))
                }
            }
            guides = preview
            onLiveSize?(profile)
        } else if let s = sketch {
            let next = s.drawn(from:start,to:position(t))
            sketch = next
            onLiveSize?(next)
        } else {
            let p = t.location(in:self), q = t.previousLocation(in:self)
            yaw -= Float(p.x-q.x)*0.009
            pitch = min(.pi/2,max(-.pi/2,pitch+Float(p.y-q.y)*0.009))
            setNeedsDisplay()
        }
    }
    override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent?) {
        if let active, touches.contains(active) { loopGesture?(.cancelled,.zero,scale); self.active = nil; start = nil; if stroke != nil { guides = []; stroke = nil }; upload() }
    }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent?) {
        guard let t = active, touches.contains(t), let start else { return }
        if let loopGesture {
            active = nil
            self.start = nil
            loopGesture(.ended,position(t),scale)
            return
        }
        if sketch != nil { touchesMoved(touches,with:event) }
        active = nil
        self.start = nil
        let p = position(t)
        if let (f,base) = stroke {
            stroke = nil
            guides = []
            if let last = project(p,onto:f,raw:true) { trace.append(last) }
            if let traced = f.traced(trace,snap:snap) {
                onFeature?(traced)
                return
            }
            if length(p-start)*scale > 4, let end = project(p,onto:f) {
                onFeature?(f.drawn(from:base,to:end))
                return
            }
        }
        if let s = sketch {
            if length(p-start)*scale > 4 { onFeature?(s) }
            upload()
        } else if length(p-start)*scale < 5 {
            if let onMeasure { onMeasure(p); return }
            if onGuide != nil { pickGuide(p); return }
            let (picked,point) = hitTestModel(p)
            onPick?(picked,point)
            onSelect?(picked?.id,point,picked?.normal ?? .zero)
        }
    }
}
