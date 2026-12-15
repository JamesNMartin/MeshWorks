import UIKit
import simd

extension Editor {
    func beginDirect(_ feature:Feature,_ index:Int?) {
        guard direct == nil else { return }
        let wasSketch = canvas.sketch != nil
        panel.isHidden = true
        canvas.sketch = nil
        canvas.selected = nil
        canvas.guides = []
        faceStart = nil
        if wasSketch { canvas.orient() }
        let edit = ModelEdit(self,feature,index)
        direct = edit
        edit.start()
    }
}

@MainActor final class ModelEdit {
    enum Mode:String,CaseIterable { case size = "Size", move = "Move", pattern = "Pattern", mirror = "Mirror" }
    enum Key:String {
        case width = "W", height = "H", diameter = "Ø", depth = "Depth", sweep = "Sweep"
        case x = "X", y = "Y", offset = "Offset", angle = "Angle"
        case sketchRadius = "R", sketchLength = "L", sketchAngle = "∠"
        case wall = "Wall", draft = "Draft", head = "Head Ø", recess = "Seat", included = "Cone", threadDepth = "Tap depth"
        case corners = "Corners", startRim = "Start rim", endRim = "End rim"
        case plane = "Plane"
        case z = "Z", radius = "Bend"
        case copies = "Copies", spacing = "Pitch", arc = "Arc"
        case rows = "Rows", rowPitch = "Row pitch", heading = "Direction"
        case pivotX = "Center X", pivotY = "Center Y"
        case span = "Span", rise = "Row span"
        var unit:String {
            switch self {
            case .angle,.arc,.sweep,.draft,.included,.sketchAngle,.heading: return "°"
            case .copies,.rows: return ""
            default: return " mm"
            }
        }
        func value(_ f:Feature) -> Float {
            switch self {
            case .head: f.hole?.diameter ?? 0
            case .threadDepth: f.hole?.threadDepth ?? abs(f.depth)
            case .corners: f.treatment?.corners.values.first?.size ?? 0
            case .startRim: f.treatment?.start?.size ?? 0
            case .endRim: f.treatment?.end?.size ?? 0
            case .recess: f.hole?.recess ?? 0
            case .included: f.hole?.angle ?? 0
            case .draft: f.draft ?? 0
            case .wall: f.shell?.thickness ?? 0
            case .plane: f.mirror?.offset ?? 0
            case .z,.radius,.sketchRadius,.sketchLength,.sketchAngle: preconditionFailure("Requires a selected point or sketch edge")
            case .width,.diameter: f.width
            case .height: f.height
            case .depth: f.depth
            case .sweep: f.revolution ?? 360
            case .x: f.center.x
            case .y: f.center.y
            case .offset: f.offset
            case .angle: f.angle
            case .span: f.spacing*Float(f.count-1)
            case .rise: f.layoutOptions.rowPitch*Float(f.patternRows-1)
            case .rows: Float(f.patternRows)
            case .rowPitch: f.layoutOptions.rowPitch
            case .heading: f.layoutOptions.direction
            case .pivotX: f.layoutOptions.pivot.x
            case .pivotY: f.layoutOptions.pivot.y
            case .copies: Float(f.count)
            case .spacing: f.spacing
            case .arc: f.patternArc ?? 360
            }
        }
    }
    unowned let editor:Editor
    var canvas:Viewport { editor.canvas }
    let index:Int?
    private let previewModel:BodyPreview
    private let restoreCamera:()->Void
    private let inputBodies:BodyLayout
    private let bodyCaption = UILabel()
    private var choosingTarget:Bool?
    private var errorText:String?
    private var previewReady = false
    var feature:Feature
    private var station = 0
    private var sketchEdge:Int?
    private var activeSketch:Sketch? {
        guard mode == .size,feature.sweepPath == nil else { return nil }
        return profile.sketch
    }
    private var activeEdge:Int? {
        guard let sketch = activeSketch else { return nil }
        if let sketchEdge,sketch.edges.indices.contains(sketchEdge) { return sketchEdge }
        return sketch.edges.firstIndex { $0.arc != nil } ?? sketch.edges.indices.first
    }
    private func selectGuide(_ group:Int) {
        guard input == nil,original == nil else { return }
        if group >= 0 { selectStation(group); return }
        guard let sketch = activeSketch,sketch.edges.indices.contains(-1-group) else { return }
        sketchEdge = -1-group
        refresh()
        updateGuides()
    }
    private var initialExtrusion:Feature?
    private var mode = Mode.size
    private let bar = UIStackView()
    private let field = UITextField()
    private var input:Key?
    private var fixedEnd = false
    private var labels = [Key:UIButton]()
    private var keys = [Key]()
    private let overlay = UIView()
    private let grip = UIButton(type:.custom)
    private let leaders = CAShapeLayer()
    private var region = CGRect.zero
    private var original:Feature?
    private var dragAxis = P.zero
    private var sequence = 0
    private var rendering = false
    private var firstPreview = true
    #if DEBUG
    var onPreview:(()->Void)?
    #endif

