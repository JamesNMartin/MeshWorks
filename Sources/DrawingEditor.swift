import simd
import UIKit
import PDFKit
import CryptoKit

final class DrawingEditor: UIViewController, UIGestureRecognizerDelegate {
    private struct Settings: Codable {
        let name:String
        let paper:Drawing.Paper
        let revision:String
        let hidden:Bool
        let centers:Bool
        let overall:Bool
        let precision:Int
        let dimensions:[Drawing.Dimension]
        let callouts:[Drawing.Callout]
        let schedule:Bool?
        var section:Bool? = nil
        var detail:Bool? = nil
        var annotations:[Drawing.Annotation]? = nil
        var sectionAt:Float? = nil
        var detailAt:[Float]? = nil
        var holePositions:Bool? = nil
        var angles:[Drawing.AngleDimension]? = nil
        var auxiliary:[Float]? = nil
        var breakRange:[Float]? = nil
        var brokenOut:[Float]? = nil
    }
    /// Broken-out window: centre X/Z (% of the front view), size (% of its
    /// larger side) and depth (mm).
    private var brokenOutAt:[Float]?
    /// Auxiliary view direction (a face normal); nil = off.
    private var auxiliaryNormal: V?
    /// Detail circle: centre (fractions of the front view) and radius
    /// (fraction of its larger side); nil = automatic placement.
    private var detailAt:[Float]?
    /// Section cut position, 1–99 % of the part's depth from the front.
    private var sectionAt: Float = 0.5
    private let preview = PDFView()
    private let hint = UILabel()
    private let tool = UISegmentedControl(items:["Pan","Distance","Diameter","Angle"])
    private let spinner = UIActivityIndicatorView(style:.large)
    private let source:[Face]
    private let features:[Feature]
    private var drawing:Drawing
    private var key:String?
    private var edits = [Drawing]()
    private var pdf = Data()
    private var picks = [(DrawingView,P,P)]()
    private var circle: (DrawingView,Projection.Circle)?
    private var marks = [PDFAnnotation]()

