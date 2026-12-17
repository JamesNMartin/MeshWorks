import UIKit
import QuickLook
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
        let nav = UINavigationController(rootViewController:ProjectBrowser())
        w.rootViewController = nav
        window = w
        w.makeKeyAndVisible()
        #if DEBUG
        // Device verification: open a sample part kept out of Documents.
        if ProcessInfo.processInfo.arguments.contains("-MeshWorksDemo") {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Demo Plate.meshworks")
            let demo = [Feature(width:64,height:42,depth:8),
                        Feature(shape:.circle,width:28,offset:8,depth:14),
                        Feature(shape:.circle,width:14,offset:-1,depth:24,cut:true),
                        Feature(shape:.circle,center:P(-24,-13),width:6,offset:-1,depth:10,cut:true,count:2,spacing:48),
                        Feature(shape:.circle,center:P(-24,13),width:6,offset:-1,depth:10,cut:true,count:2,spacing:48)]
            var slot = Feature(shape:.slot,center:P(0,-17),width:16,height:5,offset:8)
            slot.sketchOnly = true
            slot.uid = UUID()
            var slotCut = Feature(depth:-4,cut:true)
            slotCut.uid = UUID()
            slotCut.profile = slot.uid
            var spare = Feature(plane:.front,width:20,height:12,offset:30)
            spare.sketchOnly = true
            spare.uid = UUID()
            var demoSteps = demo+[slot,slotCut,spare]
            if ProcessInfo.processInfo.arguments.contains("-MeshWorksGLITCH") {
                // Render check: a round boss on a plate with a round cut
                // overlapping its wall and a small cube.
                var cut = Feature(shape:.circle,plane:.top,center:P(25,10),width:50,offset:40,depth:-60); cut.cut = true
                demoSteps = [Feature(shape:.rectangle,plane:.top,center:.zero,width:120,height:80,offset:0,depth:10),
                             Feature(shape:.circle,plane:.top,center:P(-10,0),width:60,offset:10,depth:30),cut,
                             Feature(shape:.rectangle,plane:.top,center:P(-45,-25),width:20,height:20,offset:10,depth:20)]
            }
            if ProcessInfo.processInfo.arguments.contains("-MeshWorksNewFeatures") {
                // Today's features in one part: a ribbed base with a face
                // fillet, an L sheet with a side flange and a cut across the
                // bend, and a revolved surface trimmed by a plane.
                let base = Feature(width:40,height:40,depth:10), rib = Feature(width:4,height:40,depth:30)
                let top = [V(-20,-20,10),V(20,-20,10),V(20,20,10),V(-20,20,10)], side = [V(2,-20,10),V(2,20,10),V(2,20,30),V(2,-20,30)]
                var steps = [base,rib]
                if let fillet = FaceFillet.feature(face1:top,pick1:V(10,0,10),normal1:V(0,0,1),face2:side,pick2:V(2,0,20),normal2:V(1,0,0),radius:4) { steps.append(fillet) }
                var drafted = Feature(); drafted.uid = UUID()
                drafted.faceDraft = FaceDraft(point:V(-20,0,5),normal:V(-1,0,0),pull:V(0,0,1),neutral:0,degrees:15)
                steps.append(drafted)
                var box = Feature(center:P(0,-70),width:40,height:30,depth:20); box.uid = UUID(); box.body = box.uid
                box.shell = Shell(thickness:2,opening:.end,sides:[1:5],floor:4)
                steps.append(box)
                var path3D = Feature(); path3D.sketch3D = [V(100,100,0),V(120,120,20)]; path3D.uid = UUID(); path3D.label = "3DSketch1"
                steps.append(path3D)
                var sweepSketch = Feature(shape:.circle,plane:.top,center:P(-40,-40),width:8); sweepSketch.sketchOnly = true; sweepSketch.uid = UUID(); sweepSketch.label = "Sweep profile"
                steps.append(sweepSketch)
                var swept = sweepSketch; swept.sketchOnly = nil; swept.uid = UUID(); swept.body = swept.uid; swept.label = nil; swept.profile = sweepSketch.uid; swept.depth = 1
                var sweepPath3D = Feature(); sweepPath3D.sketch3D = [V(0,0,0),V(0,0,20),V(20,10,40)]; sweepPath3D.uid = UUID(); sweepPath3D.label = "3DSketch2"; sweepPath3D.sketch3DSpline = true; sweepPath3D.sketch3DHandles = [.zero,V(1,0,0)]
                steps.append(sweepPath3D)
                swept.pathRef = sweepPath3D.uid
                swept.sweepPath = swept.sweepPath(along:sweepPath3D.sketch3D!)
                steps.append(swept)
                for var m in Weldment.members(points:path3D.sketch3D!,plane:.top,offset:0,profile:WeldProfile(kind:.bar,width:10,height:10,wall:0),label:"Bar") { m.body = m.uid; steps.append(m) }
                var path = Sketch(); path.construction = [Sketch.Centerline(a:P(40,-20),b:P(70,-20)),Sketch.Centerline(a:P(70,-20),b:P(70,0))]
                var sheet = SheetMetal(path:path.chainedPath!,thickness:2,radius:2,kFactor:0.44)
                sheet.hems = [.init(atEnd:true,length:8,radius:1,side:1)]
                let hemX = sheet.hemRange(sheet.hems![0])!.lowerBound+sheet.hemAllowance(sheet.hems![0])
                sheet.flatCuts = [[P(25,3),P(35,3),P(35,7),P(25,7)],[P(hemX+2,3),P(hemX+6,3),P(hemX+6,7),P(hemX+2,7)]]
                sheet.sideTabs = [.init(leg:0,height:8,top:true)]
                var plate = Feature(depth:10); plate.sketch = Sketch(sheet.foldedOutline!); plate.sheet = sheet
                let body = UUID(); plate.uid = body; plate.body = body
                steps.append(plate)
                if var flange = sheet.sideFlange(leg:0,height:8,top:true,side:1,width:10,plane:.top,offset:0) { flange.body = body; flange.sheetParent = plate.uid; steps.append(flange) }
                var surf = Feature(plane:.front); surf.uid = UUID(); surf.sketch = Sketch()
                surf.sketch!.construction = [Sketch.Centerline(a:P(-45,0),b:P(-45,30))]
                surf.surface = SurfaceSpec(kind:.revolve,amount:270)
                surf.surface!.trim = Datum(point:V(0,0,20),normal:V(0,0,-1))
                steps.append(surf)
                // A flat surface trimmed to a circle by a sketch.
                var disc = Feature(shape:.circle,center:P(0,60),width:30); disc.sketchOnly = true; disc.uid = UUID()
                var sheetSurf = Feature(plane:.front); sheetSurf.uid = UUID(); sheetSurf.sketch = Sketch()
                sheetSurf.sketch!.construction = [Sketch.Centerline(a:P(-25,2),b:P(25,2))]
                sheetSurf.offset = -85; sheetSurf.surface = SurfaceSpec(kind:.extrude,amount:50)
                sheetSurf.surface!.trimSketch = disc.uid; sheetSurf.surface!.keepInside = false
                // A wall surface trimming that sheet along a bent path.
                var wall = Feature(); wall.uid = UUID(); wall.sketch = Sketch(); wall.offset = -10
                wall.sketch!.construction = [Sketch.Centerline(a:P(-30,85),b:P(10,85)),Sketch.Centerline(a:P(10,85),b:P(10,110))]
                wall.surface = SurfaceSpec(kind:.extrude,amount:30)
                sheetSurf.surface!.trimSurface = wall.uid; sheetSurf.surface!.keepLeft = false
                steps += [disc,wall,sheetSurf]
                demoSteps = steps
            }
            try? JSONEncoder().encode(demoSteps).write(to:url,options:.atomic)
            nav.pushViewController(Editor(file:url),animated:false)
        }
        #endif
    }
}

