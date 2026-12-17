import MetalKit
import UniformTypeIdentifiers

extension Editor {
    func chooseDXF() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes:["dxf","igs","iges"].compactMap { UTType(filenameExtension:$0) },asCopy:true)
        picker.delegate = self
        present(picker,animated:true)
    }
    func importDXF(_ url:URL) {
        let base = canvas.sketch ?? faceStart ?? Feature(plane:plane)
        let screen = DXFEditor(base:base,worker:worker)
        screen.done = { [weak self] steps in
            guard let self else { return }
            if steps.count == 1,let profile = steps.first {
                stage(profile)
                canvas.fit(points:profile.outline.map { profile.map(V($0.x,$0.y,profile.offset)) })
            } else {
                isolatedBody = nil
                commit(part+steps,fit:true)
            }
        }
        present(screen,animated:true) { screen.load(url) }
    }
    func shareProfile(_ feature:Feature) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Sketch.dxf")
        do {
            try feature.profileDXF(units:.document).write(to:url,options:.atomic)
            let sheet = UIActivityViewController(activityItems:[url],applicationActivities:nil)
            sheet.popoverPresentationController?.sourceView = actions
            present(sheet,animated:true)
        } catch { message(error.localizedDescription) }
    }
}

final class DXFEditor:UIViewController {
    private let base:Feature
    private let worker:DispatchQueue
    private let canvas = try! Viewport(gpu:MTLCreateSystemDefaultDevice()!)
    private let bar = UIStackView(),footer = UIStackView(),status = UILabel()
    private let back = UIButton(type:.system),proceed = UIButton(type:.system)
    private let units = UIButton(type:.system),layers = UIButton(type:.system)
    private let origin = UIButton(type:.system),all = UIButton(type:.system),fit = UIButton(type:.system)
    private let depth = UIButton(type:.system),reverse = UIButton(type:.system)
    private var file:DXFDrawing?
    private var unit = DXFDrawing.Units.mm
    private var centered = false
    private var layer:String?
    private var contours = DXFContours(ignored:0)
    private var selected = Set<Int>()
    private var visible:[Int] { contours.profiles.indices.filter { layer == nil || contours.profiles[$0].layer == layer } }
    private var proposed:[Feature]?
    private var height:Float
    private var busy = false
    private var start = P.zero
    var done:(([Feature])->Void)?
    #if DEBUG
    var onLoaded:(()->Void)?
    var onBuilt:(()->Void)?
    #endif

