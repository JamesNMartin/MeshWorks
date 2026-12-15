import MetalKit

final class HistoryPanel: UIView {
    private let title = UILabel()
    private let close = UIButton(type:.system)
    private let filter = UISegmentedControl(items:["All steps","Selected"])
    private let list = UIScrollView()
    private let rows = UIStackView()
    private weak var editor: Editor?
    private var expanded: Int?
    private let empty = UILabel()
    override init(frame:CGRect) {
        super.init(frame:frame)
        backgroundColor = .white
        layer.cornerRadius = 19
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.13
        layer.shadowRadius = 18
        layer.shadowOffset = .init(width:0,height:5)
        title.text = "History"
        title.font = .boldSystemFont(ofSize:21)
        close.setImage(UIImage(systemName:"xmark.circle.fill"),for:.normal)
        close.tintColor = .secondaryLabel
        close.accessibilityLabel = "Close history"
        close.addAction(UIAction { [weak self] _ in self?.editor?.toggleHistory() },for:.touchUpInside)
        filter.selectedSegmentIndex = 0
        filter.addAction(UIAction { [weak self] _ in self?.reload() },for:.valueChanged)
        rows.axis = .vertical
        rows.spacing = 5
        empty.textAlignment = .center
        empty.textColor = .secondaryLabel
        empty.font = .systemFont(ofSize:14)
        for v in [title,close,filter,list] as [UIView] { addSubview(v) }
        list.addSubview(rows)
        rows.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([rows.topAnchor.constraint(equalTo:list.contentLayoutGuide.topAnchor),rows.bottomAnchor.constraint(equalTo:list.contentLayoutGuide.bottomAnchor),rows.leadingAnchor.constraint(equalTo:list.contentLayoutGuide.leadingAnchor),rows.trailingAnchor.constraint(equalTo:list.contentLayoutGuide.trailingAnchor),rows.widthAnchor.constraint(equalTo:list.frameLayoutGuide.widthAnchor)])
    }
    required init?(coder:NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        title.frame = CGRect(x:18,y:8,width:bounds.width-65,height:38)
        close.frame = CGRect(x:bounds.width-48,y:4,width:44,height:44)
        filter.frame = CGRect(x:12,y:52,width:bounds.width-24,height:30)
        list.frame = CGRect(x:9,y:93,width:bounds.width-18,height:max(0,bounds.height-104))
    }
    func show(_ editor:Editor) {
        self.editor = editor
        if expanded != editor.index { expanded = editor.index }
        reload()
    }
    private func reload() {
        guard let e = editor else { return }
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let layout = e.part.bodyLayout
        let inactive = layout.inactive
        for (i,f) in e.part.enumerated() where filter.selectedSegmentIndex == 0 || i == e.index {
            let active = i == e.index
            let card = UIStackView()
            card.axis = .vertical
            card.layer.cornerRadius = 12
            card.backgroundColor = active ? UIColor.systemBlue.withAlphaComponent(0.105) : .secondarySystemBackground
            let line = UIStackView()
            var config = UIButton.Configuration.plain()
            config.image = UIImage(systemName:f.suppressed ? "eye.slash" : (f.revolution != nil ? "rotate.3d" : (f.cut ? "minus.square" : "plus.square")))
            config.imagePadding = 9
            config.title = "\(i+1)   " + f.name
            let target = layout.name(f.bodyID)
            let detail = f.boolean.map { target+" · "+layout.name($0.tool) } ?? (layout.order.count > 1 ? target+" · "+f.extent : f.planeName+" · "+f.extent)
            config.subtitle = e.bodyErrors[i] ?? (inactive.contains(i) ? (f.suppressed ? "Suppressed" : "Parent suppressed") : detail)
            config.titleAlignment = .leading
            config.titleLineBreakMode = .byTruncatingTail
            config.titleTextAttributesTransformer = .init { a in var t = a; t.font = .systemFont(ofSize:14,weight:.semibold); return t }
            config.subtitleTextAttributesTransformer = .init { a in var t = a; t.font = .systemFont(ofSize:12); t.foregroundColor = .secondaryLabel; return t }
            let row = UIButton(configuration:config)
            row.contentHorizontalAlignment = .leading
            row.tintColor = active ? .systemBlue : (f.suppressed ? .tertiaryLabel : .label)
            row.addAction(UIAction { [weak e,weak self] _ in
                guard let self, let e else { return }
                let collapsing = e.index == i && self.expanded == i
                guard e.pending == nil else { return }
                e.canvas.sketch = nil
                e.canvas.selected = i
                e.faceStart = nil
                e.bars()
                if collapsing { self.expanded = nil; self.reload() }
            },for:.touchUpInside)
            let menu = UIButton(type:.system)
            menu.setImage(UIImage(systemName:"ellipsis"),for:.normal)
            menu.widthAnchor.constraint(equalToConstant:44).isActive = true
            menu.accessibilityLabel = "Step options"
            menu.showsMenuAsPrimaryAction = true
            var items = [
                e.item("Edit parameters") { $0.edit(f,i) },
                e.item("Rename") { $0.renameStep(i) },
                e.item("Zoom to feature") { e in
                    e.canvas.selected = i
                    e.canvas.focusOn(i)
                    e.bars()
                    if e.view.bounds.width < 750 { e.toggleHistory() }
                },

                e.item(f.suppressed ? "Unsuppress" : "Suppress") { e in var part = e.part; part[i].suppressed.toggle(); e.commit(part) }
            ]
            if f.boolean == nil {
                items.append(e.item(f.patternCells.count == 1 ? "Pattern" : "Edit pattern") { e in e.edit(f,i); e.direct?.startPattern() })
                items.append(e.item(f.mirror == nil ? "Mirror" : "Edit mirror") { e in e.edit(f,i); e.direct?.startMirror() })
                items.append(e.item("Duplicate") { $0.edit(f) })
            }
            if f.support != nil {
                items.append(e.item("Detach from parent") { editor in
                    var steps = editor.part
                    steps[i].support = nil
                    editor.commit(steps)
                })
            }
            if f.frame != nil && f.support == nil {
                items.append(e.item("Edit sketch plane…") { $0.customPlane(index:i) })
            }
            if i > 0 { items.append(e.item("Move earlier") { e in var part = e.part; part.swapAt(i,i-1); e.commit(part) }) }
            if i+1 < e.part.count { items.append(e.item("Move later") { e in var part = e.part; part.swapAt(i,i+1); e.commit(part) }) }
            let remove = e.item("Delete") { e in var part = e.part; part.remove(at:i); e.commit(part) }
            remove.attributes = .destructive
            menu.menu = UIMenu(children:items+[remove])
            line.addArrangedSubview(row)
            line.addArrangedSubview(menu)
            line.heightAnchor.constraint(equalToConstant:55).isActive = true
            card.addArrangedSubview(line)
            if expanded == i {
                let label = UILabel()
                label.font = .monospacedDigitSystemFont(ofSize:13,weight:.regular)
                label.numberOfLines = 0
                label.textColor = .secondaryLabel
                let shape = f.sketch.map { "\($0.points.count) vertices" } ?? ([Profile.circle,.hexagon].contains(f.shape) ? "Ø \(f.width) mm" : "\(f.width) × \(f.height) mm")
                var details = ["   \(shape)","   Offset  \(f.offset) mm"]
                if let op = f.boolean {
                    details = ["   Target · "+target,"   Tool · "+layout.name(op.tool),"   "+f.extent]
                }
                if let error = e.bodyErrors[i] { details.append(error) }
                if let link = f.support,let parent = e.part.firstIndex(where:{ $0.uid == link.parent }) {
                    details.append("   Attached to step \(parent+1)")
                }
                if f.patternCells.count > 1 { details.append("   \(f.activeCopies.count) active · " + f.patternTitle) }
                if let draft = f.draft { details.append("   Draft · \(draft)°") }
                if let hole = f.hole,hole.kind != .simple {
                    details.append("   Head · Ø \(hole.diameter) mm")
                    details.append(hole.kind == .counterbore ? "   Seat · \(hole.recess) mm" : "   Cone · \(hole.angle)°")
                }
                if let shell = f.shell { details.append("   Wall · \(shell.thickness) mm · \(shell.opening.rawValue)") }
                if let m = f.mirror { details.append("   Mirror · \(m.name) · \(m.offset) mm") }
                if f.treatment != nil { details.append("   Edge treatments") }
                label.text = details.joined(separator:"\n")
                card.addArrangedSubview(label)
                let edit = UIButton(type:.system)
                edit.setTitle("Edit parameters",for:.normal)
                edit.addAction(e.item("Edit parameters") { $0.edit(f,i) },for:.touchUpInside)
                edit.heightAnchor.constraint(equalToConstant:43).isActive = true
                card.addArrangedSubview(edit)
            }
            rows.addArrangedSubview(card)
            if active {
                list.layoutIfNeeded()
                list.scrollRectToVisible(card.convert(card.bounds,to:list),animated:false)
            }
        }
        if rows.arrangedSubviews.isEmpty {
            empty.text = e.part.isEmpty ? "Sketch a profile to start" : "Select a face in the model"
            rows.addArrangedSubview(empty)
        }
    }
}

