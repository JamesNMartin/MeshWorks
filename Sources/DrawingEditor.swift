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
    }
    private let preview = PDFView()
    private let hint = UILabel()
    private let tool = UISegmentedControl(items:["Pan","Distance","Diameter"])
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

    init(name:String,faces:[Face],features:[Feature] = []) {
        self.source = faces
        self.features = features
        self.drawing = Drawing(name:name,views:[])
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
        tool.addAction(UIAction { [weak self] _ in self?.resetPicks() },for:.valueChanged)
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
            let projections = DrawingView.allCases.map { Projection($0,faces:faces,features:tree) }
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
                    self.drawing.showsHoleSchedule = stored.schedule ?? true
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
                let options = Settings(name:drawing.name,paper:drawing.paper,revision:drawing.revision,hidden:drawing.hidden,centers:drawing.centers,overall:drawing.overall,precision:drawing.precision,dimensions:drawing.dimensions,callouts:drawing.callouts,schedule:drawing.showsHoleSchedule)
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
            action("Center marks",drawing.centers) { e in e.update { $0.centers.toggle() } },
            action("Hole schedule",drawing.showsHoleSchedule) { e in e.update { $0.showsHoleSchedule.toggle() } },
            action("Title and revision") { $0.titleBlock() },
            action("Fit sheet") { $0.preview.autoScales = true },
            action("Clear added dimensions") { e in e.update { $0.dimensions = []; $0.callouts = [] } }
        ])
        let exports = UIMenu(children:[action("Drawing PDF") { $0.share(nil) }] + drawing.views.map { projection in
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
            try (projection?.dxf(hidden:drawing.hidden) ?? pdf).write(to:url,options:.atomic)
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
        hint.text = ["Pinch to zoom · Dimensions in millimetres","Tap a corner or hole center in an orthographic view","Tap the perimeter of a circle"][tool.selectedSegmentIndex]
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
    @objc private func tapped(_ gesture:UITapGestureRecognizer) {
        guard tool.selectedSegmentIndex != 0, let page = preview.document?.page(at:0) else { return }
        guard preview.page(for:gesture.location(in:preview),nearest:false) === page else { return }
        let pos = preview.convert(gesture.location(in:preview),to:page)
        let p = P(Float(pos.x),Float(pos.y))/Drawing.units
        let range = min(12,Float(20/max(preview.scaleFactor,0.01))/Drawing.units)
        guard p.x > 6,p.y > 26,p.x < drawing.paper.size.x-6,p.y < drawing.paper.size.y-6 else { resetPicks(); return }
        select(p,within:range)
    }
    private func select(_ p:P,within range:Float) {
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
                    hint.text = String(format:"Ø %.2f mm · Tap to place the leader",2*c.radius)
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
            print("MeshWorks: measured edge",measured,"mm")
            let ok = abs(measured-60) < tolerance && editor.preview.document?.pageCount == 1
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
    func openDrawing(_ name:String,faces:[Face],features:[Feature] = []) {
        guard !faces.isEmpty else {
            let a = UIAlertController(title:"Drawing",message:"Show a solid before creating a sheet.",preferredStyle:.alert)
            a.addAction(UIAlertAction(title:"OK",style:.default))
            present(a,animated:true)
            return
        }
        let nav = UINavigationController(rootViewController:DrawingEditor(name:name,faces:faces,features:features))
        nav.modalPresentationStyle = .fullScreen
        present(nav,animated:true)
    }
}