    init(_ editor:Editor,_ f:Feature,_ index:Int?) {
        restoreCamera = editor.canvas.cameraRestore()
        self.editor = editor
        self.index = index
        previewModel = BodyPreview(part:editor.part,editing:index)
        inputBodies = Array(editor.part.prefix(index ?? editor.part.count)).bodyLayout
        feature = f
        station = f.loft?.count ?? 0
        if index == nil {
            feature.uid = UUID()
            if !f.createsBody { feature.material = nil }
            if f.createsBody { feature.body = feature.uid }
            else if f.body == nil && f.boolean == nil && f.support == nil {
                feature.body = editor.isolatedBody ?? (!inputBodies.available.contains(.primarySolid) ? inputBodies.available.first : nil)
            }
        }
    }
    func start() {
        bar.backgroundColor = .white
        bar.layer.cornerRadius = 24
        bar.spacing = 6
        bar.isLayoutMarginsRelativeArrangement = true
        bar.layoutMargins = UIEdgeInsets(top:4,left:5,bottom:4,right:5)
        shadow(bar)
        leaders.strokeColor = UIColor.systemBlue.withAlphaComponent(0.75).cgColor
        leaders.fillColor = UIColor.clear.cgColor
        leaders.lineWidth = 1.3
        overlay.isUserInteractionEnabled = false
        overlay.layer.addSublayer(leaders)
        editor.view.addSubview(overlay)
        grip.bounds.size = CGSize(width:44,height:44)
        grip.setImage(UIImage(systemName:"circle.inset.filled",withConfiguration:UIImage.SymbolConfiguration(pointSize:17,weight:.bold)),for:.normal)
        grip.tintColor = .systemOrange
        grip.addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(moveStation(_:))))
        grip.addAction(action("Move") { e in if e.mode == .pattern { e.exact(.pivotX) } else { e.mode = .move; e.refresh() } },for:.touchUpInside)
        editor.view.addSubview(grip)
        editor.view.addSubview(bar)
        bodyCaption.backgroundColor = UIColor(white:0.09,alpha:0.88)
        bodyCaption.textColor = .white
        bodyCaption.font = .systemFont(ofSize:13,weight:.medium)
        bodyCaption.numberOfLines = 2
        bodyCaption.textAlignment = .center
        bodyCaption.layer.cornerRadius = 14
        bodyCaption.clipsToBounds = true
        bodyCaption.isUserInteractionEnabled = false
        editor.view.addSubview(bodyCaption)
        canvas.updateDimensions = { [weak self] in self?.position() }
        field.keyboardType = .decimalPad
        field.font = .monospacedDigitSystemFont(ofSize:17,weight:.medium)
        field.textAlignment = .center
        field.addAction(UIAction { [weak self] _ in self?.finishEntry() },for:.editingDidEndOnExit)
        refresh()
        preview()
    }
    func close() {
        canvas.onGuide = nil
        canvas.onPick = nil
        canvas.updateDimensions = nil
        grip.removeFromSuperview()
        overlay.removeFromSuperview()
        labels.values.forEach { $0.removeFromSuperview() }
        field.resignFirstResponder()
        bodyCaption.removeFromSuperview()
        bar.removeFromSuperview()
        editor.pending = nil
        editor.direct = nil
        editor.view.setNeedsLayout()
    }
    func cancel() {
        restoreCamera()
        close()
        editor.rebuild()
    }
    private var steps:[Feature] {
        var result = editor.part
        if let index { result[index] = feature } else { result.append(feature) }
        return result
    }
    func apply() {
        if input != nil { finishEntry(); return }
        if choosingTarget != nil { chooseInput(nil); return }
        if let errorText { editor.message(errorText); return }
        if !previewReady && steps.contains(where:{ $0.boolean != nil }) { return }
        guard feature.valid else { invalid(); return }
        if feature.createsBody || feature.boolean != nil { editor.isolatedBody = nil }
        editor.commit(steps,fit:editor.part.isEmpty)
    }
    private func invalid() {
        if feature.hole != nil {
            editor.message("Check the head diameter and seat depth. The head must be wider than the bore and shallower than a blind hole.")
            return
        }
        if feature.draft != nil {
            editor.message("Reduce the draft angle or depth so the end profile stays open.")
            return
        }
        if feature.shell != nil {
            editor.message("The wall must fit inside the extrusion. Reduce the thickness or open both ends.")
            return
        }
        if feature.advanced {
            editor.message(feature.loft != nil ? "Keep section offsets in increasing or decreasing order and check profile sizes." : "Check path lengths, profile size and bend radius. Avoid reversing or folding the profile.")
            return
        }
        editor.message("Check dimensions, edge treatments and linked faces. Slots need width ≥ height. Revolved profiles must stay on one side of the Y axis.")
    }
    func flip() {
        guard feature.hole == nil,feature.boolean == nil,feature.shell == nil, input == nil else { return }
        change {
            if $0.createsBody {
                $0.body = inputBodies.available.first
            }
            $0.cut.toggle()
            if !$0.cut && $0.endCondition == .through { $0.endCondition = .blind }
            if !$0.advanced && $0.revolution == nil { $0.depth.negate() }
        }
    }
    private func change(_ body:(inout Feature)->Void) {
        var next = feature
        body(&next)
        guard next.valid else { invalid(); return }
        feature = next
        refresh()
        preview()
    }

    @discardableResult private func updateGuides() -> [V] {
        let f = feature
        if f.boolean != nil { canvas.guides = []; return [] }
        let z = f.revolution != nil || f.endCondition == .through ? f.offset : f.endZ
        let cap = f.draftEnd() ?? f.outline
        let ring = cap.map { f.map(V($0.x,$0.y,z)) }
        var lines = [Viewport.Guide]()
        if f.advanced { lines = f.railGuides(active:station) }
        else if f.cut || original != nil || f.suppressed {
            for i in ring.indices {
                lines.append(.init(a:ring[i],b:ring[(i+1)%ring.count],group:0,highlighted:f.cut))
            }
        }
        if let hole = f.hole {
            lines.removeAll()
            let outer = hole.kind == .simple ? f.width : hole.diameter
            for diameter in Set([outer,f.width]) {
                let path = f.outline.map { p -> V in
                    let q = f.center+(p-f.center)*diameter/f.width
                    return f.map(V(q.x,q.y,f.startZ))
                }
                for i in path.indices { lines.append(.init(a:path[i],b:path[(i+1)%path.count],group:0,highlighted:diameter == outer)) }
            }
        }
        if let sketch = activeSketch, let selected = activeEdge {
            let section = profile
            let level = f.draft != nil ? f.startZ : (f.advanced ? section.offset : z)
            let path = section.outline.map { section.map(V($0.x,$0.y,level)) }
            let indices = sketch.cornerIndices + [path.count]
            if f.advanced { lines.removeAll { $0.group == station } }
            else { lines.removeAll() }
            for edge in sketch.edges.indices {
                for j in indices[edge]..<indices[edge+1] {
                    lines.append(.init(a:path[j],b:path[(j+1)%path.count],group:-1-edge,highlighted:edge == selected))
                }
            }
        }
        if mode == .mirror, let plane = f.mirror {
            let anchor = f.map(f.pathOrigin)
            let center = (anchor+plane.point(anchor))/2
            let n = plane.normal
            let u = normalize(cross(n,abs(n.z) < 0.9 ? V(0,0,1) : V(0,1,0)))
            let v = cross(n,u)
            let size = max(10,max(f.width,f.height)*0.65)
            let corners = [u+v,u-v,-u-v,-u+v].map { center+$0*size }
            lines = [.init(a:anchor,b:plane.point(anchor),group:0,highlighted:true)]
            for i in corners.indices {
                lines.append(.init(a:corners[i],b:corners[(i+1)%4],group:0,highlighted:false))
            }
        }
        if mode == .pattern { lines = patternGuides(f) }
        canvas.guides = lines
        position()
        return mode == .pattern || f.advanced || f.mirror != nil ? lines.flatMap { [$0.a,$0.b] } : ring
    }

    // Draw the section immediately. Coalesce motion before doing a full Boolean rebuild.
    private func preview() {
        editor.pending = feature
        sequence += 1
        previewReady = false
        errorText = nil
        updateBodyCaption()
        let selecting = choosingTarget != nil
        let token = sequence, model = previewModel, f = feature
        let isolated = f.createsBody || f.boolean != nil ? nil : editor.isolatedBody
        let guidePoints = updateGuides()
        guard !rendering else { return }
        rendering = true
        #if DEBUG
        let started = Date()
        #endif
        editor.worker.async { [weak self] in
            let result = model.render(selecting ? nil : f)
            let error = result.errors.keys.sorted().first.flatMap { result.errors[$0] }
            let ok = error == nil
            let faces = isolated.flatMap { result.solids[$0] } ?? result.faces
            let edges = faces.boundaries(), volume = faces.volume, normals = SurfaceNormals(faces)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.editor.direct === self else { return }
                self.rendering = false
                if self.sequence != token { self.preview(); return }
                if self.input == nil {
                    (self.bar.arrangedSubviews.last as? UIButton)?.backgroundColor = ok ? .systemBlue : .systemOrange
                }
                self.errorText = error
                self.previewReady = ok
                self.updateBodyCaption()
                if ok || !faces.isEmpty {
                    self.canvas.display(faces,boundaries:edges,volume:volume,shading:normals)
                    if self.firstPreview && (self.mode == .pattern || f.advanced || f.mirror != nil || f.boolean != nil || f.createsBody) { self.canvas.fit(points:guidePoints) }
                    else if self.firstPreview && self.editor.part.isEmpty { self.canvas.fit(points:guidePoints) }
                    self.firstPreview = false
                }
                #if DEBUG
                if self.mode == .pattern && self.onPreview != nil {
                    print("MeshWorks: pattern preview",f.patternTitle,Date().timeIntervalSince(started),"s")
                }
                let callback = self.onPreview
                self.onPreview = nil
                callback?()
                #endif
            }
        }
    }
    private func shadow(_ view:UIView) {
        view.layer.shadowColor = UIColor(red:0.04,green:0.15,blue:0.28,alpha:1).cgColor
        view.layer.shadowOpacity = 0.18
        view.layer.shadowOffset = CGSize(width:0,height:2)
        view.layer.shadowRadius = 5
    }
    private func action(_ title:String,_ checked:Bool = false,_ body:@escaping(ModelEdit)->Void) -> UIAction {
        UIAction(title:title,state:checked ? .on : .off) { [weak self] _ in if let self { body(self) } }
    }
    private func options() -> UIMenu {
        let f = feature
        var items:[UIMenuElement] = []
        var destinations:[UIMenuElement] = inputBodies.available.map { id in
            action(inputBodies.name(id),f.bodyID == id) { e in e.change { $0.body = id } }
        }
        if !f.cut {
            destinations.append(action("New body",f.createsBody) { e in e.change { $0.body = $0.uid } })
        }
        if !destinations.isEmpty {
            let name = f.createsBody ? "New body" : inputBodies.name(f.bodyID)
            items.append(UIMenu(title:"Target · "+name,children:destinations))
        }
        let selected = f.profile(at:station)
        if let sketch = activeSketch,let i = activeEdge {
            let rule = sketch.edges[i]
            var constraints:[UIMenuElement] = [
                action(rule.fixed == nil ? "Fix start point" : "Unfix start point") { e in
                    e.updateProfile { $0.sketch?.edges[i].fixed = rule.fixed == nil ? sketch.points[i] : nil }
                }
            ]
            if rule.distance != nil || rule.equalTo != nil {
                constraints.append(action(rule.equalTo == nil ? "Unlock length" : "Release equal length") { e in
                    e.updateProfile { $0.sketch?.edges[i].distance = nil; $0.sketch?.edges[i].equalTo = nil }
                })
            }
            if rule.angle != nil || rule.alignment != nil || rule.axis != .free {
                constraints.append(action("Release direction") { e in
                    e.updateProfile {
                        $0.sketch?.edges[i].axis = .free
                        $0.sketch?.edges[i].angle = nil
                        $0.sketch?.edges[i].alignment = nil
                    }
                })
            }
            items.append(UIMenu(title:"Edge \(i+1) constraints",children:constraints))
        }
        if f.advanced {
            items.append(action(f.cut ? "Cut → Boss" : "Boss → Cut") { $0.flip() })
            if let initialExtrusion {
                items.append(action("Return to extrusion") { e in e.convert(initialExtrusion) })
            }
        }
        if f.hole == nil && (station == 0 || f.loft != nil) {
            items.append(UIMenu(title:selected.sketch == nil ? selected.shape.rawValue : "Profile",children:Profile.allCases.map { shape in
                action(shape.rawValue,selected.sketch == nil && selected.shape == shape) { e in
                    e.updateProfile { $0.sketch = nil; $0.shape = shape }
                }
            }))
            items.append(action(selected.sketch == nil ? "Draw a new section" : "Edit sketch and dimensions") { e in
                let sketch = SketchEditor(plane:f.plane,initial:selected.sketch)
                sketch.done = { [weak e] path in
                    e?.editor.dismiss(animated:true) {
                        e?.updateProfile {
                            if selected.sketch == nil { $0.center = .zero; $0.angle = 0 }
                            $0.sketch = path
                        }
                    }
                }
                let nav = UINavigationController(rootViewController:sketch)
                nav.modalPresentationStyle = .fullScreen
                e.editor.present(nav,animated:true)
            })
        }
        if f.canDrill && f.hole == nil {
            items.append(action("Hole options") { e in
                e.change { $0.hole = HoleSpec(kind:.simple,diameter:min(5000,f.width*1.6),recess:min(3,abs(f.depth)/3)) }
            })
        }
        if f.canDraft {
            if f.draft != nil { items.append(action("Remove draft") { e in e.change { $0.draft = nil } }) }
            else { items.append(action("Draft") { $0.enableDraft() }) }
        }
        if f.canShell && f.shell == nil {
            items.append(action("Shell") { $0.startShell() })
        }
        if f.canFinish {
            var finishes:[UIMenuElement] = []
            for kind in Finish.Kind.allCases {
                if f.hasCorners { finishes.append(action(kind.rawValue+" all corners") { $0.startFinish(kind,.corners) }) }
                if f.endCondition != .through {
                    finishes.append(action(kind.rawValue+" start rim") { $0.startFinish(kind,.startRim) })
                    finishes.append(action(kind.rawValue+" end rim") { $0.startFinish(kind,.endRim) })
                }
            }
            items.append(UIMenu(title:"On-model fillet & chamfer",children:finishes))
        }
        if !f.advanced {
            if f.shell == nil && f.hole == nil && f.draft == nil {
                items.append(action(f.revolution == nil ? "Revolve" : "Extrude") { e in
                    e.change {
                        $0.endCondition = .blind
                        $0.revolution = f.revolution == nil ? 360 : nil
                        if $0.revolution != nil, let lo = f.outline.map(\.x).min(), lo < 0, f.outline.contains(where:{ $0.x > 0 }) { $0.center.x -= lo }
                    }
                })
            }
            if f.revolution == nil {
                let extents = Feature.Extent.allCases.filter { ($0 != .through || (f.cut && f.draft == nil)) && ($0 != .symmetric || f.hole == nil) }
                items.append(UIMenu(title:(f.endCondition ?? .blind).rawValue,children:extents.map { extent in
                    action(extent.rawValue,(f.endCondition ?? .blind) == extent) { e in e.change { $0.endCondition = extent } }
                }))
                if f.endCondition != .through || f.hole != nil { items.append(action("Reverse direction") { e in e.change { $0.depth.negate() } }) }
            }
        }
        if f.frame == nil && f.support == nil {
            items.append(UIMenu(title:f.plane.rawValue+" plane",children:Plane.allCases.map { plane in
                action(plane.rawValue,f.plane == plane) { e in e.change { $0.plane = plane } }
            }))
        }
        if f.treatment != nil { items.append(action("Remove edge treatments") { e in e.change { $0.treatment = nil } }) }
        if f.shell == nil && f.draft == nil && f.hole == nil && !f.advanced && index == nil && f.revolution == nil && f.treatment == nil {
            items.append(UIMenu(title:"More tools",children:[
                action("Loft from sketch") { $0.editor.beginLoft(f) },
                action("Sweep along path") { $0.editor.beginSweep(f) }
            ]))
        }
        items.append(action("Fit model") { $0.canvas.fit() })
        return UIMenu(children:items)
    }
    @discardableResult private func button(_ title:String,_ icon:String? = nil,_ body:@escaping(ModelEdit)->Void) -> UIButton {
        let b = UIButton(type:.system)
        b.accessibilityLabel = title
        b.tintColor = .darkGray
        b.titleLabel?.font = .systemFont(ofSize:14,weight:.semibold)
        if icon != nil { b.widthAnchor.constraint(equalToConstant:42).isActive = true }
        if let icon { b.setImage(UIImage(systemName:icon),for:.normal) }
        else { b.setTitle(title,for:.normal) }
        b.addAction(action(title,false,body),for:.touchUpInside)
        bar.addArrangedSubview(b)
        b.widthAnchor.constraint(greaterThanOrEqualToConstant:42).isActive = true
        return b
    }
    private func refresh() {
        field.resignFirstResponder()
        input = nil
        bar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        button("Cancel","xmark") { $0.cancel() }
        if let op = feature.boolean {
            setupBoolean(op)
            editor.view.setNeedsLayout()
            return
        }
        let picker = button(mode.rawValue+" ▾") { _ in }
        picker.setContentHuggingPriority(.defaultLow,for:.horizontal)
        picker.tintColor = .systemBlue
        canvas.onGuide = nil
        canvas.onPick = nil
        if mode == .mirror {
            canvas.onPick = { [weak self] face,hit in
                guard let self, self.input == nil, let face else { return }
                let n = normalize(face.normal)
                self.setMirror(MirrorPlane(plane:.top,offset:dot(hit,n),faceNormal:n))
            }
        } else if mode == .pattern {
            canvas.onGuide = { [weak self] id in self?.pickCopy(id) }
        } else if feature.advanced || activeSketch != nil {
            canvas.onGuide = { [weak self] i in self?.selectGuide(i) }
        }
        var modes:[UIMenuElement] = Mode.allCases.filter { $0 != .pattern }.map { m in
            action(m.rawValue,mode == m) { e in
                if m == .mirror { e.startMirror() }
                else { e.mode = m; e.refresh(); e.preview() }
            }
        }
        modes += RepeatKind.allCases.map { kind in
            action(kind.rawValue+" pattern",mode == .pattern && patternKind == kind) { $0.startPattern(kind) }
        }
        picker.menu = UIMenu(children:modes)
        picker.showsMenuAsPrimaryAction = true
        if mode == .pattern {
            let kind = button(patternKind.rawValue+" ▾") { _ in }
            kind.tintColor = .systemBlue
            kind.showsMenuAsPrimaryAction = true
            kind.menu = UIMenu(children:[UIDeferredMenuElement.uncached { [weak self] complete in
                complete(self?.patternMenu().children ?? [])
            }])
        } else if mode == .mirror {
            let plane = button((feature.mirror?.name ?? "Right")+" ▾") { _ in }
            plane.tintColor = .systemBlue
            var choices:[UIMenuElement] = Plane.allCases.map { p in
                action(p.rawValue,feature.mirror?.plane == p && feature.mirror?.faceNormal == nil) { $0.setMirror(MirrorPlane(plane:p)) }
            }
            choices.append(action("Remove mirror") { e in
                e.mode = .size
                e.change { $0.mirror = nil }
            })
            plane.menu = UIMenu(title:"Choose a plane or tap a model face",children:choices)
            plane.showsMenuAsPrimaryAction = true
        } else if let hole = feature.hole {
            let picker = button((hole.thread?.rawValue ?? hole.kind.rawValue)+" ▾") { _ in }
            picker.titleLabel?.adjustsFontSizeToFitWidth = true
            picker.tintColor = .systemOrange
            var types:[UIMenuElement] = HoleSpec.Kind.allCases.map { kind in
                action(kind.rawValue,kind == hole.kind) { e in
                    e.change { f in
                        f.hole?.kind = kind
                        f.hole?.thread = nil
                        f.hole?.threadDepth = nil
                        if hole.diameter <= f.width { f.hole?.diameter = min(5000,f.width*1.6) }
                    }
                }
            }
            types.append(UIMenu(title:"Tapped hole · metric coarse",children:HoleSpec.MetricThread.allCases.map { thread in
                action(thread.rawValue,thread == hole.thread) { e in
                    e.change { f in
                        f.width = thread.tapDrill
                        f.height = thread.tapDrill
                        f.hole?.kind = .simple
                        f.hole?.thread = thread
                        f.hole?.threadDepth = min(abs(f.depth),2*thread.major)
                    }
                }
            }))
            if hole.thread != nil {
                types.append(action("Tap full bore",hole.threadDepth == nil) { e in e.change { $0.hole?.threadDepth = nil } })
            }
            types.append(action("Convert to regular cut") { e in e.change { $0.hole = nil } })
            picker.menu = UIMenu(children:types)
            picker.showsMenuAsPrimaryAction = true
        } else if let shell = feature.shell {
            let opening = button(shell.opening.rawValue+" ▾") { _ in }
            opening.tintColor = .systemBlue
            var entries:[UIMenuElement] = Shell.Opening.allCases.map { side in
                action(side.rawValue,shell.opening == side) { e in e.change { $0.shell?.opening = side } }
            }
            entries.append(action("Remove shell") { e in e.change { $0.shell = nil } })
            opening.menu = UIMenu(title:"Open ends",children:entries)
            opening.showsMenuAsPrimaryAction = true
        } else if feature.advanced {
            let stationButton = button(stationTitle(station)+" ▾") { _ in }
            stationButton.tintColor = feature.cut ? .systemOrange : .systemBlue
            stationButton.menu = stationMenu()
            stationButton.showsMenuAsPrimaryAction = true
        } else {
            let op = button(feature.createsBody ? "New body" : (feature.cut ? "− Cut" : "+ Boss")) { $0.flip() }
            op.tintColor = feature.cut ? .systemOrange : .systemBlue
        }
        let more = button("Feature options","ellipsis") { _ in }
        more.menu = UIMenu(children:[UIDeferredMenuElement.uncached { [weak self] complete in
            complete(self?.options().children ?? [])
        }])
        more.showsMenuAsPrimaryAction = true
        confirm { $0.apply() }
        labels.values.forEach { $0.removeFromSuperview() }
        labels = [:]
        switch mode {
        case .size:
            keys = profile.sketch != nil ? [] : ([Profile.circle,.hexagon].contains(profile.shape) ? [.diameter] : [.width,.height])
            if let sketch = activeSketch,let i = activeEdge {
                let edge = sketch.edges[i]
                if edge.arc != nil { keys.append(.sketchRadius) }
                else {
                    if edge.equalTo == nil { keys.append(.sketchLength) }
                    if edge.axis == .free && edge.alignment == nil { keys.append(.sketchAngle) }
                }
            }
            if feature.advanced { keys.append(.offset) }
            else if feature.endCondition != .through { keys.append(feature.revolution == nil ? .depth : .sweep) }
            if feature.shell != nil { keys.append(.wall) }
            if feature.draft != nil { keys.append(.draft) }
            if let hole = feature.hole,hole.kind != .simple {
                keys += [.head,hole.kind == .counterbore ? .recess : .included]
            }
            if feature.hole?.thread != nil { keys.append(.threadDepth) }
            if let finish = feature.treatment {
                let cornerValues = Array(finish.corners.values)
                if cornerValues.count == feature.cornerIndices.count,
                   let first = cornerValues.first,cornerValues.allSatisfy({ $0 == first }) { keys.append(.corners) }
                if finish.start != nil { keys.append(.startRim) }
                if finish.end != nil { keys.append(.endRim) }
            }
            if keys.isEmpty { keys = [.x,.y] }
        case .move: keys = feature.hole == nil ? [.x,.y,.offset,.angle] : [.x,.y,.offset]
        case .mirror: keys = [.plane]
        case .pattern:
            switch patternKind {
            case .linear: keys = [.copies,feature.useSpan ? .span : .spacing,.heading]
            case .grid: keys = [.copies,feature.useSpan ? .span : .spacing,.rows,feature.useSpan ? .rise : .rowPitch,.heading]
            case .circular: keys = [.copies,.arc,.pivotX,.pivotY]
            }
        }
        if pointSelected {
            keys = [.x,.y,.z]
            if feature.stationCount > 3 { keys.append(.radius) }
        }
        for key in keys {
            let b = UIButton(type:.custom)
            b.layer.cornerRadius = 13
            b.titleLabel?.font = .monospacedDigitSystemFont(ofSize:14,weight:.semibold)
            let primary = key == .plane || key == .depth || key == .sweep
            b.backgroundColor = primary ? .systemBlue : .white
            b.setTitleColor(primary ? .white : .systemBlue,for:.normal)
            b.addAction(action(key.rawValue) { $0.exact(key) },for:.touchUpInside)
            b.addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(drag(_:))))
            shadow(b)
            labels[key] = b
            editor.view.addSubview(b)
        }
        editor.view.setNeedsLayout()
        position()
    }
    private func confirm(_ body:@escaping(ModelEdit)->Void) {
        let b = button("Apply","checkmark",body)
        b.backgroundColor = .systemBlue
        b.layer.cornerRadius = 20
        b.tintColor = .white
    }
    func layout(_ safe:CGRect) {
        overlay.frame = editor.view.bounds
        leaders.frame = overlay.bounds
        let width = min(320,safe.width-12)
        bar.frame = CGRect(x:safe.midX-width/2,y:safe.minY+6,width:width,height:50)
        let captionWidth = min(350,safe.width-20)
        bodyCaption.frame = CGRect(x:safe.midX-captionWidth/2,y:safe.maxY-54,width:captionWidth,height:46)
        region = safe.insetBy(dx:8,dy:8)
        if !bodyCaption.isHidden { region.size.height -= 52 }
        region.origin.y += 56
        region.size.height -= 56
        position()
    }
    private func geometry(_ key:Key) -> (V,V) {
        let f = profile, t = f.angle * .pi/180
        if pointSelected, let path = f.sweepPath {
            let anchor = f.map(f.pathOrigin+path.points[station-1])
            switch key {
            case .x: return (anchor,f.u)
            case .y: return (anchor,f.v)
            case .z: return (anchor,f.axis)
            case .radius: return (f.map(f.pathOrigin+path.points[min(path.points.count-2,max(1,station-1))]),-f.axis)
            default: break
            }
        }
        let u = f.u*cos(t)+f.v*sin(t), v = f.v*cos(t)-f.u*sin(t)
        let z:Float
        if f.draft != nil && key != .depth { z = f.startZ }
        else if f.hole != nil && key != .depth { z = f.offset }
        else { z = !feature.advanced && f.revolution == nil && f.endCondition != .through ? f.endZ : f.offset }
        var p = f.map(V(f.center.x,f.center.y,z))
        var a = u, b = v
        if let path = f.sweepPath {
            let frame = simd_quatf(from:V(0,0,1),to:normalize(path.points[1]-path.points[0]))
            p = f.map(f.pathOrigin+path.points[0])
            a = f.direction(frame.act(V(cos(t),sin(t),0)))
            b = f.direction(frame.act(V(-sin(t),cos(t),0)))
        }
        switch key {
        case .head:
            return (p-u*(f.hole?.diameter ?? f.width)/2,-u/2)
        case .corners:
            let i = f.cornerIndices.first ?? 0
            let corner = f.outline[i]
            return (f.map(V(corner.x,corner.y,f.startZ)),f.u)
        case .startRim:
            return (f.map(V(f.center.x+f.width/2,f.center.y,f.startZ)),f.u)
        case .endRim:
            return (f.map(V(f.center.x-f.width/2,f.center.y,f.endZ)),-f.u)
        case .threadDepth:
            return (p+f.axis*(f.depth < 0 ? -1 : 1)*(f.hole?.threadDepth ?? abs(f.depth)),f.axis*(f.depth < 0 ? -1 : 1))
        case .included,.recess:
            let direction = f.axis*(f.depth < 0 ? Float(-1) : 1)
            return (p+direction*(f.hole?.shoulder(f.width) ?? 0)+v*f.width/2,direction)
        case .draft:
            let path = f.draftEnd() ?? f.outline
            guard let pt = path.first else { return (p,u) }
            return (f.map(V(pt.x,pt.y,f.endZ)),-v)
        case .sketchAngle,.sketchRadius,.sketchLength:
            guard let i = activeEdge,let segment = f.sketch?.segment(i) else { return (p,u) }
            let start = segment[0], end = segment[segment.count-1]
            if key == .sketchAngle {
                let axis = normalize(end-start)
                return (p+u*start.x+v*start.y,v*axis.x-u*axis.y)
            }
            let midpoint = (start+end)/2
            let center = segment.count == 2 ? midpoint : segment[segment.count/2]
            let direction = key == .sketchRadius ? center-midpoint : end-start
            let axis = length(direction) > tolerance ? normalize(direction) : P(1,0)
            return (p+u*center.x+v*center.y,u*axis.x+v*axis.y)
        case .wall:
            guard let shell = f.shell, let pair = f.shellLoops() else { return (p,u) }
            let i = pair.outer.indices.min { pair.outer[$0].x < pair.outer[$1].x } ?? 0
            let j = (i+pair.outer.count-1)%pair.outer.count
            let mid = (pair.inner[i]+pair.inner[j])/2
            let out = (pair.outer[i]+pair.outer[j])/2
            let n = normalize(mid-out)
            let elevation = shell.opening.atEnd ? f.endZ : f.startZ
            return (f.map(V(mid.x,mid.y,elevation)),f.direction(V(n.x,n.y,0)))
        case .plane:
            guard let plane = feature.mirror else { return (p,f.axis) }
            let origin = feature.map(feature.pathOrigin)
            let corner = canvas.guides.dropFirst().map(\.a).min { canvas.screen($0).y < canvas.screen($1).y }
            return (corner ?? (origin+plane.point(origin))/2,plane.normal)
        case .z,.radius: return (p,f.axis)
        case .width,.diameter: return (p+a*f.width/2,a/2)
        case .height: return (p-b*f.height/2,-b/2)
        case .x: return (p+f.u*f.width/2,f.u)
        case .pivotX: return (f.patternPivot,f.u)
        case .pivotY: return (f.patternPivot,f.v)
        case .rows,.rowPitch,.heading,.spacing,.span,.rise:
            let d = f.patternDirection
            let col = f.u*d.x+f.v*d.y,row = f.v*d.x-f.u*d.y
            if key == .heading { return (f.patternAnchor(0),-row) }
            if key == .span { return (f.patternAnchor(f.count-1),col) }
            if key == .spacing { return (f.patternAnchor(min(1,f.count-1)),col) }
            let r = key == .rowPitch ? 1 : f.patternRows-1
            return (f.patternAnchor(r*PatternLayout.stride),key == .rows ? -col : row)
        case .y: return (p+f.v*f.height/2,f.v)
        case .angle,.arc: return (p-u*f.width/2,-u)
        case .copies: return (f.patternAnchor(f.count-1),f.patternArc == nil ? f.u*f.patternDirection.x+f.v*f.patternDirection.y : -v)
        case .sweep: return (p,f.axis)
        case .depth:
            let d = canvas.projected(f.axis)*(f.depth < 0 ? Float(-1) : 1)
            let rim = (f.draftEnd() ?? f.outline).map { f.map(V($0.x,$0.y,z)) }
            let end = rim.max { dot(canvas.projected($0-p),d) < dot(canvas.projected($1-p),d) } ?? p
            return (end,f.axis*(f.endCondition == .symmetric ? 0.5 : 1))
        case .offset: return (f.map(V(f.center.x,f.center.y,f.offset)),f.axis)
        }
    }
    @objc private func moveStation(_ gesture:UIPanGestureRecognizer) {
        guard input == nil else { return }
        switch gesture.state {
        case .began: original = feature
        case .changed,.ended:
            guard let base = original else { return }
            let translation = gesture.translation(in:editor.view)
            let delta = P(Float(translation.x),Float(translation.y))
            let axes = [base.u,base.v,base.axis].map(canvas.projected)
            if let next = base.movingStation(station,by:delta,axes:axes,snap:canvas.snap,pivot:mode == .pattern) { feature = next }
            if gesture.state == .ended { original = nil }
            preview()
        default:
            if let original { feature = original }
            original = nil
            preview()
        }
    }

    private func position() {
        guard region.width > 0 else { return }
        let path = UIBezierPath()
        var occupied = [CGRect]()
        var avoid = CGRect.null
        let pivot = mode == .pattern && feature.patternArc != nil
        grip.isHidden = input != nil || (!pivot && ((!feature.advanced && feature.hole == nil) || mode == .mirror || mode == .pattern))
        if mode == .pattern {
            for guide in canvas.guides { avoid = avoid.union(CGRect(origin:canvas.screen(guide.a),size:CGSize(width:1,height:1))) }
            avoid = avoid.insetBy(dx:-5,dy:-5)
        }
        if !grip.isHidden {
            grip.center = canvas.screen(pivot ? feature.patternPivot : feature.handle(at:station))
            grip.accessibilityLabel = pivot ? "Move pattern center" : feature.hole == nil ? "Move "+stationTitle(station) : "Move hole"
            occupied.append(grip.frame)
            for line in canvas.guides {
                avoid = avoid.union(CGRect(origin:canvas.screen(line.a),size:CGSize(width:1,height:1)))
            }
            let padding:CGFloat = feature.sweepPath == nil ? 6 : 22
            avoid = avoid.insetBy(dx:-padding,dy:-padding)
        }
        if (feature.shell != nil || activeSketch != nil) && mode == .size && !feature.advanced {
            for p in feature.outline {
                for z in [feature.startZ,feature.endZ] {
                    let screen = canvas.screen(feature.map(V(p.x,p.y,z)))
                    avoid = avoid.union(CGRect(origin:screen,size:CGSize(width:1,height:1)))
                }
            }
            avoid = avoid.insetBy(dx:-6,dy:-6)
        }
        for key in keys {
            guard let b = labels[key] else { continue }
            let value = dimension(key,feature)
            let number = String(format:"%.3f",value).replacingOccurrences(of:"\\.?0+$",with:"",options:.regularExpression)
            let title = key.rawValue+" "+number+key.unit
            if b.currentTitle != title { b.setTitle(title,for:.normal) }
            b.accessibilityHint = "Drag to change or tap to type a value"
            let (point,axis) = geometry(key)
            let anchor = canvas.screen(point)
            let vector = canvas.projected(axis)
            var d = length(vector) > 0.1 ? normalize(vector) : P(0,-1)
            if key == .depth && value < 0 || key == .wall { d = -d }
            if key == .plane { d = P(0,-1) }
            if key == .radius { d = P(-1,0) }
            let w = min(region.width,max(74,b.intrinsicContentSize.width+22))
            var rect = CGRect.zero
            var best = CGFloat.infinity
            for step in 0...51 {
                let k = step%13
                let angle = Float((k+1)/2)*(k%2 == 0 ? 1 : -1)*0.52
                let dx = CGFloat(d.x*cos(angle)-d.y*sin(angle))
                let dy = CGFloat(d.y*cos(angle)+d.x*sin(angle))
                let radius = CGFloat(60+52*(step/13))
                let x = anchor.x+dx*(radius+w*0.36)-w/2
                let y = anchor.y+dy*radius-20
                let candidate = CGRect(x:max(region.minX,min(x,region.maxX-w)),y:max(region.minY,min(y,region.maxY-40)),width:w,height:40)
                let overlap = avoid.intersection(candidate)
                let penalty = occupied.contains(where:{ $0.intersects(candidate) }) ? CGFloat(10000) : 0
                let score = penalty + overlap.width*overlap.height + CGFloat(k*13+step/13*18)
                if score < best { best = score; rect = candidate }
                if best == 0 { break }
            }
            occupied.append(rect.insetBy(dx:-5,dy:-5))
            b.frame = rect
            path.move(to:b.center)
            path.addLine(to:anchor)
            path.append(UIBezierPath(ovalIn:CGRect(x:anchor.x-3,y:anchor.y-3,width:6,height:6)))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        leaders.path = path.cgPath
        CATransaction.commit()
    }
    func exact(_ key:Key,fromStart:Bool = false) {
        guard original == nil else { return }
        input = key
        grip.isHidden = true
        fixedEnd = fromStart
        bar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        button("Back","xmark") { $0.refresh() }
        let caption = UILabel()
        caption.text = key.rawValue+key.unit
        caption.font = .systemFont(ofSize:14,weight:.semibold)
        caption.setContentCompressionResistancePriority(.required,for:.horizontal)
        bar.addArrangedSubview(caption)
        field.textColor = .label
        let value = dimension(key,feature)
        field.text = String(fromStart ? abs(value) : value)
        bar.addArrangedSubview(field)
        button("Change sign","plus.forwardslash.minus") { e in
            let s = e.field.text ?? ""
            e.field.text = s.hasPrefix("-") ? String(s.dropFirst()) : "-"+s
        }
        confirm { $0.finishEntry() }
        field.becomeFirstResponder()
        field.selectAll(nil)
    }
    private func finishEntry() {
        guard let key = input, let value = Float((field.text ?? "").replacingOccurrences(of:",",with:".")),
              let next = updated(feature,key,value,fromStart:fixedEnd) else {
            field.textColor = .systemRed
            field.selectAll(nil)
            return
        }
        feature = next
        refresh()
        preview()
    }
    private func updated(_ base:Feature,_ key:Key,_ value:Float,fromStart:Bool = false) -> Feature? {
        let limit:Float = (key == .rise || key == .span) ? 55000 : ((key == .sketchRadius || key == .sketchLength) ? 10000 : 5000)
        guard abs(value)<=limit else { return nil }
        if pointSelected {
            var next = base
            switch key {
            case .x: next.sweepPath?.points[station-1].x = value
            case .y: next.sweepPath?.points[station-1].y = value
            case .z: next.sweepPath?.points[station-1].z = value
            case .radius: next.sweepPath?.radius = value
            default: return nil
            }
            return next.valid ? next : nil
        }
        let target = (mode == .pattern || mode == .mirror) ? 0 : station
        var f = base.profile(at:target)
        switch key {
        case .sketchAngle:
            guard let i = activeEdge,let solved = f.sketch?.angled(i,degrees:value) else { return nil }
            f.sketch = solved
        case .sketchRadius,.sketchLength:
            guard let i = activeEdge,let solved = f.sketch?.driving(i,to:value,radius:key == .sketchRadius) else { return nil }
            f.sketch = solved
        case .head: f.hole?.diameter = value
        case .corners:
            if var finish = f.treatment {
                for i in f.cornerIndices.indices {
                    if var corner = finish.corners[i] { corner.size = value; finish.corners[i] = corner }
                }
                f.treatment = finish
            }
        case .startRim: f.treatment?.start?.size = value
        case .endRim: f.treatment?.end?.size = value
        case .threadDepth: f.hole?.threadDepth = value
        case .recess: f.hole?.recess = value
        case .included: f.hole?.angle = value
        case .draft: f.draft = value
        case .wall: f.shell?.thickness = value
        case .plane: f.mirror?.offset = value
        case .z,.radius: return nil
        case .width,.diameter:
            f.width = value
            if let thread = f.hole?.thread,abs(value-thread.tapDrill) > 0.001 {
                f.hole?.thread = nil
                f.hole?.threadDepth = nil
            }
        case .height: f.height = value
        case .depth:
            if fromStart { return base.resizing(to:value,fromStart:true) }
            f.depth = value
        case .sweep: f.revolution = value
        case .offset: f.offset = value
        case .angle: f.angle = value
        case .x: f.center.x = value
        case .y: f.center.y = value
        case .copies:
            guard value.rounded() == value else { return nil }
            return f.resizingPattern(columns:Int(value),rows:f.patternRows)
        case .span:
            guard f.count>1,abs(value)>=0.01*Float(f.count-1) else { return nil }
            f.spacing = value/Float(f.count-1)
        case .rise:
            guard f.patternRows>1 else { return nil }
            let pitch = value/Float(f.patternRows-1)
            f.editPattern { $0.rowPitch = pitch }
        case .rows:
            guard value.rounded() == value,value>=2 else { return nil }
            return f.resizingPattern(columns:f.count,rows:Int(value))
        case .rowPitch: f.editPattern { $0.rowPitch = value }
        case .heading: f.editPattern { $0.direction = value }
        case .pivotX: f.editPattern { $0.pivot.x = value }
        case .pivotY: f.editPattern { $0.pivot.y = value }
        case .spacing:
            guard abs(value)>=0.01 else { return nil }
            f.spacing = value
        case .arc: f.patternArc = value
        }
        let next = base.replacingProfile(at:target,with:f)
        return next.valid ? next : nil
    }
    @objc private func drag(_ gesture:UIPanGestureRecognizer) {
        guard input == nil, let key = keys.first(where:{ labels[$0] === gesture.view }) else { return }
        switch gesture.state {
        case .began:
            original = feature
            dragAxis = canvas.projected(geometry(key).1)
            if length(dragAxis) < 0.35 { dragAxis = P(0,-2) }
            if key.unit == "°" { dragAxis = P(1,0) }
            if key == .copies || key == .rows { dragAxis = P(22,0) }
            if key == .sketchRadius, let i = activeEdge,activeSketch?.edges[i].arc?.major == false {
                dragAxis = -dragAxis
            }
        case .changed,.ended:
            guard let base = original else { return }
            let delta = gesture.translation(in:editor.view)
            let raw = dimension(key,base)+dot(P(Float(delta.x),Float(delta.y)),dragAxis)/length_squared(dragAxis)
            let value = (canvas.snap || key == .copies || key == .rows) ? raw.rounded() : raw
            if let next = updated(base,key,value) { feature = next }
            if gesture.state == .ended { original = nil }
            preview()
        default:
            if let original { feature = original }
            original = nil
            preview()
        }
    }
}