extension Editor: UIPencilInteractionDelegate {
    func installWorkspace() {
        view.backgroundColor = UIColor(red:0.925,green:0.943,blue:0.961,alpha:1)
        view.tintColor = UIColor(red:0.055,green:0.39,blue:0.92,alpha:1)
        view.addSubview(canvas)
        navigator.isNavigator = true
        navigator.isOpaque = false
        navigator.backgroundColor = .clear
        navigator.clearColor = MTLClearColorMake(0,0,0,0)
        let box = Feature(width:50,height:50,offset:-25,depth:50).solid(0)
        navigator.display(box,boundaries:box.boundaries(),volume:0)
        navigator.accessibilityLabel = "View cube. Drag to orbit, tap a face to orient."
        navigator.onPick = { [weak self] face,_ in
            guard let self, canvas.sketch == nil else { return }
            if let face { canvas.look(at:face.normal) } else { canvas.orient() }
        }
        canvas.cameraChanged = { [weak self] yaw,pitch in self?.navigator.setAngles(yaw,pitch) }
        navigator.cameraChanged = { [weak self] yaw,pitch in
            guard let self, canvas.sketch == nil else { return }
            canvas.setAngles(yaw,pitch)
        }
        view.addSubview(navigator)
        for bar in [header,controls,actions] {
            bar.distribution = bar == header ? .fill : .fillEqually
            bar.isLayoutMarginsRelativeArrangement = true
            bar.directionalLayoutMargins = .init(top:4,leading:6,bottom:4,trailing:6)
            bar.backgroundColor = .white
            bar.layer.cornerRadius = 17
            bar.layer.cornerCurve = .continuous
            bar.layer.shadowColor = UIColor.black.cgColor
            bar.layer.shadowRadius = 9
            bar.layer.shadowOpacity = 0.11
            bar.layer.shadowOffset = CGSize(width:0,height:3)
            view.addSubview(bar)
        }
        // The status strip shares this column. Keep the stack's padding symmetric
        // even when UIKit reports a trailing safe area inside the stack.
        controls.insetsLayoutMarginsFromSafeArea = false
        controls.directionalLayoutMargins = .init(top:3,leading:4,bottom:3,trailing:4)
        controls.axis = .vertical
        titleLabel.font = .systemFont(ofSize:16,weight:.bold)
        titleLabel.textColor = .label
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        for label in [hint,info] {
            label.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium)
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.72
            label.layer.cornerRadius = 12
            label.clipsToBounds = true
            label.isUserInteractionEnabled = false
            view.addSubview(label)
        }
        hint.backgroundColor = UIColor(white:0.1,alpha:0.87)
        hint.textColor = .white
        info.textColor = .secondaryLabel
        panel.isHidden = true
        view.addSubview(panel)
        if #available(iOS 17.5,*) { canvas.addInteraction(UIPencilInteraction(delegate:self)) }
        else {
            let interaction = UIPencilInteraction()
            interaction.delegate = self
            canvas.addInteraction(interaction)
        }
        canvas.quickProfile = { [weak self] in self?.quickShape ?? .rectangle }
        canvas.quickPlane = { [weak self] in self?.plane ?? .top }
        canvas.onLiveSize = { [weak self] f in
            guard let self else { return }
            hint.text = [Profile.circle,.hexagon].contains(f.shape) ? String(format:"Ø %.2f mm",f.width) : String(format:"%.2f × %.2f mm",f.width,f.height)
        }
    }

    func layoutWorkspace() {
        let safe = view.safeAreaLayoutGuide.layoutFrame
        let dock = safe.width > 740
        let wide = !panel.isHidden && dock
        let compact = safe.height < 440
        let sidebar: CGFloat = min(305,safe.width-22)
        let available = safe.width - (wide ? sidebar+14 : 0)
        let x = safe.minX+10, y = safe.minY+6
        let right = safe.minX+available-10
        canvas.frame = view.bounds
        let trailingInset = view.bounds.maxX-safe.maxX
        let hasStatusColumn = !compact && panel.isHidden && trailingInset >= 76
        header.isHidden = direct != nil || section != nil || inspecting
        info.isHidden = header.isHidden
        if let rulerTool {
            for v in [actions,controls,hint,navigator] as [UIView] { v.isHidden = true }
            canvas.workingBounds = safe.insetBy(dx:12,dy:76)
            rulerTool.layout(safe)
            return
        }
        if let inspector {
            for v in [actions,controls,hint,navigator] as [UIView] { v.isHidden = true }
            canvas.workingBounds = CGRect(x:safe.minX+12,y:safe.minY+62,width:safe.width-24,height:max(80,safe.height-204))
            inspector.layout(safe)
            return
        }
        if let section {
            for v in [actions,controls,hint,navigator] as [UIView] { v.isHidden = true }
            var area = safe.insetBy(dx:12,dy:76)
            if hasStatusColumn { area.size.width += trailingInset }
            canvas.workingBounds = area
            section.layout(safe)
            return
        }
        if let direct {
            for v in [actions,controls,hint,navigator] as [UIView] { v.isHidden = true }
            var modelArea = safe
            if hasStatusColumn { modelArea.size.width += trailingInset }
            canvas.workingBounds = modelArea.insetBy(dx:12,dy:60)
            direct.layout(safe)
            return
        }
        header.frame = CGRect(x:x,y:y,width:min(available-20,356),height:50)
        let n = CGFloat(max(actions.arrangedSubviews.count,1))
        let column = !compact
        actions.axis = column ? .vertical : .horizontal
        if column {
            let h = min(n*56+8,safe.height-155)
            actions.frame = CGRect(x:x,y:safe.midY-h/2,width:74,height:h)
        } else {
            let width = min(n*64+12,available-22)
            actions.frame = CGRect(x:safe.minX+(available-width)/2,y:safe.maxY-57,width:width,height:54)
        }
        controls.axis = compact ? .horizontal : .vertical
        navigator.isHidden = compact || (!dock && !panel.isHidden) || canvas.sketch != nil
        navigator.frame = CGRect(x:right-75,y:y+75,width:82,height:82)
        if compact {
            controls.frame = CGRect(x:right-152,y:y,width:152,height:50)
        } else {
            let centerX = hasStatusColumn ? view.bounds.maxX-48 : right-27
            let top = hasStatusColumn ? safe.minY+120 : y+(navigator.isHidden ? 86 : 165)
            controls.frame = CGRect(x:centerX-27,y:top,width:54,height:144)
        }
        if compact && header.frame.maxX+8 > controls.frame.minX { header.frame.size.width = max(220,available-202) }
        let footer = safe.maxY-(compact ? 92 : 41)
        let w = min(available-24,335)
        hint.frame = CGRect(x:safe.minX+(available-w)/2,y:footer,width:w,height:32)
        info.frame = CGRect(x:safe.minX+(available-w)/2,y:y+54,width:w,height:21)
        if !dock && !compact {
            let h = min(safe.height*0.48,430)
            panel.frame = CGRect(x:x,y:safe.maxY-h,width:available-20,height:h)
        } else {
            panel.frame = CGRect(x:safe.maxX-sidebar-7,y:y,width:sidebar,height:safe.height-12)
        }
        if !dock && !panel.isHidden {
            if !compact {
                let h = min(n*48+8,panel.frame.minY-y-96)
                actions.frame = CGRect(x:x,y:y+79,width:74,height:max(0,h))
            }
            hint.isHidden = true
        } else { hint.isHidden = false }
        controls.isHidden = !panel.isHidden && !dock
        actions.isHidden = !panel.isHidden && !dock && !compact && actions.frame.height < n*43
        let leftEdge = column && !actions.isHidden ? actions.frame.maxX+4 : x
        let rightEdge = column && !controls.isHidden ? controls.frame.minX-4 : right
        let low = y+75
        let high = !panel.isHidden && !dock && !compact ? panel.frame.minY : footer
        canvas.workingBounds = CGRect(x:leftEdge,y:low,width:max(130,rightEdge-leftEdge),height:max(120,high-low))
        canvas.gridPlane = plane
    }
    func toggleHistory() {
        panel.isHidden.toggle()
        if !panel.isHidden { panel.show(self) }
        view.setNeedsLayout()
        bars()
    }
    func renameStep(_ i:Int) {
        let a = UIAlertController(title:"Rename feature",message:nil,preferredStyle:.alert)
        a.addTextField { $0.text = self.part[i].name }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Save",style:.default) { [weak a] _ in
            let text = a?.textFields?.first?.text?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            var next = self.part
            next[i].label = text.isEmpty ? nil : text
            self.commit(next)
        })
        present(a,animated:true)
    }
    func pencilInteractionDidTap(_ interaction:UIPencilInteraction) { switchPencil() }
    @available(iOS 17.5,*)
    func pencilInteraction(_ interaction:UIPencilInteraction,didReceiveTap tap:UIPencilInteraction.Tap) { switchPencil() }
    @available(iOS 17.5,*)
    func pencilInteraction(_ interaction:UIPencilInteraction,didReceiveSqueeze squeeze:UIPencilInteraction.Squeeze) {
        guard !inspecting,section == nil, squeeze.phase == .ended, canvas.isUserInteractionEnabled else { return }
        if pending != nil { acceptQuick() }
        else if canvas.sketch != nil { flipQuick() }
        else { startSketch(quickShape) }
    }
    private func switchPencil() {
        guard !inspecting,section == nil, canvas.isUserInteractionEnabled else { return }
        if pending != nil { flipQuick(); return }
        quickShape = quickShape == .circle ? .rectangle : .circle
        if pending == nil { canvas.sketch?.shape = quickShape }
        bars()
        if canvas.sketch == nil { hint.text = "Pencil · \(quickShape.rawValue)" }
    }
}

