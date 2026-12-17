import MetalKit

final class HistoryPanel: UIView {
    private let title = UILabel()
    private let close = UIButton(type:.system)
    private let filter = UISegmentedControl(items:["Tree","Selected"])
    private let list = UIScrollView()
    private let rows = UIStackView()
    private weak var editor: Editor?
    private var expanded: Int?
    private let empty = UILabel()
    /// Header strip that drags the tree to float or dock it (iPad).
    let handle = UIView()
    var dock: PanelDock?
    override init(frame:CGRect) {
        super.init(frame:frame)
        backgroundColor = .white
        layer.cornerRadius = 19
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.13
        layer.shadowRadius = 18
        layer.shadowOffset = .init(width:0,height:5)
        title.text = "Design Tree"
        title.font = .boldSystemFont(ofSize:21)
        close.setImage(UIImage(systemName:"xmark.circle.fill"),for:.normal)
        close.tintColor = .secondaryLabel
        close.accessibilityLabel = "Close design tree"
        close.addAction(UIAction { [weak self] _ in self?.editor?.toggleHistory() },for:.touchUpInside)
        filter.selectedSegmentIndex = 0
        filter.addAction(UIAction { [weak self] _ in self?.reload() },for:.valueChanged)
        rows.axis = .vertical
        rows.spacing = 5
        empty.textAlignment = .center
        empty.textColor = .secondaryLabel
        empty.font = .systemFont(ofSize:14)
        for v in [title,close,filter,list,handle] as [UIView] { addSubview(v) }
        list.addSubview(rows)
        rows.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([rows.topAnchor.constraint(equalTo:list.contentLayoutGuide.topAnchor),rows.bottomAnchor.constraint(equalTo:list.contentLayoutGuide.bottomAnchor),rows.leadingAnchor.constraint(equalTo:list.contentLayoutGuide.leadingAnchor),rows.trailingAnchor.constraint(equalTo:list.contentLayoutGuide.trailingAnchor),rows.widthAnchor.constraint(equalTo:list.frameLayoutGuide.widthAnchor)])
    }
    required init?(coder:NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        title.frame = CGRect(x:18,y:8,width:bounds.width-65,height:38)
        close.frame = CGRect(x:bounds.width-48,y:4,width:44,height:44)
        filter.frame = CGRect(x:12,y:52,width:bounds.width-24,height:30)
        list.frame = CGRect(x:9,y:93,width:bounds.width-18,height:max(0,bounds.height-104))
        handle.frame = CGRect(x:0,y:0,width:bounds.width-52,height:50)
        dock?.layoutGrip()
    }
    func show(_ editor:Editor) {
        self.editor = editor
        if expanded != editor.index { expanded = editor.index }
        reload()
    }
    private func reload() {
        guard let e = editor else { return }
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let layout = e.part.bodyLayout
        let inactive = layout.inactive
        let selectedOnly = filter.selectedSegmentIndex == 1
        // Origin planes start new sketches, like a CAD design tree.
        if !selectedOnly {
            // Material row, as in the SolidWorks FeatureManager.
            let materials = Set(e.part.filter { $0.createsBody || (!$0.isReference && $0.body == nil && $0.boolean == nil && !$0.cut) }.compactMap { $0.material?.name })
            let solids = e.part.filter { !$0.isReference && $0.material != nil }.count
            let materialName = materials.count == 1 ? materials.first! : materials.isEmpty ? "<not specified>" : "Mixed"
            let material = treeRow(title:"Material "+materialName,subtitle:solids == 0 ? nil : "\(solids) bod\(solids == 1 ? "y" : "ies") assigned",icon:"cube.fill",indent:0,active:false,dim:materials.isEmpty)
            material.menu.isHidden = true
            material.button.accessibilityLabel = "Material, "+materialName
            material.button.addAction(UIAction { [weak e] _ in
                guard let e else { return }
                if e.canvas.faces.isEmpty { e.message("Add a solid before choosing a material."); return }
                e.inspectMass()
            },for:.touchUpInside)
            rows.addArrangedSubview(material.view)
            for p in Plane.allCases {
                let row = treeRow(title:p.rawValue+" Plane",subtitle:nil,icon:"square.dashed",indent:0,active:false,dim:false)
                row.button.menu = UIMenu(title:p.rawValue+" Plane",children:[
                    e.item("Sketch on \(p.rawValue) Plane") { $0.newSketch(on:p) },
                    e.item("Quick profile on \(p.rawValue)") { e in e.plane = p; e.startSketch(e.quickShape) },
                    e.item("Offset plane…") { $0.addPlane(from:Feature(plane:p),title:p.rawValue+" Plane") },
                    e.item("Plane at angle…") { $0.askAngledPlane(from:Feature(plane:p),title:p.rawValue+" Plane") },
                    e.item("Plane through 3 points…") { $0.askThreePointPlane() }
                ])
                row.button.showsMenuAsPrimaryAction = true
                rows.addArrangedSubview(row.view)
            }
            let origin = treeRow(title:"Origin",subtitle:nil,icon:"arrow.up.left.and.down.right.and.arrow.up.right.and.down.left",indent:0,active:false,dim:false)
            origin.button.menu = UIMenu(title:"Origin",children:[
                e.item("Isometric view") { $0.canvas.sketch = nil; $0.canvas.orient(); $0.bars() },
                e.item("Normal to Top Plane") { $0.canvas.orient(.top) },
                e.item("Normal to Front Plane") { $0.canvas.orient(.front) },
                e.item("Normal to Right Plane") { $0.canvas.orient(.right) },
                e.item("Zoom to fit") { $0.canvas.fit() },
                UIMenu(title:"Reference Geometry",image:UIImage(systemName:"scope"),children:[
                    e.item("Axis…") { $0.askReferenceAxis() },
                    e.item("Point…") { $0.askReferencePoint() },
                    e.item("Coordinate System…") { $0.askCoordinateSystem() }
                ]),
                e.item("3D Sketch (points)…") { $0.ask3DSketch() },
                e.item("Helix/Spiral (about Z)…") { $0.askHelix() },
                e.item(e.sketchPicks.isEmpty ? "3D Sketch from tapped points" : "3D Sketch: finish with \(e.sketchPicks.count) points") { $0.finish3DSketchFromTaps() }
            ])
            origin.button.showsMenuAsPrimaryAction = true
            rows.addArrangedSubview(origin.view)
            let variables = e.variableList
            let equations = treeRow(title:"Equations",subtitle:variables.isEmpty ? nil : "\(variables.count) variable\(variables.count == 1 ? "" : "s") · \(e.boundDimensions.count) bound",icon:"function",indent:0,active:false,dim:false)
            equations.menu.isHidden = true
            equations.button.addAction(UIAction { [weak e] _ in e?.openEquations() },for:.touchUpInside)
            rows.addArrangedSubview(equations.view)
            if !e.part.isEmpty {
                let ai = treeRow(title:"Edit with AI",subtitle:"Add holes, slots, bosses from a prompt",icon:"sparkles",indent:0,active:false,dim:false)
                ai.menu.isHidden = true
                ai.button.addAction(UIAction { [weak e] _ in e?.editWithAI() },for:.touchUpInside)
                rows.addArrangedSubview(ai.view)
            }
            if let face = e.faceStart {
                let row = treeRow(title:"Selected face",subtitle:nil,icon:"square.fill.on.square",indent:0,active:true,dim:false)
                row.button.menu = UIMenu(title:"Selected face",children:[
                    e.item("Sketch on face") { $0.newSketch(base:face) },
                    e.item("Quick profile on face") { e in e.startSketch(e.quickShape) },
                    e.item("Plane on face…") { $0.addPlane(from:face,title:"the face") },
                    e.item("Thicken face into new body…") { $0.askThicken() },
                    e.item("Draft this face…") { $0.askFaceDraft() },
                    e.item(e.mateFirst == nil ? "Mate: move this face's body…" : "Mate to this face…") { $0.mateTap() },
                    e.item(e.filletFace == nil ? "Face fillet: first face" : "Face fillet to this face…") { $0.faceFilletTap() },
                    e.item("Snap hook here…") { $0.askSnapHook() },
                    e.item("Delete face (and fill)") { $0.deleteTappedFace() },
                    e.item("Move face (push/pull)…") { $0.askMoveFace() },
                    e.item(e.replaceFirst == nil ? "Replace face: move this face…" : "Replace face: onto this face's plane") { $0.replaceFaceTap() },
                    e.item("Decal (picture on this face)…") { $0.pickDecal() },
                    e.item("Intersection curve at this face's plane") { e in
                        guard let hit = e.pickedLocation, let n = e.pickedNormal else { e.message("Tap a face first."); return }
                        e.addIntersectionCurves(point:hit,normal:normalize(n))
                    },
                    e.item("Split body at this face's plane") { e in
                        guard let hit = e.pickedLocation, let n = e.pickedNormal else { e.message("Tap a face first."); return }
                        e.splitBody(point:hit,normal:normalize(n))
                    },
                    UIMenu(title:"Reference from tap",image:UIImage(systemName:"scope"),children:[
                        e.item("Point here") { $0.referenceFromTap(.point) },
                        e.item("Axis normal to face here") { $0.referenceFromTap(.axis) },
                        e.item(e.planePicks.isEmpty ? "Plane through 3 tapped points (1 of 3)" : "Add point \(e.planePicks.count+1) of 3 for plane") { $0.referenceFromTap(.planePoint) },
                        e.item("Add point to 3D sketch (\(e.sketchPicks.count+1))") { $0.referenceFromTap(.sketchPoint) }
                    ])
                ])
                row.button.showsMenuAsPrimaryAction = true
                rows.addArrangedSubview(row.view)
            } else if e.canvas.selected != nil, e.pickedLocation != nil {
                // Curved faces (a hole's wall) can't be sketched on but can be mated.
                let row = treeRow(title:"Selected face",subtitle:"Curved",icon:"cylinder",indent:0,active:true,dim:false)
                row.button.menu = UIMenu(title:"Selected face",children:[
                    e.item(e.mateFirst == nil ? "Mate: move this face's body…" : "Mate to this face…") { $0.mateTap() },
                    e.item(e.filletFace == nil ? "Face fillet: first face" : "Face fillet to this face…") { $0.faceFilletTap() },
                    e.item("Delete face (and fill)") { $0.deleteTappedFace() }
                ])
                row.button.showsMenuAsPrimaryAction = true
                rows.addArrangedSubview(row.view)
            }
            if e.mateFirst != nil {
                let row = treeRow(title:"Mate: tap a face on the other body",subtitle:"Then choose Mate to this face",icon:"link",indent:0,active:true,dim:false)
                row.button.menu = UIMenu(title:"Mate",children:[e.item("Cancel mate") { e in e.mateFirst = nil; e.mateMode = false; e.bars() }])
                row.button.showsMenuAsPrimaryAction = true
                rows.addArrangedSubview(row.view)
            }
        }
        // A sketch consumed by a feature nests under its first consumer.
        var nested = [Int:[Int]]()
        var shownUnder = Set<Int>()
        for (i,f) in e.part.enumerated() {
            if let j = e.sketchIndex(f.profile), !shownUnder.contains(j) {
                nested[i,default:[]].append(j)
                shownUnder.insert(j)
            }
        }
        for (i,f) in e.part.enumerated() {
            if shownUnder.contains(i) || f.isEquations { continue }
            if selectedOnly && i != e.index && !(nested[i] ?? []).contains(where:{ $0 == e.index }) { continue }
            addStep(i,f,indent:0,e:e,layout:layout,inactive:inactive)
            for j in nested[i] ?? [] { addStep(j,e.part[j],indent:1,e:e,layout:layout,inactive:inactive) }
        }
        if e.part.isEmpty {
            empty.text = "Pick a plane above to start a sketch"
            rows.addArrangedSubview(empty)
        } else if selectedOnly && rows.arrangedSubviews.isEmpty {
            empty.text = "Select a face or step in the model"
            rows.addArrangedSubview(empty)
        }
    }
    private func treeRow(title:String,subtitle:String?,icon:String,indent:Int,active:Bool,dim:Bool) -> (view:UIView,button:UIButton,menu:UIButton) {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName:icon)
        config.imagePadding = 8
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize:14,weight:.medium)
        config.title = title
        config.subtitle = subtitle
        config.titleAlignment = .leading
        config.titleLineBreakMode = .byTruncatingTail
        config.contentInsets = .init(top:4,leading:8+CGFloat(indent)*22,bottom:4,trailing:4)
        config.titleTextAttributesTransformer = .init { a in var t = a; t.font = .systemFont(ofSize:14,weight:.semibold); return t }
        config.subtitleTextAttributesTransformer = .init { a in var t = a; t.font = .systemFont(ofSize:11.5); t.foregroundColor = .secondaryLabel; return t }
        let row = UIButton(configuration:config)
        row.contentHorizontalAlignment = .leading
        row.tintColor = active ? .systemBlue : (dim ? .tertiaryLabel : .label)
        let menu = UIButton(type:.system)
        menu.setImage(UIImage(systemName:"ellipsis"),for:.normal)
        menu.widthAnchor.constraint(equalToConstant:40).isActive = true
        menu.accessibilityLabel = "Options for \(title)"
        menu.showsMenuAsPrimaryAction = true
        let line = UIStackView(arrangedSubviews:[row,menu])
        line.layer.cornerRadius = 10
        line.backgroundColor = active ? UIColor.systemBlue.withAlphaComponent(0.105) : .clear
        line.heightAnchor.constraint(equalToConstant:subtitle == nil ? 38 : 48).isActive = true
        menu.isHidden = subtitle == nil
        return (line,row,menu)
    }
    private func addStep(_ i:Int,_ f:Feature,indent:Int,e:Editor,layout:BodyLayout,inactive:Set<Int>) {
        let configOff = e.part.first(where:\.isEquations)?.activeConfigurationSuppressed ?? []
        let active = i == e.index
        let icon:String
        let subtitle:String
        if let decal = f.decal {
            icon = f.suppressed ? "eye.slash" : "photo"
            subtitle = (f.suppressed ? "Hidden · " : "")+String(format:"%g × %g mm",decal.width,decal.height)
        } else if f.sensor != nil {
            let status = e.sensorStatus[i]
            icon = status?.alert == true ? "exclamationmark.triangle.fill" : "gauge.with.dots.needle.33percent"
            subtitle = status?.text ?? "Measuring…"
        } else if let pts = f.sketch3D {
            icon = f.suppressed ? "eye.slash" : "point.3.connected.trianglepath.dotted"
            let len = zip(pts,pts.dropFirst()).reduce(Float(0)) { $0+length($1.1-$1.0) }
            subtitle = (f.suppressed ? "Hidden · " : "") + "\(pts.count) points · " + String(format:"%.1f mm",len) + (f.sketch3DRadius.map { String(format:" · R%g",$0) } ?? "") + (f.sketch3DSpline == true ? " · spline" : "")
        } else if let sf = f.surface {
            icon = f.suppressed ? "eye.slash" : "square.on.square.squareshape.controlhandles"
            subtitle = (f.suppressed ? "Hidden · " : "") + (sf.kind == .extrude ? String(format:"%g mm",sf.amount) : sf.kind == .revolve ? String(format:"%g°",sf.amount) : "Loft") + " · tap it, then Thicken"
        } else if let g = f.refGeometry {
            icon = f.suppressed ? "eye.slash" : (g.kind == "Axis" ? "line.diagonal" : g.kind == "Point" ? "smallcircle.filled.circle" : "move.3d")
            subtitle = (f.suppressed ? "Hidden · " : "") + g.detail
        } else if f.isPlane {
            icon = f.suppressed ? "eye.slash" : "square.on.square.dashed"
            let users = e.part.filter { $0.planeRef == f.uid }.count
            let parent = f.planeRef.flatMap { id in e.part.firstIndex { $0.uid == id } }
            subtitle = (f.suppressed ? "Hidden · " : "") + (parent.map { "From "+e.treeName($0) } ?? f.planeName) + String(format:" · %.2f mm",f.planeDistance ?? f.offset) + (users == 0 ? "" : " · used by \(users)")
        } else if f.isSketch {
            icon = f.suppressed ? "eye.slash" : "pencil.and.outline"
            let users = e.dependents(of:i)
            var geometry = f.sketch.map { "\($0.points.count) segments" } ?? f.shape.rawValue
            if let extra = f.contours?.count, extra > 0 { geometry = "\(extra+1) contours" }
            if let definition = f.sketch?.definition, f.sketch?.isOpen != true {
                geometry = definition.prefix + geometry + (definition == .full ? " · fully defined" : "")
            }
            subtitle = (f.suppressed ? "Hidden · " : "") + geometry + (users.isEmpty ? " · not used" : " · used by \(users.count)")
        } else {
            icon = f.suppressed ? "eye.slash" : (f.hole != nil ? "circle.circle" : (f.revolution != nil ? "rotate.3d" : (f.cut ? "minus.square" : "plus.square")))
            let target = layout.name(f.bodyID)
            let shapeName = f.sketch == nil ? f.shape.rawValue : "Lines"
            var detail = f.boolean.map { target+" · "+layout.name($0.tool) } ?? (layout.order.count > 1 ? target+" · "+f.extent : shapeName+" · "+f.planeName+" · "+f.extent)
            if let j = e.sketchIndex(f.profile) { detail = e.treeName(j)+" · "+f.extent }
            subtitle = e.bodyErrors[i] ?? (inactive.contains(i) ? (f.suppressed ? "Suppressed" : configOff.contains(f.uid ?? UUID()) ? "Suppressed in \(e.activeConfigurationName ?? "configuration")" : "Parent suppressed") : detail)
        }
        let dim = f.suppressed || (!f.isReference && inactive.contains(i))
        let row = treeRow(title:e.treeName(i),subtitle:(f.bindings == nil ? "" : "ƒ ")+subtitle,icon:icon,indent:indent,active:active,dim:dim)
        if e.bodyErrors[i] != nil { row.button.tintColor = .systemRed }
        row.button.addAction(UIAction { [weak e] _ in
            guard let e, e.pending == nil else { return }
            e.canvas.sketch = nil
            e.canvas.selected = i
            e.faceStart = nil
            e.bars()
        },for:.touchUpInside)
        var items = [UIMenuElement]()
        if f.decal != nil {
            items = [e.item("Resize decal…") { $0.askDecalSize(i) },
                     e.item("Rotate decal 90°") { e in
                         guard var d = e.part[i].decal else { return }
                         let up = cross(d.normal,d.up); d.up = normalize(up); swap(&d.width,&d.height)
                         var next = e.part; next[i].decal = d; e.commit(next)
                     },
                     e.item(f.suppressed ? "Show" : "Hide") { e in var next = e.part; next[i].suppressed.toggle(); e.commit(next) },
                     e.item("Rename") { $0.renameStep(i) }]
            let remove = e.item("Delete") { e in var next = e.part; next.remove(at:i); e.commit(next) }
            remove.attributes = .destructive
            items.append(remove)
        } else if f.sensor != nil {
            items = [e.item("Edit sensor…") { $0.askSensor(editing:i) },e.item("Rename") { $0.renameStep(i) }]
            let remove = e.item("Delete") { e in var next = e.part; next.remove(at:i); e.commit(next) }
            remove.attributes = .destructive
            items.append(remove)
        } else if let g = f.refGeometry {
            if case .coordinateSystem = g {
                items.append(e.item("Sketch on its XY plane") { e in if let b = e.coordinateSystemBase(i) { e.newSketch(base:b) } })
            }
            items += [e.item("Rename") { $0.renameStep(i) },
                      e.item(f.suppressed ? "Show" : "Hide") { $0.toggleSketchVisibility(i) }]
            let remove = e.item("Delete") { e in var next = e.part; next.remove(at:i); e.commit(next) }
            remove.attributes = .destructive
            items.append(remove)
        } else if f.sketch3D != nil {
            items = (f.helix != nil ? [e.item("Edit helix…") { $0.askHelix(editing:i) }] : []) + [e.item("Filled surface (patch inside it)") { e in
                        guard let pts = e.part[i].sketch3DPath?.points, let tris = FilledSurface.triangles(boundary:pts) else {
                            e.message("Filled surface needs a closed 3D sketch (end on its first point) whose outline can be seen whole from its middle."); return
                        }
                        var step = Feature(); step.uid = UUID(); step.surfaceMesh = tris; step.label = "Surface-Fill"
                        var next = e.part; next.append(step); e.commit(next)
                     },
                     e.item("Ruled surface along it…") { $0.askRuledSurface(i) },
                     e.item("Parting surface (mold)…") { $0.askPartingSurface(i) },
                     e.item("Structural member along it…") { $0.askWeldment(from:i) },
                     UIMenu(title:"Sweep a sketch along it",children:e.part.indices.compactMap { j -> UIMenuElement? in
                        guard e.part[j].isSketch else { return nil }
                        return UIMenu(title:e.treeName(j),children:[e.item("Swept boss") { $0.sweep(j,along:i,cut:false) },e.item("Swept cut") { $0.sweep(j,along:i,cut:true) }])
                     }),
                     e.item("Edit points…") { $0.ask3DSketch(editing:i) },
                     e.item("Dimensions (lengths and angles)…") { $0.ask3DSketchLengths(i) },
                     e.item(f.sketch3DSpline == true ? "Spline handles (tangent directions)…" : "Spline handles (make a spline first)") { e in
                        guard e.part[i].sketch3DSpline == true else { e.message("Spline handles are for a spline: choose Make a spline through the points first."); return }
                        e.ask3DSplineHandles(i)
                     },
                     e.item(e.splineHandleStep == f.uid && f.uid != nil ? "Stop dragging spline handles" : "Drag spline handles in the view") { e in
                        guard e.part[i].sketch3DSpline == true, let id = e.part[i].uid else { e.message("Spline handles are for a spline: choose Make a spline through the points first."); return }
                        e.splineHandleStep = e.splineHandleStep == id ? nil : id
                        e.refreshSplineHandles()
                        if e.splineHandleStep != nil { e.message("Drag the orange dots to set each point's tangent: direction and length (strength). Turn the view to move a handle in another direction.") }
                     },
                     UIMenu(title:"Relations",children:(0..<max(0,(f.sketch3D?.count ?? 1)-1)).prefix(12).map { k in
                        let current = f.sketch3DAlong?[k] ?? ""
                        let lines = max(0,(f.sketch3D?.count ?? 1)-1)
                        let others = (0..<lines).filter { $0 != k }.prefix(11)
                        let parallels = others.map { j in ("Parallel to line \(j+1)","P\(j+1)") }+others.map { j in ("Perpendicular to line \(j+1)","N\(j+1)") }
                        let model:[UIMenuElement] = [e.item("Normal to tapped face") { $0.set3DModelRelation(i,line:k,"F") },
                                                     e.item("In plane of tapped face") { $0.set3DModelRelation(i,line:k,"T") },
                                                     e.item("Parallel to tapped edge") { $0.set3DModelRelation(i,line:k,"E") }]
                        let modelNames:[Character:String] = ["F":"Normal to face","T":"In face plane","E":"Parallel to edge"]
                        let label = current.isEmpty ? "" : Feature.modelDirection(current) != nil ? " · "+(modelNames[current.first!] ?? "") : current.hasPrefix("P") ? " · Parallel to line "+current.dropFirst() : current.hasPrefix("N") ? " · Perpendicular to line "+current.dropFirst() : " · Along "+current
                        return UIMenu(title:"Line \(k+1)"+label,children:([("Along X","X"),("Along Y","Y"),("Along Z","Z")]+parallels+[("No relation","")]).map { title,axis in
                            let item = e.item(title) { $0.set3DRelation(i,line:k,axis) }
                            if axis == current { item.state = .on }
                            return item
                        }+[UIMenu(title:"To the model",children:model)])
                     }),
                     UIMenu(title:"Point relations",children:(0..<(f.sketch3D?.count ?? 0)).prefix(20).map { k in
                        let on = f.sketch3DOnFace?[k] != nil
                        return UIMenu(title:"Point \(k+1)"+(on ? " · On face" : ""),children:[
                            e.item("On tapped face") { $0.set3DOnFace(i,point:k,on:true) },
                            e.item("Free") { $0.set3DOnFace(i,point:k,on:false) }])
                     }),
                     e.item("Sketch fillet (corner arcs)…") { $0.ask3DSketchFillet(i) },
                     UIMenu(title:"3-point arcs",children:(1..<max(1,(f.sketch3D?.count ?? 2)-1)).prefix(20).map { k in
                        let on = f.sketch3DArcs?.contains(k) == true
                        let item = e.item("Arc through point \(k+1)") { e in
                            var next = e.part
                            var arcs = Set(next[i].sketch3DArcs ?? [])
                            if on { arcs.remove(k) } else { arcs.insert(k) }
                            next[i].sketch3DArcs = arcs.isEmpty ? nil : arcs.sorted()
                            if !arcs.isEmpty { next[i].sketch3DSpline = nil; next[i].sketch3DHandles = nil; next[i].sketch3DHandleWeights = nil; next[i].sketch3DRadius = nil }
                            guard next[i].valid, next.supported() != nil else { e.message("An arc needs its three points off one line, and arcs can't share an end point with the next arc's middle."); return }
                            e.commit(next)
                        }
                        if on { item.state = .on }
                        return item
                     }),
                     e.item(f.sketch3DSpline == true ? "Make lines (not a spline)" : "Make a spline through the points") { e in
                        var next = e.part
                        next[i].sketch3DSpline = f.sketch3DSpline == true ? nil : true
                        next[i].sketch3DRadius = nil
                        next[i].sketch3DHandles = nil
                        next[i].sketch3DHandleWeights = nil
                        next[i].sketch3DArcs = nil
                        guard next[i].valid, next.supported() != nil else { e.message("A spline can't pass through these points (they may double back)."); return }
                        e.commit(next)
                     },
                     e.item("Rename") { $0.renameStep(i) },
                     e.item(f.suppressed ? "Show" : "Hide") { $0.toggleSketchVisibility(i) }]
            let remove = e.item("Delete") { e in
                guard e.dependents(of:i).isEmpty else { e.message("A sweep follows this 3D sketch. Delete the sweep first."); return }
                var next = e.part; next.remove(at:i); e.commit(next)
            }
            remove.attributes = .destructive
            items.append(remove)
        } else if f.surfaceMesh != nil {
            let remove = e.item("Delete") { e in var next = e.part; next.remove(at:i); e.commit(next) }
            remove.attributes = .destructive
            items = [e.item("Knit visible surfaces into solid") { $0.knitSurfaces() },
                     e.item(f.suppressed ? "Show" : "Hide") { e in var next = e.part; next[i].suppressed.toggle(); e.commit(next) },
                     e.item("Rename") { $0.renameStep(i) },
                     remove]
        } else if f.surface != nil {
            items = [e.item("Edit surface…") { e in if f.surface?.kind == .loft { e.message("A lofted surface follows its two sketches; edit those.") } else { e.askSurface(editing:i) } },
                     e.item("Knit visible surfaces into solid") { $0.knitSurfaces() },
                     UIMenu(title:"Trim by plane",children:Plane.allCases.map { pl in e.item(pl.rawValue+" plane…") { $0.askTrimSurface(i,plane:pl) } }+(f.surface?.trim == nil && f.surface?.trimSketch == nil && f.surface?.trimSurface == nil ? [] : [e.item("Remove trim") { e in var next = e.part; next[i].surface?.trim = nil; next[i].surface?.trimSketch = nil; next[i].surface?.keepInside = nil; next[i].surface?.trimSurface = nil; next[i].surface?.keepLeft = nil; e.commit(next) }])),
                     UIMenu(title:"Trim by surface",children:e.part.indices.compactMap { j -> UIMenuElement? in
                        guard j != i, let kind = e.part[j].surface?.kind, let uid = e.part[j].uid else { return nil }
                        let sides = kind == .extrude ? [("Keep left side",true),("Keep right side",false)] : [("Keep front side",true),("Keep back side",false)]
                        return UIMenu(title:e.treeName(j),children:sides.map { title,left in
                            e.item(title) { e in
                                var next = e.part; next[i].surface?.trimSurface = uid; next[i].surface?.keepLeft = left
                                guard next.surfaceFaces().contains(where:{ $0.id == i }) else { e.message("That trim removes the whole surface."); return }
                                e.commit(next)
                            }
                        })
                     }),
                     UIMenu(title:"Trim by sketch outline",children:e.part.indices.compactMap { j -> UIMenuElement? in
                        guard e.part[j].isSketch, e.part[j].outline.count >= 3, let uid = e.part[j].uid else { return nil }
                        return UIMenu(title:e.treeName(j),children:[("Keep inside",true),("Keep outside",false)].map { title,inside in
                            e.item(title) { e in
                                var next = e.part; next[i].surface?.trimSketch = uid; next[i].surface?.keepInside = inside
                                guard next.surfaceFaces().contains(where:{ $0.id == i }) else { e.message("That trim removes the whole surface."); return }
                                e.commit(next)
                            }
                        })
                     }),
                     e.item("Rename") { $0.renameStep(i) },
                     e.item(f.suppressed ? "Show" : "Hide") { $0.toggleSketchVisibility(i) }]
            let remove = e.item("Delete") { e in var next = e.part; next.remove(at:i); e.commit(next) }
            remove.attributes = .destructive
            items.append(remove)
        } else if f.isPlane {
            items = [
                e.item("Sketch on plane") { e in if let b = e.planeBase(i) { e.newSketch(base:b) } },
                e.item("Quick profile on plane") { e in if let b = e.planeBase(i) { e.faceStart = b; e.startSketch(e.quickShape) } },
                e.item("Offset plane from this…") { e in if let b = e.planeBase(i) { e.addPlane(from:b,title:e.treeName(i)) } },
                e.item("Plane at angle…") { e in if let b = e.planeBase(i) { e.askAngledPlane(from:b,title:e.treeName(i)) } },
                e.item("Edit offset…") { $0.editPlaneOffset(i) },
                e.item("Rename") { $0.renameStep(i) },
                e.item(f.suppressed ? "Show plane" : "Hide plane") { $0.toggleSketchVisibility(i) }
            ]
            let remove = e.item("Delete") { $0.deletePlane(i) }
            remove.attributes = .destructive
            items.append(remove)
        } else if f.isSketch {
            items = [
                e.item("Edit sketch") { $0.editSketch(i) },
                e.item("Plane normal to centerline path…") { $0.askNormalPlane(i) },
                UIMenu(title:"Convert reference axis to centerline",image:UIImage(systemName:"line.diagonal"),children:e.part.indices.compactMap { j -> UIMenuElement? in
                    guard case .axis? = e.part[j].refGeometry else { return nil }
                    return e.item(e.treeName(j)) { $0.addAxisCenterline(sketch:i,axis:j) }
                }),
                e.item("Edit dimensions on model") { $0.edit(f,i) },
                e.item("Helix from this circle…") { $0.askHelix(fromCircle:i) },
                e.item("Save as library feature…") { $0.askSaveLibraryFeature(sketch:i) },
                e.item("Projected curve onto the model (3D sketch)") { e in
                    let resolved = e.part.supported()?.steps[i] ?? e.part[i]
                    guard let pts = resolved.projectedCurve(onto:e.solidFaces) else {
                        e.message("Part of the sketch misses the model. Move the sketch so all of it lies over faces along its normal."); return
                    }
                    var step = Feature(); step.uid = UUID(); step.sketch3D = pts; step.label = "Projected curve"
                    var next = e.part; next.append(step); e.commit(next)
                },
                UIMenu(title:"Contours",options:.displayInline,children:[e.item("Add contour") { $0.editContour(i,nil) }] +
                    (f.contours ?? []).indices.flatMap { k -> [UIMenuElement] in
                        let remove = e.item("Remove contour \(k+2)") { $0.removeContour(i,k) }
                        remove.attributes = .destructive
                        return [e.item("Edit contour \(k+2)") { $0.editContour(i,k) },remove]
                    }),
                UIMenu(title:"Sketch tools",options:.displayInline,children:
                    [e.item("Linear sketch pattern…") { $0.askLinearSketchPattern(i) },e.item("Circular sketch pattern…") { $0.askCircularSketchPattern(i) }] +
                    (f.sketch?.construction ?? []).indices.map { k in
                        e.item((f.sketch?.construction?.count ?? 0) > 1 ? "Mirror copy across centerline \(k+1)" : "Mirror copy across centerline") { $0.mirrorCopy(i,across:k) }
                    }),
                UIMenu(title:"Create feature",options:.displayInline,children:[
                    e.item("Extruded boss") { $0.feature(from:i,.boss) },
                    e.item("Extruded cut") { $0.feature(from:i,.cut) },
                    e.item("Revolved boss") { $0.feature(from:i,.revolve) },
                    e.item("Revolved cut") { $0.feature(from:i,.revolveCut) },
                    e.item("Rib (along centerlines)") { $0.feature(from:i,.rib) },
                    e.item("Wrap onto cylinder…") { $0.askWrap(from:i) },
                    e.item("Split line (scribe on sketch plane)") { $0.scribe(from:i) },
                    e.item("Split line · projected onto model faces") { $0.scribe(from:i,projected:true) },
                    e.item("Emboss/deboss projected onto model faces…") { $0.askProjectedEmboss(from:i) },
                    UIMenu(title:"Swept boss/cut along a path",children:e.part.indices.compactMap { j -> UIMenuElement? in
                        guard j != i, e.part[j].anySweepPath != nil else { return nil }
                        return UIMenu(title:e.treeName(j),children:[e.item("Swept boss") { $0.sweep(i,along:j,cut:false) },e.item("Swept cut") { $0.sweep(i,along:j,cut:true) }])
                    }),
                    e.item("Sheet metal base flange…") { $0.askSheetMetal(from:i) },
                    e.item("Structural member (weldment)…") { $0.askWeldment(from:i) },
                    e.item("Surface: extrude path…") { $0.askSurface(from:i,.extrude) },
                    e.item("Planar surface (fill this sketch)") { e in
                        guard let tris = e.part[i].planarSurface() else { e.message("Planar surface needs a closed sketch outline."); return }
                        var step = Feature(); step.uid = UUID(); step.surfaceMesh = tris; step.label = "Surface-Planar"
                        e.commit(e.part+[step])
                    },
                    e.item("Surface: revolve path…") { $0.askSurface(from:i,.revolve) },
                    UIMenu(title:"Surface: loft to path",children:e.part.indices.compactMap { j -> UIMenuElement? in
                        guard j != i, e.part[j].isSketch, e.part[j].sketch?.chainedPath != nil else { return nil }
                        return e.item(e.treeName(j)) { $0.loftSurface(from:i,to:j) }
                    })
                ]),
                e.item("Rename") { $0.renameStep(i) },
                e.item("Configure dimension…") { $0.askConfigDimension(i) },
                e.item(f.suppressed ? "Show sketch" : "Hide sketch") { $0.toggleSketchVisibility(i) }
            ]
            let remove = e.item(e.dependents(of:i).isEmpty ? "Delete" : "Delete (features keep a copy)") { $0.deleteSketch(i) }
            remove.attributes = .destructive
            items.append(remove)
        } else {
            items = [
                e.item("Edit feature") { $0.edit(f,i) },
                e.item("Rename") { $0.renameStep(i) },
                e.appearanceMenu(step:i,body:f.bodyID),
                e.item("Zoom to feature") { e in
                    e.canvas.selected = i
                    e.canvas.focusOn(i)
                    e.bars()
                    if e.view.bounds.width < 750 { e.toggleHistory() }
                },
                e.item(f.suppressed ? "Unsuppress" : "Suppress") { e in var part = e.part; part[i].suppressed.toggle(); e.commit(part) }
            ]
            if let j = e.sketchIndex(f.profile) {
                items.insert(e.item("Edit \(e.treeName(j))") { $0.editSketch(j) },at:1)
                items.append(e.item("Detach from sketch") { $0.detachProfile(i) })
            }
            if f.boolean == nil {
                items.append(e.item(f.patternCells.count == 1 ? "Pattern" : "Edit pattern") { e in e.edit(f,i); e.direct?.startPattern() })
                items.append(e.item(f.mirror == nil ? "Mirror" : "Edit mirror") { e in e.edit(f,i); e.direct?.startMirror() })
                if f.profile == nil { items.append(e.item("Duplicate") { $0.edit(f) }) }
            }
            if f.support != nil {
                items.append(e.item("Detach from parent") { editor in
                    var steps = editor.part
                    steps[i].support = nil
                    editor.commit(steps)
                })
            }
            if f.frame != nil && f.support == nil && f.profile == nil {
                items.append(e.item("Edit sketch plane…") { $0.customPlane(index:i) })
            }
            let remove = e.item("Delete") { e in var part = e.part; part.remove(at:i); e.commit(part) }
            remove.attributes = .destructive
            items.append(remove)
        }
        if i > 0 { items.append(e.item("Move earlier") { e in var part = e.part; part.swapAt(i,i-1); e.commit(part) }) }
        if i+1 < e.part.count { items.append(e.item("Move later") { e in var part = e.part; part.swapAt(i,i+1); e.commit(part) }) }
        row.menu.menu = UIMenu(title:e.treeName(i),children:items)
        rows.addArrangedSubview(row.view)
        if active {
            list.layoutIfNeeded()
            list.scrollRectToVisible(row.view.convert(row.view.bounds,to:list),animated:false)
        }
    }
}