    init(name:String,faces:[Face],features:[Feature] = [],bom:[Drawing.BOMItem] = []) {
        self.source = faces
        self.features = features
        self.drawing = Drawing(name:name,views:[])
        self.drawing.bom = bom
        self.drawing.properties = CustomProperties.current
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder:NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Drawing"
        overrideUserInterfaceStyle = .light
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem:.done,primaryAction:UIAction { [weak self] _ in self?.dismiss(animated:true) })
        preview.autoScales = true
        preview.displayMode = .singlePageContinuous
        preview.displaysPageBreaks = false
        preview.backgroundColor = .secondarySystemBackground
        let tap = UITapGestureRecognizer(target:self,action:#selector(tapped))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        preview.addGestureRecognizer(tap)
        tool.selectedSegmentIndex = 0
        tool.isEnabled = false
        tool.addAction(UIAction { [weak self] _ in self?.leaderFor = nil; self?.resetPicks() },for:.valueChanged)
        hint.font = .systemFont(ofSize:13,weight:.medium)
        hint.textAlignment = .center
        hint.adjustsFontSizeToFitWidth = true
        hint.text = "Projecting edges…"
        hint.heightAnchor.constraint(equalToConstant:32).isActive = true
        let stack = UIStackView(arrangedSubviews:[preview,hint,tool])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        view.addSubview(spinner)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:safe.leadingAnchor,constant:6),stack.trailingAnchor.constraint(equalTo:safe.trailingAnchor,constant:-6),stack.topAnchor.constraint(equalTo:safe.topAnchor),stack.bottomAnchor.constraint(equalTo:safe.bottomAnchor,constant:-6),spinner.centerXAnchor.constraint(equalTo:preview.centerXAnchor),spinner.centerYAnchor.constraint(equalTo:preview.centerYAnchor)])
        spinner.startAnimating()
        let faces = source, tree = features, title = drawing.name
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let projections = DrawingView.allCases.filter { $0 != .section && $0 != .detail }.map { Projection($0,faces:faces,features:tree) }
            let section = Projection.section(faces:faces)
            let holeRows = HoleSchedule(tree).rows
            // Annotations are specific to the exact model geometry. A changed
            // model gets a fresh sheet, so old dimensions cannot silently drift.
            var hash = SHA256()
            hash.update(data:Data(title.utf8))
            for face in faces { face.points.withUnsafeBytes { hash.update(bufferPointer:$0) } }
            let tag = "sheet."+Data(hash.finalize()).base64EncodedString()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.drawing.views = projections
                self.drawing.section = section
                self.drawing.detail = projections.first { $0.view == .front }.flatMap { Projection.detail(of:$0) }
                self.drawing.holeRows = holeRows
                self.key = tag
                if let data = UserDefaults.standard.data(forKey:tag),let stored = try? JSONDecoder().decode(Settings.self,from:data) {
                    self.drawing.name = stored.name
                    self.drawing.paper = stored.paper
                    self.drawing.hidden = stored.hidden
                    self.drawing.centers = stored.centers
                    self.drawing.revision = stored.revision
                    self.drawing.overall = stored.overall
                    self.drawing.precision = stored.precision
                    self.drawing.dimensions = stored.dimensions
                    self.drawing.callouts = stored.callouts
                    self.drawing.angles = stored.angles ?? []
                    self.drawing.showsHoleSchedule = stored.schedule ?? true
                    self.drawing.showsSection = stored.section ?? false
                    self.drawing.showsDetail = stored.detail ?? false
                    self.drawing.holePositions = stored.holePositions ?? false
                    self.drawing.annotations = stored.annotations ?? []
                    if let at = stored.detailAt, at.count == 3, let moved = self.detailView(at) {
                        self.detailAt = at
                        self.drawing.detail = moved
                    }
                    self.drawing.breakRange = stored.breakRange
                    if let at = stored.brokenOut, at.count == 4, let view = self.brokenOutView(at) {
                        self.brokenOutAt = at
                        self.drawing.brokenOut = view
                    }
                    if let a = stored.auxiliary, a.count == 3, let aux = Projection.auxiliary(faces:self.source,normal:V(a[0],a[1],a[2])) {
                        self.auxiliaryNormal = V(a[0],a[1],a[2])
                        self.drawing.auxiliary = aux
                        self.drawing.showsAuxiliary = true
                    }
                    if let at = stored.sectionAt, at != 0.5, let moved = Projection.section(faces:self.source,at:at) {
                        self.sectionAt = at
                        self.drawing.section = moved
                    }
                }
                self.spinner.stopAnimating()
                self.tool.isEnabled = true
                self.tool.setEnabled(projections.contains { !$0.circles.isEmpty },forSegmentAt:2)
                self.render(fit:true)
            }
        }
    }
    private func message(_ text:String) {
        let a = UIAlertController(title:"Drawing",message:text,preferredStyle:.alert)
        a.addAction(UIAlertAction(title:"OK",style:.default))
        present(a,animated:true)
    }
    private func update(_ change:(inout Drawing)->Void) {
        edits.append(drawing)
        change(&drawing)
        render(fit:edits.last?.paper != drawing.paper)
    }
    private func render(fit:Bool = false) {
        do {
            pdf = try drawing.pdf()
            guard let document = PDFDocument(data:pdf),let page = document.page(at:0) else { throw CocoaError(.fileReadCorruptFile) }
            let oldScale = preview.scaleFactor
            let oldPoint = preview.currentDestination?.point
            // Release temporary marks while their page is still attached.
            // PDFKit can finish drawing the previous page after replacement.
            resetPicks()
            let outgoing = preview.document
            CATransaction.begin()
            CATransaction.setCompletionBlock { withExtendedLifetime(outgoing) {} }
            preview.document = document
            preview.autoScales = true
            preview.layoutIfNeeded()
            if !fit, let oldPoint,oldScale > preview.scaleFactorForSizeToFit {
                preview.autoScales = false
                preview.scaleFactor = oldScale
                preview.go(to:PDFDestination(page:page,at:oldPoint))
            }
            CATransaction.commit()
            menu()
            if let key {
                let options = Settings(name:drawing.name,paper:drawing.paper,revision:drawing.revision,hidden:drawing.hidden,centers:drawing.centers,overall:drawing.overall,precision:drawing.precision,dimensions:drawing.dimensions,callouts:drawing.callouts,schedule:drawing.showsHoleSchedule,section:drawing.showsSection,detail:drawing.showsDetail,annotations:drawing.annotations,sectionAt:sectionAt,detailAt:detailAt,holePositions:drawing.holePositions,angles:drawing.angles,auxiliary:drawing.showsAuxiliary ? auxiliaryNormal.map { [$0.x,$0.y,$0.z] } : nil,breakRange:drawing.breakRange,brokenOut:drawing.brokenOut == nil ? nil : brokenOutAt)
                UserDefaults.standard.set(try JSONEncoder().encode(options),forKey:key)
            }
            #if DEBUG
            if let checked { DispatchQueue.main.async { checked(self) } }
            #endif
        } catch { message(error.localizedDescription) }
    }
    private func action(_ title:String,_ selected:Bool = false,block:@escaping(DrawingEditor)->Void) -> UIAction {
        UIAction(title:title,state:selected ? .on : .off) { [weak self] _ in if let self { block(self) } }
    }
    private func menu() {
        let options = UIMenu(children:[
            UIMenu(title:"Sheet size",children:Drawing.Paper.allCases.map { p in action(p.rawValue,p == drawing.paper) { e in e.update { $0.paper = p } } }),
            UIMenu(title:"Decimals",children:[0,1,2,3].map { n in action(String(n),n == drawing.precision) { e in e.update { $0.precision = n } } }),
            action("Hidden lines",drawing.hidden) { e in e.update { $0.hidden.toggle() } },
            action("Overall dimensions",drawing.overall) { e in e.update { $0.overall.toggle() } },
            action("Auto dimensions (holes, slots, steps)",drawing.holePositions) { e in e.update { $0.holePositions.toggle() } },
            action("Center marks",drawing.centers) { e in e.update { $0.centers.toggle() } },
            action("Hole schedule",drawing.showsHoleSchedule) { e in e.update { $0.showsHoleSchedule.toggle() } },
            UIMenu(options:.displayInline,children:drawing.bom.isEmpty ? [] : [
                action("Bill of materials table",drawing.showsBOM) { e in e.update { $0.showsBOM.toggle() } },
                action("Balloons",drawing.balloons) { e in e.update { $0.balloons.toggle() } }]),
            action("Section view A-A (replaces isometric)",drawing.showsSection) { e in
                guard e.drawing.section != nil else { e.message("This part has no solid to section."); return }
                e.update { $0.showsSection.toggle(); if $0.showsSection { $0.showsDetail = false; $0.showsAuxiliary = false } }
            },
            action("Section cut position… (\(Int((sectionAt*100).rounded())) % from front)") { $0.askSectionPosition() },
            action("Detail circle position and size…") { $0.askDetail() },
            action("Detail view B, 2 : 1 (replaces isometric)",drawing.showsDetail) { e in
                guard e.drawing.detail != nil else { e.message("This part has no front view to detail."); return }
                e.update { $0.showsDetail.toggle(); if $0.showsDetail { $0.showsSection = false; $0.showsAuxiliary = false } }
            },
            action(drawing.breakRange == nil ? "Break view (shorten a long part)…" : "Break view: change or remove…") { $0.askBreak() },
            action(drawing.brokenOut == nil ? "Broken-out section (front view)…" : "Broken-out section: change or remove…") { $0.askBrokenOut() },
            UIMenu(title:"Auxiliary view (square to an angled face)",children:[action("Off",!drawing.showsAuxiliary) { e in e.update { $0.showsAuxiliary = false } }] +
                Projection.angledNormals(source).enumerated().map { k,n in
                    let tilt = acos(Swift.min(1,abs(n.z)))*180/Float.pi
                    return action(String(format:"Face %d · %.0f° from horizontal (%.2f, %.2f, %.2f)",k+1,tilt,n.x,n.y,n.z),drawing.showsAuxiliary && auxiliaryNormal.map { dot($0,n) > 0.9995 } == true) { e in
                        guard let aux = Projection.auxiliary(faces:e.source,normal:n) else { e.message("Couldn't draw that view."); return }
                        e.auxiliaryNormal = n
                        e.update { $0.auxiliary = aux; $0.showsAuxiliary = true; $0.showsSection = false; $0.showsDetail = false }
                    }
                }),
            UIMenu(title:"Add GD&T or note",image:UIImage(systemName:"square.grid.3x1.below.line.grid.1x2"),children:Drawing.Annotation.Kind.allCases.map { kind in
                UIMenu(title:(kind.symbol.isEmpty ? "" : kind.symbol+"  ")+kind.rawValue,children:drawing.shown.map { projection in
                    action("On "+projection.view.rawValue) { $0.askAnnotation(kind,view:projection.view) }
                })
            }),
            action("Remove GD&T and notes") { e in e.update { $0.annotations = [] } },
            action("Title and revision") { $0.titleBlock() },
            action("Fit sheet") { $0.preview.autoScales = true },
            action("Clear added dimensions") { e in e.update { $0.dimensions = []; $0.callouts = []; $0.angles = [] } }
        ])
        let exports = UIMenu(children:[action("Drawing PDF") { $0.share(nil) }] + drawing.shown.map { projection in
            action("\(projection.view.rawValue) DXF") { $0.share(projection) }
        })
        let undo = UIBarButtonItem(image:UIImage(systemName:"arrow.uturn.backward"),primaryAction:action("Undo") { e in
            guard let prior = e.edits.popLast() else { return }
            e.drawing = prior
            e.render(fit:true)
        })
        undo.isEnabled = !edits.isEmpty
        navigationItem.rightBarButtonItems = [UIBarButtonItem(image:UIImage(systemName:"square.and.arrow.up"),menu:exports),UIBarButtonItem(image:UIImage(systemName:"slider.horizontal.3"),menu:options),undo]
    }
    /// SolidWorks Break view on Top and Front: take out the middle of a
    /// long part (percent of its X length); dimensions still read true.
    private func askBreak() {
        let r = drawing.breakRange ?? [0.3,0.7]
        let a = UIAlertController(title:"Break view",message:"Takes out the part between these points along its length (% from the left) in the Top and Front views, with break lines. Dimensions across the break still show the full length.",preferredStyle:.alert)
        for (k,name) in ["From %","To %"].enumerated() { a.addTextField { $0.placeholder = name; $0.text = String(format:"%g",r[k]*100); $0.keyboardType = .decimalPad } }
        a.addAction(UIAlertAction(title:"Apply",style:.default) { [weak self,weak a] _ in
            guard let self, let f = a?.textFields else { return }
            let v = f.compactMap { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) }
            guard v.count == 2, v[0] >= 5, v[1] <= 95, v[1]-v[0] >= 10 else { self.message("Use From 5–85 % and To at least 10 % further, up to 95 %."); return }
            self.update { $0.breakRange = [v[0]/100,v[1]/100] }
        })
        if drawing.breakRange != nil {
            a.addAction(UIAlertAction(title:"Remove break",style:.destructive) { [weak self] _ in self?.update { $0.breakRange = nil } })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    private func brokenOutView(_ at:[Float]) -> Projection? {
        guard let front = drawing.views.first(where:{ $0.view == .front }) else { return nil }
        let c = front.low+front.size*P(at[0],at[1]), half = Swift.max(front.size.x,front.size.y)*at[2]/2
        return Projection.brokenOut(faces:source,x0:c.x-half,z0:c.y-half,x1:c.x+half,z1:c.y+half,depth:at[3])
    }
    /// SolidWorks Broken-out section: a square window cut into the front
    /// view to a depth, the exposed material hatched.
    private func askBrokenOut() {
        let at = brokenOutAt ?? [0.5,0.5,0.3,5]
        let a = UIAlertController(title:"Broken-out section",message:"A square window in the Front view: centre across and up (% of the view), size (% of its larger side) and how deep to cut in from the front (mm). Material behind it shows, with the cut hatched.",preferredStyle:.alert)
        for (k,name) in ["Centre across %","Centre up %","Size %","Depth (mm)"].enumerated() {
            a.addTextField { $0.placeholder = name; $0.text = String(format:"%g",k < 3 ? at[k]*100 : at[k]); $0.keyboardType = .decimalPad }
        }
        a.addAction(UIAlertAction(title:"Apply",style:.default) { [weak self,weak a] _ in
            guard let self, let f = a?.textFields else { return }
            let v = f.compactMap { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) }
            guard v.count == 4, (0...100).contains(v[0]), (0...100).contains(v[1]), v[2] >= 2, v[2] <= 100, v[3] > 0 else { self.message("Use centres 0–100 %, a size of 2–100 % and a depth above zero."); return }
            let next = [v[0]/100,v[1]/100,v[2]/100,v[3]]
            guard let view = self.brokenOutView(next) else { self.message("That window doesn't cut into the part. Move it over the part or cut deeper."); return }
            self.brokenOutAt = next
            self.update { $0.brokenOut = view }
        })
        if drawing.brokenOut != nil {
            a.addAction(UIAlertAction(title:"Remove",style:.destructive) { [weak self] _ in self?.update { $0.brokenOut = nil } })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    private func detailView(_ at:[Float]) -> Projection? {
        guard at.count == 3, at.allSatisfy({ (0...1).contains($0) }), at[2] > 0,
              let front = drawing.views.first(where:{ $0.view == .front }) else { return nil }
        let center = front.low+front.size*P(at[0],at[1])
        return Projection.detail(of:front,center:center,radius:max(front.size.x,front.size.y)*at[2])
    }
    private func askDetail() {
        let a = UIAlertController(title:"Detail circle B",message:"Centre across and up the front view (0–100 %), and radius as a percentage of the view's larger side (5–50). Leave all empty for automatic.",preferredStyle:.alert)
        let current = detailAt ?? []
        for (k,label) in ["Across %","Up %","Radius %"].enumerated() {
            a.addTextField { $0.placeholder = label; $0.keyboardType = .numberPad; if current.count == 3 { $0.text = String(Int((current[k]*100).rounded())) } }
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Apply",style:.default) { [weak self,weak a] _ in
            guard let self, let fields = a?.textFields else { return }
            let texts = fields.map { ($0.text ?? "").trimmingCharacters(in:.whitespaces) }
            if texts.allSatisfy(\.isEmpty) {
                self.detailAt = nil
                let front = self.drawing.views.first { $0.view == .front }
                self.update { $0.detail = front.flatMap { Projection.detail(of:$0) }; $0.showsDetail = true; $0.showsSection = false }
                return
            }
            let n = texts.compactMap(Float.init)
            guard n.count == 3, (0...100).contains(n[0]), (0...100).contains(n[1]), (5...50).contains(n[2]),
                  let moved = self.detailView(n.map { $0/100 }) else {
                self.message("Enter across and up from 0 to 100, and a radius from 5 to 50.")
                return
            }
            self.detailAt = n.map { $0/100 }
            self.update { $0.detail = moved; $0.showsDetail = true; $0.showsSection = false }
        })
        present(a,animated:true)
    }
    private func askSectionPosition() {
        let a = UIAlertController(title:"Section cut",message:"Where to cut, as a percentage of the part's depth from the front (1–99).",preferredStyle:.alert)
        a.addTextField { $0.text = String(Int((self.sectionAt*100).rounded())); $0.keyboardType = .numberPad }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Cut",style:.default) { [weak self,weak a] _ in
            guard let self, let n = Float(a?.textFields?.first?.text ?? ""), (1...99).contains(n),
                  let moved = Projection.section(faces:self.source,at:n/100) else {
                self?.message("Enter a whole number from 1 to 99.")
                return
            }
            self.sectionAt = n/100
            self.update { $0.section = moved; $0.showsSection = true; $0.showsDetail = false }
        })
        present(a,animated:true)
    }
    private func askAnnotation(_ kind:Drawing.Annotation.Kind,view:DrawingView) {
        let prompt: String
        switch kind {
        case .datum: prompt = "Datum letter (A, B, C…)"
        case .note: prompt = "Note text"
        case .finish: prompt = "Roughness Ra (µm), e.g. 1.6"
        default: prompt = "Tolerance (mm), e.g. 0.05"
        }
        let a = UIAlertController(title:kind.rawValue,message:kind.needsDatum ? "This tolerance needs at least one datum reference." : nil,preferredStyle:.alert)
        a.addTextField { $0.placeholder = prompt; $0.keyboardType = kind == .note || kind == .datum ? .default : .decimalPad; $0.autocapitalizationType = kind == .datum ? .allCharacters : .sentences }
        if kind.isFrame { a.addTextField { $0.placeholder = kind.needsDatum ? "Datums, e.g. A B C" : "Datums (optional)"; $0.autocapitalizationType = .allCharacters } }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Add",style:.default) { [weak self,weak a] _ in
            guard let self, let fields = a?.textFields else { return }
            var value = (fields[0].text ?? "").trimmingCharacters(in:.whitespaces)
            if kind != .note { value = value.replacingOccurrences(of:",",with:".") }
            if kind == .datum { value = value.uppercased() }
            let datums = fields.count > 1 ? (fields[1].text ?? "").uppercased().split(whereSeparator:{ $0 == " " || $0 == "," || $0 == "|" }).map(String.init) : []
            let note = Drawing.Annotation(kind:kind,view:view,value:value,datums:datums)
            guard note.valid else {
                self.message(kind == .datum ? "Use one capital letter for a datum." : kind.needsDatum && datums.isEmpty ? "Add at least one datum letter." : "Check the value: tolerances are positive numbers up to 100, with up to three single-letter datums.")
                return
            }
            self.update { $0.annotations.append(note) }
            self.leaderFor = self.drawing.annotations.count-1
            self.hint.text = "Tap what it refers to in the \(view.rawValue) view to add a leader · tap the margin to skip"
        })
        present(a,animated:true)
    }
    private func titleBlock() {
        let a = UIAlertController(title:"Title block",message:"Set the drawing name and revision.",preferredStyle:.alert)
        a.addTextField { $0.text = self.drawing.name }
        a.addTextField { $0.text = self.drawing.revision }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Apply",style:.default) { [weak a] _ in
            guard let fields = a?.textFields, let name = fields[0].text,!name.isEmpty else { return }
            self.update { $0.name = name; $0.revision = fields[1].text ?? "" }
        })
        present(a,animated:true)
    }
    private func share(_ projection:Projection?) {
        let base = drawing.name.replacingOccurrences(of:"/",with:"-")
        let name = projection.map { base+"-"+$0.view.rawValue+".dxf" } ?? base+".pdf"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try (projection?.dxf(hidden:drawing.hidden,units:.document) ?? pdf).write(to:url,options:.atomic)
            let share = UIActivityViewController(activityItems:[url],applicationActivities:nil)
            share.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItems?.first
            present(share,animated:true)
        } catch { message(error.localizedDescription) }
    }
    private func resetPicks() {
        for mark in marks { mark.page?.removeAnnotation(mark) }
        marks.removeAll()
        picks.removeAll()
        circle = nil
        anglePick = nil
        hint.text = ["Pinch to zoom · Dimensions in "+DocumentUnits.current.length.rawValue.lowercased(),"Tap a corner or hole center in an orthographic view","Tap the perimeter of a circle","Tap two edges in one view"][tool.selectedSegmentIndex]
    }
    private func mark(_ p:P) {
        guard let page = preview.document?.page(at:0) else { return }
        let c = p*Drawing.units
        let r = CGFloat(5)/max(0.01,preview.scaleFactor)
        let annotation = PDFAnnotation(bounds:CGRect(x:CGFloat(c.x)-r,y:CGFloat(c.y)-r,width:2*r,height:2*r),forType:.circle,withProperties:nil)
        annotation.color = .systemOrange
        annotation.interiorColor = UIColor.systemOrange.withAlphaComponent(0.4)
        page.addAnnotation(annotation)
        marks.append(annotation)
    }
    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith other:UIGestureRecognizer) -> Bool { true }
    /// Annotation waiting for its leader target (next tap on its view).
    private var leaderFor: Int?
    /// First edge picked for an angle dimension.
    private var anglePick:(DrawingView,[P])?
    @objc private func tapped(_ gesture:UITapGestureRecognizer) {
        guard tool.selectedSegmentIndex != 0 || leaderFor != nil, let page = preview.document?.page(at:0) else { return }
        guard preview.page(for:gesture.location(in:preview),nearest:false) === page else { return }
        let pos = preview.convert(gesture.location(in:preview),to:page)
        let p = P(Float(pos.x),Float(pos.y))/Drawing.units
        let range = min(12,Float(20/max(preview.scaleFactor,0.01))/Drawing.units)
        guard p.x > 6,p.y > 26,p.x < drawing.paper.size.x-6,p.y < drawing.paper.size.y-6 else { leaderFor = nil; resetPicks(); return }
        select(p,within:range)
    }
    private func select(_ p:P,within range:Float) {
        if let k = leaderFor, drawing.annotations.indices.contains(k) {
            let view = drawing.annotations[k].view
            guard let layout = drawing.layouts.first(where:{ $0.projection.view == view }) else { leaderFor = nil; return }
            // Snap to an edge end or hole centre when one is close.
            let pos = drawing.nearest(p,within:range,view:view)?.1 ?? (p-layout.origin)/layout.scale+layout.projection.center
            let half = layout.projection.size/2+P(repeating:4/layout.scale)
            guard abs(pos-layout.projection.center).max() <= max(half.x,half.y)*1.5 else {
                hint.text = "Tap on or near the \(view.rawValue) view"
                return
            }
            leaderFor = nil
            update { $0.annotations[k].anchor = pos }
            return
        }
        if tool.selectedSegmentIndex == 3 {
            guard let hit = drawing.nearestEdge(p,within:range,view:anglePick?.0) else {
                hint.text = anglePick == nil ? "Zoom in and tap an edge" : "Tap a second edge in the same view"
                return
            }
            if let first = anglePick {
                anglePick = nil
                let d = Drawing.AngleDimension(view:first.0,a:first.1,b:hit.1)
                guard Drawing.angleNote(d) != nil else { hint.text = "Those edges are parallel · Tap two edges in one view"; resetPicks(); return }
                resetPicks()
                update { $0.angles.append(d) }
            } else {
                anglePick = hit
                if let layout = drawing.layouts.first(where:{ $0.projection.view == hit.0 }) { mark(layout.sheet((hit.1[0]+hit.1[1])/2)) }
                hint.text = "Tap a second edge in the same view"
            }
            return
        }
        if tool.selectedSegmentIndex == 2 {
            if let (view,c) = circle,let layout = drawing.layouts.first(where:{ $0.projection.view == view }) {
                let pos = (p-layout.origin)/layout.scale+layout.projection.center
                guard length(pos-c.center) > c.radius, p.x > 27, p.x < drawing.paper.size.x-27 else {
                    hint.text = "Place the label outside the circle and inside the sheet"
                    return
                }
                update { $0.callouts.append(.init(view:view,circle:c,position:pos)) }
            } else {
                var closest = range
                for layout in drawing.layouts {
                    for c in layout.projection.circles {
                        let error = abs(length(p-layout.sheet(c.center))-c.radius*layout.scale)
                        if error < closest { closest = error; circle = (layout.projection.view,c) }
                    }
                }
                if let (v,c) = circle,let layout = drawing.layouts.first(where:{ $0.projection.view == v }) {
                    mark(layout.sheet(c.center))
                    hint.text = "Ø "+DocumentUnits.current.length(Double(2*c.radius))+" · Tap to place the leader"
                }
            }
        } else if picks.count < 2 {
            guard let hit = drawing.nearest(p,within:range,view:picks.first?.0) else {
                hint.text = "Zoom in and tap an endpoint in the same view"
                return
            }
            if let first = picks.first, length(first.1-hit.1) < 0.001 { resetPicks(); return }
            picks.append(hit)
            mark(hit.2)
            hint.text = picks.count == 1 ? "Tap a second endpoint · Tap the first to reset" : "Tap to place the dimension line"
        } else {
            let a = picks[0],b = picks[1]
            let u = normalize(b.2-a.2)
            let offset = dot(p-a.2,P(-u.y,u.x))
            guard abs(offset) > 2 else { hint.text = "Place the dimension farther from the edge"; return }
            guard let layout = drawing.layouts.first(where:{ $0.projection.view == a.0 }) else { return }
            update { $0.dimensions.append(.init(view:a.0,a:a.1,b:b.1,offset:offset/layout.scale)) }
        }
    }
    #if DEBUG
    var checked: ((DrawingEditor)->Void)?
    static func check(from parent:UIViewController) {
        let features = [Feature(),Feature(shape:.circle,width:12,offset:-1,depth:12,cut:true)]
        let editor = DrawingEditor(name:"Drawing check",faces:features.rebuild(),features:features)
        editor.checked = { editor in
            editor.checked = nil
            editor.key = nil
            let top = editor.drawing.layouts[0]
            editor.tool.selectedSegmentIndex = 1
            editor.select(top.sheet(P(-30,-20)),within:0.1)
            editor.select(top.sheet(P(30,-20)),within:0.1)
            editor.select(top.sheet(P(0,-29)),within:0.1)
            let measured = editor.drawing.dimensions.last.map { length($0.a-$0.b) } ?? 0
            print("MeshWorks: measured edge",measured,"mm pages",editor.preview.document?.pageCount ?? -1)
            // Sheet 1 plus the hole schedule page for the Ø12 hole.
            let ok = abs(measured-60) < tolerance && editor.preview.document?.pageCount == (editor.drawing.showsHoleSchedule ? 2 : 1)
            print("MeshWorks: drawing check",ok ? "passed" : "failed")
            DispatchQueue.main.asyncAfter(deadline:.now()+0.6) { editor.dismiss(animated:false) {
                if let host = parent as? Editor, ProcessInfo.processInfo.arguments.contains("-RailCheck") {
                    host.inspectWorkspace()
                } else { ModelEdit.checkRails(from:parent) }
            } }
        }
        parent.present(UINavigationController(rootViewController:editor),animated:false)
    }
    #endif
}

