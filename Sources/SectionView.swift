import UIKit

@MainActor final class SectionView {
    private unowned let editor:Editor
    private let restore:()->Void
    private let originalWire:Bool
    private let controls = UIStackView()
    private let options = UIStackView()
    private let position = UISlider()
    private let number = UIButton(type:.system)
    private let status = UILabel()
    private let axes = UISegmentedControl(items:Plane.allCases.map(\.rawValue))
    private let flip = UIButton(type:.system)
    private let export = UIButton(type:.system)
    private var plane = SectionPlane(axis:.front,offset:0)
    private var result:SectionMesh?
    private var generation = 0
    private var running = false
    #if DEBUG
    var onReady:((SectionMesh)->Void)?
    #endif

    init(_ editor:Editor) {
        self.editor = editor
        restore = editor.canvas.cameraRestore()
        originalWire = editor.canvas.wire
    }

    func start() {
        let canvas = editor.canvas
        canvas.selected = nil
        canvas.sketch = nil
        editor.faceStart = nil
        editor.panel.isHidden = true
        canvas.wire = false
        let exit = UIButton(type:.system), look = UIButton(type:.system)
        for (button,symbol,name) in [(exit,"xmark","Close section"),(flip,"arrow.left.arrow.right","Flip cut"),
                                     (look,"viewfinder","Look normal to section"),(export,"square.and.arrow.up","Export section DXF")] {
            button.accessibilityLabel = name
            button.setImage(UIImage(systemName:symbol),for:.normal)
            button.widthAnchor.constraint(equalToConstant:42).isActive = true
        }
        axes.selectedSegmentIndex = 1
        axes.addAction(UIAction { [weak self] _ in self?.reset() },for:.valueChanged)
        exit.addAction(UIAction { [weak self] _ in self?.close() },for:.touchUpInside)
        flip.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            plane.flipped.toggle()
            editor.canvas.showSection(plane,result)
        },for:.touchUpInside)
        export.addAction(UIAction { [weak self] _ in self?.share() },for:.touchUpInside)
        look.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            editor.canvas.look(at:plane.flipped ? -plane.normal : plane.normal)
        },for:.touchUpInside)
        position.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            plane.offset = position.value
            update()
        },for:.valueChanged)
        number.titleLabel?.font = .monospacedDigitSystemFont(ofSize:14,weight:.medium)
        number.widthAnchor.constraint(equalToConstant:104).isActive = true
        number.addAction(UIAction { [weak self] _ in self?.exact() },for:.touchUpInside)
        position.accessibilityLabel = "Section position"
        for item in [exit,axes,flip,look] as [UIView] { controls.addArrangedSubview(item) }
        for item in [number,position,export] as [UIView] { options.addArrangedSubview(item) }
        for bar in [controls,options] {
            bar.backgroundColor = .white
            bar.layer.cornerRadius = 22
            bar.layer.shadowOpacity = 0.13
            bar.layer.shadowRadius = 5
            bar.layer.shadowOffset = CGSize(width:0,height:2)
            bar.isLayoutMarginsRelativeArrangement = true
            bar.layoutMargins = UIEdgeInsets(top:4,left:5,bottom:4,right:5)
            bar.alignment = .center
            editor.view.addSubview(bar)
        }
        status.backgroundColor = UIColor(white:0.1,alpha:0.9)
        status.layer.cornerRadius = 14
        status.clipsToBounds = true
        status.textAlignment = .center
        status.font = .monospacedDigitSystemFont(ofSize:13,weight:.medium)
        status.textColor = .white
        editor.view.addSubview(status)
        editor.view.setNeedsLayout()
        reset()
    }
    func layout(_ safe:CGRect) {
        let w = min(396,safe.width-12)
        controls.frame = CGRect(x:safe.midX-w/2,y:safe.minY+6,width:w,height:50)
        options.frame = CGRect(x:safe.midX-w/2,y:safe.maxY-56,width:w,height:50)
        status.frame = CGRect(x:safe.midX-124,y:options.frame.minY-38,width:248,height:30)
    }
    private func reset() {
        plane.axis = Plane.allCases[axes.selectedSegmentIndex]
        let limits = plane.limits(editor.canvas.faces)
        plane.offset = (limits.lowerBound+limits.upperBound)/2
        position.minimumValue = limits.lowerBound
        position.maximumValue = limits.upperBound
        position.value = plane.offset
        update()
    }
    private func update() {
        number.setTitle(String(format:"%.3f mm",plane.offset),for:.normal)
        export.isEnabled = false
        result = nil
        status.text = "Section"
        generation += 1
        editor.canvas.showSection(plane)
        if !running { compute() }
    }
    private func compute() {
        running = true
        let token = generation,cut = plane,faces = editor.canvas.faces
        editor.worker.async { [weak self] in
            let mesh = SectionMesh(faces:faces,plane:cut)
            DispatchQueue.main.async { [weak self] in
                guard let self,self.editor.section === self else { return }
                self.running = false
                guard self.generation == token else { self.compute(); return }
                self.result = mesh
                self.editor.canvas.showSection(self.plane,mesh)
                self.status.text = mesh.complete ? String(format:"Section · %.2f mm²",mesh.area) : "Open section · Check mesh"
                self.export.isEnabled = mesh.complete && !mesh.edges.isEmpty
                #if DEBUG
                let callback = self.onReady
                self.onReady = nil
                callback?(mesh)
                #endif
            }
        }
    }
    private func exact() {
        let box = UIAlertController(title:"Section offset (mm)",message:String(format:"%.3f to %.3f",position.minimumValue,position.maximumValue),preferredStyle:.alert)
        box.addTextField { field in
            field.keyboardType = .numbersAndPunctuation
            field.text = String(self.plane.offset)
            field.clearsOnBeginEditing = true
        }
        box.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        box.addAction(UIAlertAction(title:"Set",style:.default) { [weak self,weak box] _ in
            guard let self else { return }
            guard let text = box?.textFields?.first?.text,let value = Float(text.replacingOccurrences(of:",",with:".")),
                  (position.minimumValue...position.maximumValue).contains(value) else { status.text = "Offset outside model"; return }
            plane.offset = value
            position.value = value
            update()
        })
        editor.present(box,animated:true)
    }
    private func share() {
        guard let result,result.complete else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Section-\(plane.axis.rawValue).dxf")
        do {
            try Projection.dxf(result.edges,units:.document).write(to:url,options:.atomic)
            let sheet = UIActivityViewController(activityItems:[url],applicationActivities:nil)
            sheet.popoverPresentationController?.sourceView = export
            editor.present(sheet,animated:true)
        } catch { editor.message(error.localizedDescription) }
    }
    func close() {
        editor.canvas.showSection(nil)
        editor.canvas.wire = originalWire
        restore()
        for view in [controls,options,status] as [UIView] { view.removeFromSuperview() }
        editor.section = nil
        editor.bars()
    }
}

extension Editor {
    func beginSection() {
        guard section == nil,direct == nil,!canvas.faces.isEmpty else { return }
        section = SectionView(self)
        section?.start()
    }
}
