import UIKit
import simd

/// Measure in the style of desktop CAD: tap snap points, edges or faces.
/// Two picks show distance and ΔX/ΔY/ΔZ; Set moves the second sketch or
/// feature to an exact distance.
@MainActor final class RulerTool {
    private unowned let editor:Editor
    private let bar = UIStackView()
    private let status = UILabel()
    private let unit = UIButton(type:.system)
    private let setButton = UIButton(type:.system)
    private let snapToggle = UIButton(type:.system)
    private let markers = UIView()
    private let layers:[SnapPoint.Kind:CAShapeLayer] = [.corner:CAShapeLayer(),.midpoint:CAShapeLayer(),.center:CAShapeLayer(),.origin:CAShapeLayer()]
    /// Show the document's dual dimension unit instead of its main length unit.
    private var inches = false
    private var showSnaps = true
    private var unitLength:DocumentUnits.Length { inches ? (DocumentUnits.current.dualLength ?? .inches) : DocumentUnits.current.length }
    private var decimals:Int { inches ? DocumentUnits.current.dualDecimals : DocumentUnits.current.lengthDecimals }
    private var scale:Float { Float(1/unitLength.scale) }
    private var suffix:String { unitLength.symbol }
    private let dots = [UIView(),UIView()]
    private var edges = [RulerSegment]()
    private(set) var snaps = [SnapPoint]()
    private(set) var picks = [MeasurePick]()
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
        markers.isUserInteractionEnabled = false
        markers.frame = editor.view.bounds
        markers.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        let colors:[SnapPoint.Kind:UIColor] = [.corner:.systemBlue,.midpoint:.systemGreen,.center:.systemRed,.origin:.systemOrange]
        for (kind,layer) in layers {
            layer.fillColor = colors[kind]?.withAlphaComponent(0.85).cgColor
            layer.strokeColor = UIColor.white.cgColor
            layer.lineWidth = 1
            markers.layer.addSublayer(layer)
        }
        editor.view.insertSubview(markers,aboveSubview:canvas)
        for dot in dots {
            dot.isHidden = true
            dot.isUserInteractionEnabled = false
            dot.bounds.size = CGSize(width:18,height:18)
            dot.backgroundColor = .systemOrange
            dot.layer.cornerRadius = 9
            dot.layer.borderWidth = 2.5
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
        let title = UILabel()
        title.text = "Measure"
        title.font = .systemFont(ofSize:16,weight:.bold)
        snapToggle.setImage(UIImage(systemName:"scope"),for:.normal)
        snapToggle.accessibilityLabel = "Show snap points"
        snapToggle.widthAnchor.constraint(equalToConstant:44).isActive = true
        snapToggle.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            showSnaps.toggle()
            snapToggle.tintColor = showSnaps ? nil : .secondaryLabel
            placeDots()
        },for:.touchUpInside)
        unit.widthAnchor.constraint(equalToConstant:42).isActive = true
        unit.setTitle(suffix,for:.normal)
        unit.accessibilityLabel = "Switch measurement units"
        unit.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            inches.toggle()
            UIView.performWithoutAnimation { self.unit.setTitle(self.suffix,for:.normal); self.bar.layoutIfNeeded() }
            if !picks.isEmpty { describe() }
        },for:.touchUpInside)
        setButton.setTitle("Set…",for:.normal)
        setButton.titleLabel?.font = .systemFont(ofSize:16,weight:.semibold)
        setButton.accessibilityLabel = "Set the distance by moving the second sketch or feature"
        setButton.widthAnchor.constraint(equalToConstant:56).isActive = true
        setButton.addAction(UIAction { [weak self] _ in self?.setDistance() },for:.touchUpInside)
        for view in [exit,title,snapToggle,unit,setButton,reset] as [UIView] { bar.addArrangedSubview(view) }
        bar.alignment = .center
        bar.spacing = 6
        bar.isLayoutMarginsRelativeArrangement = true
        bar.layoutMargins = UIEdgeInsets(top:0,left:4,bottom:0,right:8)
        bar.backgroundColor = .white
        bar.layer.cornerRadius = 22
        bar.layer.shadowOpacity = 0.12
        bar.layer.shadowRadius = 6
        editor.view.addSubview(bar)
        status.backgroundColor = UIColor(white:0.1,alpha:0.92)
        status.textColor = .white
        status.textAlignment = .center
        status.font = .monospacedDigitSystemFont(ofSize:14,weight:.medium)
        status.numberOfLines = 4
        status.adjustsFontSizeToFitWidth = true
        status.minimumScaleFactor = 0.65
        status.layer.cornerRadius = 18
        status.clipsToBounds = true
        status.text = "Finding edges and snap points…"
        status.isUserInteractionEnabled = true
        status.accessibilityHint = "Tap to copy the measurement"
        status.addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(copyMeasurement)))
        editor.view.addSubview(status)
        editor.view.setNeedsLayout()
        editor.view.layoutIfNeeded()
        canvas.fit()
        let faces = canvas.faces, part = editor.part
        let names = part.indices.map { editor.treeName($0) }
        editor.worker.async { [weak self] in
            let edges = Dictionary(grouping:faces,by:\.bodySlot).values.flatMap { body in
                body.boundaries(merge:true).map { RulerSegment(a:$0.0,b:$0.1) }
            }
            let snaps = part.measureSnaps { names.indices.contains($0) ? names[$0] : "Step \($0+1)" } + edges.cornerSnaps()
            DispatchQueue.main.async { [weak self] in
                guard let self,self.editor.rulerTool === self else { return }
                self.ready = true
                self.edges = edges
                self.snaps = snaps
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
        describe()
        UIPasteboard.general.string = status.text?.components(separatedBy:"\nTap").first
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIView.animate(withDuration:0.12,animations:{ self.status.alpha = 0.5 }) { _ in
            UIView.animate(withDuration:0.15) { self.status.alpha = 1 }
        }
    }
    func layout(_ safe:CGRect) {
        let w = min(420,safe.width-12)
        bar.frame = CGRect(x:safe.midX-w/2,y:safe.minY+6,width:w,height:48)
        status.frame = CGRect(x:safe.midX-w/2,y:safe.maxY-90,width:w,height:82)
        markers.frame = editor.view.bounds
        placeDots()
    }
    private func placeDots() {
        let canvas = editor.canvas
        for (i,view) in dots.enumerated() {
            view.isHidden = true
            guard picks.indices.contains(i) else { continue }
            view.center = canvas.convert(canvas.screen(picks[i].point),to:editor.view)
            view.isHidden = !canvas.bounds.contains(canvas.screen(picks[i].point))
        }
        var paths:[SnapPoint.Kind:UIBezierPath] = [:]
        for kind in layers.keys { paths[kind] = UIBezierPath() }
        if showSnaps && ready {
            for s in snaps {
                let c = canvas.screen(s.point)
                guard canvas.bounds.contains(c) else { continue }
                let p = canvas.convert(c,to:editor.view)
                let path = paths[s.kind]!
                switch s.kind {
                case .corner: path.append(UIBezierPath(rect:CGRect(x:p.x-3.5,y:p.y-3.5,width:7,height:7)))
                case .midpoint:
                    path.move(to:CGPoint(x:p.x,y:p.y-4.5)); path.addLine(to:CGPoint(x:p.x+4.5,y:p.y+3.5))
                    path.addLine(to:CGPoint(x:p.x-4.5,y:p.y+3.5)); path.close()
                case .center,.origin: path.append(UIBezierPath(ovalIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8)))
                }
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (kind,layer) in layers { layer.path = paths[kind]?.cgPath }
        CATransaction.commit()
    }
    private func clear() {
        picks.removeAll()
        setButton.isEnabled = false
        editor.canvas.guides = []
        placeDots()
        status.text = "Tap corners ■, midpoints ▲, centers ● or the origin, or any edge or face.\nTwo picks give distance and ΔX ΔY ΔZ."
    }

    /// Snap first (within about 22 pt, front-most wins), then edges, then faces.
    func resolvePick(_ p:P) -> MeasurePick? {
        let canvas = editor.canvas
        let ppu = canvas.pointsPerUnit
        var best:(SnapPoint,Float,Float)?
        for s in snaps {
            let (q,depth) = canvas.measureView(s.point)
            let d = length(q-p)*ppu
            guard d < 22 else { continue }
            // Prefer points nearer the finger; among near-equal, the one toward the viewer.
            if let b = best, d > b.1+3 || (abs(d-b.1) <= 3 && depth <= b.2) { continue }
            best = (s,d,depth)
        }
        let (face,facePoint) = canvas.measureFace(p)
        if let (s,_,_) = best {
            return MeasurePick(kind:.point(s.kind),point:s.point,owner:s.owner ?? face.map(\.id),label:s.label)
        }
        if let hit = canvas.rulerHit(p,edges,mode:1), let edge = hit.2 {
            return MeasurePick(kind:.edge,point:hit.0,edge:edge,owner:face.map(\.id),label:"Edge")
        }
        if let face {
            return MeasurePick(kind:.face,point:facePoint,normal:face.normal,owner:face.id,label:"Face")
        }
        return nil
    }
    func pick(_ p:P) {
        guard ready else { return }
        guard let hit = resolvePick(p) else { status.text = "Nothing here · Zoom in or rotate the part"; return }
        add(hit)
    }
    func add(_ hit:MeasurePick) {
        if picks.count == 2 { clear() }
        picks.append(hit)
        UISelectionFeedbackGenerator().selectionChanged()
        setButton.isEnabled = movableTarget() != nil
        describe()
    }

    // MARK: Results
    private func f(_ x:Float) -> String { DocumentUnits.current.number(Double(x*scale),decimals:decimals) }
    private func describe() {
        let canvas = editor.canvas
        placeDots()
        var lines = picks.compactMap { $0.edge }.map { Viewport.Guide(a:$0.a,b:$0.b,group:0,highlighted:true) }
        defer { canvas.guides = lines }
        guard let a = picks.first else { return }
        guard picks.count == 2 else {
            switch a.kind {
            case .edge: status.text = "\(a.label) · length \(f(a.edge?.distance ?? 0)) \(suffix)\nTap a second point, edge or face"
            case .face: status.text = "Face\nTap a second face, edge or point"
            case .point: status.text = "\(a.label)\nX \(f(a.point.x))  Y \(f(a.point.y))  Z \(f(a.point.z)) \(suffix)\nTap a second point"
            }
            return
        }
        let b = picks[1]
        let m = measurement(a,b)
        lines.append(.init(a:m.from,b:m.to,group:1,highlighted:false))
        var text = "\(m.title) \(f(m.distance)) \(suffix)"
        if let angle = m.angle { text = m.parallel ? text : String(format:"Angle %.2f°",angle) }
        let d = m.to-m.from
        if m.showDelta { text += "\nΔX \(f(d.x))   ΔY \(f(d.y))   ΔZ \(f(d.z))" }
        text += "\n\(a.label)  →  \(b.label)"
        if setButton.isEnabled { text += "\nTap Set… to move \(targetName ?? "the second pick")" }
        status.text = text
    }
    func measurement(_ a:MeasurePick,_ b:MeasurePick) -> Measurement { Measurement(a,b) }

    // MARK: Set distance
    /// The step Set moves: the second pick's owner, or the sketch it is built from.
    private func movableTarget() -> Int? {
        guard picks.count == 2, let owner = picks[1].owner, editor.part.indices.contains(owner) else { return nil }
        var target = owner
        if let sketch = editor.sketchIndex(editor.part[owner].profile) { target = sketch }
        let firstOwner = picks[0].owner.map { editor.sketchIndex(editor.part[$0].profile) ?? $0 }
        guard firstOwner != target else { return nil }
        let step = editor.part[target]
        guard !step.isPlane, !step.isEquations, step.boolean == nil, !step.advanced else { return nil }
        if step.isSketch || step.translated(by:.zero) != nil { return target }
        return nil
    }
    private var targetName:String? { movableTarget().map { editor.treeName($0) } }

    enum Axis: String { case along = "Distance", x = "ΔX", y = "ΔY", z = "ΔZ" }
    private func setDistance() {
        guard let target = movableTarget(), picks.count == 2 else { return }
        let m = measurement(picks[0],picks[1])
        let d = m.to-m.from
        let alert = UIAlertController(title:"Set distance",message:"Move \(editor.treeName(target)) so the measurement equals the value (\(suffix)). Choose which value to drive.",preferredStyle:.alert)
        alert.addTextField { [self] field in
            field.keyboardType = .numbersAndPunctuation
            field.text = f(m.distance)
        }
        var axes:[(Axis,Float)] = [(.along,m.distance)]
        if m.showDelta { axes += [(.x,d.x),(.y,d.y),(.z,d.z)] }
        for (axis,current) in axes {
            alert.addAction(UIAlertAction(title:axis == .along ? "\(m.title) (now \(f(current)))" : "\(axis.rawValue) (now \(f(current)))",style:.default) { [weak self,weak alert] _ in
                guard let self, let text = alert?.textFields?.first?.text,
                      let value = Float(text.replacingOccurrences(of:",",with:".")) else { return }
                if let problem = self.apply(axis,value:value/self.scale,target:target) { self.editor.message(problem) }
            })
        }
        alert.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        editor.present(alert,animated:true)
    }
    /// Move the target so the chosen measurement equals `value` (mm).
    @discardableResult func apply(_ axis:Axis,value:Float,target:Int) -> String? {
        guard picks.count == 2, value.isFinite, abs(value) <= 5000 else { return "Enter a value within ±5000 mm." }
        let m = measurement(picks[0],picks[1])
        let d = m.to-m.from
        var delta = V.zero
        switch axis {
        case .along:
            guard value >= 0 else { return "Distances cannot be negative. Use ΔX, ΔY or ΔZ for a signed offset." }
            guard m.distance > 1e-5 || m.parallel else { return "The picks coincide, so the direction is unknown. Use ΔX, ΔY or ΔZ." }
            let dir = m.distance > 1e-5 ? d/m.distance : V(0,0,1)
            delta = dir*(value-m.distance)
        case .x: delta.x = value-d.x
        case .y: delta.y = value-d.y
        case .z: delta.z = value-d.z
        }
        guard let next = editor.moving(target,by:delta) else {
            return "\(editor.treeName(target)) cannot move that way. Sketches on a plane or face move only within it; edit the plane offset instead. Bound dimensions must be changed in Equations."
        }
        var steps = editor.part
        steps[target] = next
        close()
        editor.commit(steps)
        return nil
    }

    #if DEBUG
    func checkEdge() -> Bool {
        let canvas = editor.canvas
        for edge in edges.sorted(by:{ $0.distance>$1.distance }).prefix(40) {
            let p = canvas.measureProjection((edge.a*0.3+edge.b*0.7))
            guard let hit = resolvePick(p), case .edge = hit.kind, abs((hit.edge?.distance ?? 0)-edge.distance) < 0.001 else { continue }
            add(hit)
            let original = status.text
            unit.sendActions(for:.touchUpInside)
            let converted = status.text?.contains(String(format:"%.3f in",edge.distance/25.4)) == true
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
        for view in dots+[bar,status,markers] { view.removeFromSuperview() }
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
    func moving(_ i:Int,by delta:V) -> Feature? { part.moving(i,by:delta) }
}