extension ModelEdit {
    private var pointSelected:Bool { feature.sweepPath != nil && station > 0 && mode != .pattern && mode != .mirror }
    private var profile:Feature { feature.profile(at:(mode == .pattern || mode == .mirror) ? 0 : station) }

    func startFinish(_ kind:Finish.Kind,_ target:Key) {
        guard feature.canFinish else { return }
        let outline = feature.outline
        let shortest = outline.indices.map { length(outline[($0+1)%outline.count]-outline[$0]) }.min() ?? min(feature.width,feature.height)
        var size = min(2,abs(feature.depth)/5,shortest/5)
        for _ in 0..<10 where size >= 0.01 {
            var next = feature
            var treatment = next.treatment ?? EdgeTreatment()
            let finish = Finish(kind:kind,size:size)
            switch target {
            case .corners:
                for i in next.cornerIndices.indices { treatment.corners[i] = finish }
            case .startRim: treatment.start = finish
            case .endRim: treatment.end = finish
            default: return
            }
            next.treatment = treatment
            if next.valid {
                mode = .size
                change { $0.treatment = treatment }
                return
            }
            size *= 0.5
        }
        editor.message("This finish does not fit the profile. Try the detailed edge editor for individual edges.")
    }

    func enableDraft() {
        guard feature.canDraft else { return }
        mode = .size
        var trial = feature
        trial.draft = 3
        change { $0.draft = trial.valid ? 3 : 0 }
    }
    func startShell() {
        guard feature.canShell else { return }
        if feature.shell != nil { mode = .size; refresh(); preview(); return }
        var next = feature
        var t = min(2,abs(next.depth)/4,min(next.width,next.height)/8)
        while t >= 0.01 {
            next.shell = Shell(thickness:t)
            if next.valid {
                mode = .size
                change { $0 = next }
                return
            }
            t *= 0.5
        }
        editor.message("No wall fits this profile. Check narrow corners and the extrusion depth.")
    }
    func startMirror() {
        setMirror(feature.mirror ?? MirrorPlane(plane:.right))
    }
    private func setMirror(_ plane:MirrorPlane) {
        guard plane.valid else { invalid(); return }
        mode = .mirror
        firstPreview = true
        change { $0.mirror = plane }
    }
    func convert(_ next:Feature) {
        guard next.valid else { invalid(); return }
        if !feature.advanced { initialExtrusion = feature }
        feature = next
        firstPreview = true
        selectStation(next.loft?.count ?? 0)
    }

