import MetalKit
import UniformTypeIdentifiers

final class AssemblyEditor: UIViewController, UIDocumentPickerDelegate {
    private let canvas = try! Viewport(gpu:MTLCreateSystemDefaultDevice()!)
    private let hint = UILabel(), status = UILabel()
    private let tools = UIStackView(), bottom = UIStackView()
    private var model: Assembly
    private let url: URL?
    private var undo = [Assembly](), redo = [Assembly]()
    private let worker = DispatchQueue(label:"MeshWorks.assembly",qos:.userInitiated)
    private var selection: Int?
    private var mating = false
    private struct Pick {
        let index: Int
        let plane: Datum
        let cylinder: Datum?
    }
    private var first: Pick?
    private var busy = false
    private var exploded = false
    private var collisions = [Interference]()
    private var checking = false
    private var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at:.documentsDirectory,includingPropertiesForKeys:nil)) ?? [])
            .filter { $0.pathExtension == "meshworks" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// The part's units while this assembly is open; restored on close.
    private let outerUnits = DocumentUnits.current
    init(_ model:Assembly,url:URL?) {
        self.model = model
        self.url = url
        if let url { DocumentUnits.current = DocumentUnits.load(for:url) }
        super.init(nibName:nil,bundle:nil)
    }
    override func viewWillDisappear(_ animated:Bool) {
        super.viewWillDisappear(animated)
        if isMovingFromParent || navigationController?.isBeingDismissed == true || isBeingDismissed { DocumentUnits.current = outerUnits }
    }
    /// Lengths typed in the document unit ("" = 0 when `empty` is set; a
    /// unit symbol such as "10 mm" overrides it), in millimetres.
    private func typedLength(_ text:String?,empty:Float? = nil) -> Float? {
        let t = (text ?? "").trimmingCharacters(in:.whitespaces)
        if t.isEmpty { return empty }
        return DocumentUnits.current.parseLength(t).map { Float($0) }
    }
    private var sym: String { DocumentUnits.current.length.symbol }
    private func shown(_ mm:Float) -> String { String(format:"%g",(DocumentUnits.current.toDisplay(mm:Double(mm))*1000).rounded()/1000) }
    required init?(coder:NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .light
        view.backgroundColor = .systemBackground
        title = url?.deletingPathExtension().lastPathComponent ?? "Assembly"
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem:.done,primaryAction:UIAction { [weak self] _ in self?.dismiss(animated:true) })
        canvas.componentColors = true
        canvas.onPick = { [weak self] face,point in self?.picked(face,point) }
        let stack = UIStackView(arrangedSubviews:[tools,canvas,status,hint,bottom])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:safe.leadingAnchor),stack.trailingAnchor.constraint(equalTo:safe.trailingAnchor),stack.topAnchor.constraint(equalTo:safe.topAnchor),stack.bottomAnchor.constraint(equalTo:safe.bottomAnchor)])
        for row in [tools,bottom] {
            row.distribution = .fillEqually
            row.heightAnchor.constraint(equalToConstant:52).isActive = true
        }
        for label in [hint,status] {
            label.font = .systemFont(ofSize:13,weight:.medium)
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.heightAnchor.constraint(equalToConstant:25).isActive = true
            label.backgroundColor = .secondarySystemBackground
        }
        hint.textColor = .secondaryLabel
        refresh(fit:true)
    }
    private func alert(_ text:String) {
        let a = UIAlertController(title:"Assembly",message:text,preferredStyle:.alert)
        a.addAction(UIAlertAction(title:"OK",style:.default))
        present(a,animated:true)
    }
    private func apply(_ next:Assembly,select:Int? = nil,fit:Bool = false,record:Bool = true) {
        guard !busy else { return }
        guard next.valid else { alert("This edit would produce an invalid component or circular mate."); return }
        do {
            if let url { try JSONEncoder().encode(next).write(to:url,options:.atomic) }
        } catch { alert(error.localizedDescription); return }
        if record { undo.append(model); redo.removeAll() }
        model = next
        selection = select
        refresh(fit:fit)
    }
    private func refresh(fit:Bool) {
        busy = true
        first = nil
        mating = false
        canvas.isUserInteractionEnabled = false
        tools.isUserInteractionEnabled = false
        bottom.isUserInteractionEnabled = false
        navigationItem.rightBarButtonItems = []
        status.text = checking ? "Checking visible components…" : "Rebuilding assembly…"
        hint.text = nil
        let snapshot = model
        let separate = exploded
        let inspect = checking
        worker.async { [weak self] in
            let built = snapshot.rebuild()
            let faces = separate ? Assembly.exploded(built) : built
            let overlaps = inspect ? Assembly.interferences(in:built) : []
            let edges = faces.boundaries()
            let normals = SurfaceNormals(faces)
            let volume = faces.volume
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                self.collisions = overlaps
                self.canvas.warningIDs = Set(overlaps.flatMap { [$0.first,$0.second] })
                self.canvas.display(faces,boundaries:edges,volume:volume,shading:normals)
                if fit { self.canvas.fit() }
                self.canvas.isUserInteractionEnabled = true
                self.tools.isUserInteractionEnabled = true
                self.bottom.isUserInteractionEnabled = true
                self.bars()
                #if DEBUG
                self.onRendered?()
                #endif
            }
        }
    }
    private func action(_ name:String,_ body:@escaping(AssemblyEditor)->Void) -> UIAction {
        UIAction(title:name) { [weak self] _ in if let self { body(self) } }
    }
    private func button(_ row:UIStackView,_ label:String,_ image:String,_ items:[UIMenuElement] = [],body:((AssemblyEditor)->Void)? = nil) {
        var config = UIButton.Configuration.plain()
        config.title = label
        config.image = UIImage(systemName:image)
        config.imagePlacement = .top
        config.imagePadding = 2
        config.contentInsets = .zero
        config.titleTextAttributesTransformer = .init { attrs in
            var next = attrs
            next.font = .systemFont(ofSize:12,weight:.medium)
            return next
        }
        let b = UIButton(configuration:config)
        if let body { b.addAction(action(label,body),for:.touchUpInside) }
        if !items.isEmpty { b.menu = UIMenu(children:items); b.showsMenuAsPrimaryAction = true }
        b.isEnabled = body != nil || !items.isEmpty
        row.addArrangedSubview(b)
    }
    private func bars() {
        canvas.selected = selection
        for row in [tools,bottom] { row.arrangedSubviews.forEach { $0.removeFromSuperview() } }
        let back = UIBarButtonItem(image:UIImage(systemName:"arrow.uturn.backward"),primaryAction:action("Undo") { e in
            guard let previous = e.undo.popLast() else { return }
            e.redo.append(e.model)
            e.apply(previous,fit:true,record:false)
        })
        let forward = UIBarButtonItem(image:UIImage(systemName:"arrow.uturn.forward"),primaryAction:action("Redo") { e in
            guard let next = e.redo.popLast() else { return }
            e.undo.append(e.model)
            e.apply(next,fit:true,record:false)
        })
        back.isEnabled = !undo.isEmpty && !mating && !exploded && !checking
        forward.isEnabled = !redo.isEmpty && !mating && !exploded && !checking
        navigationItem.rightBarButtonItems = [forward,back]
        button(tools,"View","cube",[
            action("Isometric") { $0.canvas.orient() },
            action("Top") { $0.canvas.orient(.top) },
            action("Front") { $0.canvas.orient(.front) },
            action("Right") { $0.canvas.orient(.right) },
            action(canvas.wire ? "Shaded" : "Wireframe") { $0.canvas.wire.toggle(); $0.bars() }
        ])
        button(tools,"Fit","arrow.up.left.and.arrow.down.right") { $0.canvas.fit() }
        if exploded || checking {
            if exploded {
                status.text = "Exploded view"
                hint.text = "Component positions and mates are unchanged"
            } else {
                status.text = collisions.isEmpty ? "No interference detected" : "\(collisions.count) overlapping pairs"
                hint.text = "Visible parts only  ·  Approximate volumes above 0.001 mm³"
                let reports = collisions.map { pair in
                    action("\(pair.first+1) + \(pair.second+1)   ·   "+DocumentUnits.current.volume(Double(pair.volume))) { e in
                        let a = e.model.parts[pair.first], b = e.model.parts[pair.second]
                        e.canvas.warningIDs = [pair.first,pair.second]
                        e.canvas.selected = nil
                        e.status.text = "\(a.name) + \(b.name)"
                        e.hint.text = "Overlap "+DocumentUnits.current.volume(Double(pair.volume))
                    }
                }
                button(bottom,"Pairs","list.bullet",reports)
            }
            button(bottom,exploded ? "Collapse" : "Done","checkmark") { e in
                e.exploded = false
                e.checking = false
                e.selection = nil
                e.refresh(fit:true)
            }
            return
        }
        if mating {
            status.text = first == nil ? "Select the face to move" : "Select a target face on another component"
            hint.text = "Use two cylindrical walls for a concentric mate"
            button(bottom,"Cancel mate","xmark") { e in e.mating = false; e.first = nil; e.bars() }
            return
        }
        let components = model.parts.enumerated().map { i,part in
            action("\(i+1)  \(part.name)" + (part.hidden ? " (hidden)" : part.fixed ? " (fixed)" : "")) { e in
                e.selection = i
                e.bars()
            }
        }
        button(tools,"Parts","list.bullet",components)
        if model.parts.filter({ !$0.hidden }).count > 1 {
            button(tools,"Inspect","viewfinder",[
                action("Check interference") { e in e.checking = true; e.selection = nil; e.refresh(fit:false) },
                action("Exploded view") { e in e.exploded = true; e.selection = nil; e.refresh(fit:true) }
            ])
        }
        button(tools,"Export","square.and.arrow.up",[
            action("Drawing · PDF / DXF") { e in e.openDrawing(e.title ?? "Assembly",faces:e.canvas.faces,bom:e.model.bomItems()) },
            action("Assembly file") { $0.export("mwassembly") },
            action("Bill of materials (CSV)") { $0.export("csv") },
            action("Visible components (STL)") { $0.export("stl") },
            action("Visible components (3MF)") { $0.export("3mf") }
        ])
        let local = files.map { file in action(file.deletingPathExtension().lastPathComponent) { $0.insert(file) } }
        button(bottom,"Insert","plus.square",local+[action("Browse Files…") { e in
            let picker = UIDocumentPickerViewController(forOpeningContentTypes:[UTType(filenameExtension:"meshworks") ?? .data],asCopy:true)
            picker.delegate = e
            e.present(picker,animated:true)
        }])
        if model.parts.count > 1 {
            button(bottom,"Mate","link") { e in e.mating = true; e.first = nil; e.selection = nil; e.bars() }
        }
        guard let i = selection else {
            status.text = "\(model.parts.count) components  ·  \(model.parts.reduce(0){ $0+$1.mates.count }) mates"
            hint.text = model.parts.isEmpty ? "Insert a part to begin" : "Tap a component to move or edit it"
            return
        }
        let part = model.parts[i]
        status.text = "\(i+1)  \(part.name)  ·  " + (part.fixed ? "Fixed" : part.mates.isEmpty ? "Free" : part.mates.map { $0.kind.rawValue }.joined(separator:" + "))
        if let pose = model.poses()?[i] {
            let p = pose.translation
            let u = DocumentUnits.current
            hint.text = "X "+u.length(Double(p.x),symbol:false)+"   Y "+u.length(Double(p.y),symbol:false)+"   Z "+u.length(Double(p.z))
        }
        if !part.fixed { button(bottom,"Move","move.3d") { $0.move(i) } }
        var options = [
            action(part.hidden ? "Show" : "Hide") { e in
                var next = e.model; next.parts[i].hidden.toggle(); e.apply(next,select:i)
            },
            action("Duplicate") { $0.add(part.name,features:part.features) },
            action("Linear component pattern") { $0.linearPattern(i) },
            UIMenu(title:"Circular component pattern",children:Plane.allCases.map { axis in
                UIMenu(title:axis.rawValue+" axis",children:[
                    action("Rotate copies") { $0.circularPattern(i,axis:axis,rotate:true) },
                    action("Keep orientation") { $0.circularPattern(i,axis:axis,rotate:false) }
                ])
            })
        ]
        if part.parent == nil && !part.fixed {
            options.append(UIMenu(title:"Motion study: spin 360°",image:UIImage(systemName:"play.circle"),children:Plane.allCases.map { axis in
                action("About "+(axis == .top ? "Z" : axis == .front ? "Y" : "X")) { $0.playMotion(i,axis:axis) }
            }))
            // Gear mate: spin with another component about each part's first
            // reference axis (or its own Z axis).
            func spinAxis(_ c:Component) -> Datum { c.referenceDatums.first(where:\.axis)?.datum ?? Datum(point:.zero,normal:V(0,0,1)) }
            var gearTargets = [UIMenuElement]()
            for (j,other) in model.parts.enumerated() where j != i && other.gear?.driver != part.id {
                gearTargets.append(action(other.name) { e in
                    let a = UIAlertController(title:"Gear mate",message:"Ratio: how many turns \(part.name) makes, in the opposite direction, per turn of \(other.name). Each part spins about its first reference axis, or its own Z axis.",preferredStyle:.alert)
                    a.addTextField { $0.text = "1"; $0.keyboardType = .numbersAndPunctuation }
                    a.addAction(UIAlertAction(title:"Mate",style:.default) { [weak a] _ in
                        let ratio = Float((a?.textFields?.first?.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan
                        var next = e.model
                        guard next.gear(i,to:j,axis:spinAxis(part),driverAxis:spinAxis(other),ratio:ratio) else {
                            e.alert("Enter a ratio from 0.01 to 100 (negative turns the same way)."); return
                        }
                        e.apply(next,select:i)
                    })
                    a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
                    e.present(a,animated:true)
                })
            }
            if part.gear != nil {
                options.append(action("Remove gear mate") { e in var next = e.model; next.parts[i].gear = nil; e.apply(next,select:i) })
            } else if !gearTargets.isEmpty {
                options.append(UIMenu(title:"Gear mate to",image:UIImage(systemName:"gearshape.2"),children:gearTargets))
            }
            if let cam = part.cam {
                let detail = [cam.faces.map { "on "+$0 },cam.offset.map { "offset "+shown($0)+" "+sym }].compactMap { $0 }.joined(separator:" · ")
                options.append(action("Remove cam mate"+(detail.isEmpty ? "" : " ("+detail+")")) { e in var next = e.model; next.parts[i].cam = nil; e.apply(next,select:i) })
            } else if part.gear == nil {
                let camTargets:[UIMenuElement] = model.parts.enumerated().compactMap { j,other -> UIMenuElement? in
                    guard j != i, other.cam?.driver != part.id else { return nil }
                    let dirs:[(String,V)] = [("+X",V(1,0,0)),("−X",V(-1,0,0)),("+Y",V(0,1,0)),("−Y",V(0,-1,0)),("+Z",V(0,0,1)),("−Z",V(0,0,-1))]
                    func make(_ e:AssemblyEditor,_ dir:V,_ roller:Float?,_ feature:Int?,_ offset:Float) {
                        var next = e.model
                        guard next.cam(i,to:j,axis:spinAxis(other),direction:dir,roller:roller,feature:feature,offset:offset) else {
                            e.alert("The follower must slide across the cam's spin axis (choose a direction perpendicular to it), a roller needs a radius from 0 to 1000 mm, and an offset needs a roller."); return
                        }
                        e.apply(next,select:i)
                    }
                    // Flat and roller followers riding on the whole part, or on
                    // the faces of one feature (SolidWorks: the picked cam faces).
                    func followers(_ feature:Int?) -> [UIMenuElement] {
                        [UIMenu(title:"Flat-faced follower",children:dirs.map { name,dir in action("Slides "+name) { e in make(e,dir,nil,feature,0) } }),
                         UIMenu(title:"Roller follower",children:dirs.map { name,dir in action("Slides "+name+"…") { e in
                            let a = UIAlertController(title:"Roller follower",message:"Roller radius (\(e.sym)). Offset (\(e.sym)) moves the roller's line to the side of the cam's axis; 0 runs it through the axis.",preferredStyle:.alert)
                            a.addTextField { $0.text = e.shown(5); $0.keyboardType = .numbersAndPunctuation; $0.placeholder = "Radius" }
                            a.addTextField { $0.text = "0"; $0.keyboardType = .numbersAndPunctuation; $0.placeholder = "Offset" }
                            a.addAction(UIAlertAction(title:"Mate",style:.default) { [weak a] _ in
                                let fields = a?.textFields ?? []
                                let offset = fields.count > 1 ? (e.typedLength(fields[1].text,empty:0) ?? .nan) : 0
                                make(e,dir,e.typedLength(fields.first?.text) ?? .nan,feature,offset)
                            })
                            a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
                            e.present(a,animated:true)
                        } })]
                    }
                    let lobes:[UIMenuElement] = other.features.indices.compactMap { k in
                        let f = other.features[k]
                        guard !f.isSketch, !f.isPlane, !f.suppressed, !f.cut else { return nil }
                        return UIMenu(title:f.label ?? "Feature \(k+1)",children:followers(k))
                    }
                    return UIMenu(title:other.name,children:followers(nil)+(lobes.count > 1 ? [UIMenu(title:"Ride on one feature's faces",image:UIImage(systemName:"hand.point.up.left"),children:lobes)] : []))
                }
                if !camTargets.isEmpty { options.append(UIMenu(title:"Cam mate to",image:UIImage(systemName:"circle.dashed.inset.filled"),children:camTargets)) }
            }
        }
        let refs = part.referenceDatums
        if !part.fixed && !refs.isEmpty {
            // Mate one of this component's reference axes/planes to another's.
            var targets = [UIMenuElement]()
            for (j,other) in model.parts.enumerated() where j != i {
                let theirs = other.referenceDatums
                guard !theirs.isEmpty else { continue }
                targets.append(UIMenu(title:other.name,children:refs.flatMap { mine in
                    theirs.filter { $0.axis == mine.axis }.flatMap { target -> [UIMenuElement] in
                        let label = mine.name+" → "+target.name
                        let kinds:[Mate.Kind] = mine.axis ? [.concentric] : [.coincident,.parallel]
                        return kinds.map { kind in
                            action(label+" · "+kind.rawValue) { e in
                                var next = e.model
                                guard next.constrain(i,to:j,by:Mate(kind:kind,moving:mine.datum,target:target.datum)) else {
                                    e.alert("This mate conflicts with an existing constraint, changes the parent or creates a cycle."); return
                                }
                                e.apply(next,select:i,fit:true)
                            }
                        }
                    }
                }))
            }
            if !targets.isEmpty { options.append(UIMenu(title:"Mate reference geometry",image:UIImage(systemName:"scope"),children:targets)) }
        }
        if part.parent == nil {
            options.append(action(part.fixed ? "Float" : "Fix") { e in
                var next = e.model; next.parts[i].fixed.toggle(); e.apply(next,select:i)
            })
        } else {
            for (j,mate) in part.mates.enumerated() {
                options.append(action("Remove \(mate.kind.rawValue.lowercased()) mate \(j+1)") { e in
                    var next = e.model
                    if part.mates.count == 1 { next.release(i) } else { next.parts[i].mates.remove(at:j) }
                    e.apply(next,select:i)
                })
            }
        }
        options.append(action("Remove component") { e in var next = e.model; next.remove(i); e.apply(next) })
        button(bottom,"More","ellipsis.circle",options)
    }
    private func add(_ name:String,features:[Feature]) {
        guard features.contains(where:{ !$0.suppressed && !$0.cut }) else { alert("Insert a part containing a solid."); return }
        var next = model
        var part = Component(name:name,features:features,fixed:next.parts.isEmpty)
        if !canvas.faces.isEmpty {
            let bounds = canvas.faces.bounds
            part.placement.translation.x = bounds.high.x + max(20,(bounds.high.x-bounds.low.x)/2) + 10
        }
        next.parts.append(part)
        apply(next,select:next.parts.count-1,fit:true)
    }
    private func insert(_ file:URL) {
        do { add(file.deletingPathExtension().lastPathComponent,features:try readPart(at:file)) }
        catch { alert(error.localizedDescription) }
    }
    func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        if let file = urls.first { insert(file) }
    }
    private func move(_ i:Int) {
        let local = model.parts[i].parent != nil
        let a = UIAlertController(title:"Move component",message:local ? "Offsets in the parent frame. Mates constrain motion." : "Offsets in assembly coordinates. Rotate about the part origin.",preferredStyle:.alert)
        for label in ["X (\(sym))","Y (\(sym))","Z (\(sym))","Rotate X (°)","Rotate Y (°)","Rotate Z (°)"] {
            a.addTextField { $0.placeholder = label; $0.keyboardType = .numbersAndPunctuation }
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Move",style:.default) { [weak a] _ in
            let v = (a?.textFields ?? []).enumerated().map { index,field -> Float in
                if index < 3 { return self.typedLength(field.text,empty:0) ?? .nan }
                let text = (field.text ?? "").replacingOccurrences(of:",",with:".")
                return text.isEmpty ? 0 : Float(text) ?? .nan
            }
            var next = self.model
            guard v.count == 6,v.allSatisfy({abs($0) <= 50000}),
                  next.move(i,by:V(v[0],v[1],v[2]),degrees:V(v[3],v[4],v[5])) else {
                self.alert("Check the entered values and existing mates.")
                return
            }
            self.apply(next,select:i,fit:true)
        })
        present(a,animated:true)
    }
    private func linearPattern(_ i:Int) {
        let a = UIAlertController(title:"Linear component pattern",message:"Copies include the selected component. Enter the offset to each next copy in \(DocumentUnits.current.length.rawValue).",preferredStyle:.alert)
        let defaults = ["3",shown(20),"0","0"]
        for (index,label) in ["Copies (2–12)","X pitch (\(sym))","Y pitch (\(sym))","Z pitch (\(sym))"].enumerated() {
            a.addTextField { field in
                field.placeholder = label
                field.text = defaults[index]
                field.keyboardType = .numbersAndPunctuation
            }
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Pattern",style:.default) { [weak a] _ in
            let fields = a?.textFields ?? []
            guard fields.count == 4,
                  let count = Int(fields[0].text ?? ""),
                  let x = self.typedLength(fields[1].text),
                  let y = self.typedLength(fields[2].text),
                  let z = self.typedLength(fields[3].text) else {
                self.alert("Enter a whole copy count and numeric X, Y, Z pitches.")
                return
            }
            var next = self.model
            guard next.linearPattern(i,count:count,step:V(x,y,z)) else {
                self.alert("Use 2–12 copies and a nonzero pitch. The resulting positions must fit the assembly limits.")
                return
            }
            self.apply(next,select:i,fit:true)
        })
        present(a,animated:true)
    }
    private func circularPattern(_ i:Int,axis:Plane,rotate:Bool) {
        guard let source = model.poses()?[i] else { return }
        let direction = axis.map(V(0,0,1))
        let tangent = abs(dot(direction,V(1,0,0))) > 0.9 ? V(0,1,0) : V(1,0,0)
        let axial = direction*dot(source.translation,direction)
        let pivot = length(source.translation-axial) < 0.01 ? source.translation-tangent*20 : axial
        let a = UIAlertController(title:"Circular component pattern",message:"Copies include the selected component. Enter an arc and center in assembly coordinates.",preferredStyle:.alert)
        let defaults = ["4","360",shown(pivot.x),shown(pivot.y),shown(pivot.z)]
        for (index,label) in ["Copies (2–12)","Arc (degrees)","Center X (\(sym))","Center Y (\(sym))","Center Z (\(sym))"].enumerated() {
            a.addTextField { field in
                field.placeholder = label
                field.text = defaults[index]
                field.keyboardType = .numbersAndPunctuation
            }
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Pattern",style:.default) { [weak a] _ in
            let fields = a?.textFields ?? []
            guard fields.count == 5,
                  let count = Int(fields[0].text ?? ""),
                  let arc = Float((fields[1].text ?? "").replacingOccurrences(of:",",with:".")),
                  let x = self.typedLength(fields[2].text),
                  let y = self.typedLength(fields[3].text),
                  let z = self.typedLength(fields[4].text) else {
                self.alert("Enter a whole copy count, arc and numeric center coordinates.")
                return
            }
            var next = self.model
            guard next.circularPattern(i,count:count,arc:arc,axis:axis,pivot:V(x,y,z),rotate:rotate) else {
                self.alert("Use 2–12 copies, a nonzero arc up to 360°, and a center away from the component axis.")
                return
            }
            self.apply(next,select:i,fit:true)
        })
        present(a,animated:true)
    }
    private func picked(_ face:Face?,_ point:V) {
        if checking || exploded { return }
        guard mating else { selection = face?.id; bars(); return }
        guard let face,let poses = model.poses() else { return }
        let i = face.id
        let local = Datum(point:point,normal:face.normal).transformed(poses[i].inverse)
        let pick = Pick(index:i,plane:local,cylinder:model.parts[i].cylinder(at:local,feature:face.sourceID ?? -1))
        guard let first else {
            guard !model.parts[i].fixed else { alert("Pick the movable component first, or float it from More."); return }
            self.first = pick
            selection = i
            bars()
            return
        }
        guard i != first.index else { alert("Pick a face on another component."); return }
        let a = UIAlertController(title:"Mate components",message:"Choose how to align these surfaces.",preferredStyle:.alert)
        if first.cylinder != nil && pick.cylinder != nil {
            a.addAction(UIAlertAction(title:"Concentric",style:.default) { _ in self.mate(first,pick,.concentric) })
            a.addAction(UIAlertAction(title:"Slot (slide along a direction)…",style:.default) { _ in self.askSlot(first,pick) })
        } else if first.cylinder == nil && pick.cylinder == nil {
            a.addTextField { $0.placeholder = "Distance (\(self.sym)) or angle (°)"; $0.keyboardType = .numbersAndPunctuation }
            a.addAction(UIAlertAction(title:"Coincident",style:.default) { _ in self.mate(first,pick,.coincident) })
            a.addAction(UIAlertAction(title:"Parallel",style:.default) { _ in self.mate(first,pick,.parallel) })
            a.addAction(UIAlertAction(title:"Perpendicular",style:.default) { _ in self.mate(first,pick,.perpendicular) })
            a.addAction(UIAlertAction(title:"Angle (degrees in the field)",style:.default) { [weak a] _ in
                guard let text = a?.textFields?.first?.text,let degrees = Float(text.replacingOccurrences(of:",",with:".")),(0...180).contains(degrees) else {
                    self.alert("Enter an angle from 0 to 180 degrees in the field.")
                    return
                }
                self.mate(first,pick,.angle,gap:degrees)
            })
            a.addAction(UIAlertAction(title:"Width (centre between walls)",style:.default) { _ in
                guard let m = self.model.parts[first.index].midplane(from:first.plane),
                      let t = self.model.parts[pick.index].midplane(from:pick.plane) else {
                    self.alert("Width needs a parallel wall opposite each picked face (a tab and a slot, for example).")
                    return
                }
                self.mate(Pick(index:first.index,plane:m,cylinder:nil),Pick(index:pick.index,plane:t,cylinder:nil),.width)
            })
            // When a picked face has walls on both sides, offer the other pair.
            let movingPart = model.parts[first.index], targetPart = model.parts[pick.index]
            let auto = (movingPart.midplane(from:first.plane),targetPart.midplane(from:pick.plane))
            func flipped(_ part:Component,_ face:Datum,_ current:Datum?) -> Datum? {
                for prefer in [true,false] {
                    if let d = part.midplane(from:face,facing:prefer), current.map({ length($0.point-d.point) > 0.01 }) ?? true { return d }
                }
                return current
            }
            let other = (flipped(movingPart,first.plane,auto.0),flipped(targetPart,pick.plane,auto.1))
            if let m = other.0, let t = other.1, let am = auto.0, let at = auto.1,
               length(m.point-am.point) > 0.01 || length(t.point-at.point) > 0.01 {
                a.addAction(UIAlertAction(title:"Width (other walls)",style:.default) { _ in
                    self.mate(Pick(index:first.index,plane:m,cylinder:nil),Pick(index:pick.index,plane:t,cylinder:nil),.width)
                })
            }
            a.addAction(UIAlertAction(title:"Limit distance (min max in the field)",style:.default) { [weak a] _ in
                let parts = (a?.textFields?.first?.text ?? "")
                    .split(whereSeparator:{ $0 == " " || $0 == ";" || $0 == "/" }).compactMap { self.typedLength(String($0)) }
                guard parts.count == 2, parts[0] <= parts[1], parts.allSatisfy({ abs($0) <= 50000 }) else {
                    self.alert("Enter the minimum and maximum distance separated by a space, for example 5 20.")
                    return
                }
                self.mate(first,pick,.limit,gap:parts[0],gapMax:parts[1])
            })
            a.addAction(UIAlertAction(title:"Distance",style:.default) { [weak a] _ in
                guard let gap = self.typedLength(a?.textFields?.first?.text),abs(gap) <= 50000 else {
                    self.alert("Enter a signed distance (up to 50 m).")
                    return
                }
                self.mate(first,pick,.distance,gap:gap)
            })
        } else if let axis = first.cylinder, pick.cylinder == nil {
            let radial = first.plane.point-axis.point
            let radius = length(radial-axis.normal*dot(radial,axis.normal))
            a.addAction(UIAlertAction(title:"Tangent",style:.default) { _ in self.mate(first,pick,.tangent,gap:radius,cylinderFirst:true) })
        } else {
            alert("For Tangent, pick the cylindrical wall of the moving component first, then the flat face. Other mates need two flat faces or two cylindrical walls.")
            return
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel) { _ in self.first = nil; self.selection = nil; self.bars() })
        present(a,animated:true)
    }
    /// Slot mate: the first pick's axis stays parallel to the second's and
    /// may slide ± half the travel along X, Y or Z of the second part.
    private func askSlot(_ moving:Pick,_ target:Pick) {
        guard let axis = moving.cylinder, let centre = target.cylinder else { return }
        let dirs = [("X",V(1,0,0)),("Y",V(0,1,0)),("Z",V(0,0,1))].filter { abs(dot($0.1,centre.normal)) < 1e-3 }
        let a = UIAlertController(title:"Slot mate",message:"Total travel (\(sym)) centred on the second hole's axis, then the direction (in that part's coordinates).",preferredStyle:.alert)
        a.addTextField { $0.text = self.shown(20); $0.keyboardType = .numbersAndPunctuation }
        for (name,dir) in dirs {
            a.addAction(UIAlertAction(title:"Along "+name,style:.default) { [weak a] _ in
                let travel = self.typedLength(a?.textFields?.first?.text) ?? .nan
                guard travel.isFinite, travel > 0, travel < 10000 else { self.alert("Enter a positive travel."); return }
                var next = self.model
                guard next.constrain(moving.index,to:target.index,by:Mate(kind:.slot,moving:axis,target:centre,gap:travel/2,along:dir)) else {
                    self.alert("This mate conflicts with an existing constraint, changes the parent or creates a cycle."); return
                }
                self.apply(next,select:moving.index,fit:true)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    /// Motion study: animate part i turning a full turn (geared parts
    /// follow) over three seconds, then show the saved assembly again.
    func playMotion(_ i:Int,axis:Plane) {
        guard !busy, let frames = model.motionFrames(i,axis:axis,degrees:360,steps:90) else { alert("Motion needs a free (unmated, not fixed) component."); return }
        busy = true
        status.text = "Motion study…"
        let parts = model.parts
        worker.async { [weak self] in
            let local = parts.map { $0.hidden ? [] : $0.features.rebuild() }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                var k = 0
                Timer.scheduledTimer(withTimeInterval:1.0/30,repeats:true) { [weak self] timer in
                    guard let self, k < frames.count else {
                        timer.invalidate()
                        self?.busy = false
                        self?.refresh(fit:false)
                        return
                    }
                    var faces = [Face]()
                    for (p,pose) in frames[k].enumerated() {
                        for face in local[p] {
                            var t = face
                            t.sourceID = face.sourceID ?? face.id
                            t.id = p
                            t.normal = pose.rotation.act(face.normal)
                            t.points = face.points.map { pose.point($0) }
                            faces.append(t)
                        }
                    }
                    self.canvas.display(faces,boundaries:faces.boundaries(),volume:faces.volume,shading:SurfaceNormals(faces))
                    k += 1
                }
            }
        }
    }
    private func mate(_ moving:Pick,_ target:Pick,_ kind:Mate.Kind,gap:Float = 0,gapMax:Float? = nil,cylinderFirst:Bool = false) {
        var next = model
        let mate = Mate(kind:kind,moving:moving.cylinder ?? moving.plane,target:cylinderFirst ? target.plane : target.cylinder ?? target.plane,gap:gap,gapMax:gapMax)
        guard next.constrain(moving.index,to:target.index,by:mate) else {
            alert("This mate conflicts with an existing constraint, changes the parent or creates a cycle. Remove conflicting mates from More.")
            return
        }
        apply(next,select:moving.index,fit:true)
    }
    private func export(_ ext:String) {
        guard let url else { return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(url.deletingPathExtension().lastPathComponent).appendingPathExtension(ext)
        do {
            switch ext {
            case "csv": try model.billOfMaterials().write(to:file,atomically:true,encoding:.utf8)
            case "stl","3mf":
                guard !canvas.faces.isEmpty else { alert("Show a component before exporting."); return }
                try (ext == "stl" ? canvas.faces.stl() : canvas.faces.threeMF(name:file.deletingPathExtension().lastPathComponent)).write(to:file,options:.atomic)
            default: try JSONEncoder().encode(model).write(to:file,options:.atomic)
            }
            let controller = UIActivityViewController(activityItems:[file],applicationActivities:nil)
            controller.popoverPresentationController?.sourceView = tools
            present(controller,animated:true)
        } catch { alert(error.localizedDescription) }
    }

    #if DEBUG
    private var onRendered: (() -> Void)?
    /// Device check: a geared pair; the motion study must move the driven
    /// (off-centre) bar mid-animation and put it back afterwards.
    static func checkMotion(from parent:UIViewController) {
        let bar = [Feature(center:P(15,0),width:30,height:6,depth:5)]
        var assy = Assembly(parts:[Component(name:"Driver",features:bar),Component(name:"Driven",features:bar),
                                   Component(name:"Follower",features:[Feature(width:6,height:6,depth:5)])])
        assy.parts[1].placement.translation = V(50,0,0)
        assy.parts[2].placement.translation = V(0,10,0)
        let z = Datum(point:.zero,normal:V(0,0,1))
        guard assy.gear(1,to:0,axis:z,driverAxis:z,ratio:2) else { print("MeshWorks: motion check FAILED (gear)"); return }
        guard assy.cam(2,to:0,axis:z,direction:V(0,1,0),roller:3) else { print("MeshWorks: motion check FAILED (cam)"); return }
        let editor = AssemblyEditor(assy,url:nil)
        func centre(_ e:AssemblyEditor,_ id:Int = 1) -> V {
            let pts = e.canvas.faces.filter { $0.id == id }.flatMap(\.points)
            return pts.reduce(V.zero,+)/Float(max(pts.count,1))
        }
        editor.onRendered = { [weak editor] in
            guard let editor else { return }
            editor.onRendered = nil
            let start = centre(editor), camStart = centre(editor,2)
            editor.playMotion(0,axis:.top)
            var camPeak:Float = 0
            for k in 1...30 { DispatchQueue.main.asyncAfter(deadline:.now()+Double(k)*0.1) { camPeak = max(camPeak,centre(editor,2).y-camStart.y) } }
            DispatchQueue.main.asyncAfter(deadline:.now()+1.6) {
                let mid = centre(editor)
                DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                    let end = centre(editor)
                    let camEnd = centre(editor,2)
                    print("MeshWorks: cam check",camPeak > 20 && length(camEnd-camStart) < 0.05 ? "passed" : "FAILED","peak rise \(camPeak) returned \(length(camEnd-camStart))")
                    let ok = length(mid-start) > 5 && length(end-start) < 0.01
                    print("MeshWorks: motion check",ok ? "passed" : "FAILED","moved \(length(mid-start)) returned \(length(end-start))")
                }
            }
        }
        parent.present(UINavigationController(rootViewController:editor),animated:false)
    }
    static func check(from parent:UIViewController) {
        let plate = Component(name:"Plate",features:[Feature()],fixed:true)
        var pin = Component(name:"Pin",features:[Feature(shape:.circle,width:8)])
        pin.placement.translation = V(50,0,0)
        let editor = AssemblyEditor(Assembly(parts:[plate,pin]),url:nil)
        editor.onRendered = { [weak editor] in
            guard let editor else { return }
            editor.onRendered = { [weak editor] in
                guard let editor else { return }
                editor.onRendered = nil
                let ok = editor.model.parts[1].mates.count == 1 && editor.canvas.faces.count == 56 && editor.model.poses()?[1].translation.z == 10
                print("MeshWorks: assembly check",ok ? "passed" : "failed")
                // Document units: lengths typed in inches (or with a symbol).
                let savedUnits = DocumentUnits.current
                DocumentUnits.current.length = .inches
                let typed = [editor.typedLength("2"),editor.typedLength("40 mm"),editor.typedLength("",empty:0)]
                let hintInch = editor.sym
                DocumentUnits.current = savedUnits
                let unitsOK = typed[0].map { abs($0-50.8) < 1e-3 } == true && typed[1] == 40 && typed[2] == 0 && hintInch == "in"
                print("MeshWorks: assembly units entry",unitsOK ? "passed" : "failed",typed)
                editor.onRendered = { [weak editor] in
                    guard let editor else { return }
                    editor.onRendered = nil
                    let ok = editor.collisions.count == 1 && editor.canvas.warningIDs == [0,1]
                    print("MeshWorks: interference check",ok ? "passed" : "failed")
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { editor.dismiss(animated:false) { DrawingEditor.check(from:parent) } }
                }
                editor.model.release(1)
                editor.model.parts[1].placement = Placement()
                editor.checking = true
                editor.refresh(fit:true)
            }
            editor.mate(Pick(index:1,plane:Datum(point:.zero,normal:V(0,0,-1)),cylinder:nil),
                        Pick(index:0,plane:Datum(point:V(0,0,10),normal:V(0,0,1)),cylinder:nil),.coincident)
        }
        parent.present(UINavigationController(rootViewController:editor),animated:false)
    }
    #endif
}

extension Editor {
    func assemblyMenu() -> UIMenu {
        let files = ((try? FileManager.default.contentsOfDirectory(at:.documentsDirectory,includingPropertiesForKeys:nil)) ?? [])
            .filter { $0.pathExtension == "mwassembly" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var children = [item("New assembly…") { $0.newAssembly() },item("Import assembly…") { e in
            let picker = UIDocumentPickerViewController(forOpeningContentTypes:[UTType(filenameExtension:"mwassembly") ?? .data],asCopy:true)
            picker.delegate = e
            e.present(picker,animated:true)
        }]
        children += files.map { url in item(url.deletingPathExtension().lastPathComponent) { $0.openAssembly(url) } }
        return UIMenu(title:"Assemblies",image:UIImage(systemName:"cube.transparent"),children:children)
    }
    func newAssembly() {
        let a = UIAlertController(title:"New assembly",message:"The active part becomes the fixed first component. An empty part starts a blank assembly.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Assembly name" }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Create",style:.default) { [weak a] _ in
            let name = (a?.textFields?.first?.text ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { self.message("Choose a valid assembly name."); return }
            let url = URL.documentsDirectory.appendingPathComponent(name+".mwassembly")
            var model = Assembly()
            if !self.canvas.faces.isEmpty { model.parts.append(Component(name:self.file.deletingPathExtension().lastPathComponent,features:self.part,fixed:true)) }
            do {
                try JSONEncoder().encode(model).write(to:url,options:.withoutOverwriting)
                self.openAssembly(url)
            } catch { self.message(error.localizedDescription) }
        })
        present(a,animated:true)
    }
    func openAssembly(_ url:URL,importCopy:Bool = false) {
        do {
            let model = try JSONDecoder().decode(Assembly.self,from:Data(contentsOf:url))
            guard model.valid else { throw CocoaError(.fileReadCorruptFile) }
            var location = url
            if importCopy {
                let name = url.deletingPathExtension().lastPathComponent
                location = URL.documentsDirectory.appendingPathComponent(name+".mwassembly")
                var i = 1
                while FileManager.default.fileExists(atPath:location.path) {
                    location = URL.documentsDirectory.appendingPathComponent("\(name) \(i).mwassembly")
                    i += 1
                }
                try JSONEncoder().encode(model).write(to:location,options:.withoutOverwriting)
            }
            let nav = UINavigationController(rootViewController:AssemblyEditor(model,url:location))
            nav.modalPresentationStyle = .fullScreen
            present(nav,animated:true)
        } catch { message(error.localizedDescription) }
    }
}