extension Editor: UIPencilInteractionDelegate {
    func installWorkspace() {
        view.backgroundColor = UIColor(red:0.925,green:0.943,blue:0.961,alpha:1)
        view.tintColor = UIColor(red:0.055,green:0.39,blue:0.92,alpha:1)
        view.addSubview(canvas)
        navigator.isNavigator = true
        navigator.isOpaque = false
        navigator.backgroundColor = .clear
        navigator.clearColor = MTLClearColorMake(0,0,0,0)
        let box = Feature(width:50,height:50,offset:-25,depth:50).solid(0)
        navigator.display(box,boundaries:box.boundaries(),volume:0)
        navigator.accessibilityLabel = "View cube. Drag to orbit, tap a face to orient."
        navigator.onPick = { [weak self] face,_ in
            guard let self, canvas.sketch == nil else { return }
            if let face { canvas.look(at:face.normal) } else { canvas.orient() }
        }
        canvas.cameraChanged = { [weak self] yaw,pitch in self?.navigator.setAngles(yaw,pitch) }
        navigator.cameraChanged = { [weak self] yaw,pitch in
            guard let self, canvas.sketch == nil else { return }
            canvas.setAngles(yaw,pitch)
        }
        view.addSubview(navigator)
        commandTabs.selectedSegmentIndex = commandTab
        commandTabs.backgroundColor = .white
        commandTabs.layer.shadowColor = UIColor.black.cgColor
        commandTabs.layer.shadowRadius = 6
        commandTabs.layer.shadowOpacity = 0.1
        commandTabs.accessibilityLabel = "Command tabs"
        commandTabs.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            commandTab = commandTabs.selectedSegmentIndex
            bars()
        },for:.valueChanged)
        view.addSubview(commandTabs)
        for bar in [header,controls,actions] {
            bar.distribution = bar == header ? .fill : .fillEqually
            bar.isLayoutMarginsRelativeArrangement = true
            bar.directionalLayoutMargins = .init(top:4,leading:6,bottom:4,trailing:6)
            bar.backgroundColor = .white
            bar.layer.cornerRadius = 17
            bar.layer.cornerCurve = .continuous
            bar.layer.shadowColor = UIColor.black.cgColor
            bar.layer.shadowRadius = 9
            bar.layer.shadowOpacity = 0.11
            bar.layer.shadowOffset = CGSize(width:0,height:3)
            // Bars near the Duo's status column or a rounded corner must not
            // grow their margins from the safe area; that pushed buttons aside.
            bar.insetsLayoutMarginsFromSafeArea = false
            if bar == actions { continue }
            view.addSubview(bar)
        }
        ribbonHost.backgroundColor = .white
        ribbonHost.layer.cornerRadius = 17
        ribbonHost.layer.cornerCurve = .continuous
        ribbonHost.layer.shadowColor = UIColor.black.cgColor
        ribbonHost.layer.shadowRadius = 9
        ribbonHost.layer.shadowOpacity = 0.11
        ribbonHost.layer.shadowOffset = CGSize(width:0,height:3)
        ribbonScroll.layer.cornerRadius = 17
        ribbonScroll.layer.cornerCurve = .continuous
        ribbonScroll.clipsToBounds = true
        ribbonScroll.showsHorizontalScrollIndicator = true
        ribbonScroll.showsVerticalScrollIndicator = false
        ribbonScroll.alwaysBounceHorizontal = false
        ribbonScroll.contentInsetAdjustmentBehavior = .never
        actions.backgroundColor = .clear
        actions.layer.shadowOpacity = 0
        ribbonScroll.addSubview(actions)
        ribbonHost.addSubview(ribbonScroll)
        view.addSubview(ribbonHost)
        // The status strip shares this column. Keep the stack's padding symmetric
        // even when UIKit reports a trailing safe area inside the stack.
        controls.insetsLayoutMarginsFromSafeArea = false
        controls.directionalLayoutMargins = .init(top:3,leading:4,bottom:3,trailing:4)
        controls.axis = .vertical
        titleLabel.font = .systemFont(ofSize:16,weight:.bold)
        titleLabel.textColor = .label
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        for label in [hint,info] {
            label.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium)
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.72
            label.layer.cornerRadius = 12
            label.clipsToBounds = true
            label.isUserInteractionEnabled = false
            view.addSubview(label)
        }
        hint.backgroundColor = UIColor(white:0.1,alpha:0.87)
        hint.textColor = .white
        info.textColor = .secondaryLabel
        panel.isHidden = true
        view.addSubview(panel)
        if #available(iOS 17.5,*) { canvas.addInteraction(UIPencilInteraction(delegate:self)) }
        else {
            let interaction = UIPencilInteraction()
            interaction.delegate = self
            canvas.addInteraction(interaction)
        }
        canvas.quickProfile = { [weak self] in self?.quickShape ?? .rectangle }
        canvas.quickPlane = { [weak self] in self?.plane ?? .top }
        canvas.onLiveSize = { [weak self] f in
            guard let self else { return }
            hint.text = [Profile.circle,.hexagon].contains(f.shape) ? String(format:"Ø %.2f mm",f.width) : String(format:"%.2f × %.2f mm",f.width,f.height)
        }
    }

    func layoutWorkspace() {
        let safe = view.safeAreaLayoutGuide.layoutFrame
        let dock = safe.width > 740
        // Wide screens keep the design tree pinned on the left unless a tool
        // needs the whole view.
        if dock {
            let busy = direct != nil || section != nil || inspecting || rulerTool != nil || inspector != nil || canvas.sketch != nil
            let show = treePinned && !busy
            if panel.isHidden == show {
                panel.isHidden = !show
                if show { panel.show(self) }
            }
        }
        let wide = !panel.isHidden && dock
        let compact = safe.height < 440
        let sidebar: CGFloat = min(305,safe.width-22)
        if panel.dock == nil {
            panel.dock = treeDock
            treeDock.attach(panel:panel,handle:panel.handle)
            treeDock.bounds = { [weak self] in self?.view.safeAreaLayoutGuide.layoutFrame ?? .zero }
            treeDock.changed = { [weak self] in self?.view.setNeedsLayout() }
        }
        treeDock.enabled = dock
        // A floating tree leaves the model the whole width; a docked one
        // takes its column on the left or right.
        let room = wide ? treeDock.insets(width:sidebar) : (lead:CGFloat(0),trail:CGFloat(0))
        let lead = room.lead
        let available = safe.width - lead - room.trail
        let x = safe.minX+lead+10, y = safe.minY+6
        let right = safe.maxX-10-room.trail
        canvas.frame = view.bounds
        let trailingInset = view.bounds.maxX-safe.maxX
        let hasStatusColumn = !compact && panel.isHidden && trailingInset >= 76
        header.isHidden = direct != nil || section != nil || inspecting
        info.isHidden = header.isHidden
        commandTabs.isHidden = true
        if let rulerTool {
            for v in [actions,controls,hint,navigator] as [UIView] { v.isHidden = true }
            canvas.workingBounds = safe.insetBy(dx:12,dy:76)
            rulerTool.layout(safe)
            return
        }
        if let inspector {
            for v in [actions,controls,hint,navigator] as [UIView] { v.isHidden = true }
            canvas.workingBounds = CGRect(x:safe.minX+12,y:safe.minY+62,width:safe.width-24,height:max(80,safe.height-204))
            inspector.layout(safe)
            return
        }
        if let section {
            for v in [actions,controls,hint,navigator] as [UIView] { v.isHidden = true }
            var area = safe.insetBy(dx:12,dy:76)
            if hasStatusColumn { area.size.width += trailingInset }
            canvas.workingBounds = area
            section.layout(safe)
            return
        }
        if let direct {
            for v in [actions,controls,hint,navigator] as [UIView] { v.isHidden = true }
            var modelArea = safe
            if hasStatusColumn { modelArea.size.width += trailingInset }
            canvas.workingBounds = modelArea.insetBy(dx:12,dy:60)
            direct.layout(safe)
            return
        }
        header.frame = CGRect(x:x,y:y,width:min(available-20,356),height:50)
        let n = CGFloat(max(actions.arrangedSubviews.count,1))
        // With command tabs, iPad shows a ribbon across the top like the
        // SolidWorks CommandManager; iPhone keeps it at the bottom.
        let ribbon = showsCommandTabs && !compact
        let column = !compact && !ribbon
        actions.axis = column ? .vertical : .horizontal
        // Beside the header when it fits; otherwise (unfolded iPhone Duo
        // with the tree docked, narrow iPad windows) on its own row below
        // the header, so buttons never squash.
        // Buttons are 66 pt wide when there's room and narrow to 54 pt
        // before the ribbon drops to its own row; below that it scrolls.
        let needed = n*66+12, tight = n*54+12
        // The status bar can sit in the top-right corner (iPhone Duo), so
        // keep a margin there. Only a row too narrow for four buttons hides
        // the ribbon (until the tree closes).
        let besideRoom = right-(header.frame.maxX+10)
        let stacked = ribbon && besideRoom < tight+24
        let crowded = stacked && !panel.isHidden && right-x < 4*54+12
        if ribbon && !stacked {
            let start = header.frame.maxX+10
            actions.frame = CGRect(x:start,y:y,width:min(needed,besideRoom-24),height:54)
        } else if stacked {
            actions.frame = CGRect(x:x,y:y+56,width:min(needed,right-x),height:54)
        } else if column {
            let h = min(n*56+8,safe.height-155)
            actions.frame = CGRect(x:x,y:safe.midY-h/2,width:74,height:h)
        } else {
            let width = min(n*64+12,available-22)
            actions.frame = CGRect(x:safe.minX+lead+(available-width)/2,y:safe.maxY-57,width:width,height:54)
        }
        controls.axis = compact ? .horizontal : .vertical
        navigator.isHidden = compact || (!dock && !panel.isHidden) || canvas.sketch != nil
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-MeshWorksLAYOUT") {
            print("MeshWorks: layout · bounds \(view.bounds) safe \(safe) right \(right) header \(header.frame) actions \(actions.frame) stacked \(stacked) crowded \(crowded) tree \(!panel.isHidden) compact \(compact)")
        }
        #endif
        let drop:CGFloat = stacked ? 92 : 0
        navigator.frame = CGRect(x:right-75,y:y+75+drop,width:82,height:82)
        if compact {
            controls.frame = CGRect(x:right-152,y:y,width:152,height:50)
        } else {
            let centerX = hasStatusColumn ? view.bounds.maxX-48 : right-27
            let top = hasStatusColumn ? safe.minY+120+drop : y+(navigator.isHidden ? 86 : 165)+drop
            controls.frame = CGRect(x:centerX-27,y:top,width:54,height:144)
        }
        if compact && header.frame.maxX+8 > controls.frame.minX { header.frame.size.width = max(220,available-202) }
        let footer = safe.maxY-(compact ? 92 : 41)
        let w = min(available-24,335)
        hint.frame = CGRect(x:safe.minX+lead+(available-w)/2,y:footer,width:w,height:32)
        info.frame = CGRect(x:safe.minX+lead+(available-w)/2,y:y+54,width:w,height:21)
        if !dock && !compact {
            let h = min(safe.height*0.48,430)
            panel.frame = CGRect(x:x,y:safe.maxY-h,width:available-20,height:h)
        } else if dock {
            if !treeDock.dragging { panel.frame = treeDock.frame(in:safe,width:sidebar,height:560) }
        } else {
            panel.frame = CGRect(x:safe.minX+7,y:y,width:sidebar,height:safe.height-12)
        }
        if !dock && !panel.isHidden {
            if !compact && !ribbon {
                let h = min(n*48+8,panel.frame.minY-y-96)
                actions.frame = CGRect(x:x,y:y+79,width:74,height:max(0,h))
            }
            hint.isHidden = true
        } else { hint.isHidden = false }
        controls.isHidden = !panel.isHidden && !dock
        actions.isHidden = (!ribbon && !panel.isHidden && !dock && !compact && actions.frame.height < n*43) || crowded
        if showsCommandTabs && !actions.isHidden {
            commandTabs.isHidden = false
            let w = min(actions.frame.width,330)
            if ribbon {
                commandTabs.frame = CGRect(x:actions.frame.minX,y:actions.frame.maxY+6,width:w,height:30)
                info.frame.origin.y = max(info.frame.minY,commandTabs.frame.maxY+6)
            } else {
                commandTabs.frame = CGRect(x:actions.frame.midX-w/2,y:actions.frame.minY-36,width:w,height:30)
                hint.frame.origin.y = min(hint.frame.minY,commandTabs.frame.minY-38)
            }
        }
        let leftEdge = column && !actions.isHidden ? actions.frame.maxX+4 : x
        let rightEdge = column && !controls.isHidden ? controls.frame.minX-4 : right
        let low = y+(ribbon && !actions.isHidden ? (stacked ? 184 : 128) : 75)
        if crowded { navigator.frame.origin.y -= 92; controls.frame.origin.y -= hasStatusColumn ? 0 : 92 }
        let high = !panel.isHidden && !dock && !compact ? panel.frame.minY : footer
        canvas.workingBounds = CGRect(x:leftEdge,y:low,width:max(130,rightEdge-leftEdge),height:max(120,high-low))
        canvas.gridPlane = plane
    }
    /// `layoutWorkspace` places `actions` in view coordinates; move that
    /// rectangle onto the scrolling card and give the buttons their natural
    /// size inside it, so a ribbon that doesn't fit scrolls.
    func syncRibbon() {
        guard actions.superview === ribbonScroll else { return }
        if actions.isHidden || actions.arrangedSubviews.isEmpty { ribbonHost.isHidden = true; return }
        let target = actions.frame
        ribbonHost.isHidden = false
        ribbonHost.frame = target
        ribbonScroll.frame = ribbonHost.bounds
        let n = CGFloat(actions.arrangedSubviews.count)
        var content = target.size
        if actions.axis == .horizontal { content.width = max(target.width,n*54+12) }
        else { content.height = max(target.height,n*50+8) }
        actions.frame = CGRect(origin:.zero,size:content)
        ribbonScroll.contentSize = content
        let fits = content == target.size
        ribbonScroll.isScrollEnabled = !fits
        if fits { ribbonScroll.contentOffset = .zero }
        commandTabs.superview?.bringSubviewToFront(commandTabs)
    }
    func toggleHistory() {
        if view.safeAreaLayoutGuide.layoutFrame.width > 740 { treePinned = panel.isHidden }
        panel.isHidden.toggle()
        if !panel.isHidden { panel.show(self) }
        view.setNeedsLayout()
        bars()
    }
    func renameStep(_ i:Int) {
        let a = UIAlertController(title:"Rename feature",message:nil,preferredStyle:.alert)
        a.addTextField { $0.text = self.part[i].name }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Save",style:.default) { [weak a] _ in
            let text = a?.textFields?.first?.text?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            var next = self.part
            next[i].label = text.isEmpty ? nil : text
            self.commit(next)
        })
        present(a,animated:true)
    }
    func pencilInteractionDidTap(_ interaction:UIPencilInteraction) { switchPencil() }
    @available(iOS 17.5,*)
    func pencilInteraction(_ interaction:UIPencilInteraction,didReceiveTap tap:UIPencilInteraction.Tap) { switchPencil() }
    @available(iOS 17.5,*)
    func pencilInteraction(_ interaction:UIPencilInteraction,didReceiveSqueeze squeeze:UIPencilInteraction.Squeeze) {
        guard !inspecting,section == nil, squeeze.phase == .ended, canvas.isUserInteractionEnabled else { return }
        if pending != nil { acceptQuick() }
        else if canvas.sketch != nil { flipQuick() }
        else { startSketch(quickShape) }
    }
    private func switchPencil() {
        guard !inspecting,section == nil, canvas.isUserInteractionEnabled else { return }
        if pending != nil { flipQuick(); return }
        quickShape = quickShape == .circle ? .rectangle : .circle
        if pending == nil { canvas.sketch?.shape = quickShape }
        bars()
        if canvas.sketch == nil { hint.text = "Pencil · \(quickShape.rawValue)" }
    }
}

