import simd
import UIKit

/// Docked Boss-Extrude / Cut-Extrude settings in the style of the SolidWorks
/// PropertyManager: From, Direction 1, Direction 2, Thin Feature and
/// Selected Contours. Every control edits the feature through ModelEdit.
@MainActor final class PropertyPanel: UIView {
    private weak var edit: ModelEdit?
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private(set) var contentHeight: CGFloat = 0
    /// Section hairlines: one device pixel, kept in step with the display scale.
    private var hairlines: [NSLayoutConstraint] = []

    init(_ edit: ModelEdit) {
        self.edit = edit
        super.init(frame:.zero)
        backgroundColor = .white
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = 9
        layer.shadowOpacity = 0.12
        layer.shadowOffset = CGSize(width:0,height:3)
        scroll.alwaysBounceVertical = false
        addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 6
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = .init(top:12,leading:14,bottom:14,trailing:14)
        scroll.addSubview(stack)
        registerForTraitChanges([UITraitDisplayScale.self]) { (self: Self, _: UITraitCollection) in
            let pixel = 1/self.traitCollection.displayScale
            self.hairlines.forEach { $0.constant = pixel }
        }
    }
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        scroll.frame = bounds.inset(by:UIEdgeInsets(top:dock == nil ? 0 : 14,left:0,bottom:0,right:0))
        handle.frame = CGRect(x:0,y:0,width:bounds.width,height:18)
        dock?.layoutGrip()
        let size = stack.systemLayoutSizeFitting(CGSize(width:bounds.width,height:0),withHorizontalFittingPriority:.required,verticalFittingPriority:.fittingSizeLevel)
        stack.frame = CGRect(x:0,y:0,width:bounds.width,height:size.height)
        scroll.contentSize = stack.frame.size
    }
    /// Top strip that drags the panel to float or dock it (iPad).
    let handle = UIView()
    var dock: PanelDock? {
        didSet {
            guard let dock, oldValue == nil else { return }
            addSubview(handle)
            dock.attach(panel:self,handle:handle)
        }
    }
    func measure(width:CGFloat) -> CGFloat {
        (dock == nil ? 0 : 14) + stack.systemLayoutSizeFitting(CGSize(width:width,height:0),withHorizontalFittingPriority:.required,verticalFittingPriority:.fittingSizeLevel).height
    }

    // MARK: Building blocks
    private func label(_ text:String,size:CGFloat = 14,weight:UIFont.Weight = .regular,color:UIColor = .label) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = .systemFont(ofSize:size,weight:weight)
        l.textColor = color
        l.numberOfLines = 0
        return l
    }
    private func section(_ title:String,toggle:Bool? = nil,_ changed:((Bool)->Void)? = nil) {
        let line = UIView()
        line.backgroundColor = .separator
        let hairline = line.heightAnchor.constraint(equalToConstant:1/traitCollection.displayScale)
        hairline.isActive = true
        hairlines.append(hairline)
        stack.addArrangedSubview(line)
        stack.setCustomSpacing(8,after:line)
        let row = UIStackView()
        row.spacing = 8
        row.alignment = .center
        if let toggle {
            let check = UIButton(type:.system)
            check.setImage(UIImage(systemName:toggle ? "checkmark.square.fill" : "square"),for:.normal)
            check.accessibilityLabel = title
            check.accessibilityValue = toggle ? "On" : "Off"
            check.addAction(UIAction { _ in changed?(!toggle) },for:.touchUpInside)
            check.widthAnchor.constraint(equalToConstant:28).isActive = true
            row.addArrangedSubview(check)
        }
        row.addArrangedSubview(label(title,size:15,weight:.semibold))
        stack.addArrangedSubview(row)
    }
    private func pulldown(_ title:String,_ menu:UIMenu,enabled:Bool = true) -> UIButton {
        var config = UIButton.Configuration.gray()
        config.title = title
        config.image = UIImage(systemName:"chevron.down")
        config.imagePlacement = .trailing
        config.imagePadding = 6
        config.baseForegroundColor = .label
        config.titleTextAttributesTransformer = .init { var o = $0; o.font = .systemFont(ofSize:14); return o }
        let b = UIButton(configuration:config)
        b.contentHorizontalAlignment = .fill
        b.menu = menu
        b.showsMenuAsPrimaryAction = true
        b.isEnabled = enabled
        return b
    }
    /// A length field shown and typed in the document units; commit gets millimetres.
    /// A field that commits through the editor's dimension entry, so units,
    /// "=expression" bindings and validation match the on-model labels.
    private func keyRow(_ icon:String,_ key:ModelEdit.Key,_ caption:String,edit:ModelEdit) -> UIStackView {
        let v = key.value(edit.feature)
        let shown = key.isLength ? DocumentUnits.current.length(Double(abs(v)),symbol:false) : String(format:"%g",v)
        let row = numberRow(icon,caption+key.displayUnit,0) { _ in }
        if let field = row.arrangedSubviews.compactMap({ $0 as? UITextField }).first {
            field.text = shown
            field.keyboardType = .numbersAndPunctuation
            field.addAction(UIAction { [weak self,weak field] _ in
                guard let e = self?.edit, let text = field?.text, text != shown else { return }
                e.enter(text,for:key)
            },for:.editingDidEnd)
        }
        return row
    }
    /// Apply an edit only if the result is a valid feature.
    private func attempt(_ message:String,_ body:@escaping(inout Feature)->Void) {
        guard let e = edit else { return }
        var trial = e.feature
        body(&trial)
        guard trial.valid else { e.showMessage(message); reload(); return }
        e.update { $0 = trial }
    }
    private func toggleRow(_ title:String,_ on:Bool,_ changed:@escaping(Bool)->Void) -> UIView {
        let row = UIStackView(); row.spacing = 10; row.alignment = .center
        let check = UIButton(type:.system)
        check.setImage(UIImage(systemName:on ? "checkmark.square.fill" : "square"),for:.normal)
        check.accessibilityLabel = title
        check.addAction(UIAction { _ in changed(!on) },for:.touchUpInside)
        check.widthAnchor.constraint(equalToConstant:28).isActive = true
        row.addArrangedSubview(check)
        row.addArrangedSubview(label(title,color:.label))
        return row
    }
    /// SolidWorks Loft / Boundary PropertyManager: Profiles (each section's
    /// height above the first), Guide Curves and Options.
    /// Boss or cut (SolidWorks has separate Boss/Base and Cut commands;
    /// here one feature switches): Boundary-Cut, Cut-Loft, Cut-Sweep.
    private func operationRow(_ f:Feature,edit:ModelEdit) {
        section("Operation")
        let ops:[UIMenuElement] = [("Boss / Base",false),("Cut",true)].map { title,cut in
            action(title,f.cut == cut) { e in if e.feature.cut != cut { e.flip() } }
        }
        stack.addArrangedSubview(pulldown(f.cut ? "Cut" : "Boss / Base",UIMenu(children:ops)))
    }
    private func loftSections(_ f:Feature,sections:[LoftSection],edit:ModelEdit) {
        operationRow(f,edit:edit)
        section("Profiles")
        stack.addArrangedSubview(label("Profile 1 · "+f.plane.rawValue+" plane at "+DocumentUnits.current.length(Double(f.offset)),color:.secondaryLabel))
        for (k,s) in sections.enumerated() {
            stack.addArrangedSubview(lengthRow("square.on.square","Profile \(k+2) at",s.offset) { [weak self] v in
                self?.attempt("Each profile must sit above the one before it.") { $0.loft?[k].offset = v }
            })
        }
        section("Guide Curves")
        let guides = (f.guide == nil ? 0 : 1)+(f.guideY == nil ? 0 : 1)
        if let d2 = f.guideRefs { stack.addArrangedSubview(label("Direction 2: \(d2.count) curve\(d2.count == 1 ? "" : "s") (3D sketch)",color:.secondaryLabel)) }
        stack.addArrangedSubview(label(guides == 0 ? "None · add a width (X) or depth (Y) guide from the feature menu." : [f.guide != nil ? "Width (X)" : nil,f.guideY != nil ? "Depth (Y)" : nil].compactMap { $0 }.joined(separator:" and ")+" guide",color:.secondaryLabel))
        if guides > 0 {
            stack.addArrangedSubview(toggleRow("Remove guide curves",false) { [weak self] _ in self?.attempt("This loft needs its guides.") { $0.guide = nil; $0.guideY = nil } })
        }
        section("Options")
        stack.addArrangedSubview(toggleRow("Smooth through all profiles (Boundary)",f.boundary == true) { [weak self] on in
            self?.attempt("A smooth blend needs at least three profiles.") { $0.boundary = on ? true : nil }
        })
        setNeedsLayout()
    }
    /// SolidWorks Sweep PropertyManager: Profile and Path, path corner radius.
    private func sweepSections(_ f:Feature,path:SweepPath,edit:ModelEdit) {
        operationRow(f,edit:edit)
        section("Profile and Path")
        let source = f.profile.flatMap { id in edit.editor.part.firstIndex { $0.uid == id } }.map { edit.editor.treeName($0) }
        stack.addArrangedSubview(label("Profile · "+(source ?? f.shape.rawValue),color:.secondaryLabel))
        var run:Float = 0
        for i in 1..<max(1,path.points.count) { run += simd_length(path.points[i]-path.points[i-1]) }
        stack.addArrangedSubview(label("Path · \(path.points.count) points · "+DocumentUnits.current.length(Double(run)),color:.secondaryLabel))
        section("Options")
        stack.addArrangedSubview(lengthRow("arrow.turn.up.right","Corner radius",path.radius) { [weak self] v in
            self?.attempt("That corner radius doesn't fit the path's segments.") { $0.sweepPath?.radius = max(0,v) }
        })
        stack.addArrangedSubview(label("Rounds the path's corners so the profile turns smoothly.",color:.secondaryLabel))
        setNeedsLayout()
    }
    /// SolidWorks Combine PropertyManager: operation, tool body, options.
    private func combineSections(_ f:Feature,op:BodyBoolean,edit:ModelEdit) {
        section("Operation Type")
        let ops:[UIMenuElement] = BodyBoolean.Operation.allCases.map { o in
            action(o.rawValue,o == op.operation) { [weak self] _ in self?.attempt("That combination isn't possible.") { $0.boolean?.operation = o } }
        }
        stack.addArrangedSubview(pulldown(op.operation.rawValue,UIMenu(children:ops)))
        section("Bodies to Combine")
        let names = edit.bodiesBefore
        let target = names.first { $0.id == f.bodyID }?.name ?? "Main body"
        let tool = names.first { $0.id == op.tool }?.name ?? "Tool body"
        stack.addArrangedSubview(label("Target · "+target,color:.secondaryLabel))
        let tools:[UIMenuElement] = names.filter { $0.id != f.body }.map { b in
            action(b.name,b.id == op.tool) { [weak self] _ in self?.attempt("That body can't be the tool.") { $0.boolean?.tool = b.id } }
        }
        stack.addArrangedSubview(pulldown("Tool · "+tool,UIMenu(children:tools),enabled:tools.count > 1))
        section("Options")
        stack.addArrangedSubview(toggleRow("Keep tool body",op.keepTool) { [weak self] on in
            self?.attempt("Can't keep the tool body here.") { $0.boolean?.keepTool = on }
        })
        if op.operation == .subtract {
            stack.addArrangedSubview(lengthRow("arrow.up.left.and.arrow.down.right","Clearance (indent)",op.clearance ?? 0) { [weak self] v in
                self?.attempt("Clearance must be 0–50 mm.") { $0.boolean?.clearance = v > 0 ? v : nil }
            })
        }
        setNeedsLayout()
    }
    /// SolidWorks Hole Wizard PropertyManager: Hole Type, Hole
    /// Specifications (bore, head, seat or cone, tap depth) and End Condition.
    private func holeSections(_ f:Feature,hole:HoleSpec,edit:ModelEdit) {
        section("Hole Type")
        var types:[UIMenuElement] = HoleSpec.Kind.allCases.map { kind in
            action(kind.rawValue,hole.thread == nil && kind == hole.kind) { $0.setHoleType(kind) }
        }
        types.append(UIMenu(title:"Tapped · metric coarse",children:HoleSpec.MetricThread.allCases.map { t in
            action(t.rawValue,t == hole.thread) { $0.setHoleType(nil,thread:t) }
        }))
        stack.addArrangedSubview(pulldown(hole.thread.map { "Tapped "+$0.rawValue } ?? hole.kind.rawValue,UIMenu(children:types)))

        section("Hole Specifications")
        stack.addArrangedSubview(keyRow("circle",.width,hole.thread == nil ? "Ø" : "Tap drill Ø",edit:edit))
        if hole.kind != .simple {
            stack.addArrangedSubview(keyRow("circle.circle",.head,hole.kind == .counterbore ? "C'bore Ø" : "C'sink Ø",edit:edit))
            stack.addArrangedSubview(hole.kind == .counterbore ? keyRow("arrow.down.to.line",.recess,"C'bore depth",edit:edit) : keyRow("angle",.included,"Angle",edit:edit))
        }
        if hole.thread != nil {
            stack.addArrangedSubview(keyRow("screwdriver",.threadDepth,"Tap depth",edit:edit))
        }

        section("End Condition")
        let extent = f.endCondition ?? .blind
        let ends:[UIMenuElement] = [Feature.Extent.blind,.through].map { e in
            action(e.rawValue,extent == e) { $0.update { $0.endCondition = e; $0.upTo = nil; $0.upToBody = nil } }
        }
        stack.addArrangedSubview(pulldown(extent.rawValue,UIMenu(children:ends)))
        if extent != .through { stack.addArrangedSubview(keyRow("ruler",.depth,"Depth",edit:edit)) }
        stack.addArrangedSubview(label(f.holeCallout(through:extent == .through),color:.secondaryLabel))
        setNeedsLayout()
    }
    /// SolidWorks Revolve PropertyManager: Axis of Revolution, then
    /// Direction 1 (Blind or Mid-Plane) with its angle.
    private func revolveSections(_ f:Feature,sweep:Float,edit:ModelEdit) {
        section("Axis of Revolution")
        let lines = f.sketch?.construction ?? []
        var axes:[UIMenuElement] = [action("Sketch vertical axis",f.revolveAxis == nil) { $0.update { $0.revolveAxis = nil } }]
        for k in lines.indices { axes.append(action("Centerline \(k+1)",f.revolveAxis == k) { $0.update { $0.revolveAxis = k } }) }
        stack.addArrangedSubview(pulldown(f.revolveAxis.map { "Centerline \($0+1)" } ?? "Sketch vertical axis",UIMenu(children:axes),enabled:!lines.isEmpty))
        if f.rib != nil { stack.addArrangedSubview(label("The axis centerline is left out of the wall's path.",color:.secondaryLabel)) }
        else if lines.isEmpty { stack.addArrangedSubview(label("Draw a centerline in the sketch to revolve about it.",color:.secondaryLabel)) }

        if let t = f.rib {
            section("Thin Feature")
            stack.addArrangedSubview(lengthRow("square.split.1x2","Thickness",t) { [weak self] v in
                self?.attempt("Use a wall from 0.1 to 100 mm that the open path's segments can hold.") { $0.rib = v }
            })
        }
        section("Direction 1")
        stack.addArrangedSubview(numberRow("rotate.3d","Angle °",abs(sweep),decimals:1) { [weak self] v in
            guard let e = self?.edit else { return }
            var trial = e.feature
            trial.revolution = (sweep < 0 ? -1 : 1)*min(360,abs(v))
            guard abs(v) >= 0.1, trial.valid else { e.showMessage("Enter an angle from 0.1° to 360°."); self?.reload(); return }
            e.update { $0.revolution = trial.revolution }
        })
        let reverse = UIButton(type:.system)
        reverse.setTitle("Reverse direction",for:.normal)
        reverse.setImage(UIImage(systemName:"arrow.uturn.left"),for:.normal)
        reverse.contentHorizontalAlignment = .leading
        reverse.isEnabled = abs(sweep) < 360
        reverse.addAction(UIAction { [weak self] _ in
            guard let e = self?.edit else { return }
            var trial = e.feature; trial.revolution = -(trial.revolution ?? 360)
            guard trial.valid else { e.showMessage("This revolve can't run the other way."); return }
            e.update { $0.revolution = trial.revolution }
        },for:.touchUpInside)
        stack.addArrangedSubview(reverse)
        stack.addArrangedSubview(label(abs(sweep) >= 360 ? "Full revolution." : String(format:"%.1f° from the sketch plane.",abs(sweep)),color:.secondaryLabel))

        section("Selected Contours")
        let contours = 1+(f.contours?.count ?? 0)
        let source = f.profile.flatMap { id in edit.editor.part.firstIndex { $0.uid == id } }.map { edit.editor.treeName($0) }
        stack.addArrangedSubview(label("\(contours) contour\(contours == 1 ? "" : "s")"+(source.map { " · from "+$0 } ?? ""),color:.secondaryLabel))
        setNeedsLayout()
    }
    private func lengthRow(_ icon:String,_ name:String,_ mm:Float,enabled:Bool = true,_ commit:@escaping(Float)->Void) -> UIStackView {
        let u = DocumentUnits.current
        return numberRow(icon,name+" "+u.length.symbol,Float(u.toDisplay(mm:Double(mm))),decimals:u.lengthDecimals,enabled:enabled,parse:{ u.parseLength($0).map { Float($0) } },commit)
    }
    private func numberRow(_ icon:String,_ caption:String,_ value:Float,decimals:Int = 2,enabled:Bool = true,parse:((String)->Float?)? = nil,_ commit:@escaping(Float)->Void) -> UIStackView {
        let row = UIStackView()
        row.spacing = 8
        row.alignment = .center
        let image = UIImageView(image:UIImage(systemName:icon))
        image.tintColor = .secondaryLabel
        image.widthAnchor.constraint(equalToConstant:22).isActive = true
        image.contentMode = .scaleAspectFit
        let field = UITextField()
        field.borderStyle = .roundedRect
        field.font = .monospacedDigitSystemFont(ofSize:15,weight:.regular)
        field.keyboardType = .decimalPad
        CalculatorPad.attach(to:field)
        field.text = String(format:"%.\(decimals)f",value)
        field.isEnabled = enabled
        field.textColor = enabled ? .label : .secondaryLabel
        field.accessibilityLabel = caption
        field.addAction(UIAction { [weak field] _ in
            guard let text = field?.text else { return }
            guard let v = parse?(text) ?? DocumentUnits.parseNumber(text).map({ Float($0) }) else { return }
            commit(v)
        },for:.editingDidEnd)
        let unit = label(caption,size:13,color:.secondaryLabel)
        unit.setContentHuggingPriority(.required,for:.horizontal)
        row.addArrangedSubview(image)
        row.addArrangedSubview(field)
        row.addArrangedSubview(unit)
        return row
    }
    private func action(_ title:String,_ checked:Bool = false,_ body:@escaping(ModelEdit)->Void) -> UIAction {
        UIAction(title:title,state:checked ? .on : .off) { [weak self] _ in if let e = self?.edit { body(e) } }
    }

    /// The PropertyManager's title ("Loft", "Hole Specification", …).
    private(set) var titleText:String?
    // MARK: Content
    func reload() {
        guard let edit else { return }
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        hairlines.removeAll()
        let f = edit.feature
        let extent = f.endCondition ?? .blind
        let header = UIStackView()
        header.alignment = .center
        header.spacing = 10
        let title = label(f.boolean != nil ? "Combine" : f.sweepPath != nil ? (f.cut ? "Cut-Sweep" : "Sweep") : f.loft != nil ? (f.boundary == true ? (f.cut ? "Boundary-Cut" : "Boundary") : (f.cut ? "Cut-Loft" : "Loft")) : f.hole != nil ? "Hole Specification" : f.revolution != nil ? (f.cut ? "Cut-Revolve" : "Revolve") : (f.cut ? "Cut-Extrude" : "Boss-Extrude"),size:18,weight:.bold)
        header.addArrangedSubview(title)
        titleText = title.text
        for (symbol,color,name,body) in [("checkmark","systemGreen","OK",{ (e:ModelEdit) in e.apply() }),("xmark","systemRed","Cancel",{ (e:ModelEdit) in e.cancel() })] as [(String,String,String,(ModelEdit)->Void)] {
            let b = UIButton(type:.system)
            b.setImage(UIImage(systemName:symbol,withConfiguration:UIImage.SymbolConfiguration(pointSize:20,weight:.bold)),for:.normal)
            b.tintColor = color == "systemGreen" ? .systemGreen : .systemRed
            b.accessibilityLabel = name
            b.addAction(UIAction { [weak self] _ in if let e = self?.edit { body(e) } },for:.touchUpInside)
            b.widthAnchor.constraint(equalToConstant:36).isActive = true
            header.addArrangedSubview(b)
        }
        title.setContentHuggingPriority(.defaultLow,for:.horizontal)
        stack.addArrangedSubview(header)

        // From
        section("From")
        let from = f.planeRef != nil ? "Reference plane" : f.support != nil ? "Face" : f.profile != nil ? "Sketch plane" : f.plane.rawValue+" plane"
        stack.addArrangedSubview(label(from+(f.profile == nil && f.planeRef == nil && f.support == nil ? " · offset "+DocumentUnits.current.length(Double(f.offset)) : ""),color:.secondaryLabel))

        if let sweep = f.revolution {
            revolveSections(f,sweep:sweep,edit:edit)
            return
        }
        if let hole = f.hole {
            holeSections(f,hole:hole,edit:edit)
            return
        }
        if let op = f.boolean { combineSections(f,op:op,edit:edit); return }
        if let path = f.sweepPath { sweepSections(f,path:path,edit:edit); return }
        if let sections = f.loft { loftSections(f,sections:sections,edit:edit); return }

        // Direction 1
        section("Direction 1")
        var conditions:[UIMenuElement] = Feature.Extent.allCases.filter { !$0.isUpTo && $0 != .upToBody && ($0 != .through || (f.cut && f.draft == nil)) && ($0 != .symmetric || f.depth2 == nil) }.map { e in
            action(e.rawValue,extent == e) { $0.update { $0.endCondition = e; $0.upTo = nil; $0.upToBody = nil } }
        }
        if f.hole == nil, f.revolution == nil, case let targets = edit.bodyTargets, !targets.isEmpty {
            conditions.append(UIMenu(title:"Up to body",children:targets.map { t in
                action(t.name,extent == .upToBody && f.upToBody == t.id) { $0.upToBody(t.id) }
            }))
        }
        for e in [Feature.Extent.upToVertex,.upToSurface,.offsetFromSurface] {
            conditions.append(action(e.rawValue+"…",extent == e) { $0.beginUpTo(e) })
        }
        let directionRow = UIStackView()
        directionRow.spacing = 8
        let reverse = UIButton(type:.system)
        reverse.setImage(UIImage(systemName:"arrow.up.arrow.down"),for:.normal)
        reverse.accessibilityLabel = "Reverse direction"
        reverse.isEnabled = extent != .through && !extent.isUpTo
        reverse.addAction(UIAction { [weak self] _ in self?.edit?.update { $0.depth.negate() } },for:.touchUpInside)
        reverse.widthAnchor.constraint(equalToConstant:34).isActive = true
        directionRow.addArrangedSubview(reverse)
        directionRow.addArrangedSubview(pulldown(extent.rawValue,UIMenu(children:conditions)))
        stack.addArrangedSubview(directionRow)
        if extent.isUpTo {
            let target = extent == .upToVertex ? "Vertex picked" : "Face picked"
            let pick = UIButton(type:.system)
            pick.setTitle(edit.isPickingUpTo ? "Tap the model…" : target+" · Pick again",for:.normal)
            pick.contentHorizontalAlignment = .leading
            pick.addAction(UIAction { [weak self] _ in self?.edit?.beginUpTo(extent) },for:.touchUpInside)
            stack.addArrangedSubview(pick)
        }
        if extent == .upToBody, let id = f.upToBody {
            stack.addArrangedSubview(label("Target: "+(edit.bodyTargets.first { $0.id == id }?.name ?? "missing body"),color:.secondaryLabel))
        }
        if extent == .offsetFromSurface {
            stack.addArrangedSubview(lengthRow("arrow.left.and.right","Offset",f.upTo?.distance ?? 0) { [weak self] v in
                self?.edit?.update { $0.upTo?.distance = abs(v) }
            })
        }
        if extent != .through {
            let sign:Float = f.depth < 0 ? -1 : 1
            stack.addArrangedSubview(lengthRow("ruler","D1",abs(f.depth),enabled:!extent.isUpTo && extent != .upToNext && extent != .upToBody) { [weak self] v in
                self?.edit?.update { $0.depth = sign*max(0.01,abs(v)) }
            })
        }
        if f.canDraft || f.draft != nil {
            let draftRow = UIStackView()
            draftRow.spacing = 8
            draftRow.alignment = .center
            let check = UIButton(type:.system)
            check.setImage(UIImage(systemName:f.draft != nil ? "checkmark.square.fill" : "square"),for:.normal)
            check.accessibilityLabel = "Draft"
            check.addAction(UIAction { [weak self] _ in
                guard let e = self?.edit else { return }
                if e.feature.draft != nil { e.update { $0.draft = nil } } else { e.enableDraft() }
            },for:.touchUpInside)
            check.widthAnchor.constraint(equalToConstant:28).isActive = true
            draftRow.addArrangedSubview(check)
            draftRow.addArrangedSubview(label("Draft",color:.label))
            stack.addArrangedSubview(draftRow)
            if let draft = f.draft {
                stack.addArrangedSubview(numberRow("angle","Draft °",draft) { [weak self] v in self?.edit?.update { $0.draft = v } })
            }
        }

        // Direction 2
        let canTwo = f.hole == nil && f.draft == nil && extent != .symmetric && extent != .through
        section("Direction 2",toggle:f.depth2 != nil) { [weak self] on in
            guard canTwo || !on else { self?.edit?.showMessage("Direction 2 needs a blind, up to, or offset end condition and no draft."); return }
            self?.edit?.update { $0.depth2 = on ? 5 : nil; if !on { $0.endCondition2 = nil } }
        }
        if let d2 = f.depth2 {
            let extent2 = f.endCondition2 ?? .blind
            let choices = [Feature.Extent.blind,.upToNext].map { e in
                action(e.rawValue,extent2 == e) { $0.update { $0.endCondition2 = e == .blind ? nil : e } }
            }
            stack.addArrangedSubview(pulldown(extent2.rawValue,UIMenu(children:choices)))
            stack.addArrangedSubview(lengthRow("ruler","D2",d2,enabled:extent2 == .blind) { [weak self] v in self?.edit?.update { $0.depth2 = max(0.01,abs(v)) } })
        }

        // Thin feature
        if let rib = f.rib {
            section("Rib")
            stack.addArrangedSubview(lengthRow("square.split.1x2","Thickness",rib) { [weak self] v in
                self?.edit?.update { $0.rib = max(0.1,abs(v)); if $0.ribReach != nil { $0.depth = $0.rib! } }
            })
            // Extrusion direction, as in SolidWorks.
            let parallel = f.ribReach != nil
            let directions:[UIMenuElement] = [
                UIAction(title:"Normal to sketch",state:parallel ? .off : .on) { [weak self] _ in self?.edit?.setRibParallel(false) },
                UIAction(title:"Parallel to sketch",state:parallel ? .on : .off) { [weak self] _ in self?.edit?.setRibParallel(true) }]
            stack.addArrangedSubview(pulldown(parallel ? "Parallel to sketch" : "Normal to sketch",UIMenu(children:directions)))
            if let reach = f.ribReach {
                stack.addArrangedSubview(lengthRow("arrow.up.and.down","Reach",reach) { [weak self] v in
                    guard let e = self?.edit else { return }
                    var trial = e.feature; trial.ribReach = abs(v) < 0.1 ? (v < 0 ? -0.1 : 0.1) : v
                    guard trial.valid else { e.showMessage("Reach must be 0.1–5000 mm (negative for the other side)."); return }
                    e.update { $0.ribReach = trial.ribReach }
                })
            }
            stack.addArrangedSubview(label(parallel ? "Grows from the centerlines within the sketch plane; negative Reach flips the side. Thickness is split about the plane." : "Built along the sketch's centerlines, normal to the sketch plane.",color:.secondaryLabel))
        }
        // Older documents store a thin boss as a two-ended shell.
        let legacyThin = f.shell?.opening == .both
        let thin = legacyThin || f.thin != nil
        if f.rib == nil { section("Thin Feature",toggle:thin) { [weak self] on in
            guard let e = self?.edit else { return }
            if on {
                var trial = e.feature
                trial.thin = min(1,max(0.1,min(e.feature.width,e.feature.height)/8))
                guard trial.valid else { e.showMessage("Thin Feature needs a straight extrude without a hole, draft, shell, edge finishes or extra contours, and a wall that fits inside the profile."); return }
                e.update { $0.thin = trial.thin }
            } else { e.update { $0.thin = nil; if $0.shell?.opening == .both { $0.shell = nil } } }
        } }
        if thin {
            let value = f.thin ?? f.shell?.thickness ?? 1
            stack.addArrangedSubview(lengthRow("square.dashed","T1",value) { [weak self] v in
                self?.edit?.update {
                    if legacyThin { $0.shell?.thickness = max(0.01,abs(v)) } else { $0.thin = max(0.05,abs(v)) }
                }
            })
        }

        // Selected contours
        section("Selected Contours")
        let contours = 1+(f.contours?.count ?? 0)
        let source = f.profile.flatMap { id in edit.editor.part.firstIndex { $0.uid == id } }.map { edit.editor.treeName($0) }
        stack.addArrangedSubview(label("\(contours) contour\(contours == 1 ? "" : "s")"+(source.map { " · from "+$0 } ?? ""),color:.secondaryLabel))
        setNeedsLayout()
    }
}