    private func selectStation(_ i:Int) {
        guard input == nil, original == nil, (0..<feature.stationCount).contains(i) else { return }
        station = i
        sketchEdge = nil
        mode = .size
        refresh()
        preview()
    }

    private func updateProfile(_ operation:(inout Feature)->Void) {
        let i = station
        var next = feature.profile(at:i)
        operation(&next)
        change { $0 = $0.replacingProfile(at:i,with:next) }
    }

    private func stationTitle(_ i:Int) -> String {
        if feature.loft != nil { return "Section \(i+1)" }
        return i == 0 ? "Profile" : "Point \(i)"
    }

    private func stationMenu() -> UIMenu {
        var entries:[UIMenuElement] = (0..<feature.stationCount).map { i in
            action(stationTitle(i),station == i) { $0.selectStation(i) }
        }
        let section = feature.loft != nil
        let name = section ? "section" : "point"
        let last = feature.stationCount-1
        func add(_ i:Int,_ e:ModelEdit) {
            guard let next = e.feature.addingStation(after:i) else { e.invalid(); return }
            e.feature = next
            e.selectStation(i+1)
        }
        entries.append(action("Add "+name) { add(last,$0) })
        if station < last && (section || station > 0) {
            let i = station
            entries.append(action("Insert "+name+" after selection") { add(i,$0) })
        }
        if station > 0 && last > (section ? 1 : 2) {
            let remove = action("Delete "+name) { e in
                guard let next = e.feature.removingStation(e.station) else { e.invalid(); return }
                e.feature = next
                e.selectStation(min(e.station,next.stationCount-1))
            }
            remove.attributes = .destructive
            entries.append(remove)
        }
        if !section { entries.append(action("Draw path") { $0.drawPath() }) }
        return UIMenu(title:section ? "Loft" : "Sweep",children:entries)
    }