extension Editor {
    func startSketch(_ shape:Profile) {
        quickShape = shape
        let base = faceStart
        let previous = canvas.sketch
        canvas.selected = nil
        var feature = base ?? previous ?? Feature(plane:plane)
        feature.shape = shape
        plane = feature.plane
        faceStart = nil
        pending = nil
        canvas.guides = []
        canvas.sketch = feature
        panel.isHidden = true
        canvas.fit()
        bars()
    }
    func stage(_ f:Feature) {
        guard f.valid else { message("That sketch is outside the supported dimensions."); return }
        plane = f.plane
        quickShape = f.shape
        beginDirect(f,nil)
    }
    func acceptQuick() { direct?.apply() }
    func flipQuick() {
        if let direct {
            direct.flip()
        } else if var f = canvas.sketch {
            f.cut.toggle()
            f.depth = -f.depth
            canvas.sketch = f
            bars()
        }
    }
    func cancelQuick() {
        if let direct { direct.cancel(); return }
        pending = nil
        faceStart = nil
        canvas.sketch = nil
        canvas.clearHandle()
        canvas.guides = []
        bars()
    }
}

#if DEBUG
extension Editor {
    // Capture only this app's own rendering and controls for layout review.
    func inspectWorkspace() {
        func capture(_ name:String,_ next:@escaping()->Void) {
            view.setNeedsLayout()
            view.layoutIfNeeded()
            var cube:UIImage?
            if !navigator.isHidden {
                navigator.framebufferOnly = false
                navigator.capture = { image in cube = image }
                navigator.draw()
            }
            canvas.framebufferOnly = false
            canvas.capture = { [weak self] image in
                guard let self else { return }
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let result = UIGraphicsImageRenderer(bounds:view.bounds,format:format).image { context in
                    self.view.backgroundColor?.setFill()
                    context.fill(self.view.bounds)
                    image.draw(in:self.canvas.frame)
                    cube?.draw(in:self.navigator.frame)
                    for v in self.canvas.subviews where !v.isHidden && v is UIButton {
                        context.cgContext.saveGState()
                        context.cgContext.translateBy(x:v.frame.minX,y:v.frame.minY)
                        v.layer.render(in:context.cgContext)
                        context.cgContext.restoreGState()
                    }
                    for v in self.view.subviews where !v.isHidden && v !== self.canvas && v !== self.navigator {
                        context.cgContext.saveGState()
                        context.cgContext.translateBy(x:v.frame.minX,y:v.frame.minY)
                        v.layer.render(in:context.cgContext)
                        context.cgContext.restoreGState()
                    }
                }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(name+".png")
                do { try result.pngData()?.write(to:url); print("MeshWorks: workspace layout",name,view.bounds) }
                catch { print(error) }
                navigator.framebufferOnly = true
                canvas.framebufferOnly = true
                if name == "workspace" {
                    let centers = controls.arrangedSubviews.map { $0.center.x-self.controls.bounds.midX }
                    print("MeshWorks: toolbar",controls.frame,"horizontal offsets",centers,"cube",navigator.frame)
                }
                next()
            }
            canvas.setNeedsDisplay()
        }
        if ProcessInfo.processInfo.arguments.contains("-InspectCheck"),!canvas.faces.isEmpty {
            inspectMass()
            inspector?.onReady = { [self] report in
                inspector?.assign(SolidMaterial.samples[0])
                let ok = abs(report.volume-Double(canvas.volume)) < max(0.01,report.volume*0.00001)
                print("MeshWorks: mass volume",report.volume,ok ? "passed" : "failed")
                capture("properties") { [self] in
                    inspector?.close(false)
                    measurePart()
                    rulerTool?.onReady = { [self] in
                        print("MeshWorks: ruler selection",rulerTool?.checkEdge() == true ? "passed" : "failed")
                        capture("measure") { [self] in
                            rulerTool?.close()
                            ModelEdit.checkRails(from:self,capture:capture)
                        }
                    }
                }
            }
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-RailCheck") {
            ModelEdit.checkRails(from:self,capture:capture)
            return
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {
            capture("workspace") {
                self.toggleHistory()
                if !self.part.isEmpty { self.canvas.selected = 0; self.bars() }
                capture("history") {
                    self.toggleHistory()
                    self.canvas.selected = nil
                    guard let i = self.part.firstIndex(where:{ !$0.advanced }) else { return }
                    self.edit(self.part[i],i)
                    self.direct?.onPreview = {
                        capture("draft") { self.cancelQuick() }
                    }
                }
            }
        }
    }
}
#endif
