import UIKit

@MainActor final class MassInspector {
    private unowned let editor:Editor
    private let top = UIStackView(),bottom = UIStackView()
    private let bodies = UIButton(type:.system),material = UIButton(type:.system)
    private let pages = UISegmentedControl(items:["Summary","Center","Stock","Inertia"])
    private let marker = UIImageView(image:UIImage(systemName:"scope"))
    private let stats = UILabel()
    private let share = UIButton(type:.system)
    private let restore:()->Void
    private let ids:[UUID]
    private let layout:BodyLayout
    private var shapes = [UUID:SolidMeasure]()
    private var draft:[Feature]
    private var selection:UUID?
    private var report:MassReport?
    private var dirty = false
    #if DEBUG
    var onReady:((MassReport)->Void)?
    #endif

    init(_ editor:Editor,selection:UUID?) {
        self.editor = editor
        self.selection = editor.isolatedBody ?? selection
        ids = editor.isolatedBody.map { [$0] } ?? editor.solidIDs
        if ids.count == 1 { self.selection = ids.first }
        layout = editor.part.bodyLayout
        draft = editor.part
        restore = editor.canvas.cameraRestore()
    }

    func start() {
        let canvas = editor.canvas
        editor.panel.isHidden = true
        editor.faceStart = nil
        canvas.selected = nil
        canvas.updateDimensions = { [weak self] in self?.positionMarker() }
        marker.tintColor = .systemOrange
        marker.backgroundColor = .white
        marker.layer.cornerRadius = 14
        marker.isHidden = true
        marker.isUserInteractionEnabled = false
        editor.view.addSubview(marker)
        let exit = UIButton(type:.system),apply = UIButton(type:.system)
        for (button,symbol,name) in [(exit,"xmark","Cancel"),(apply,"checkmark","Save materials"),(share,"square.and.arrow.up","Export properties CSV")] {
            button.setImage(UIImage(systemName:symbol),for:.normal)
            button.accessibilityLabel = name
            button.widthAnchor.constraint(equalToConstant:42).isActive = true
            button.heightAnchor.constraint(equalToConstant:42).isActive = true
        }
        exit.addAction(UIAction { [weak self] _ in self?.close(false) },for:.touchUpInside)
        apply.addAction(UIAction { [weak self] _ in self?.close(true) },for:.touchUpInside)
        share.addAction(UIAction { [weak self] _ in self?.export() },for:.touchUpInside)
        share.isEnabled = false
        for button in [bodies,material] {
            button.showsMenuAsPrimaryAction = true
            button.titleLabel?.font = .systemFont(ofSize:15,weight:.semibold)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.heightAnchor.constraint(equalToConstant:42).isActive = true
        }
        for button in [exit,bodies,material,apply] { top.addArrangedSubview(button) }
        bodies.widthAnchor.constraint(equalTo:material.widthAnchor,multiplier:0.8).isActive = true
        pages.selectedSegmentIndex = 0
        pages.addAction(UIAction { [weak self] _ in self?.render() },for:.valueChanged)
        bottom.addArrangedSubview(pages)
        bottom.addArrangedSubview(share)
        for bar in [top,bottom] {
            bar.alignment = .center
            bar.backgroundColor = .white
            bar.layer.cornerRadius = 22
            bar.layer.shadowOpacity = 0.12
            bar.layer.shadowRadius = 6
            bar.isLayoutMarginsRelativeArrangement = true
            bar.layoutMargins = UIEdgeInsets(top:4,left:8,bottom:4,right:8)
            editor.view.addSubview(bar)
        }
        stats.numberOfLines = 3
        stats.backgroundColor = UIColor(white:0.10,alpha:0.92)
        stats.textColor = .white
        stats.textAlignment = .center
        stats.font = .monospacedDigitSystemFont(ofSize:14,weight:.medium)
        stats.adjustsFontSizeToFitWidth = true
        stats.minimumScaleFactor = 0.7
        stats.clipsToBounds = true
        stats.layer.cornerRadius = 16
        stats.text = "Calculating properties…"
        editor.view.addSubview(stats)
        editor.view.setNeedsLayout()
        editor.view.layoutIfNeeded()
        canvas.fit()
        menus()
        let faces = canvas.faces,order = layout.order,isolated = editor.isolatedBody
        editor.worker.async { [weak self] in
            var measures = [UUID:SolidMeasure]()
            if let isolated { measures[isolated] = SolidMeasure(faces) }
            else {
                for (slot,group) in Dictionary(grouping:faces,by:\.bodySlot) where order.indices.contains(slot) {
                    measures[order[slot]] = SolidMeasure(group)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self,self.editor.inspector === self else { return }
                self.shapes = measures
                self.render()
                #if DEBUG
                if let report = self.report { self.onReady?(report); self.onReady = nil }
                #endif
            }
        }
    }

    func layout(_ safe:CGRect) {
        let w = min(410,safe.width-12)
        top.frame = CGRect(x:safe.midX-w/2,y:safe.minY+6,width:w,height:50)
        bottom.frame = CGRect(x:safe.midX-w/2,y:safe.maxY-56,width:w,height:50)
        stats.frame = CGRect(x:safe.midX-w/2,y:bottom.frame.minY-78,width:w,height:70)
        positionMarker()
    }
    private func positionMarker() {
        guard let report else { return }
        marker.bounds.size = CGSize(width:28,height:28)
        marker.center = editor.canvas.screen(V(report.center))
        marker.isHidden = !(editor.canvas.workingBounds ?? editor.canvas.bounds).contains(marker.center)
    }
    private var targets:[UUID] { selection.map { [$0] } ?? ids }
    func pick(_ id:UUID?) {
        guard let id,ids.contains(id) else { selection = ids.count == 1 ? ids.first : nil; render(); return }
        selection = id
        render()
    }
    private func menus() {
        bodies.setTitle((selection.map(layout.name) ?? "All bodies")+" ⌄",for:.normal)
        var choices = ids.map { id in
            UIAction(title:layout.name(id),state:selection == id ? .on : .off) { [weak self] _ in self?.pick(id) }
        }
        if ids.count>1 {
            choices.insert(UIAction(title:"All bodies",state:selection == nil ? .on : .off) { [weak self] _ in self?.pick(nil) },at:0)
        }
        bodies.menu = UIMenu(children:choices)
        let first = targets.first.flatMap { draft.material(for:$0) }
        let mixed = targets.contains { draft.material(for:$0) != first }
        UIView.performWithoutAnimation {
            material.setTitle((mixed ? "Mixed" : first?.name ?? "Set material")+" ⌄",for:.normal)
            top.layoutIfNeeded()
        }
        var presets = SolidMaterial.samples.map { sample in
            UIAction(title:String(format:"%@ · %.2f",sample.name,sample.density),state:!mixed && first == sample ? .on : .off) { [weak self] _ in self?.assign(sample) }
        }
        presets.append(UIAction(title:"Custom density…") { [weak self] _ in self?.custom() })
        presets.append(UIAction(title:"Clear material") { [weak self] _ in self?.assign(nil) })
        material.menu = UIMenu(title:(selection.map(layout.name) ?? "All bodies")+" · Nominal g/cm³",children:presets)
    }
    func assign(_ value:SolidMaterial?) {
        for id in targets { draft.assign(value,to:id) }
        dirty = true
        render()
    }
    private func custom() {
        let box = UIAlertController(title:"Density in g/cm³",message:"Enter a positive value up to 1000.",preferredStyle:.alert)
        box.addTextField { field in field.keyboardType = .decimalPad; field.placeholder = "g/cm³" }
        box.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        box.addAction(UIAlertAction(title:"Set",style:.default) { [weak self,weak box] _ in
            guard let self,let text = box?.textFields?.first?.text else { return }
            guard let density = Double(text.replacingOccurrences(of:",",with:".")),density>0,density<=1000 else {
                stats.text = "Invalid density · Use 0 < ρ ≤ 1000 g/cm³"
                return
            }
            assign(SolidMaterial(name:"Custom",density:density))
        })
        editor.present(box,animated:true)
    }
    private func render() {
        menus()
        let rows = targets.compactMap { id in shapes[id].map { MassReport.Row(name:layout.name(id),shape:$0,material:draft.material(for:id)) } }
        report = rows.count == targets.count ? MassReport(rows) : nil
        share.isEnabled = report != nil
        marker.isHidden = true
        guard let report else { stats.text = shapes.isEmpty ? "Calculating properties…" : "Incomplete geometry"; return }
        positionMarker()
        let kind = report.mass == nil ? "Volume center" : "Center of mass"
        marker.accessibilityLabel = kind
        func xyz(_ v:D3) -> String { String(format:"X %.3f   Y %.3f   Z %.3f",v.x,v.y,v.z) }
        let density = rows.count == 1 ? rows[0].material.map { String(format:" · %.4g g/cm³",$0.density) } ?? "" : " · Σ \(rows.count) bodies"
        switch pages.selectedSegmentIndex {
        case 1: stats.text = kind+" · mm\n"+xyz(report.center)
        case 2: stats.text = "Axis-aligned bounds · mm\n"+xyz(report.size)
        case 3:
            stats.text = report.inertia.map { "Moments at center of mass · g·mm²\n"+xyz($0) } ?? "Set a material for every selected body"
        default:
            let u = DocumentUnits.current
            let mass = report.mass.map { "Mass "+u.mass(Double($0)) } ?? "Set material for mass"
            stats.text = mass+density+"\nVolume "+u.volume(Double(report.volume))+"    Area "+u.area(Double(report.area))
        }
    }
    private func export() {
        guard let report else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Mass-properties.csv")
        do {
            try Data(report.csv.utf8).write(to:url,options:.atomic)
            let sheet = UIActivityViewController(activityItems:[url],applicationActivities:nil)
            sheet.popoverPresentationController?.sourceView = share
            editor.present(sheet,animated:true)
        } catch { editor.message(error.localizedDescription) }
    }
    func close(_ save:Bool) {
        editor.canvas.updateDimensions = nil
        restore()
        for v in [marker,top,bottom,stats] as [UIView] { v.removeFromSuperview() }
        editor.inspector = nil
        editor.bars()
        if save && dirty { editor.commit(draft) }
    }
}

extension Editor {
    func inspectMass(_ id:UUID? = nil) {
        guard inspector == nil,section == nil,direct == nil,canvas.sketch == nil,!canvas.faces.isEmpty else {
            message("Finish sketching and add a solid to inspect its properties.")
            return
        }
        inspector = MassInspector(self,selection:id)
        inspector?.start()
    }
}