final class Editor: UIViewController {
    let canvas = try! Viewport(gpu: MTLCreateSystemDefaultDevice()!)
    let titleLabel = UILabel(), info = UILabel(), hint = UILabel()
    let header = UIStackView(), actions = UIStackView(), controls = UIStackView()
    /// The command ribbon scrolls inside this card when its buttons don't
    /// fit (folded iPhone Duo, narrow windows) instead of squashing.
    let ribbonHost = UIView(), ribbonScroll = UIScrollView()
    /// SolidWorks CommandManager tabs under the command bar.
    let commandTabs = UISegmentedControl(items:["Features","Sketch","Evaluate"])
    var commandTab = 0
    var showsCommandTabs = false
    var file:URL
    init(file:URL) {
        self.file = file
        DocumentUnits.current = DocumentUnits.load(for:file)
        CustomProperties.current = CustomProperties.load(for:file)
        super.init(nibName:nil,bundle:nil)
    }
    /// File → Properties → Custom for the open part.
    func customProperties() {
        CustomPropertiesController.present(from:self,properties:CustomProperties.current,name:file.deletingPathExtension().lastPathComponent) { [weak self] next in
            guard let self else { return }
            do { try next.save(for:file) } catch { message(error.localizedDescription); return }
            CustomProperties.current = next
        }
    }
    /// Document Properties → Units for the open part.
    func documentProperties() {
        DocumentPropertiesController.present(from:self,units:DocumentUnits.current,name:file.deletingPathExtension().lastPathComponent) { [weak self] units,makeDefault in
            guard let self else { return }
            do { try units.save(for:file) } catch { message(error.localizedDescription) }
            DocumentUnits.current = units
            if makeDefault { DocumentUnits.newDocumentDefault = units }
            bars()
            canvas.updateDimensions?()
        }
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
        try? DocumentUnits.current.save(for:url)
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
    /// Sensor step index → status line and whether it is alerting.
    var sensorStatus = [Int:(text:String,alert:Bool)]()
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
    let treeDock = PanelDock(key:"tree")
    var treePinned = true
    #if DEBUG
    var treeChecked = false
    #endif
    let navigator = try! Viewport(gpu:MTLCreateSystemDefaultDevice()!)
    var rulerTool:RulerTool?
    var inspecting:Bool { inspector != nil || rulerTool != nil }
    var inspector:MassInspector?
    var section: SectionView?
    var direct: ModelEdit?
    var pending: Feature?
    var faceStart: Feature?
    var pickedLocation:V?
    var pickedNormal:V?
    /// Snapped model points collected for "Plane through 3 tapped points".
    var planePicks:[V] = []
    var sketchPicks:[V] = []
    /// First face picked for a face fillet: its patch points, tap and normal.
    var filletFace:(points:[V],pick:V,normal:V,id:Int,normals:[V])?
    /// Body mate in progress: the face (and body) to move.
    var mateFirst:(pick:BodyMate.Pick,body:UUID,step:Int)?
    /// Mate button: the next two face taps pick the mate faces directly.
    var mateMode = false
    /// Debug checks: apply this mate kind without asking.
    var mateAutoKind:BodyMate.Kind?
    /// Replace Face in progress: the face to move (point, normal).
    var replaceFirst:(point:V,normal:V,body:UUID?)?
    /// The 3D spline whose handles are shown for dragging in the view.
    var splineHandleStep: UUID?
    /// The USDZ shown by View in AR.
    var arPreviewURL: URL?
    var quickShape = Profile.rectangle
    override func viewWillAppear(_ animated:Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true,animated:animated)
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutWorkspace()
        syncRibbon()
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
            pickedNormal = i == nil ? nil : normal
            faceStart = i.flatMap { self.sketchBase($0,hit,normal,self.quickShape) }
            if let i { canvas.offerHandle(part[i],at:hit,normal:normal) }
            if mateMode, i != nil { mateTap(); return }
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
        refreshSplineHandles()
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
            let solid = visible.flatMap { bodies.solids[$0] } ?? bodies.faces
            let faces = solid+(visible == nil ? snapshot.surfaceFaces() : [])
            let ids = bodies.ids,errors = bodies.errors
            let resolved = snapshot.supported()
            let edges = faces.boundaries()+(resolved.map { $0.steps.scribeLines(inactive:$0.inactive) } ?? [])
            let volume = solid.volume
            let sensors = snapshot.contains { $0.sensor != nil } ? snapshot.sensorStatus : [:]
            let shading = SurfaceNormals(faces)
            let sketchLines = resolved.map { Editor.sketchLines($0.steps,inactive:$0.inactive) } ?? []
            let planeLines = resolved.map { Editor.planeLines($0.steps) } ?? []
            DispatchQueue.main.async { [weak self] in
                guard let self, current == self.revision else { return }
                self.solidIDs = ids
                self.bodyErrors = errors
                self.isolatedBody = visible
                // A sensor that starts alerting says so once (SolidWorks alert).
                let newly = sensors.filter { $0.value.alert && self.sensorStatus[$0.key]?.alert != true }
                self.sensorStatus = sensors
                if let (k,s) = newly.first { self.message("Sensor \(self.treeName(k)): \(s.text)") }
                self.canvas.faceColors = snapshot.appearanceColors
                self.canvas.decals = snapshot.compactMap { $0.suppressed ? nil : $0.decal }
                self.canvas.display(faces,boundaries:edges,volume:volume,shading:shading)
                self.canvas.sketchLines = sketchLines
                self.canvas.planeLines = planeLines
                if fit { self.canvas.orient() }
                self.bars()
                for bar in [self.header,self.controls,self.actions] { bar.isUserInteractionEnabled = true }
                self.canvas.isUserInteractionEnabled = true
                self.panel.isUserInteractionEnabled = true
                #if DEBUG
                self.checkControlsIfRequested()
                print("MeshWorks: rebuilt", snapshot.count, "features,",faces.count,"faces,",volume,"mm³")
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksCLINE"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+2) {
                        let editor = SketchEditor(plane:.top,initial:Sketch([P(0,-10),P(20,-10),P(20,10),P(0,10)]))
                        let nav = UINavigationController(rootViewController:editor)
                        nav.modalPresentationStyle = .fullScreen
                        self.present(nav,animated:true) {
                            DispatchQueue.main.asyncAfter(deadline:.now()+1) {
                                print("MeshWorks: centerline mirror",editor.debugCenterline())
                                if ProcessInfo.processInfo.arguments.contains("-MeshWorksRELATIONS") { print("MeshWorks: relations sheet",editor.debugRelations()) }
                            }
                        }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksPANEL"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        guard let i = self.part.firstIndex(where:{ !$0.isReference && $0.boolean == nil && !$0.cut && $0.revolution == nil && !$0.advanced }) else { return }
                        self.beginDirect(self.part[i],i)
                        DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                            self.direct?.update { $0.depth2 = 3 }
                            DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                                let p = self.direct?.propertyPanel
                                print("MeshWorks: panel ·",p == nil ? "missing" : "shown",p?.frame ?? .zero,"depth2",self.direct?.feature.depth2 ?? 0)
                            }
                        }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksTABS"), !self.treeChecked {
                    self.treeChecked = true
                    for (k,tab) in [0,1,2].enumerated() {
                        DispatchQueue.main.asyncAfter(deadline:.now()+3+Double(k)*6) {
                            self.commandTabs.selectedSegmentIndex = tab
                            self.commandTabs.sendActions(for:.valueChanged)
                            let titles = self.actions.arrangedSubviews.compactMap { ($0 as? UIButton)?.configuration?.title }
                            print("MeshWorks: tabs ·",tab,titles.joined(separator:","),self.commandTabs.isHidden ? "hidden" : "shown",self.actions.frame)
                        }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksDOCK"), !self.treeChecked {
                    self.treeChecked = true
                    let safe = self.view.safeAreaLayoutGuide.layoutFrame
                    let saved = (self.treeDock.side,self.panel.frame.origin)
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        let drop = CGRect(x:safe.midX-150,y:safe.minY+120,width:305,height:500)
                        let side = PanelDock.settle(drop,in:safe)
                        self.treeDock.place(side,origin:drop.origin)
                        self.view.setNeedsLayout(); self.view.layoutIfNeeded()
                        let floating = side == .floating && abs(self.panel.frame.minX-drop.minX) < 1 && self.header.frame.minX < safe.minX+30
                        print("MeshWorks: dock floating",self.panel.frame,"header",self.header.frame.minX,floating ? "passed" : "FAILED")
                        DispatchQueue.main.asyncAfter(deadline:.now()+4) {
                            let edge = CGRect(x:safe.maxX-320,y:safe.minY+40,width:305,height:500)
                            let side = PanelDock.settle(edge,in:safe)
                            self.treeDock.place(side,origin:edge.origin)
                            self.view.setNeedsLayout(); self.view.layoutIfNeeded()
                            let docked = side == .right && abs(self.panel.frame.maxX-(safe.maxX-7)) < 1 && self.navigator.frame.maxX < self.panel.frame.minX
                            print("MeshWorks: dock right",self.panel.frame,"navigator",self.navigator.frame.maxX,docked ? "passed" : "FAILED")
                            DispatchQueue.main.asyncAfter(deadline:.now()+4) {
                                self.treeDock.place(saved.0,origin:saved.1)
                                self.view.setNeedsLayout()
                            }
                        }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksPROPS"), !self.treeChecked {
                    // Custom properties: save beside the (temp) demo file,
                    // reload, and show them in a drawing's title block.
                    self.treeChecked = true
                    var p = CustomProperties()
                    p.set("PartNo","MP-100"); p.set("Description","Demo plate"); p.set("Revision","C")
                    try? p.save(for:self.file)
                    CustomProperties.current = CustomProperties.load(for:self.file)
                    print("MeshWorks: custom properties",CustomProperties.current == p ? "round trip passed" : "FAILED",CustomProperties.current.titleLine ?? "-")
                    DispatchQueue.main.asyncAfter(deadline:.now()+2) { DrawingEditor.showAutoDimensions(self.part,from:self) }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksAUTODIMS"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+2) { DrawingEditor.showAutoDimensions(self.part,from:self) }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksMOTION"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+2) { AssemblyEditor.checkMotion(from:self) }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksNEWMENUS"), !self.treeChecked {
                    self.treeChecked = true
                    // Collect every menu title reachable from buttons on screen,
                    // with the sheet metal step selected, and check today's items.
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        func titles(_ e:UIMenuElement) -> [String] {
                            if let m = e as? UIMenu { return [m.title]+m.children.flatMap(titles) }
                            if let a = e as? UIAction { return [a.title] }
                            return []
                        }
                        func menus(_ v:UIView) -> [String] {
                            ((v as? UIButton)?.menu.map(titles) ?? [])+v.subviews.flatMap(menus)
                        }
                        let sheet = self.part.firstIndex { $0.sheet != nil }
                        self.canvas.selected = sheet
                        // On a narrow (folded) screen the Design Tree starts closed.
                        if self.panel.isHidden { self.toggleHistory() }
                        self.bars()
                        DispatchQueue.main.asyncAfter(deadline:.now()+1.5) {
                            let found = Set(menus(self.view)+(self.presentedViewController.map { menus($0.view) } ?? [])+(self.view.window.map(menus) ?? []))
                            let expected = ["Knit visible surfaces into solid","Trim by plane","Trim by sketch outline","Trim by surface","Edit surface…",
                                            "Side flange…","Cut on flat pattern…","Hem…","Edge flange…","Keep front side","Keep left side","Keep inside","Remove trim","3D Sketch (points)…","Structural member along it…","Swept boss/cut along 3D sketch","Sweep a sketch along it","Sketch fillet (corner arcs)…","Make lines (not a spline)","Dimensions (lengths and angles)…","Parallel to line 1","Perpendicular to line 1","Spline handles (tangent directions)…","3-point arcs","To the model","Normal to tapped face","Point relations","On tapped face","Custom Properties…","Relations","Along X","Along Z","No relation"]
                            let missing = expected.filter { !found.contains($0) }
                            print("MeshWorks: new menus",missing.isEmpty ? "passed" : "FAILED missing \(missing)","(\(found.count) titles)")
                        }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksCONVERT"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        self.convertStage(log:{ print("MeshWorks: convert check ·",$0) }) { t,body in DispatchQueue.main.asyncAfter(deadline:.now()+t,execute:body) }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksCONFIG"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        self.configurationStage(log:{ print("MeshWorks: configuration check ·",$0) }) { t,body in DispatchQueue.main.asyncAfter(deadline:.now()+t,execute:body) }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksSKTOOLS"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        self.sketchToolsStage(log:{ print("MeshWorks: sketch tools check ·",$0) }) { t,body in DispatchQueue.main.asyncAfter(deadline:.now()+t,execute:body) }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksRIB"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        self.ribStage(log:{ print("MeshWorks: rib check ·",$0) }) { t,body in DispatchQueue.main.asyncAfter(deadline:.now()+t,execute:body) }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksTHIN"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        self.thinStage(log:{ print("MeshWorks: thin check ·",$0) }) { t,body in DispatchQueue.main.asyncAfter(deadline:.now()+t,execute:body) }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksUPTOBODY"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        self.upToBodyStage(log:{ print("MeshWorks: up to body check ·",$0) }) { t,body in DispatchQueue.main.asyncAfter(deadline:.now()+t,execute:body) }
                    }
                }
                if let k = ProcessInfo.processInfo.arguments.firstIndex(of:"-MeshWorksSHOW"), k+1 < ProcessInfo.processInfo.arguments.count, !self.treeChecked {
                    // Opens one editor for a look: loft, sweep or boolean.
                    self.treeChecked = true
                    let what = ProcessInfo.processInfo.arguments[k+1]
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        switch what {
                        case "loft": self.beginLoft()
                        case "sweep": self.beginSweep()
                        case "jog":
                            let flat = SheetMetal(path:[P(0,0),P(100,0)],thickness:2,radius:2)
                            if let sheet = flat.jogged(at:30,offset:12)?.bent(at:85,degrees:-90), let loop = sheet.outline {
                                var f = Feature(width:1,height:1,depth:40); f.sheet = sheet; f.sketch = Sketch(loop); f.plane = .front
                                self.commit([f])
                            }
                        case "ahole":
                            var h = Feature(shape:.circle,width:8,offset:20,depth:-20,cut:true); h.endCondition = .through
                            h.hole = HoleSpec(kind:.simple,diameter:8,recess:1,near:[.counterbore(16,6)],far:[.countersink(18,angle:90,to:8)])
                            self.commit([Feature(width:50,height:40,depth:20),h])
                        case "parting": self.addPartingLine(pull:V(0,0,1))
                        case "tooling":
                            var box = Feature(width:40,height:20,depth:10); box.draft = 5
                            if let steps = ToolingSplit.steps(for:[box],pullUp:true,at:0,margin:10) {
                                var lift = Feature(); lift.uid = UUID(); lift.body = steps[2].uid
                                lift.bodyMove = BodyMove(translation:V(0,0,35))
                                self.commit([box]+steps+[lift])
                            }
                        case "decal":
                            let badge = UIGraphicsImageRenderer(size:CGSize(width:400,height:200)).image { ctx in
                                UIColor.systemOrange.setFill(); UIBezierPath(roundedRect:CGRect(x:0,y:0,width:400,height:200),cornerRadius:40).fill()
                                ("MESHWORKS" as NSString).draw(at:CGPoint(x:38,y:62),withAttributes:[.font:UIFont.boldSystemFont(ofSize:58),.foregroundColor:UIColor.white])
                            }
                            let b = self.solidFaces.bounds
                            var steps = self.part
                            if let png = Editor.decalPNG(badge) {
                                for (point,normal) in [(V(b.low.x+16,b.low.y+10,b.high.z == 0 ? 0 : 8),V(0,0,1)),(V((b.low.x+b.high.x)/2,b.low.y,4),V(0,-1,0))] {
                                    if let d = Decal.placed(png:png,at:point,normal:normal,width:point.z == 4 ? 28 : 20,aspect:0.5) { var f = Feature(); f.uid = UUID(); f.decal = d; steps.append(f) }
                                }
                            }
                            self.commit(steps)
                        case "sensor":
                            var a = Feature(); a.uid = UUID(); a.sensor = Sensor(kind:.volume,limit:20000)
                            var b = Feature(); b.uid = UUID(); b.sensor = Sensor(kind:.sizeX,limit:200)
                            self.commit(self.part+[a,b])
                        case "boolean":
                            let id = UUID()
                            self.commit(self.part+[Feature(plane:.top,width:30,height:20,depth:18,uid:id,body:id)])
                            DispatchQueue.main.asyncAfter(deadline:.now()+3) { self.combineBody() }
                        default: break
                        }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksMATE"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        self.mateStage(log:{ print("MeshWorks: mate check ·",$0); fflush(stdout) }) { t,body in DispatchQueue.main.asyncAfter(deadline:.now()+t,execute:body) }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksDIRTWO"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        self.direction2Stage(log:{ print("MeshWorks: direction 2 check ·",$0) }) { t,body in DispatchQueue.main.asyncAfter(deadline:.now()+t,execute:body) }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksREVOLVE"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        self.revolveStage(log:{ print("MeshWorks: revolve check ·",$0) }) { t,body in DispatchQueue.main.asyncAfter(deadline:.now()+t,execute:body) }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksEXTRUDE"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        self.extrudeStage(log:{ print("MeshWorks: extrude check ·",$0) }) { t,body in DispatchQueue.main.asyncAfter(deadline:.now()+t,execute:body) }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeasureCheck"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+3) {
                        self.measureStage(log:{ print("MeshWorks: measure check ·",$0) }) { t,body in DispatchQueue.main.asyncAfter(deadline:.now()+t,execute:body) }
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("-TreeCheck"), !self.treeChecked {
                    self.treeChecked = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+4) { self.treeCheck() }
                }
                if ProcessInfo.processInfo.arguments.contains("-MeshWorksDemo") {
                    let start = Date(), mesh = IndexedMesh(faces), package = faces.threeMF(name:"Demo")
                    print("MeshWorks: 3MF export",mesh.isClosed ? "closed" : "open",mesh.triangles.count,"triangles,",package.count,"bytes in",Int(Date().timeIntervalSince(start)*1000),"ms")
                }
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
        if (name == "Apply" || name == "Sketch" || name == "Done" || (icon == "list.bullet.indent" && !panel.isHidden)) {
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
        showsCommandTabs = false
        defer {
            view.setNeedsLayout()
            if !panel.isHidden { panel.show(self) }
            // A mate in progress keeps its prompt in the hint (no alert to dismiss).
            if let first = mateFirst { hint.text = "Mate · face to move picked\(first.pick.isCylinder ? " (round)" : "") · tap the face to mate it to" }
            else if mateMode { hint.text = "Mate · tap the face to move" }
        }
        titleLabel.text = "‹  " + file.deletingPathExtension().lastPathComponent
        header.addArrangedSubview(titleLabel)
        button("","arrow.uturn.backward",header,history.isEmpty ? nil : { e in
            e.future.append(e.part); e.commit(e.history.removeLast(),record:false)
        })
        button("","arrow.uturn.forward",header,future.isEmpty ? nil : { e in
            e.history.append(e.part); e.commit(e.future.removeLast(),record:false)
        })
        button("Tree","list.bullet.indent",header) { e in e.toggleHistory() }
        (header.arrangedSubviews.last as? UIButton)?.accessibilityLabel = "Design Tree"
        (header.arrangedSubviews.last as? UIButton)?.isEnabled = pending == nil && canvas.sketch == nil
        button("","ellipsis.circle",header,menu:[
            UIMenu(options:.displayInline,children:[
                UIAction(title:"Projects",image:UIImage(systemName:"square.grid.2x2")) { [weak self] _ in self?.navigationController?.popViewController(animated:true) },
                UIMenu(title:"File",image:UIImage(systemName:"doc"),children:[
                    item("New part") { $0.openCopy([],at:$0.freshFile()) },
                    item("Open part…") { e in
                        let picker = UIDocumentPickerViewController(forOpeningContentTypes:[UTType(filenameExtension:"meshworks") ?? .data],asCopy:false)
                        picker.directoryURL = .documentsDirectory
                        picker.delegate = e
                        e.present(picker,animated:true)
                    },
                    item("Save as…") { $0.saveAs() },
                    item("Import DXF or IGES profile…") { $0.chooseDXF() }
                ]),
                UIMenu(title:"Export & Share",image:UIImage(systemName:"square.and.arrow.up"),children:exportItems())
            ]),
            UIMenu(options:.displayInline,children:[bodyMenu(),configurationMenu(),assemblyMenu()]),
            UIMenu(title:"Evaluate",image:UIImage(systemName:"eye.trianglebadge.exclamationmark"),children:[
                UIAction(title:"Draft analysis…",image:UIImage(systemName:"arrow.up.and.down.square"),state:{ if case .draft = canvas.analysis { return .on }; return .off }()) { [weak self] _ in self?.askDraftAnalysis() },
                UIAction(title:"Parting line…",image:UIImage(systemName:"square.split.1x2")) { [weak self] _ in self?.askPartingLine() },
                UIAction(title:"Tooling split (core and cavity)…",image:UIImage(systemName:"square.stack.3d.down.right")) { [weak self] _ in self?.askToolingSplit() },
                UIAction(title:"Zebra stripes",image:UIImage(systemName:"line.3.horizontal"),state:canvas.analysis == .zebra ? .on : .off) { [weak self] _ in
                    guard let self else { return }
                    canvas.analysis = canvas.analysis == .zebra ? nil : .zebra
                    bars()
                },
                UIAction(title:"Curvature map",image:UIImage(systemName:"circle.lefthalf.filled"),state:canvas.analysis == .curvature ? .on : .off) { [weak self] _ in
                    guard let self else { return }
                    canvas.analysis = canvas.analysis == .curvature ? nil : .curvature
                    bars()
                },
                UIAction(title:"Clear analysis",image:UIImage(systemName:"xmark.circle"),attributes:canvas.analysis == nil ? .disabled : []) { [weak self] _ in self?.canvas.analysis = nil; self?.bars() }
            ]),
            UIAction(title:"Document Properties…",image:UIImage(systemName:"ruler")) { [weak self] _ in self?.documentProperties() },
            UIAction(title:"Custom Properties…",image:UIImage(systemName:"tag")) { [weak self] _ in self?.customProperties() }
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
        info.text = "\(part.count) steps   ·   \(DocumentUnits.current.volume(Double(canvas.volume)))   ·   \(canvas.snap ? "1 mm snap" : "Free")"
        if let isolatedBody {
            info.text = "Isolated · "+part.bodyLayout.name(isolatedBody)+" · "+DocumentUnits.current.volume(Double(canvas.volume))
        } else if solidIDs.count > 1 {
            info.text = "\(solidIDs.count) bodies · \(part.count) steps · Σ "+DocumentUnits.current.volume(Double(canvas.volume))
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
                    // Full screen: a page sheet would take a downward drag on
                    // the model as a swipe to dismiss.
                    let nav = UINavigationController(rootViewController:editor)
                    nav.modalPresentationStyle = .fullScreen
                    e.present(nav,animated:true)
                }
            }
            var featureTools:[UIMenuElement] = [item("Measure") { $0.measurePart() },item("Mass properties") { $0.inspectMass(f.bodyID) }]
            if faceStart != nil { featureTools.insert(item("Convert Entities (face → sketch)") { $0.convertEntities() },at:0) }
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
                if f.shell != nil { featureTools.append(item("Shell thickness per side…") { $0.askShellSides(i) }) }
            }
            if activeConfigurationName != nil && f.uid != nil {
                featureTools.append(item("Configure dimension…") { $0.askConfigDimension(i) })
            }
            if f.weld != nil {
                featureTools.append(item("Weldment cut list (CSV)") { $0.shareCutList() })
                featureTools.append(item("End caps…") { $0.askEndCaps(i) })
                featureTools.append(item("Gussets…") { $0.askGussets(i) })
            }
            if let sheet = f.sheet {
                featureTools.append(item(String(format:"Flat pattern DXF (%.2f × %.2f mm)",sheet.flatLength,abs(f.depth))) { $0.shareFlatPattern(i) })
                featureTools.append(item("Sheet metal parameters…") { $0.askSheetMetal(editing:i) })
                featureTools.append(item(sheet.flattened == true ? "Fold (show formed)" : "Flatten (show flat pattern)") { e in
                    var next = e.part
                    var spec = sheet
                    spec.flattened = sheet.flattened == true ? nil : true
                    guard let loop = spec.outline else { return }
                    next[i].sheet = spec
                    next[i].sketch = Sketch(loop)
                    guard next[i].valid else { e.message("This sheet can't be shown flat."); return }
                    e.commit(next,fit:true)
                })
                featureTools.append(item("Edge flange…") { $0.askEdgeFlange(i) })
                featureTools.append(item("Sketched bend…") { $0.askSheetBend(i,jog:false) })
                featureTools.append(item("Jog…") { $0.askSheetBend(i,jog:true) })
                featureTools.append(item("Hem…") { $0.askHem(i) })
                featureTools.append(item("Side flange…") { $0.askSideFlange(i) })
                featureTools.append(item("Cut on flat pattern…") { $0.askFlatCut(i) })
            }
            if f.treatment?.corners.values.contains(where:{ $0.kind == .fillet }) == true {
                featureTools.append(item("Variable-radius corner fillets…") { $0.askVariableFillet(i) })
            }
            if f.shape == .rectangle && f.sketch == nil && !f.isReference {
                featureTools.append(item(f.fullRound == true ? "Remove full-round fillet" : "Full-round fillet (end face)") { e in
                    var next = e.part
                    next[i].fullRound = f.fullRound == true ? nil : true
                    guard next[i].valid else { e.message("Full round needs a plain rectangle extrusion (no other fillets, chamfers, draft or shell) deeper than half its narrow side."); return }
                    e.commit(next)
                })
            }
            if f.flex != nil {
                featureTools.append(item("Edit flex…") { $0.askFlex(editing:i) })
            }
            if f.shape == .circle && f.sketch == nil && !f.cut && f.depth > 0 && !f.isSketch && f.revolution == nil && f.loft == nil && f.sweepPath == nil {
                featureTools.append(item(f.mountingBoss == nil ? "Mounting boss (hole and gussets)…" : "Edit mounting boss…") { $0.askMountingBoss(i) })
                if f.mountingBoss != nil {
                    featureTools.append(item("Remove mounting boss extras") { e in var p = e.part; p[i].mountingBoss = nil; e.commit(p) })
                }
            }
            if f.snapHook != nil {
                featureTools.append(item("Edit snap hook…") { $0.askSnapHook(editing:i) })
            }
            if f.bodyMove != nil {
                featureTools.append(item("Edit move/copy…") { $0.askMoveBody(editing:i) })
            }
            if f.dome != nil {
                featureTools.append(item("Remove dome") { e in var p = e.part; p[i].dome = nil; e.commit(p) })
            } else if !f.cut && f.depth > 0 && !f.isSketch && f.mesh == nil && f.revolution == nil && f.wrap == nil {
                featureTools.append(item("Dome…") { $0.askDome(i) })
            }
            if f.layoutOptions.points != nil {
                featureTools.append(item("Remove sketch pattern") { e in var p = e.part; p[i].editPattern { $0.points = nil; $0.skipped = [] }; e.commit(p) })
            } else if !f.isSketch && f.patternArc == nil && f.count == 1 && f.mesh == nil {
                featureTools.append(item("Pattern at sketch points…") { $0.askSketchPattern(i,fill:false) })
                featureTools.append(item("Table driven pattern (typed X, Y)…") { $0.askTablePattern(i) })
                featureTools.append(item("Fill pattern inside sketch…") { $0.askSketchPattern(i,fill:true) })
                featureTools.append(item("Pattern along curve…") { $0.askCurvePattern(i) })
            }
            if f.loft != nil {
                featureTools.append(f.guide != nil
                    ? item("Remove width guide") { e in var p = e.part; p[i].guide = nil; e.commit(p) }
                    : item("Width guide from sketch…") { $0.askGuide(i,depth:false) })
                featureTools.append(f.guideY != nil
                    ? item("Remove depth guide") { e in var p = e.part; p[i].guideY = nil; e.commit(p) }
                    : item("Depth guide from sketch…") { $0.askGuide(i,depth:true) })
                // Direction 2 curves: any earlier 3D sketch the surface passes through.
                let curves = part.indices.filter { $0 < i && part[$0].sketch3D != nil && part[$0].uid != nil && !(f.guideRefs ?? []).contains(part[$0].uid!) }
                if !curves.isEmpty && (f.guideRefs?.count ?? 0) < 4 {
                    featureTools.append(UIMenu(title:"Direction 2 curve (3D sketch)",children:curves.map { j in
                        item(treeName(j)) { e in
                            var p = e.part
                            p[i].guideRefs = (p[i].guideRefs ?? [])+[p[j].uid!]
                            guard p[i].valid, p.supported() != nil else { e.message("That 3D sketch can't guide this loft."); return }
                            e.commit(p)
                        }
                    }))
                }
                if f.guideRefs != nil {
                    featureTools.append(item("Remove Direction 2 curves") { e in var p = e.part; p[i].guideRefs = nil; e.commit(p) })
                }
            }
            if let sections = f.loft {
                featureTools.append(item(f.boundary == true ? "Straight loft (no smoothing)" : "Boundary (smooth blend)") { e in
                    guard f.boundary == true || sections.count >= 2 else { e.message("Boundary needs at least three sections. Add a section to the loft first."); return }
                    var p = e.part; p[i].boundary = f.boundary == true ? nil : true; e.commit(p)
                })
            }
            if solidIDs.count > 1 {
                featureTools.append(item("Combine bodies") { $0.combineBody(f.bodyID) })
            }
            if f.boolean == nil {
                featureTools.append(item(f.mirror == nil ? "Mirror" : "Edit mirror") { e in e.edit(f,i); e.direct?.startMirror() })
                featureTools.append(item("Duplicate") { $0.edit(f) })
            }
            // Group the long tool list: face tools first, then Modify and
            // Inspect submenus, then the feature's own actions.
            func title(_ e:UIMenuElement) -> String { (e as? UIAction)?.title ?? (e as? UIMenu)?.title ?? "" }
            let faceTools = featureTools.filter { e in ["Convert","Hole on face","Quick edge"].contains { title(e).hasPrefix($0) } }
            let inspectTools = featureTools.filter { ["Measure","Mass properties","Export sketch DXF"].contains(title($0)) }
            let modifyTools = featureTools.filter { e in !faceTools.contains { $0 === e } && !inspectTools.contains { $0 === e } }
            let delete = UIAction(title:"Delete feature",image:UIImage(systemName:"trash"),attributes:.destructive) { [weak self] _ in
                guard let self else { return }
                var p = part; p.remove(at:i); commit(p)
            }
            var grouped:[UIMenuElement] = []
            if !faceTools.isEmpty { grouped.append(UIMenu(title:"Selected face",options:.displayInline,children:faceTools)) }
            if !modifyTools.isEmpty { grouped.append(UIMenu(title:"Modify",image:UIImage(systemName:"slider.horizontal.3"),children:modifyTools)) }
            grouped.append(UIMenu(title:"Inspect",image:UIImage(systemName:"ruler"),children:inspectTools))
            grouped.append(UIMenu(options:.displayInline,children:[
                item("Rename") { $0.renameStep(i) },
                item(f.suppressed ? "Unsuppress" : "Suppress") { e in
                    var p = e.part; p[i].suppressed.toggle(); e.commit(p)
                },
                delete
            ]))
            button("More","ellipsis.circle",actions,menu:grouped)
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
            showsCommandTabs = true
            commandTabs.selectedSegmentIndex = commandTab
            commandBar()
        }
    }
    /// Command buttons for the selected tab, like the SolidWorks CommandManager.
    func commandBar() {
        let revolve = Feature(plane:plane,center:P(15,0),width:14,height:20,revolution:360)
        var revolveCut = Feature(plane:plane,center:P(15,0),width:6,height:10,revolution:360)
        revolveCut.cut = true
        switch commandTab {
        case 1:
            button("Sketch","pencil.and.outline",actions) { $0.newSketch(on:$0.plane) }
            for shape in Profile.allCases {
                let icon = ["Rectangle":"rectangle","Circle":"circle","Slot":"capsule","Hexagon":"hexagon","Ellipse":"oval"][shape.rawValue] ?? "square"
                button(shape.rawValue,icon,actions) { $0.startSketch(shape) }
            }
            button("Plane","square.on.square.dashed",actions,menu:Plane.allCases.map { p in
                item("Offset from \(p.rawValue)…") { $0.addPlane(from:Feature(plane:p),title:p.rawValue+" Plane") }
            })
            button("More","ellipsis.circle",actions,menu:profiles())
        case 2:
            button("Measure","ruler",actions) { $0.measurePart() }
            button("Mass","scalemass",actions) { $0.inspectMass() }
            button("Sensor","gauge.with.dots.needle.33percent",actions) { $0.askSensor() }
            button("Section","square.split.diagonal",actions) { $0.beginSection() }
            button("Equations","function",actions) { $0.openEquations() }
            button("Units","ruler.fill",actions) { $0.documentProperties() }
            button("Export","square.and.arrow.up",actions,menu:exportItems())
        default:
            button("Extrude","plus.square",actions) { $0.edit(Feature(plane:$0.plane)) }
            button("Revolve","arrow.triangle.2.circlepath",actions) { $0.edit(revolve) }
            button("Sweep","point.topleft.down.to.point.bottomright.curvepath",actions) { $0.beginSweep() }
            button("Loft","square.3.layers.3d",actions) { $0.beginLoft() }
            button("Cut","minus.square",actions) { $0.edit(Feature(shape:.circle,plane:$0.plane,width:10,offset:-1,depth:30,cut:true)) }
            button("Rev Cut","arrow.triangle.2.circlepath.circle",actions) { $0.edit(revolveCut) }
            button("Hole","circle.dotted",actions) { e in e.beginHole(Feature(plane:e.plane),hit:.zero,planeOnly:true) }
            button("Mate","link",actions) { e in
                e.mateMode = true; e.mateFirst = nil
                e.bars()
            }
            button("More","square.stack.3d.up",actions,menu:[
                item("New body") { $0.newBody() },
                item("Combine bodies (Union, Subtract, Intersect)") { $0.combineBody() },
                item("Flex (twist, taper, bend)…") { $0.askFlex() },
                item("Move/Copy body…") { $0.askMoveBody() },
                item("Split body by plane…") { $0.askSplitBody() },
                item("Mirror body…") { $0.askBodyOp(.mirror) },
                item("Pattern body (linear)…") { $0.askBodyOp(.linear) },
                item("Pattern body (circular)…") { $0.askBodyOp(.circular) },
                item("Scale body…") { $0.askBodyOp(.scale) },
                item("Delete body") { $0.askBodyOp(.delete) },
                item("Insert part…") { $0.askInsertPart() },
                item("Insert library feature…") { $0.askInsertLibraryFeature() },
                item("Point deform…") { $0.askDeform() }
            ])
        }
    }
    func exportItems() -> [UIAction] {
        [item("Drawing · PDF / DXF") { e in e.openDrawing(e.file.deletingPathExtension().lastPathComponent,faces:e.canvas.faces,features:e.part) },
         item("Hole schedule · CSV") { $0.shareHoleSchedule() },
         item(isolatedBody == nil ? "Export STL" : "Export isolated STL") { $0.share(true) },
         item("STEP solid") { $0.shareMesh("step") },
         item("IGES edges (wireframe)") { $0.shareMesh("igs") },
         item("3MF for printing") { $0.shareMesh("3mf") },
         item("OBJ mesh") { $0.shareMesh("obj") },
         item("USDZ (AR, Reality Composer)") { $0.shareMesh("usdz") },
         item("View in AR") { $0.shareMesh("usdz",preview:true) },
         item("Share editable part") { $0.share(false) },
         item("Save bodies as parts") { $0.saveBodies() }]
    }
    func profiles() -> [UIAction] {
        [item("Import DXF profile") { $0.chooseDXF() },item("Text sketch…") { $0.askTextSketch() },item("Line & arc sketch") { e in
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
    /// Displayed faces minus surface bodies (exports are solids only).
    var solidFaces:[Face] { canvas.faces.filter { $0.bodySlot != Face.surfaceSlot } }
    func shareMesh(_ ext:String,preview:Bool = false) {
        guard !solidFaces.isEmpty else { message("Add a solid before exporting."); return }
        let name = file.deletingPathExtension().lastPathComponent
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name).appendingPathExtension(ext)
        let faces = solidFaces, colors = part.appearanceColors, decals = part.compactMap { $0.suppressed ? nil : $0.decal }
        info.text = "Preparing \(ext.uppercased())…"
        worker.async { [weak self] in
            let result = Result { try (ext == "obj" ? faces.obj(name:name) : ext == "igs" ? faces.iges(name:name) : ext == "step" ? faces.step(name:name) : ext == "usdz" ? faces.usdz(name:name,colors:colors,decals:decals) : faces.threeMF(name:name,colors:colors)).write(to:url,options:.atomic) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.bars()
                switch result {
                case .success where preview:
                    // AR Quick Look: place the part (real size) in the room.
                    let ql = QLPreviewController()
                    self.arPreviewURL = url
                    ql.dataSource = self
                    self.present(ql,animated:true)
                case .success:
                    let sheet = UIActivityViewController(activityItems:[url],applicationActivities:nil)
                    sheet.popoverPresentationController?.sourceView = self.header
                    self.present(sheet,animated:true)
                case .failure(let error): self.message(error.localizedDescription)
                }
            }
        }
    }
    func share(_ stl:Bool) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(stl ? "Part.stl" : "Part.meshworks")
        do {
            if stl && canvas.faces.isEmpty { message("Add a solid before exporting."); return }
            try (stl ? solidFaces.stl() : JSONEncoder().encode(part)).write(to:url,options:.atomic)
            let sheet = UIActivityViewController(activityItems:[url],applicationActivities:nil)
            sheet.popoverPresentationController?.sourceView = header
            present(sheet,animated:true)
        } catch { message(error.localizedDescription) }
    }
}

extension Editor: UIDocumentPickerDelegate {
    func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        guard let url = urls.first else { return }
        if ["dxf","igs","iges"].contains(url.pathExtension.lowercased()) { importDXF(url); return }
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

extension Editor: QLPreviewControllerDataSource {
    func numberOfPreviewItems(in controller:QLPreviewController) -> Int { arPreviewURL == nil ? 0 : 1 }
    func previewController(_ controller:QLPreviewController,previewItemAt index:Int) -> QLPreviewItem { (arPreviewURL ?? URL(fileURLWithPath:"/")) as NSURL }
}