extension UIViewController {
    func openDrawing(_ name:String,faces:[Face],features:[Feature] = [],bom:[Drawing.BOMItem] = []) {
        guard !faces.isEmpty else {
            let a = UIAlertController(title:"Drawing",message:"Show a solid before creating a sheet.",preferredStyle:.alert)
            a.addAction(UIAlertAction(title:"OK",style:.default))
            present(a,animated:true)
            return
        }
        let nav = UINavigationController(rootViewController:DrawingEditor(name:name,faces:faces,features:features,bom:bom))
        nav.modalPresentationStyle = .fullScreen
        present(nav,animated:true)
    }
}

#if DEBUG
extension DrawingEditor {
    /// Device check: open a drawing of `features` and turn on auto hole
    /// position dimensions so the sheet can be inspected.
    static func showAutoDimensions(_ base:[Feature],from parent:UIViewController) {
        var side = Feature(shape:.circle,plane:.front,center:P(20,4),width:3,depth:-80); side.cut = true; side.offset = 40
        var rounded = base
        if let k = base.firstIndex(where:{ $0.shape == .rectangle && $0.sketch == nil && !$0.isReference && !$0.cut }) {
            rounded[k].treatment = EdgeTreatment(corners:Dictionary(uniqueKeysWithValues:(0..<4).map { ($0,Finish(kind:.fillet,size:4)) }))
        }
        if let k = rounded.firstIndex(where:{ $0.shape == .circle && !$0.cut && !$0.isReference && $0.endCondition != .through }) {
            // A drafted boss (the cap-chamfer note was checked before).
            rounded[k].draft = 5
            if !rounded[k].valid { rounded[k].draft = nil; rounded[k].treatment = EdgeTreatment(end:Finish(kind:.chamfer,size:1)) }
        }
        var hexPocket = Feature(shape:.hexagon,plane:.top,center:P(-24,0),width:6,depth:-2); hexPocket.cut = true; hexPocket.offset = 4
        var cbore = Feature(shape:.circle,plane:.top,center:P(26,0),width:3.4,depth:-6); cbore.cut = true; cbore.offset = 4
        cbore.hole = HoleSpec(kind:.counterbore,diameter:6,recess:1.5)
        var features = rounded+[side,hexPocket]+(cbore.valid ? [cbore] : [])
        if ProcessInfo.processInfo.arguments.contains("-MeshWorksINCH") { DocumentUnits.current.length = .inches; DocumentUnits.current.lengthDecimals = 3 }
        if ProcessInfo.processInfo.arguments.contains("-MeshWorksCIRC") {
            // A round flange with six holes on a circle (circular pattern).
            var holes = Feature(shape:.circle,center:P(20,0),width:4,depth:-8,cut:true,count:6,patternArc:360); holes.offset = 5
            features = [Feature(shape:.circle,width:60,depth:5),holes]
        }
        let editor = DrawingEditor(name:"Auto dimensions",faces:features.rebuild(),features:features)
        parent.present(UINavigationController(rootViewController:editor),animated:false)
        DispatchQueue.main.asyncAfter(deadline:.now()+4) {
            editor.update { $0.holePositions = true }
            // Picked angle: the drafted boss's side against the edge it meets.
            if let front = editor.drawing.views.first(where:{ $0.view == .front }) {
                let visible = front.strokes.filter { !$0.hidden && length($0.b-$0.a) > 0.5 }
                outer: for s1 in visible where abs(s1.b.x-s1.a.x) > 0.01 && abs(s1.b.y-s1.a.y) > 0.01 {
                    for s2 in visible where abs(s2.b.y-s2.a.y) < 1e-3 && [s2.a,s2.b].contains(where:{ e in [s1.a,s1.b].contains { length($0-e) < 0.01 } }) {
                        let d = Drawing.AngleDimension(view:.front,a:[s1.a,s1.b],b:[s2.a,s2.b])
                        editor.update { $0.angles.append(d) }
                        print("MeshWorks: picked angle",Drawing.angleNote(d)?.text ?? "none")
                        break outer
                    }
                }
            }
            for v in editor.drawing.views where v.view != .iso { print("MeshWorks: auto dimensions",v.view.rawValue,Drawing.holePositionDimensions(v).count,"slot sizes",Drawing.slotSizeDimensions(v).map { length($0.b-$0.a) },"steps",Drawing.stepDimensions(v).map { length($0.b-$0.a) },"pitches",Drawing.patternDimensions(v).map { length($0.b-$0.a) },"notes",(v.notes ?? []).map(\.text)) }
        }
    }
}
#endif