    private func drawPath() {
        let sketch = SketchEditor(plane:.top,initial:Sketch([.zero]),openPath:true)
        sketch.done = { [weak self] path in
            guard let self else { return }
            editor.dismiss(animated:true) {
                var next = self.feature
                next.sweepPath = SweepPath(points:path.points.map { V($0.x,0,$0.y) },radius:next.sweepPath?.radius ?? 0)
                guard next.valid else { self.invalid(); return }
                self.feature = next
                self.firstPreview = true
                self.selectStation(next.stationCount-1)
            }
        }
        let nav = UINavigationController(rootViewController:sketch)
        nav.modalPresentationStyle = .fullScreen
        editor.present(nav,animated:true)
    }

    private func dimension(_ key:Key,_ base:Feature) -> Float {
        if pointSelected, let path = base.sweepPath {
            let p = path.points[station-1]
            switch key {
            case .x: return p.x
            case .y: return p.y
            case .z: return p.z
            case .radius: return path.radius
            default: break
            }
        }
        let source = base.profile(at:(mode == .pattern || mode == .mirror) ? 0 : station)
        if key == .sketchAngle,let i = activeEdge,let sketch = source.sketch {
            let d = sketch.vector(i)
            return sketch.edges[i].angle ?? atan2(d.y,d.x)*180/Float.pi
        }
        if key == .sketchRadius || key == .sketchLength {
            guard let i = activeEdge,let sketch = source.sketch else { return 0 }
            let edge = sketch.edges[i]
            return edge.arc?.radius ?? edge.distance ?? length(sketch.points[(i+1)%sketch.points.count]-sketch.points[i])
        }
        return key.value(source)
    }
}