    init(base:Feature,worker:DispatchQueue) {
        self.base = base
        self.worker = worker
        height = base.depth
        super.init(nibName:nil,bundle:nil)
        modalPresentationStyle = .fullScreen
    }
    required init?(coder:NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .light
        view.addSubview(canvas)
        canvas.snap = false
        canvas.sketch = base
        for (stack,buttons) in [(bar,[back,units,layers,depth,reverse,proceed]),(footer,[origin,all,fit])] {
            stack.backgroundColor = .white
            stack.layer.cornerRadius = 23
            stack.layer.shadowOpacity = 0.12
            stack.layer.shadowRadius = 6
            stack.distribution = .fillEqually
            stack.isLayoutMarginsRelativeArrangement = true
            stack.insetsLayoutMarginsFromSafeArea = false
            stack.layoutMargins = .init(top:2,left:5,bottom:2,right:5)
            for b in buttons {
                b.titleLabel?.font = .systemFont(ofSize:14,weight:.semibold)
                b.titleLabel?.adjustsFontSizeToFitWidth = true
                b.titleLabel?.minimumScaleFactor = 0.72
                stack.addArrangedSubview(b)
            }
            view.addSubview(stack)
        }
        back.setImage(UIImage(systemName:"xmark"),for:.normal)
        back.accessibilityLabel = "Cancel DXF import"
        proceed.tintColor = .white
        proceed.setTitleColor(.white,for:.normal)
        proceed.setTitleColor(.white.withAlphaComponent(0.55),for:.disabled)
        proceed.layer.cornerRadius = 20
        proceed.backgroundColor = .systemBlue
        layers.showsMenuAsPrimaryAction = true
        units.showsMenuAsPrimaryAction = true
        fit.setTitle("Fit",for:.normal)
        reverse.setTitle("Reverse",for:.normal)
        status.backgroundColor = UIColor(white:0.1,alpha:0.92)
        status.layer.cornerRadius = 16
        status.clipsToBounds = true
        status.textColor = .white
        status.font = .monospacedDigitSystemFont(ofSize:13,weight:.medium)
        status.numberOfLines = 3
        status.textAlignment = .center
        status.adjustsFontSizeToFitWidth = true
        status.minimumScaleFactor = 0.72
        view.addSubview(status)
        bind(back) { e in
            if e.proposed != nil { e.showSketch() } else { e.dismiss(animated:true) }
        }
        bind(origin) { e in e.centered.toggle(); e.convert() }
        bind(all) { e in e.selected = e.selected.count == e.visible.count ? [] : Set(e.visible); e.draw() }
        bind(fit) { $0.fitProfiles() }
        bind(proceed) { $0.advance() }
        bind(depth) { $0.editDepth() }
        bind(reverse) { e in e.build(-e.height) }
        loading("Reading DXF…")
    }
    private func bind(_ b:UIButton,_ action:@escaping(DXFEditor)->Void) {
        b.addAction(UIAction { [weak self] _ in if let self { action(self) } },for:.touchUpInside)
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaLayoutGuide.layoutFrame,w = min(396,safe.width-14)
        canvas.frame = view.bounds
        canvas.workingBounds = CGRect(x:safe.minX+8,y:safe.minY+62,width:safe.width-16,height:max(90,safe.height-(proposed == nil ? 196 : 142)))
        bar.frame = CGRect(x:safe.midX-w/2,y:safe.minY+6,width:w,height:48)
        footer.frame = CGRect(x:safe.midX-w/2,y:safe.maxY-54,width:w,height:48)
        status.frame = CGRect(x:safe.midX-w/2,y:safe.maxY-(proposed == nil ? 124 : 72),width:w,height:62)
    }
    private func loading(_ message:String) {
        busy = true
        status.text = message
        for b in [units,layers,proceed,origin,all,fit,depth,reverse] { b.isEnabled = false }
        proceed.alpha = 0.35
        depth.isHidden = proposed == nil
        reverse.isHidden = proposed == nil
        back.isEnabled = proposed == nil
    }
    func load(_ url:URL) {
        worker.async { [weak self] in
            let result = Result { () throws -> DXFDrawing in
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize
                guard let size,size<=DXFDrawing.maxBytes else { throw DXFError.limit }
                let data = try Data(contentsOf:url,options:.mappedIfSafe)
                if ["igs","iges"].contains(url.pathExtension.lowercased()) {
                    return try DXFDrawing(data:Data(IGES.profileDXF(data).dxf.utf8))
                }
                return try DXFDrawing(data:data)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                switch result {
                case .success(let drawing): self.open(drawing)
                case .failure(let error): self.status.text = error.localizedDescription
                }
            }
        }
    }
    private func open(_ drawing:DXFDrawing) {
        file = drawing
        // A file without $INSUNITS is read in the document's unit, like SolidWorks.
        unit = drawing.units ?? .document
        convert()
    }
    private func convert() {
        guard let file else { return }
        loading("Finding closed contours…")
        let unit = unit,centered = centered
        worker.async { [weak self] in
            let result = Result { try file.contours(unit:unit,centered:centered) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.layer = nil
                switch result {
                case .success(let contours):
                    self.contours = contours
                    self.selected = contours.profiles.isEmpty ? [] : [0]
                    self.showSketch()
                    #if DEBUG
                    self.onLoaded?()
                    self.onLoaded = nil
                    #endif
                case .failure(let error):
                    self.contours = DXFContours(ignored:0)
                    self.selected.removeAll()
                    self.showSketch()
                    self.status.text = error.localizedDescription
                }
            }
        }
    }
    private func showSketch() {
        proposed = nil
        canvas.sketch = base
        canvas.display([],boundaries:[],volume:0)
        canvas.loopGesture = { [weak self] phase,p,scale in
            guard let self,!busy else { return }
            if phase == .began { start = p }
            if phase == .ended && length(start-p)*scale<6 { pick(p,scale:scale) }
        }
        draw()
        fitProfiles()
    }
    private func refresh() {
        busy = false
        let solid = proposed != nil
        for b in [units,layers,proceed,origin,all,fit,depth,reverse,back] { b.isEnabled = true }
        units.isHidden = solid
        layers.isHidden = solid
        footer.isHidden = solid
        depth.isHidden = !solid
        reverse.isHidden = !solid
        back.accessibilityLabel = solid ? "Return to contours" : "Cancel DXF import"
        back.setImage(UIImage(systemName:solid ? "chevron.left" : "xmark"),for:.normal)
        proceed.setTitle(solid ? nil : selected.count>1 ? "Preview" : "Edit",for:.normal)
        proceed.setImage(solid ? UIImage(systemName:"checkmark") : nil,for:.normal)
        proceed.setPreferredSymbolConfiguration(.init(pointSize:18,weight:.bold),forImageIn:.normal)
        proceed.accessibilityLabel = solid ? "Add imported body" : selected.count>1 ? "Preview imported body" : "Edit imported profile"
        proceed.isEnabled = !selected.isEmpty
        proceed.alpha = proceed.isEnabled ? 1 : 0.35
        view.setNeedsLayout()
        if solid {
            let u = DocumentUnits.current
            depth.setTitle(u.length(Double(height)),for:.normal)
            status.text = "New body · \(selected.count) contours\n"+u.volume(Double(canvas.volume))+" · Tap depth to edit"
            return
        }
        all.setTitle(selected.count == visible.count ? "Clear" : "Select all",for:.normal)
        origin.setTitle(centered ? "Centered" : "File origin",for:.normal)
        units.setTitle(unit.name+" ▾",for:.normal)
        units.menu = UIMenu(title:"File units",children:DXFDrawing.Units.allCases.map { value in
            UIAction(title:value.name,state:value == unit ? .on : .off) { [weak self] _ in self?.unit = value; self?.convert() }
        })
        layers.setTitle((layer ?? "Layers")+" ▾",for:.normal)
        let names:[String?] = [nil]+Set(contours.profiles.map(\.layer)).sorted().map { Optional($0) }
        layers.menu = UIMenu(children:names.map { name in
            UIAction(title:name ?? "All layers",state:layer == name ? .on : .off) { [weak self] _ in
                guard let self else { return }
                layer = name
                selected = Set(visible.prefix(1))
                draw()
                fitProfiles()
            }
        })
    }
    private func fitProfiles() {
        let path = visible.flatMap { contours.profiles[$0].path }
        if !path.isEmpty { canvas.fitLoop(path) }
    }
    private func pick(_ p:P,scale:Float) {
        var best:Float = 14/scale,id:Int?
        for i in visible {
            let path = contours.profiles[i].path
            for j in path.indices {
                let a = path[j],d = path[(j+1)%path.count]-a
                let t = min(1,max(0,dot(p-a,d)/max(1e-10,dot(d,d))))
                let distance = length(p-a-d*t)
                if distance<best { best = distance; id = i }
            }
        }
        guard let i = id ?? visible.last(where:{ contours.profiles[$0].contains(p) }) else { return }
        if !selected.insert(i).inserted { selected.remove(i) }
        draw()
    }
    private func draw() {
        refresh()
        let shown = visible
        canvas.guides = shown.flatMap { i -> [Viewport.Guide] in
            let world = contours.profiles[i].path.map { base.map(V($0.x,$0.y,base.offset)) }
            return world.indices.map { j in
                Viewport.Guide(a:world[j],b:world[(j+1)%world.count],group:i,highlighted:selected.contains(i))
            }
        }
        let ordered = selected.sorted()
        if ordered.count<=36 {
            canvas.profileFills = ordered.enumerated().map { n,i in
                let profile = contours.profiles[i]
                let nesting = ordered.prefix(n).filter { contours.profiles[$0].contains(profile.path[0]) }.count
                let points = profile.fill.map { base.map(V($0.x,$0.y,base.offset)) }
                let subtract = ordered.count == 1 ? base.cut : nesting%2 == 1
                return (points,subtract ? V(1,0.90,0.77) : V(0.73,0.87,1))
            }
        } else { canvas.profileFills = [] }
        let report = "\(selected.count) of \(shown.count) selected · \(contours.ignored) skipped"
        let hint = file?.units == nil ? "Check file units" : "Tap contours to toggle"
        status.text = shown.isEmpty ? "No closed profiles · Check units or try Centered" : report+"\n"+hint
        if selected.count>36 {
            status.text = "Choose up to 36 contours · Filter with Layers"
            proceed.isEnabled = false
            proceed.alpha = 0.35
        } else if selected.count == 1,let i = selected.first {
            let path = contours.profiles[i].path
            let size = path.reduce(path[0],simd_max)-path.reduce(path[0],simd_min)
            let u = DocumentUnits.current
            status.text = report+"\n"+u.length(Double(size.x),symbol:false)+" × "+u.length(Double(size.y))+" · "+hint
        }
    }
    private func advance() {
        guard !busy,!selected.isEmpty else { return }
        if let proposed {
            dismiss(animated:true) { self.done?(proposed) }
        } else if selected.count==1,let i = selected.first {
            let f = contours.profiles[i].placed(on:base)
            dismiss(animated:true) { self.done?([f]) }
        } else { build(height) }
    }
    private func editDepth() {
        let units = DocumentUnits.current
        let prompt = UIAlertController(title:"Depth (\(units.length.symbol))",message:nil,preferredStyle:.alert)
        prompt.addTextField { field in field.text = String(format:"%g",units.toDisplay(mm:Double(self.height))); field.keyboardType = .numbersAndPunctuation }
        prompt.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        prompt.addAction(UIAlertAction(title:"Preview",style:.default) { [weak self,weak prompt] _ in
            guard let self,let text = prompt?.textFields?.first?.text else { return }
            guard let value = units.parseLength(text).map({ Float($0) }),(0.01...5000).contains(abs(value)) else {
                status.text = "Enter a depth between "+units.length(0.01)+" and "+units.length(5000)+" in either direction."
                return
            }
            build(value)
        })
        present(prompt,animated:true)
    }
    private func build(_ value:Float) {
        loading("Building preview…")
        let loops = contours,ids = selected,reference = base
        worker.async { [weak self] in
            do {
                var seed = reference
                seed.support = nil // Use the already resolved plane in this isolated preview.
                let steps = try loops.newBody(ids,on:seed,depth:value)
                let faces = steps.rebuild()
                guard !faces.isEmpty else { throw DXFError.empty }
                let lines = faces.boundaries(),volume = faces.volume,normals = SurfaceNormals(faces)
                var linked = steps
                for i in linked.indices { linked[i].support = reference.support }
                let final = linked
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.proposed = final
                    self.height = value
                    self.canvas.loopGesture = nil
                    self.canvas.guides = []
                    self.canvas.profileFills = []
                    self.canvas.sketch = nil
                    self.canvas.display(faces,boundaries:lines,volume:volume,shading:normals)
                    self.canvas.orient()
                    self.refresh()
                    #if DEBUG
                    self.onBuilt?()
                    self.onBuilt = nil
                    #endif
                }
            } catch {
                DispatchQueue.main.async { [weak self] in self?.refresh(); self?.status.text = error.localizedDescription }
            }
        }
    }
}

