import UIKit
import simd

@MainActor final class RulerTool {
    private unowned let editor:Editor
    private let bar = UIStackView()
    private let mode = UISegmentedControl(items:["Vertex","Edge","Face"])
    private let status = UILabel()
    private let unit = UIButton(type:.system)
    private let setDistanceButton = UIButton(type:.system)
    private var inches = false
    private var scale:Float { inches ? 1/25.4 : 1 }
    private var suffix:String { inches ? "in" : "mm" }
    private let dots = [UIView(),UIView()]
    private var edges = [RulerSegment]()
    private var picks = [(point:V,normal:V,edge:RulerSegment?,source:Int?)]()
    private let restore:()->Void
    private var ready = false
    #if DEBUG
    var onReady:(()->Void)?
    #endif
    init(_ editor:Editor) {
        self.editor = editor
        restore = editor.canvas.cameraRestore()
    }
    func start() {
        let canvas = editor.canvas
        editor.panel.isHidden = true
        editor.faceStart = nil
        canvas.selected = nil
        canvas.updateDimensions = { [weak self] in self?.placeDots() }
        canvas.onMeasure = { [weak self] point in self?.pick(point) }
        for dot in dots {
            dot.isHidden = true
            dot.isUserInteractionEnabled = false
            dot.bounds.size = CGSize(width:16,height:16)
            dot.backgroundColor = .systemOrange
            dot.layer.cornerRadius = 8
            dot.layer.borderWidth = 2
            dot.layer.borderColor = UIColor.white.cgColor
            editor.view.addSubview(dot)
        }
        let exit = UIButton(type:.system),reset = UIButton(type:.system)
        for (button,symbol,title) in [(exit,"xmark","Close measure"),(reset,"arrow.counterclockwise","Clear picks")] {
            button.setImage(UIImage(systemName:symbol),for:.normal)
            button.accessibilityLabel = title
            button.widthAnchor.constraint(equalToConstant:44).isActive = true
            button.heightAnchor.constraint(equalToConstant:44).isActive = true
        }
        exit.addAction(UIAction { [weak self] _ in self?.close() },for:.touchUpInside)
        reset.addAction(UIAction { [weak self] _ in self?.clear() },for:.touchUpInside)
        mode.selectedSegmentIndex = 0
        mode.addAction(UIAction { [weak self] _ in self?.clear() },for:.valueChanged)
        unit.widthAnchor.constraint(equalToConstant:42).isActive = true
        unit.heightAnchor.constraint(equalToConstant:44).isActive = true
        unit.setTitle(suffix,for:.normal)
        unit.accessibilityLabel = "Switch measurement units"
        unit.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            inches.toggle()
            UIView.performWithoutAnimation { self.unit.setTitle(self.suffix,for:.normal); self.bar.layoutIfNeeded() }
            if !picks.isEmpty { describePicks() }
        },for:.touchUpInside)
        setDistanceButton.setTitle("Set",for:.normal)
        setDistanceButton.accessibilityLabel = "Set distance between faces"
        setDistanceButton.widthAnchor.constraint(equalToConstant:52).isActive = true
        setDistanceButton.heightAnchor.constraint(equalToConstant:44).isActive = true
        setDistanceButton.addAction(UIAction { [weak self] _ in self?.setFaceDistance() },for:.touchUpInside)
        for view in [exit,mode,unit,setDistanceButton,reset] as [UIView] { bar.addArrangedSubview(view) }
        bar.alignment = .center
        bar.backgroundColor = .white
        bar.layer.cornerRadius = 22
        bar.layer.shadowOpacity = 0.12
        bar.layer.shadowRadius = 6
        editor.view.addSubview(bar)
        status.backgroundColor = UIColor(white:0.1,alpha:0.92)
        status.textColor = .white
        status.textAlignment = .center
        status.font = .monospacedDigitSystemFont(ofSize:14,weight:.medium)
        status.numberOfLines = 3
        status.adjustsFontSizeToFitWidth = true
        status.minimumScaleFactor = 0.65
        status.layer.cornerRadius = 18
        status.clipsToBounds = true
        status.text = "Finding edges…"
        status.isUserInteractionEnabled = true
        status.accessibilityHint = "Tap to copy the measurement"
        status.addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(copyMeasurement)))
        editor.view.addSubview(status)
        editor.view.setNeedsLayout()
        editor.view.layoutIfNeeded()
        canvas.fit()
        let faces = canvas.faces
        editor.worker.async { [weak self] in
            let edges = Dictionary(grouping:faces,by:\.bodySlot).values.flatMap { body in
                body.boundaries(merge:true).map { RulerSegment(a:$0.0,b:$0.1) }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self,self.editor.rulerTool === self else { return }
                self.ready = true
                self.edges = edges
                self.clear()
                #if DEBUG
                self.onReady?()
                self.onReady = nil
                #endif
            }
        }
    }
    @objc private func copyMeasurement() {
        guard !picks.isEmpty else { return }
        describePicks()
        UIPasteboard.general.string = status.text?.components(separatedBy:"\nTap").first
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIView.animate(withDuration:0.12,animations:{ self.status.alpha = 0.5 }) { _ in
            UIView.animate(withDuration:0.15) { self.status.alpha = 1 }
        }
    }
    func layout(_ safe:CGRect) {
        let w = min(416,safe.width-12)
        bar.frame = CGRect(x:safe.midX-w/2,y:safe.minY+6,width:w,height:48)
        status.frame = CGRect(x:safe.midX-w/2,y:safe.maxY-76,width:w,height:68)
        placeDots()
    }
    private func placeDots() {
        for (i,view) in dots.enumerated() {
            view.isHidden = true
            guard picks.indices.contains(i) else { continue }
            view.center = editor.canvas.screen(picks[i].point)
            view.isHidden = !editor.canvas.bounds.contains(view.center)
        }
    }
    private func clear() {
        picks.removeAll()
        setDistanceButton.isEnabled = false
        editor.canvas.guides = []
        placeDots()
        status.text = ["Tap two vertices for distance and XYZ offsets","Tap a straight edge for length, then a second for gap and angle","Tap two faces for angle or parallel spacing"][mode.selectedSegmentIndex]
    }
    private func pick(_ p:P) {
        guard ready else { return }
        let hit:(point:V,normal:V,edge:RulerSegment?,source:Int?)
        if mode.selectedSegmentIndex == 2 {
            let (face,point) = editor.canvas.measureFace(p)
            guard let face else { status.text = "No face · Zoom in or rotate the part"; return }
            hit = (point,face.normal,nil,face.id)
        } else {
            guard let picked = editor.canvas.rulerHit(p,edges,mode:mode.selectedSegmentIndex) else {
                status.text = "No match · Zoom in or rotate the part"
                return
            }
            hit = (picked.0,picked.1,picked.2,nil)
        }
        if picks.count == 2 { clear() }
        picks.append(hit)
        updateSetButton()
        describePicks()
    }
    private func updateSetButton() {
        guard mode.selectedSegmentIndex == 2,picks.count == 2,
              let first = picks[0].source,let second = picks[1].source,
              first != second,editor.part.indices.contains(second) else {
            setDistanceButton.isEnabled = false
            return
        }
        setDistanceButton.isEnabled = abs(dot(picks[0].normal,picks[1].normal)) > 0.999 &&
            editor.part[second].translated(by:.zero) != nil
    }
    private func setFaceDistance() {
        guard setDistanceButton.isEnabled,picks.count == 2,let index = picks[1].source else { return }
        let first = picks[0],second = picks[1]
        let current = abs(dot(second.point-first.point,first.normal))
        let inputScale = scale, inputSuffix = suffix
        let a = UIAlertController(title:"Set face distance",message:"Move feature \(index+1) along the first face normal. Enter the gap between the selected parallel faces in \(inputSuffix).",preferredStyle:.alert)
        a.addTextField { field in
            field.keyboardType = .decimalPad
            field.text = String(format:"%.3f",current*inputScale)
            field.selectAll(nil)
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Set distance",style:.default) { [weak self,weak a] _ in
            guard let self,let entered = a?.textFields?.first?.text,
                  let value = Float(entered.replacingOccurrences(of:",",with:".")),
                  self.editor.part.indices.contains(index),
                  let moved = self.editor.part[index].settingFaceDistance(from:first.point,to:second.point,normal:first.normal,distance:value/inputScale) else {
                self?.editor.message("Enter a nonnegative distance within the model limits. The selected feature must support translation.")
                return
            }
            var next = self.editor.part
            next[index] = moved
            self.close()
            self.editor.commit(next)
        })
        editor.present(a,animated:true)
    }
    private func describePicks() {
        let canvas = editor.canvas
        placeDots()
        var lines = picks.compactMap { $0.edge }.map { Viewport.Guide(a:$0.a,b:$0.b,group:0,highlighted:true) }
        defer { canvas.guides = lines }
        let a = picks[0]
        guard picks.count == 2 else {
            if let edge = a.edge { status.text = String(format:"Length %.3f \(suffix)\nTap a second straight edge",edge.distance*scale) }
            else {
                status.text = String(format:"X %.3f   Y %.3f   Z %.3f \(suffix)\n",a.point.x*scale,a.point.y*scale,a.point.z*scale)+(mode.selectedSegmentIndex == 0 ? "Tap another vertex" : "Tap another face")
            }
            return
        }
        let b = picks[1]
        let delta = b.point-a.point
        if let first = a.edge,let second = b.edge {
            let gap = first.gap(to:second)
            lines.append(.init(a:gap.a,b:gap.b,group:1,highlighted:false))
            status.text = String(format:"Lengths %.3f and %.3f \(suffix)\nGap %.3f \(suffix)    Angle %.2f°",first.distance*scale,second.distance*scale,gap.distance*scale,RulerSegment.angle(first.direction,second.direction))
        } else if mode.selectedSegmentIndex == 2 {
            let angle = RulerSegment.angle(a.normal,b.normal)
            if abs(dot(a.normal,b.normal)) > 0.999 {
                let offset = dot(delta,a.normal)
                lines.append(.init(a:a.point,b:a.point+offset*a.normal,group:1,highlighted:false))
                let detail = setDistanceButton.isEnabled ? "\nTap Set to move the second feature" : "\nSet needs two different movable features"
                status.text = String(format:"Parallel faces · %.3f \(suffix) apart",abs(offset)*scale) + detail
            } else { status.text = String(format:"Plane angle %.2f°",angle) }
        } else {
            lines.append(.init(a:a.point,b:b.point,group:1,highlighted:false))
            status.text = String(format:"Distance %.3f \(suffix)\nΔX %.3f   ΔY %.3f   ΔZ %.3f",length(delta)*scale,delta.x*scale,delta.y*scale,delta.z*scale)
        }
    }
    #if DEBUG
    func checkEdge() -> Bool {
        mode.selectedSegmentIndex = 1
        clear()
        let canvas = editor.canvas
        for edge in edges.sorted(by:{ $0.distance>$1.distance }).prefix(40) {
            let point = (edge.a+edge.b)/2
            let p = canvas.measureProjection(point)
            guard let picked = canvas.rulerHit(p,edges,mode:1)?.2,abs(picked.distance-edge.distance)<0.001 else { continue }
            pick(p)
            let original = status.text
            unit.sendActions(for:.touchUpInside)
            let converted = status.text?.contains(String(format:"%.3f in",picked.distance/25.4)) == true
            unit.sendActions(for:.touchUpInside)
            return converted && status.text == original && picks.count == 1 && !canvas.guides.isEmpty
        }
        return false
    }
    #endif
    func close() {
        editor.canvas.updateDimensions = nil
        editor.canvas.onMeasure = nil
        editor.canvas.guides = []
        restore()
        for view in dots+[bar,status] { view.removeFromSuperview() }
        editor.rulerTool = nil
        editor.bars()
    }
}

extension Editor {
    func measurePart() {
        guard !inspecting,section == nil,direct == nil,canvas.sketch == nil,!canvas.faces.isEmpty else {
            message("Finish sketching and add a solid to measure.")
            return
        }
        rulerTool = RulerTool(self)
        rulerTool?.start()
    }
}