#if DEBUG
extension ModelEdit {
    private func checkSketchProfile(_ snap:@escaping (String,@escaping ()->Void)->Void,completion:@escaping ()->Void) {
        var arch = Sketch([P(-20,-15),P(20,-15),P(20,5),P(-20,5)])
        arch.edges[2].arc = .init(radius:25,clockwise:false)
        convert(Feature(offset:22,depth:16,sketch:arch))
        canvas.onGuide?(-1)
        let angleOK = labels[.sketchAngle] != nil && updated(feature,.sketchAngle,8)?.sketch?.edges[0].angle == 8 && updated(feature,.sketchAngle,400) == nil
        print("MeshWorks: on-model angle",angleOK ? "passed" : "failed")
        let lineOK = updated(feature,.sketchLength,42)?.sketch?.edges[0].distance == 42
        canvas.onGuide?(-3)
        let radiusOK = updated(feature,.sketchRadius,18) == nil
        if let next = updated(feature,.sketchRadius,21.5) { change { $0 = next } }
        onPreview = { [weak self] in
            guard let self else { return }
            let ok = lineOK && radiusOK && self.feature.sketch?.edges[2].arc?.radius == 21.5 && self.labels[.sketchRadius] != nil
            print("MeshWorks: on-model line and arc check",ok ? "passed" : "failed")
            snap("profile",completion)
        }
    }

