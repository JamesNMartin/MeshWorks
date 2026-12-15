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

    init(_ model:Assembly,url:URL?) {
        self.model = model
        self.url = url
        super.init(nibName:nil,bundle:nil)
    }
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
                    action(String(format:"%d + %d   ·   %.3f mm³",pair.first+1,pair.second+1,pair.volume)) { e in
                        let a = e.model.parts[pair.first], b = e.model.parts[pair.second]
                        e.canvas.warningIDs = [pair.first,pair.second]
                        e.canvas.selected = nil
                        e.status.text = "\(a.name) + \(b.name)"
                        e.hint.text = String(format:"Overlap %.3f mm³",pair.volume)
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
            action("Drawing · PDF / DXF") { e in e.openDrawing(e.title ?? "Assembly",faces:e.canvas.faces) },
            action("Assembly file") { $0.export("mwassembly") },
            action("Bill of materials (CSV)") { $0.export("csv") },
            action("Visible components (STL)") { $0.export("stl") }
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
            hint.text = String(format:"X %.2f   Y %.2f   Z %.2f mm",p.x,p.y,p.z)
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
        for label in ["X (mm)","Y (mm)","Z (mm)","Rotate X (°)","Rotate Y (°)","Rotate Z (°)"] {
            a.addTextField { $0.placeholder = label; $0.keyboardType = .numbersAndPunctuation }
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Move",style:.default) { [weak a] _ in
            let v = a?.textFields?.map { field -> Float in
                let text = (field.text ?? "").replacingOccurrences(of:",",with:".")
                return text.isEmpty ? 0 : Float(text) ?? .nan
            } ?? []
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
        let a = UIAlertController(title:"Linear component pattern",message:"Copies include the selected component. Enter the offset to each next copy in assembly millimetres.",preferredStyle:.alert)
        let defaults = ["3","20","0","0"]
        for (index,label) in ["Copies (2–12)","X pitch (mm)","Y pitch (mm)","Z pitch (mm)"].enumerated() {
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
                  let x = Float((fields[1].text ?? "").replacingOccurrences(of:",",with:".")),
                  let y = Float((fields[2].text ?? "").replacingOccurrences(of:",",with:".")),
                  let z = Float((fields[3].text ?? "").replacingOccurrences(of:",",with:".")) else {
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
        let defaults = ["4","360",String(format:"%.3f",pivot.x),String(format:"%.3f",pivot.y),String(format:"%.3f",pivot.z)]
        for (index,label) in ["Copies (2–12)","Arc (degrees)","Center X (mm)","Center Y (mm)","Center Z (mm)"].enumerated() {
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
                  let x = Float((fields[2].text ?? "").replacingOccurrences(of:",",with:".")),
                  let y = Float((fields[3].text ?? "").replacingOccurrences(of:",",with:".")),
                  let z = Float((fields[4].text ?? "").replacingOccurrences(of:",",with:".")) else {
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
        } else if first.cylinder == nil && pick.cylinder == nil {
            a.addTextField { $0.placeholder = "Signed distance (mm)"; $0.keyboardType = .numbersAndPunctuation }
            a.addAction(UIAlertAction(title:"Coincident",style:.default) { _ in self.mate(first,pick,.coincident) })
            a.addAction(UIAlertAction(title:"Parallel",style:.default) { _ in self.mate(first,pick,.parallel) })
            a.addAction(UIAlertAction(title:"Distance",style:.default) { [weak a] _ in
                guard let text = a?.textFields?.first?.text,let gap = Float(text.replacingOccurrences(of:",",with:".")),abs(gap) <= 50000 else {
                    self.alert("Enter a signed distance up to 50000 mm.")
                    return
                }
                self.mate(first,pick,.distance,gap:gap)
            })
        } else {
            alert("Pick two planar faces or two extruded cylindrical walls.")
            return
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel) { _ in self.first = nil; self.selection = nil; self.bars() })
        present(a,animated:true)
    }
    private func mate(_ moving:Pick,_ target:Pick,_ kind:Mate.Kind,gap:Float = 0) {
        var next = model
        let mate = Mate(kind:kind,moving:moving.cylinder ?? moving.plane,target:target.cylinder ?? target.plane,gap:gap)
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
            case "stl":
                guard !canvas.faces.isEmpty else { alert("Show a component before exporting."); return }
                try canvas.faces.stl().write(to:file,options:.atomic)
            default: try JSONEncoder().encode(model).write(to:file,options:.atomic)
            }
            let controller = UIActivityViewController(activityItems:[file],applicationActivities:nil)
            controller.popoverPresentationController?.sourceView = tools
            present(controller,animated:true)
        } catch { alert(error.localizedDescription) }
    }

    #if DEBUG
    private var onRendered: (() -> Void)?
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