#if DEBUG
extension DXFEditor {
    static func check(from host:Editor,completion:@escaping()->Void) {
        let screen = DXFEditor(base:Feature(depth:6),worker:host.worker)
        let sample = "0 SECTION 2 HEADER 9 $INSUNITS 70 4 0 ENDSEC 0 SECTION 2 ENTITIES 0 LWPOLYLINE 8 PLATE 90 4 70 1 10 -36 20 -18 10 36 20 -18 42 1 10 36 20 18 10 -36 20 18 42 1 0 CIRCLE 8 HOLES 10 -36 20 0 40 7 0 CIRCLE 8 HOLES 10 36 20 0 40 7 0 CIRCLE 8 HOLES 10 0 20 0 40 11 0 LINE 10 50 20 20 11 54 21 20 0 TEXT 1 ignored 0 ENDSEC 0 EOF"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DXF-check.dxf")
        do { try Data(sample.replacingOccurrences(of:" ",with:"\n").utf8).write(to:url,options:.atomic) }
        catch { print("MeshWorks: DXF fixture failed"); completion(); return }
        func capture(_ name:String,_ next:@escaping ()->Void) {
            screen.view.layoutIfNeeded()
            screen.canvas.framebufferOnly = false
            screen.canvas.capture = { image in
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let shot = UIGraphicsImageRenderer(bounds:screen.view.bounds,format:format).image { context in
                    image.draw(in:screen.canvas.frame)
                    for v in [screen.bar,screen.footer,screen.status] as [UIView] where !v.isHidden {
                        context.cgContext.saveGState()
                        context.cgContext.translateBy(x:v.frame.minX,y:v.frame.minY)
                        v.layer.render(in:context.cgContext)
                        context.cgContext.restoreGState()
                    }
                }
                try? shot.pngData()?.write(to:FileManager.default.temporaryDirectory.appendingPathComponent(name+".png"))
                screen.canvas.framebufferOnly = true
                next()
            }
            screen.canvas.setNeedsDisplay()
        }
        host.present(screen,animated:false) {
            screen.onLoaded = {
                let valid = screen.contours.profiles.count==4 && screen.contours.ignored==2 && screen.selected == [0]
                screen.pick(P(-36,0),scale:5)
                let tapped = screen.selected.count == 2
                screen.all.sendActions(for:.touchUpInside)
                print("MeshWorks: DXF contours and picking",valid && tapped && screen.selected.count==4 ? "passed" : "failed")
                capture("dxf-profiles") {
                    screen.onBuilt = {
                        let ok = screen.proposed?.map(\.cut) == [false,true,true,true] && screen.canvas.volume>17000 && screen.canvas.volume<18000
                        print("MeshWorks: DXF preview",screen.canvas.volume,ok ? "passed" : "failed")
                        capture("dxf-body") {
                            screen.back.sendActions(for:.touchUpInside)
                            print("MeshWorks: DXF return",screen.proposed == nil && screen.selected.count == 4 ? "passed" : "failed")
                            screen.dismiss(animated:false,completion:completion)
                        }
                    }
                    screen.advance()
                }
            }
            screen.load(url)
        }
    }
}
#endif