    private func checkPatterns(_ snap:@escaping (String,@escaping ()->Void)->Void) {
        let f = Feature(shape:.circle,center:P(-18,-11),width:4,offset:8,depth:-6,cut:true,
                        count:4,spacing:12,endCondition:.through,patternLayout:PatternLayout(rows:2,rowPitch:22))
        convert(f)
        startPattern(.grid)
        canvas.onGuide?(13)
        onPreview = { [self] in
            let gridOK = previewReady && feature.activeCopies.count == 7 && labels[.rows] != nil &&
                updated(feature,.rows,10) == nil && updated(feature,.heading,30)?.layoutOptions.direction == 30
            print("MeshWorks: grid controls and skip",gridOK ? "passed" : "failed")
            snap("grid") { [self] in
                canvas.onGuide?(13)
                let restored = feature.activeCopies.count == 8
                change { $0.editPattern { $0.fixedSpan = true; $0.stagger = true } }
                let spanOK = labels[.span] != nil && updated(feature,.copies,5)?.spacing == 9 && updated(feature,.rise,24)?.layoutOptions.rowPitch == 24
                print("MeshWorks: grid restore and span",restored && spanOK ? "passed" : "failed")
                convert(Feature(shape:.circle,center:P(18,0),width:4,offset:8,depth:-6,cut:true,count:8,patternArc:360,endCondition:.through))
                startPattern(.circular)
                onPreview = { [self] in
                    let ok = previewReady && !grip.isHidden && labels[.pivotX] != nil &&
                        updated(feature,.pivotY,4)?.layoutOptions.pivot.y == 4
                    print("MeshWorks: pattern pivot",ok ? "passed" : "failed")
                    snap("bolt-circle") { [self] in checkBatch(snap) }
                }
            }
        }
    }

    private func checkBatch(_ snap:@escaping (String,@escaping ()->Void)->Void) {
        let id = UUID()
        convert(Feature(width:36,height:22,offset:22,depth:18,uid:id,body:id,draft:8))
        onPreview = { [self] in
            let ok = feature.createsBody && labels[.draft] != nil && updated(feature,.draft,65) == nil
            print("MeshWorks: drafted body",ok ? "passed" : "failed")
            snap("draftbody") { [self] in
                let drill = Feature(shape:.circle,center:P(18,0),width:6,offset:10,depth:-12,cut:true,
                                    endCondition:.through,hole:HoleSpec(kind:.counterbore,diameter:12,recess:3))
                convert(drill)
                onPreview = { [self] in
                    let valid = labels[.head] != nil && labels[.recess] != nil && updated(feature,.head,4) == nil && updated(feature,.head,14) != nil
                    print("MeshWorks: hole controls",valid ? "passed" : "failed")
                    snap("counterbore") { [self] in
                        close()
                        // Use a known part in the viewport only. Never change document history.
                        let faces = [Feature(),drill].rebuild()
                        canvas.display(faces,boundaries:faces.boundaries(),volume:faces.volume)
                        canvas.orient()
                        editor.beginSection()
                        editor.section?.onReady = { [self] mesh in
                            let ok = mesh.complete && abs(mesh.area-522)<0.01
                            print("MeshWorks: section",mesh.area,ok ? "passed" : "failed")
                            snap("section") { [self] in
                                editor.section?.close()
                                restoreCamera()
                                editor.rebuild()
                                PlaneEditor.check(from:editor)
                            }
                        }
                    }
                }
            }
        }
    }

