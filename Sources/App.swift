import UIKit
import UniformTypeIdentifiers
import MetalKit

@main
final class App: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Main", sessionRole: session.role)
        config.delegateClass = Scene.self
        return config
    }
}

final class Scene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        print("MeshWorks: scene connected")
        let w = UIWindow(windowScene:scene)
        w.rootViewController = UINavigationController(rootViewController:ProjectBrowser())
        window = w
        w.makeKeyAndVisible()
    }
}

final class Editor: UIViewController {
    let canvas = try! Viewport(gpu: MTLCreateSystemDefaultDevice()!)
    let titleLabel = UILabel(), info = UILabel(), hint = UILabel()
    let header = UIStackView(), actions = UIStackView(), controls = UIStackView()
    var file:URL
    init(file:URL) {
        self.file = file
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder:NSCoder) { fatalError() }
    func freshFile() -> URL {
        var i = 1
        while true {
            let url = URL.documentsDirectory.appendingPathComponent("Part \(i).meshworks")
            if !FileManager.default.fileExists(atPath:url.path) { return url }
            i += 1
        }
    }
    func openCopy(_ data: [Feature], at url: URL) {
        do { try JSONEncoder().encode(data).write(to:url,options:.withoutOverwriting) }
        catch { message(error.localizedDescription); return }
        file = url
        UserDefaults.standard.set(url.lastPathComponent,forKey:"lastFile")
        history.removeAll()
        isolatedBody = nil
        future.removeAll()
        part = data
        rebuild(fit:true)
    }
    func saveAs() {
        let alert = UIAlertController(title:"Save a copy",message:nil,preferredStyle:.alert)
        alert.addTextField { $0.placeholder = "Part name" }
        alert.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        alert.addAction(UIAlertAction(title:"Save",style:.default) { _ in
            let name = alert.textFields?.first?.text?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            guard !name.isEmpty, !name.contains("/") else { self.message("Choose a valid part name."); return }
            self.openCopy(self.part,at:URL.documentsDirectory.appendingPathComponent(name+".meshworks"))
        })
        present(alert,animated:true)
    }
    var history = [[Feature]](), future = [[Feature]]()
    var isolatedBody:UUID?
    var solidIDs = [UUID]()
    var bodyErrors = [Int:String]()
    var part = [Feature]() {
        didSet {
            for i in part.indices where part[i].uid == nil { part[i].uid = UUID() }
        }
    }
    func sketchBase(_ index:Int,_ hit:V,_ normal:V,_ shape:Profile) -> Feature? {
        guard part.indices.contains(index) else { return nil }
        let parent = part[index]
        var draft = parent.supportingSketch(hit:hit,normal:normal,shape:shape) ?? Feature.onFace(hit,normal:normal,shape:shape)
        draft?.body = parent.body
        return draft
    }
    var plane = Plane.top
    let panel = HistoryPanel()
    let navigator = try! Viewport(gpu:MTLCreateSystemDefaultDevice()!)
    var rulerTool:RulerTool?
    var inspecting:Bool { inspector != nil || rulerTool != nil }
    var inspector:MassInspector?
    var section: SectionView?
    var direct: ModelEdit?
    var pending: Feature?
    var faceStart: Feature?
    var pickedLocation:V?
    var quickShape = Profile.rectangle
    override func viewWillAppear(_ animated:Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true,animated:animated)
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutWorkspace()
    }
    var index: Int? { canvas.selected }
    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .light
        installWorkspace()
        titleLabel.isUserInteractionEnabled = true
        titleLabel.accessibilityLabel = "Back to Projects"
        titleLabel.addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(showProjects)))
        canvas.sketchOnFace = { [weak self] i,hit,normal,shape in self?.sketchBase(i,hit,normal,shape) }
        canvas.onSelect = { [weak self] i,hit,normal in
            guard let self else { return }
            if let inspector { inspector.pick(i.map { self.part[$0].bodyID }); return }
            guard section == nil,pending == nil else { return }
            canvas.selected = i
            pickedLocation = i == nil ? nil : hit
            faceStart = i.flatMap { self.sketchBase($0,hit,normal,self.quickShape) }
            if let i { canvas.offerHandle(part[i],at:hit,normal:normal) }
            bars()
        }
        canvas.onResize = { [weak self] f in
            guard let self else { return }
            guard direct == nil else { return }
            guard let i = self.index else { return }
            var next = part
            next[i] = f
            commit(next)
        }
        canvas.onExact = { [weak self] f,start in
            guard let self, let i = self.index else { return }
            self.beginDirect(f,i)
            self.direct?.exact(.depth,fromStart:start)
        }
        canvas.onFeature = { [weak self] f in self?.stage(f) }
        if FileManager.default.fileExists(atPath:file.path) {
            do { part = try readPart(at:file) }
            catch {
                file = freshFile()
                DispatchQueue.main.async { self.message("The previous part could not be read. Its file was preserved.") }
            }
        } else {
            part = []
        }
        if !FileManager.default.fileExists(atPath:file.path) { try? JSONEncoder().encode(part).write(to:file,options:.withoutOverwriting) }
        rebuild(fit:true)
    }
    @objc private func showProjects() { navigationController?.popViewController(animated:true) }
    func message(_ text:String) {
        let alert = UIAlertController(title:"MeshWorks",message:text,preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:"OK",style:.default))
        present(alert,animated:true)
    }
    #if DEBUG
    private var checkedControls = false
    private func checkControlsIfRequested() {
        guard !checkedControls, ProcessInfo.processInfo.arguments.contains("-MeshWorksCheck") else { return }
        checkedControls = true
        if ProcessInfo.processInfo.arguments.contains("-WorkspaceCheck") {
            inspectWorkspace()
            return
        }
        let editor = EdgeEditor(Feature())
        present(UINavigationController(rootViewController:editor),animated:false) {
            print("MeshWorks: edge control check",editor.checkControls() ? "passed" : "failed")
            DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
                editor.dismiss(animated:false) { SketchEditor.check(from:self) { DXFEditor.check(from:self) { AssemblyEditor.check(from:self) } } }
            }
        }
    }
    #endif
    let worker = DispatchQueue(label:"MeshWorks.model",qos:.userInitiated)
    private var revision = 0
    func rebuild(fit: Bool = false) {
        revision += 1
        let current = revision
        let snapshot = part, isolated = isolatedBody
        pending = nil
        faceStart = nil
        panel.isUserInteractionEnabled = false
        canvas.guides = []
        canvas.selected = nil
        canvas.sketch = nil
        for bar in [header,controls,actions] { bar.isUserInteractionEnabled = false }
        canvas.isUserInteractionEnabled = false
        info.text = "Rebuilding…"
        hint.text = "Updating geometry"
        worker.async { [weak self] in
            let bodies = snapshot.rebuildBodies()
            let visible = isolated.flatMap { bodies.ids.contains($0) ? $0 : nil }
            let faces = visible.flatMap { bodies.solids[$0] } ?? bodies.faces
            let ids = bodies.ids,errors = bodies.errors
            let edges = faces.boundaries()
            let volume = faces.volume
            let shading = SurfaceNormals(faces)
            DispatchQueue.main.async { [weak self] in
                guard let self, current == self.revision else { return }
                self.solidIDs = ids
                self.bodyErrors = errors
                self.isolatedBody = visible
                self.canvas.display(faces,boundaries:edges,volume:volume,shading:shading)
                if fit { self.canvas.orient() }
                self.bars()
                for bar in [self.header,self.controls,self.actions] { bar.isUserInteractionEnabled = true }
                self.canvas.isUserInteractionEnabled = true
                self.panel.isUserInteractionEnabled = true
                #if DEBUG
                self.checkControlsIfRequested()
                print("MeshWorks: rebuilt", snapshot.count, "features,",faces.count,"faces,",volume,"mm³")
                #endif
            }
        }
    }
    func commit(_ next:[Feature], record:Bool = true, fit:Bool = false) {
        guard let resolved = next.supported() else {
            message("This edit would break a body or face link. Keep source steps before their dependents, or edit the dependent steps first.")
            return
        }
        do { try JSONEncoder().encode(resolved.steps).write(to:file,options:.atomic) }
        catch { message(error.localizedDescription); return }
        if record { history.append(part); future.removeAll() }
        direct?.close()
        part = resolved.steps
        rebuild(fit:fit)
    }
    func button(_ name:String,_ icon:String,_ bar:UIStackView,_ handler:((Editor)->Void)? = nil,menu:[UIMenuElement] = []) {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName:icon) ?? UIImage(systemName:"square")
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize:18,weight:.medium)
        config.baseForegroundColor = bar == actions ? UIColor.label : view.tintColor
        if (name == "Apply" || name == "Sketch" || name == "Done" || (icon == "clock.arrow.circlepath" && !panel.isHidden)) {
            config.background.backgroundColor = view.tintColor
            config.baseForegroundColor = .white
            config.background.cornerRadius = 12
        }
        config.title = name
        config.imagePlacement = .top
        config.imagePadding = 3
        config.contentInsets = .zero
        config.titleTextAttributesTransformer = .init { input in
            var output = input
            output.font = .systemFont(ofSize:11,weight:.medium)
            return output
        }
        let b = UIButton(configuration:config)
        if bar == controls {
            b.insetsLayoutMarginsFromSafeArea = false
            b.contentHorizontalAlignment = .center
        }
        b.accessibilityLabel = name.isEmpty ? icon : name
        if bar == header { b.widthAnchor.constraint(equalToConstant:44).isActive = true }
        else { b.widthAnchor.constraint(greaterThanOrEqualToConstant:44).isActive = true }
        if let handler { b.addAction(UIAction { [weak self] _ in if let self { handler(self) } },for:.touchUpInside) }
        if !menu.isEmpty { b.menu = UIMenu(children:menu); b.showsMenuAsPrimaryAction = true }
        b.isEnabled = handler != nil || !menu.isEmpty
        bar.addArrangedSubview(b)
    }
    func item(_ title:String,_ block:@escaping(Editor)->Void) -> UIAction {
        UIAction(title:title) { [weak self] _ in if let self { block(self) } }
    }
    func bars() {
        if inspecting || section != nil || direct != nil { return }
        for bar in [header,actions,controls] { bar.arrangedSubviews.forEach { $0.removeFromSuperview() } }
        defer {
            view.setNeedsLayout()
            if !panel.isHidden { panel.show(self) }
        }
        titleLabel.text = "‹  " + file.deletingPathExtension().lastPathComponent
        header.addArrangedSubview(titleLabel)
        button("","arrow.uturn.backward",header,history.isEmpty ? nil : { e in
            e.future.append(e.part); e.commit(e.history.removeLast(),record:false)
        })
        button("","arrow.uturn.forward",header,future.isEmpty ? nil : { e in
            e.history.append(e.part); e.commit(e.future.removeLast(),record:false)
        })
        button("","clock.arrow.circlepath",header) { e in e.toggleHistory() }
        (header.arrangedSubviews.last as? UIButton)?.accessibilityLabel = "History"
        (header.arrangedSubviews.last as? UIButton)?.isEnabled = pending == nil && canvas.sketch == nil
        button("","ellipsis.circle",header,menu:[
            item("Projects") { $0.navigationController?.popViewController(animated:true) },
            bodyMenu(),
            assemblyMenu(),
            item("Import DXF profile") { $0.chooseDXF() },
            item("New part") { $0.openCopy([],at:$0.freshFile()) },
            item("Open part") { e in
                let picker = UIDocumentPickerViewController(forOpeningContentTypes:[UTType(filenameExtension:"meshworks") ?? .data],asCopy:false)
                picker.directoryURL = .documentsDirectory
                picker.delegate = e
                e.present(picker,animated:true)
            },
            item("Save as…") { $0.saveAs() },
            item("Share editable part") { $0.share(false) },
            item(isolatedBody == nil ? "Export STL" : "Export isolated STL") { $0.share(true) }
        ])
        var planes: [UIMenuElement] = Plane.allCases.map { p in
            item(p.rawValue) { e in
                e.plane = p
                e.faceStart = nil
                e.canvas.sketch?.plane = p
                e.canvas.sketch?.frame = nil
                e.canvas.sketch?.support = nil
                e.canvas.sketch?.offset = 0
                e.canvas.orient(p)
                e.bars()
            }
        }
        if pending == nil { planes.append(item("Angled sketch plane…") { $0.customPlane() }) }
        let planeLabel = canvas.sketch?.frame == nil ? plane.rawValue : "Face"
        button(planeLabel,"square.3.layers.3d",controls,menu:planes)
        var viewOptions:[UIMenuElement] = []
        if !canvas.faces.isEmpty && canvas.sketch == nil { viewOptions.append(item("Section view") { $0.beginSection() }) }
        button("View","cube",controls,menu:viewOptions+[
            item("Isometric") { $0.canvas.sketch = nil; $0.canvas.orient(); $0.bars() },
            item(canvas.snap ? "Disable 1 mm snap" : "Enable 1 mm snap") { $0.canvas.snap.toggle(); $0.bars() },
            item(canvas.showGrid ? "Hide grid" : "Show grid") { $0.canvas.showGrid.toggle(); $0.bars() },
            item("Normal to plane") { $0.canvas.orient($0.plane) },
            item(canvas.wire ? "Shaded" : "Wireframe") { $0.canvas.wire.toggle(); $0.bars() }
        ])
        button("Fit","arrow.up.left.and.arrow.down.right",controls) { $0.canvas.fit() }
        info.text = String(format:"%d steps   ·   %.2f mm³   ·   %@",part.count,canvas.volume,canvas.snap ? "1 mm snap" : "Free")
        if let isolatedBody {
            info.text = "Isolated · "+part.bodyLayout.name(isolatedBody)+" · "+String(format:"%.2f mm³",canvas.volume)
        } else if solidIDs.count > 1 {
            info.text = String(format:"%d bodies · %d steps · Σ %.2f mm³",solidIDs.count,part.count,canvas.volume)
        }
        if let i = bodyErrors.keys.min() { info.text = "Check step \(i+1) in History" }
        if let s = canvas.sketch {
            hint.text = "Drag to draw · 5 mm grid · \(s.cut ? "Cut" : "Boss")"
            button("Cancel","xmark",actions) { $0.cancelQuick() }
            button("Rectangle","rectangle",actions) { $0.startSketch(.rectangle) }
            button("Circle","circle",actions) { $0.startSketch(.circle) }
            button("Shapes","pencil.tip",actions,menu:profiles())
            button(s.cut ? "Cut" : "Boss","cube",actions) { $0.flipQuick() }
            button("Details","ruler",actions) { $0.edit(s) }
        } else if let i = index {
            let f = part[i]
            let context = solidIDs.count > 1 || f.boolean != nil ? part.bodyLayout.name(f.bodyID) : f.planeName
            hint.text = "\(i+1)   \(f.name)   ·   \(context)   ·   \(f.extent)"
            button("Done","checkmark",actions) { $0.canvas.selected = nil; $0.faceStart = nil; $0.bars() }
            if faceStart != nil {
                button("Sketch","pencil.tip",actions) { $0.startSketch($0.quickShape) }
            }
            button("Edit","slider.horizontal.3",actions) { $0.edit(f,i) }
            if f.canFinish {
                button("Edges","angle",actions) { e in
                    let editor = EdgeEditor(f)
                    editor.save = { [weak e] edited in
                        guard let e else { return }
                        var next = e.part
                        next[i] = edited
                        e.commit(next)
                    }
                    e.present(UINavigationController(rootViewController:editor),animated:true)
                }
            }
            var featureTools:[UIMenuElement] = [item("Measure") { $0.measurePart() },item("Mass properties") { $0.inspectMass(f.bodyID) }]
            if f.canFinish {
                var quickEdges:[UIMenuElement] = []
                for kind in Finish.Kind.allCases {
                    if f.hasCorners {
                        quickEdges.append(item(kind.rawValue+" all corners") { e in
                            e.edit(f,i)
                            e.direct?.startFinish(kind,.corners)
                        })
                    }
                    if f.endCondition != .through {
                        quickEdges.append(item(kind.rawValue+" end rim") { e in
                            e.edit(f,i)
                            e.direct?.startFinish(kind,.endRim)
                        })
                    }
                }
                featureTools.append(UIMenu(title:"Quick edge finish",children:quickEdges))
            }
            if let base = faceStart, let hit = pickedLocation {
                featureTools.append(item("Hole on face") { $0.beginHole(base,hit:hit) })
            }
            if f.boolean == nil {
                featureTools.append(item("Export sketch DXF") { $0.shareProfile(f) })
                featureTools.append(item(f.patternCells.count == 1 ? "Pattern" : "Edit pattern") { e in
                    e.edit(f,i)
                    e.direct?.startPattern()
                })
            }
            if f.canDraft {
                featureTools.append(item(f.draft == nil ? "Draft" : "Edit draft") { e in
                    e.edit(f,i)
                    if f.draft == nil { e.direct?.enableDraft() }
                })
            }
            if f.canShell {
                featureTools.append(item(f.shell == nil ? "Shell" : "Edit shell") { e in e.edit(f,i); e.direct?.startShell() })
            }
            if solidIDs.count > 1 {
                featureTools.append(item("Combine bodies") { $0.combineBody(f.bodyID) })
            }
            if f.boolean == nil {
                featureTools.append(item(f.mirror == nil ? "Mirror" : "Edit mirror") { e in e.edit(f,i); e.direct?.startMirror() })
                featureTools.append(item("Duplicate") { $0.edit(f) })
            }
            button("More","ellipsis.circle",actions,menu:featureTools+[
                item("Rename") { $0.renameStep(i) },
                item(f.suppressed ? "Unsuppress" : "Suppress") { e in
                    var p = e.part; p[i].suppressed.toggle(); e.commit(p)
                },
                item("Delete feature") { e in var p = e.part; p.remove(at:i); e.commit(p) }
            ])
        } else {
            let cutsOnly = !part.isEmpty && solidIDs.isEmpty && part.allSatisfy { $0.cut || $0.suppressed }
            hint.text = cutsOnly ? "No solid yet · Cuts need a base underneath" : "Pencil · \(quickShape.rawValue)    |    Drag to orbit    |    Tap a face"
            if cutsOnly {
                button("Add base","plus.square.fill",actions) { editor in
                    var base = Feature(plane:editor.part.first?.plane ?? editor.plane)
                    base.label = "Base"
                    editor.commit([base]+editor.part,fit:true)
                }
            }
            button("Sketch","pencil.and.outline",actions) { $0.startSketch($0.quickShape) }
            button("Shapes","square.on.circle",actions,menu:profiles())
            button("Boss","plus.square",actions) { $0.edit(Feature(plane:$0.plane)) }
            button("Cut","minus.square",actions) { $0.edit(Feature(shape:.circle,plane:$0.plane,width:10,offset:-1,depth:30,cut:true)) }
            button("Tools","square.stack.3d.up",actions,menu:[
                item("Measure") { $0.measurePart() },
                item("Mass properties") { $0.inspectMass() },
                item("New body") { $0.newBody() },
                item("Hole on plane") { e in e.beginHole(Feature(plane:e.plane),hit:.zero,planeOnly:true) },
                item("Combine bodies") { $0.combineBody() },
                item("Revolve") { e in e.edit(Feature(plane:e.plane,center:P(15,0),width:14,height:20,revolution:360)) },
                item("Loft") { $0.beginLoft() },
                item("Sweep") { $0.beginSweep() }
            ])
            button("Export","square.and.arrow.up",actions,menu:[
                item("Drawing · PDF / DXF") { e in e.openDrawing(e.file.deletingPathExtension().lastPathComponent,faces:e.canvas.faces,features:e.part) },
                item("Hole schedule · CSV") { $0.shareHoleSchedule() },
                item(isolatedBody == nil ? "Export STL" : "Export isolated STL") { $0.share(true) },
                item("Share editable part") { $0.share(false) }
            ])
        }
    }
    func profiles() -> [UIAction] {
        [item("Import DXF profile") { $0.chooseDXF() },item("Line & arc sketch") { e in
            let editor = SketchEditor(plane:e.plane,snap:e.canvas.snap,context:e.canvas.faces,reference:e.canvas.sketch)
            editor.done = { [weak e,weak editor] sketch in
                editor?.dismiss(animated:true) {
                    guard let e else { return }
                    var next = e.canvas.sketch ?? Feature(plane:e.plane)
                    next.sketch = sketch
                    next.center = .zero
                    e.stage(next)
                }
            }
            let nav = UINavigationController(rootViewController:editor)
            nav.modalPresentationStyle = .fullScreen
            e.present(nav,animated:true)
        }] + Profile.allCases.map { shape in
            item(shape.rawValue) { e in
                e.startSketch(shape)
            }
        }
    }
    func edit(_ f:Feature,_ i:Int? = nil) {
        beginDirect(f,i)
    }
    func share(_ stl:Bool) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(stl ? "Part.stl" : "Part.meshworks")
        do {
            if stl && canvas.faces.isEmpty { message("Add a solid before exporting."); return }
            try (stl ? canvas.faces.stl() : JSONEncoder().encode(part)).write(to:url,options:.atomic)
            let sheet = UIActivityViewController(activityItems:[url],applicationActivities:nil)
            sheet.popoverPresentationController?.sourceView = header
            present(sheet,animated:true)
        } catch { message(error.localizedDescription) }
    }
}

extension Editor: UIDocumentPickerDelegate {
    func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        guard let url = urls.first else { return }
        if url.pathExtension.lowercased() == "dxf" { importDXF(url); return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            if url.pathExtension == "mwassembly" { openAssembly(url,importCopy:true); return }
            let next = try readPart(at:url)
            if url.deletingLastPathComponent().resolvingSymlinksInPath().path == URL.documentsDirectory.resolvingSymlinksInPath().path {
                file = url
                UserDefaults.standard.set(file.lastPathComponent,forKey:"lastFile")
                history.removeAll()
                future.removeAll()
                isolatedBody = nil
                part = next
                rebuild(fit:true)
            } else {
                openCopy(next,at:freshFile())
            }
        } catch { message(error.localizedDescription) }
    }
}