extension Editor {
    func startSketch(_ shape:Profile) {
        quickShape = shape
        let base = faceStart
        let previous = canvas.sketch
        canvas.selected = nil
        var feature = base ?? previous ?? Feature(plane:plane)
        feature.shape = shape
        plane = feature.plane
        faceStart = nil
        pending = nil
        canvas.guides = []
        canvas.sketch = feature
        panel.isHidden = true
        canvas.fit()
        bars()
    }
    func stage(_ f:Feature) {
        guard f.valid else { message("That sketch is outside the supported dimensions."); return }
        plane = f.plane
        quickShape = f.shape
        beginDirect(f,nil)
    }
    func acceptQuick() { direct?.apply() }
    func flipQuick() {
        if let direct {
            direct.flip()
        } else if var f = canvas.sketch {
            f.cut.toggle()
            f.depth = -f.depth
            canvas.sketch = f
            bars()
        }
    }
    func cancelQuick() {
        if let direct { direct.cancel(); return }
        pending = nil
        faceStart = nil
        canvas.sketch = nil
        canvas.clearHandle()
        canvas.guides = []
        bars()
    }
}

#if DEBUG
extension Editor {
    // Capture only this app's own rendering and controls for layout review.
    func inspectWorkspace() {
        func capture(_ name:String,_ next:@escaping()->Void) {
            view.setNeedsLayout()
            view.layoutIfNeeded()
            var cube:UIImage?
            if !navigator.isHidden {
                navigator.framebufferOnly = false
                navigator.capture = { image in cube = image }
                navigator.draw()
            }
            canvas.framebufferOnly = false
            canvas.capture = { [weak self] image in
                guard let self else { return }
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let result = UIGraphicsImageRenderer(bounds:view.bounds,format:format).image { context in
                    self.view.backgroundColor?.setFill()
                    context.fill(self.view.bounds)
                    image.draw(in:self.canvas.frame)
                    cube?.draw(in:self.navigator.frame)
                    for v in self.canvas.subviews where !v.isHidden && v is UIButton {
                        context.cgContext.saveGState()
                        context.cgContext.translateBy(x:v.frame.minX,y:v.frame.minY)
                        v.layer.render(in:context.cgContext)
                        context.cgContext.restoreGState()
                    }
                    for v in self.view.subviews where !v.isHidden && v !== self.canvas && v !== self.navigator {
                        context.cgContext.saveGState()
                        context.cgContext.translateBy(x:v.frame.minX,y:v.frame.minY)
                        v.layer.render(in:context.cgContext)
                        context.cgContext.restoreGState()
                    }
                }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(name+".png")
                do { try result.pngData()?.write(to:url); print("MeshWorks: workspace layout",name,view.bounds) }
                catch { print(error) }
                navigator.framebufferOnly = true
                canvas.framebufferOnly = true
                if name == "workspace" {
                    let centers = controls.arrangedSubviews.map { $0.center.x-self.controls.bounds.midX }
                    print("MeshWorks: toolbar",controls.frame,"horizontal offsets",centers,"cube",navigator.frame)
                }
                next()
            }
            canvas.setNeedsDisplay()
        }
        if ProcessInfo.processInfo.arguments.contains("-InspectCheck"),!canvas.faces.isEmpty {
            inspectMass()
            inspector?.onReady = { [self] report in
                inspector?.assign(SolidMaterial.samples[0])
                let ok = abs(report.volume-Double(canvas.volume)) < max(0.01,report.volume*0.00001)
                print("MeshWorks: mass volume",report.volume,ok ? "passed" : "failed")
                capture("properties") { [self] in
                    inspector?.close(false)
                    measurePart()
                    rulerTool?.onReady = { [self] in
                        print("MeshWorks: ruler selection",rulerTool?.checkEdge() == true ? "passed" : "failed")
                        capture("measure") { [self] in
                            rulerTool?.close()
                            ModelEdit.checkRails(from:self,capture:capture)
                        }
                    }
                }
            }
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-RailCheck") {
            ModelEdit.checkRails(from:self,capture:capture)
            return
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {
            capture("workspace") {
                self.toggleHistory()
                if !self.part.isEmpty { self.canvas.selected = 0; self.bars() }
                capture("history") {
                    self.toggleHistory()
                    self.canvas.selected = nil
                    guard let i = self.part.firstIndex(where:{ !$0.advanced }) else { return }
                    self.edit(self.part[i],i)
                    self.direct?.onPreview = {
                        capture("draft") { self.cancelQuick() }
                    }
                }
            }
        }
    }
}
#endif