    static func checkRails(from parent:UIViewController, capture:((String,@escaping ()->Void)->Void)? = nil) {
        guard let host = parent as? Editor else { return }
        let loft = Feature(width:44,height:32,offset:22,loft:[LoftSection(Feature(width:24,height:16,offset:54))])
        host.beginDirect(loft,nil)
        guard let edit = host.direct else { return }
        let initialCount = host.part.count
        let initialHistory = host.history.count
        func snap(_ name:String,_ next:@escaping ()->Void) {
            if let capture { capture(name,next) } else { next() }
        }
        edit.onPreview = {
            host.canvas.onGuide?(1)
            let next = edit.updated(edit.feature,.width,20)
            let loftOK = next?.profile(at:1).width == 20 && next?.width == 44 && edit.updated(edit.feature,.offset,22) == nil
            edit.change { $0 = next ?? loft }
            edit.onPreview = {
                snap("loft") {
                    let path = SweepPath(points:[.zero,V(0,0,30),V(32,0,30)],radius:10)
                    edit.convert(Feature(shape:.circle,width:8,offset:22,sweepPath:path))
                    host.canvas.onGuide?(2)
                    let sweepOK = edit.updated(edit.feature,.radius,50) == nil && edit.updated(edit.feature,.z,32)?.sweepPath?.points[1].z == 32
                    edit.onPreview = {
                        snap("sweep") {
                            let ok = loftOK && sweepOK && host.canvas.volume > 0 && host.part.count == initialCount && host.history.count == initialHistory
                            print("MeshWorks: on-model loft and sweep check",ok ? "passed" : "failed")
                            edit.convert(Feature(shape:.circle,center:P(22,0),width:10,offset:8,depth:15))
                            edit.startMirror()
                            edit.onPreview = {
                                snap("mirror") {
                                    let mirrorOK = edit.updated(edit.feature,.plane,4)?.mirror?.offset == 4 && host.canvas.guides.count == 5
                                    print("MeshWorks: mirror check",mirrorOK ? "passed" : "failed")
                                    edit.convert(Feature(width:48,height:32,offset:22,depth:24))
                                    edit.startShell()
                                    edit.onPreview = {
                                        snap("shell") {
                                            let valid = edit.feature.shell != nil && edit.updated(edit.feature,.wall,24) == nil && edit.updated(edit.feature,.wall,3)?.shell?.thickness == 3
                                            print("MeshWorks: shell check",valid ? "passed" : "failed")
                                            edit.checkSketchProfile(snap) {
                                                edit.checkPatterns(snap)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
#endif

extension ModelEdit {
    private func updateBodyCaption() {
        let previous = bodyCaption.isHidden
        if let errorText {
            bodyCaption.text = errorText
            bodyCaption.textColor = .systemYellow
        } else {
            bodyCaption.textColor = .white
            if let selecting = choosingTarget {
                bodyCaption.text = selecting ? "Tap the target body" : "Tap the tool body"
            } else if let op = feature.boolean {
                bodyCaption.text = "Target · "+inputBodies.name(feature.bodyID)+"    Tool · "+inputBodies.name(op.tool)+"\n"+feature.extent
            } else if mode == .pattern {
                bodyCaption.text = "\(feature.activeCopies.count) of \(feature.patternCells.count) active · Tap copies to skip or restore"
            } else if inputBodies.available.count > 1 || feature.createsBody {
                bodyCaption.text = feature.createsBody ? "New body" : "Target · "+inputBodies.name(feature.bodyID)
            } else { bodyCaption.text = nil }
        }
        bodyCaption.isHidden = bodyCaption.text == nil
        if bodyCaption.isHidden != previous { editor.view.setNeedsLayout() }
    }
    private func chooseInput(_ target:Bool?) {
        choosingTarget = target
        refresh()
        preview()
    }
    private func assignBody(_ id:UUID,target:Bool) {
        guard let op = feature.boolean else { return }
        choosingTarget = nil
        change { f in
            if target {
                let oldTarget = f.bodyID
                if id == op.tool { f.boolean?.tool = oldTarget }
                f.body = id
            } else {
                if id == f.bodyID { f.body = op.tool }
                f.boolean?.tool = id
            }
        }
    }
    private func setupBoolean(_ op:BodyBoolean) {
        canvas.onGuide = nil
        canvas.onPick = nil
        if let target = choosingTarget {
            canvas.onPick = { [weak self] face,_ in
                guard let self,let face,previewReady,inputBodies.order.indices.contains(face.bodySlot) else { return }
                assignBody(inputBodies.order[face.bodySlot],target:target)
            }
        }
        let operation = button(op.operation.rawValue+" ▾") { _ in }
        operation.tintColor = .systemBlue
        operation.menu = UIMenu(children:BodyBoolean.Operation.allCases.map { kind in
            action(kind.rawValue,kind == op.operation) { e in
                e.choosingTarget = nil
                e.change { $0.boolean?.operation = kind }
            }
        })
        operation.showsMenuAsPrimaryAction = true
        let bodies = button("Bodies ▾") { _ in }
        let menu = [true,false].map { target -> UIMenu in
            let title = target ? "Target" : "Tool"
            let selected = target ? feature.bodyID : op.tool
            var entries:[UIMenuElement] = [action("Pick on model") { $0.chooseInput(target) }]
            entries += inputBodies.available.map { id in
                action(inputBodies.name(id),id == selected) { $0.assignBody(id,target:target) }
            }
            return UIMenu(title:title+" · "+inputBodies.name(selected),children:entries)
        }
        var choices:[UIMenuElement] = menu
        choices.append(action("Swap target and tool") { $0.assignBody(op.tool,target:true) })
        choices.append(action("Keep tool",op.keepTool) { e in
            e.choosingTarget = nil
            e.change { $0.boolean?.keepTool.toggle() }
        })
        choices.append(action("Fit model") { $0.canvas.fit() })
        bodies.menu = UIMenu(children:choices)
        bodies.showsMenuAsPrimaryAction = true
        confirm { $0.apply() }
        updateBodyCaption()
    }
}

extension ModelEdit {
    enum RepeatKind:String,CaseIterable { case linear = "Linear", grid = "Grid", circular = "Circular" }
    private var patternKind:RepeatKind {
        feature.patternArc != nil ? .circular : (feature.patternRows>1 ? .grid : .linear)
    }
    func startPattern(_ kind:RepeatKind? = nil) {
        guard feature.boolean == nil else { return }
        let nextKind = kind ?? patternKind
        var next = feature
        let fresh = next.patternCells.count == 1
        if fresh {
            next.count = nextKind == .circular ? 4 : 2
            let path = next.outline
            let span = (path.map(\.x).max() ?? 0)-(path.map(\.x).min() ?? 0)
            next.spacing = min(5000,max(span*1.25,10).rounded(.up))
        }
        var spec = next.layoutOptions
        if nextKind != patternKind { spec.skipped.removeAll() }
        if nextKind != .grid { spec.stagger = false }
        if nextKind == .circular || next.count<2 { spec.fixedSpan = false }
        if nextKind == .grid {
            if spec.rows == 1 {
                spec.rows = 2
                let path = next.outline
                let span = (path.map(\.y).max() ?? 0)-(path.map(\.y).min() ?? 0)
                spec.rowPitch = min(5000,max(span*1.25,10).rounded(.up))
            }
        } else { spec.rows = 1 }
        if nextKind == .circular {
            if next.patternArc == nil {
                next.patternArc = 360
                let p = next.pathOrigin
                if length(P(p.x,p.y)-spec.pivot)<tolerance {
                    spec.pivot = P(max(-5000,p.x-abs(next.spacing)),p.y)
                }
            }
        } else { next.patternArc = nil }
        next.patternLayout = spec
        guard next.valid else { invalid(); return }
        mode = .pattern
        firstPreview = true
        change { $0 = next }
    }
    private func patternMenu() -> UIMenu {
        var options:[UIMenuElement] = RepeatKind.allCases.map { kind in
            action(kind.rawValue,kind == patternKind) { $0.startPattern(kind) }
        }
        if patternKind == .circular {
            options.append(action("Keep orientation",feature.layoutOptions.keepOrientation) { e in
                e.change { $0.editPattern { $0.keepOrientation.toggle() } }
            })
            options.append(action("Center at sketch origin") { e in e.change { $0.editPattern { $0.pivot = .zero } } })
            options.append(action("Reverse arc") { e in e.change { $0.patternArc = -($0.patternArc ?? 360) } })
        } else {
            if feature.count>1 {
                options.append(action("Fixed total span",feature.useSpan) { e in e.change { $0.editPattern { $0.fixedSpan.toggle() } } })
            }
            options.append(action("Reverse columns") { e in e.change { $0.spacing.negate() } })
            if patternKind == .grid {
                options.append(action("Stagger alternate rows",feature.layoutOptions.stagger) { e in e.change { $0.editPattern { $0.stagger.toggle() } } })
                options.append(action("Reverse rows") { e in e.change { $0.editPattern { $0.rowPitch.negate() } } })
            }
        }
        options.append(action("Fit pattern") { e in e.canvas.fit(points:e.updateGuides()) })
        if !feature.layoutOptions.skipped.isEmpty {
            options.append(action("Restore skipped copies") { e in e.change { $0.editPattern { $0.skipped.removeAll() } } })
        }
        options.append(action("Remove pattern") { e in
            e.mode = .size
            e.change { $0.count = 1; $0.patternArc = nil; $0.patternLayout = nil }
        })
        return UIMenu(title:"Pattern",children:options)
    }
    private func pickCopy(_ id:Int) {
        guard input == nil,original == nil,let next = feature.togglingCopy(id) else { return }
        if let index,let uid = feature.uid,editor.part.dropFirst(index+1).contains(where:{
            $0.support?.parent == uid && $0.support?.instance == id
        }) {
            editor.message("Another sketch uses this copy. Move or remove that sketch first.")
            return
        }
        feature = next
        preview()
    }
    private func patternGuides(_ f:Feature) -> [Viewport.Guide] {
        var result = [Viewport.Guide]()
        let path = f.outline
        let z = f.patternLevel
        let origin = f.pathOrigin
        let span = (path.map(\.x).max() ?? 1)-(path.map(\.x).min() ?? 0)
        let size = max(0.5,min(4,span*0.35))
        for id in f.patternCells {
            let transform = f.instanceTransform(copy:id)
            let omitted = f.layoutOptions.skipped.contains(id)
            func add(_ a:V,_ b:V) {
                result.append(.init(a:a,b:b,group:id,highlighted:omitted || id == 0))
                if let mirror = f.mirror {
                    result.append(.init(a:mirror.point(a),b:mirror.point(b),group:id,highlighted:omitted || id == 0))
                }
            }
            if !omitted {
                let pts = path.map { transform(V($0.x,$0.y,z)) }
                for j in pts.indices { add(pts[j],pts[(j+1)%pts.count]) }
            }
            let center = V(origin.x,origin.y,z)
            for sign:Float in [-1,1] {
                let axis = omitted ? V(1,sign,0) : (sign<0 ? V(1,0,0) : V(0,1,0))
                add(transform(center-size*axis),transform(center+size*axis))
            }
        }
        return result
    }
}
