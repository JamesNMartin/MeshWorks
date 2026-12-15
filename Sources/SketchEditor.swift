import MetalKit

final class SketchEditor: UIViewController {
    struct State: Equatable {
        var sketch: Sketch
        var closed: Bool
        var selected: Int?
    }
    private let openPath: Bool
    var done: ((Sketch)->Void)?
    private let canvas = try! Viewport(gpu:MTLCreateSystemDefaultDevice()!)
    private let info = UILabel()
    private let axis = UISegmentedControl(items:Sketch.Relation.Axis.allCases.map(\.rawValue))
    private let lengthButton = UIButton(type:.custom)
    private let arcButton = UIButton(type:.custom)
    private let badge = UIButton(type:.system)
    private let field = UITextField()
    private let entry = UIStackView()
    private let bar = UIStackView()
    private var enteringRadius = false
    private var enteringAngle = false
    private var enteringOffset = false
    private var enteringScale = false
    private var chaining = false
    private var chainLines = true
    private var autoAxis = true
    private var linking:Sketch.LinkKind?
    private let linkButton = UIButton(type:.system)
    private var cornerKind:Finish.Kind?
    private var drawingArc = false
    private var arcEnd:P?
    private var bending:Int?
    private let close = UIButton(type:.custom)
    private var canDelete:Bool { state.sketch.points.count > (openPath ? 1 : 0) }
    private let undo = UIButton(type:.system)
    private let tools = UIStackView()
    private let relations = UIStackView()
    private let confirm = UIButton(type:.system)
    private let options = UIButton(type:.system)
    private let redo = UIButton(type:.system)
    private var future = [State]()
    private var state: State
    private var history = [State]()
    private var moving: Int?
    private var origin: P = .zero

    init(plane:Plane, initial:Sketch? = nil, snap:Bool = true, context:[Face] = [], openPath:Bool = false, reference:Feature? = nil) {
        self.openPath = openPath
        state = State(sketch:initial ?? Sketch(),closed:!openPath && initial != nil,selected:initial == nil || openPath ? nil : 0)
        super.init(nibName:nil,bundle:nil)
        canvas.snap = snap
        canvas.sketch = reference ?? Feature(plane:plane)
        canvas.display(context,boundaries:context.boundaries(),volume:0)
        title = openPath ? "Sweep path" : "\(reference?.planeName ?? plane.rawValue) sketch"
    }
    required init?(coder:NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        overrideUserInterfaceStyle = .light
        navigationController?.setNavigationBarHidden(true,animated:false)
        let cancel = UIButton(type:.system)
        cancel.addAction(UIAction { [weak self] _ in self?.dismiss(animated:true) },for:.touchUpInside)
        confirm.addAction(UIAction { [weak self] _ in
            guard let self, openPath ? state.sketch.points.count >= 2 : state.closed && state.sketch.valid else { return }
            self.done?(self.state.sketch)
        },for:.touchUpInside)
        confirm.tintColor = .white
        confirm.backgroundColor = .systemBlue
        confirm.layer.cornerRadius = 18
        for (button,symbol,name) in [(cancel,"xmark","Cancel sketch"),(undo,"arrow.uturn.backward","Undo"),
                                     (redo,"arrow.uturn.forward","Redo"),(options,"ellipsis","Sketch options"),
                                     (confirm,"checkmark","Finish sketch")] {
            button.setImage(UIImage(systemName:symbol),for:.normal)
            button.accessibilityLabel = name
        }
        for button in [arcButton,close,lengthButton] {
            button.setTitleColor(.systemBlue,for:.normal)
            button.setTitleColor(.tertiaryLabel,for:.disabled)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
        }
        configureEntry()
        arcButton.accessibilityLabel = "Draw a three-point arc"
        arcButton.addAction(UIAction { [weak self] _ in self?.toggleArc() },for:.touchUpInside)
        badge.tintColor = .white
        badge.backgroundColor = .systemBlue
        badge.titleLabel?.font = .monospacedDigitSystemFont(ofSize:14,weight:.semibold)
        badge.layer.cornerRadius = 13
        badge.addAction(UIAction { [weak self] _ in
            guard let self,let i = state.selected else { return }
            beginEntry(radius:state.sketch.edges[i].arc != nil)
        },for:.touchUpInside)
        canvas.addSubview(badge)
        canvas.updateDimensions = { [weak self] in self?.positionBadge() }
        options.showsMenuAsPrimaryAction = true
        options.menu = UIMenu(children:[UIDeferredMenuElement.uncached { [weak self] complete in
            guard let self else { complete([]); return }
            var items:[UIMenuElement] = []
            if !self.openPath {
                items.append(UIAction(title:"Chain Pencil lines",state:self.chainLines ? .on : .off) { [weak self] _ in
                    self?.chainLines.toggle()
                    self?.render()
                })
                items.append(UIAction(title:"Infer horizontal and vertical",state:self.autoAxis ? .on : .off) { [weak self] _ in
                    self?.autoAxis.toggle()
                })
            }
            if let index = self.state.selected, self.state.closed {
                let sketch = self.state.sketch
                items.append(UIAction(title:"Offset outline…",image:UIImage(systemName:"square.on.square")) { [weak self] _ in
                    self?.beginEntry(radius:false,offset:true)
                })
                items.append(UIAction(title:"Scale outline…",image:UIImage(systemName:"arrow.up.left.and.arrow.down.right")) { [weak self] _ in
                    self?.beginEntry(radius:false,scale:true)
                })
                items.append(UIMenu(title:"Reflect outline",children:[true,false].map { acrossX in
                    UIAction(title:acrossX ? "Across sketch X" : "Across sketch Y") { [weak self] _ in self?.reflect(acrossX) }
                }))
                let prev = (index+sketch.edges.count-1)%sketch.edges.count
                if sketch.edges[index].arc == nil && sketch.edges[prev].arc == nil {
                    for kind in Finish.Kind.allCases {
                        items.append(UIAction(title:kind.rawValue+" start corner") { [weak self] _ in
                            self?.beginEntry(radius:false,corner:kind)
                        })
                    }
                }
                if let arc = sketch.edges[index].arc {
                    if arc.tangent == true {
                        items.append(UIAction(title:"Release tangency") { [weak self] _ in
                            guard let self else { return }
                            var next = self.state
                            next.sketch.edges[index].arc?.tangent = nil
                            self.apply(next)
                        })
                    } else {
                        items.append(UIAction(title:"Reverse arc side") { [weak self] _ in
                            var edge = sketch.edges[index]
                            edge.arc?.clockwise.toggle()
                            self?.constrain(edge)
                        })
                        items.append(UIAction(title:arc.major ? "Use minor arc" : "Use major arc") { [weak self] _ in
                            var edge = sketch.edges[index]
                            edge.arc?.major.toggle()
                            self?.constrain(edge)
                        })
                    }
                }
            }
            items += [
                UIAction(title:"Fit sketch",image:UIImage(systemName:"arrow.up.left.and.arrow.down.right")) { [weak self] _ in self?.fitView() },
                UIAction(title:"Snap to 1 mm",state:self.canvas.snap ? .on : .off) { [weak self] _ in self?.canvas.snap.toggle(); self?.render() },
                UIAction(title:"Delete point",image:UIImage(systemName:"trash"),attributes:self.canDelete ? [.destructive] : [.disabled]) { [weak self] _ in self?.deletePoint() }
            ]
            complete(items)
        }])
        redo.addAction(UIAction { [weak self] _ in
            guard let self, let next = future.popLast() else { return }
            history.append(state)
            state = next
            linking = nil
            drawingArc = false
            arcEnd = nil
            render()
        },for:.touchUpInside)
        undo.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if arcEnd != nil { arcEnd = nil; render(); return }
            guard let old = history.popLast() else { return }
            future.append(state)
            state = old
            linking = nil
            drawingArc = false
            render()
        },for:.touchUpInside)
        close.addAction(UIAction { [weak self] _ in self?.toggleClosed() },for:.touchUpInside)
        axis.addAction(UIAction { [weak self] _ in self?.setAxis() },for:.valueChanged)
        lengthButton.addAction(UIAction { [weak self] _ in self?.setLength() },for:.touchUpInside)
        arcButton.isHidden = openPath
        for button in [cancel,undo,redo,arcButton,close,options,confirm] {
            button.titleLabel?.font = .systemFont(ofSize:14,weight:.medium)
            bar.addArrangedSubview(button)
        }
        bar.distribution = .fillEqually

        info.font = .systemFont(ofSize:13,weight:.medium)
        info.numberOfLines = 2
        info.textAlignment = .center
        info.backgroundColor = UIColor(white:0.1,alpha:0.88)
        info.layer.cornerRadius = 14
        info.clipsToBounds = true
        info.isUserInteractionEnabled = false
        linkButton.accessibilityLabel = "Sketch constraints"
        linkButton.menu = UIMenu(children:[UIDeferredMenuElement.uncached { [weak self] complete in
            complete(self?.relationMenu() ?? [])
        }])
        linkButton.addAction(UIAction { [weak self] _ in
            self?.linking = nil
            self?.render()
        },for:.touchUpInside)
        linkButton.widthAnchor.constraint(equalToConstant:40).isActive = true
        relations.addArrangedSubview(axis)
        relations.addArrangedSubview(lengthButton)
        relations.addArrangedSubview(linkButton)
        relations.spacing = 4
        relations.alignment = .center
        lengthButton.widthAnchor.constraint(equalToConstant:56).isActive = true
        if openPath { close.isHidden = true }
        tools.addArrangedSubview(bar)
        tools.addArrangedSubview(entry)
        view.addSubview(canvas)
        view.addSubview(info)
        for panel in [tools,relations] {
            panel.isLayoutMarginsRelativeArrangement = true
            panel.insetsLayoutMarginsFromSafeArea = false
            panel.layoutMargins = UIEdgeInsets(top:4,left:6,bottom:4,right:6)
            panel.backgroundColor = .white
            panel.layer.cornerRadius = 22
            panel.layer.shadowOpacity = 0.13
            panel.layer.shadowRadius = 6
            panel.layer.shadowOffset = CGSize(width:0,height:3)
            view.addSubview(panel)
        }
        canvas.loopGesture = { [weak self] phase,p,scale in self?.input(phase,p,scale,pencil:self?.canvas.pencilContact == true) }
        fitView()
        render()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaLayoutGuide.layoutFrame
        let width = min(390,safe.width-16)
        canvas.frame = view.bounds
        tools.frame = CGRect(x:safe.midX-width/2,y:safe.minY+6,width:width,height:50)
        relations.frame = CGRect(x:safe.midX-width/2,y:safe.maxY-54,width:width,height:48)
        let compact = safe.height < 420
        info.isHidden = compact && !relations.isHidden && info.textColor == .white
        info.frame = CGRect(x:safe.midX-width/2,y:safe.maxY-(relations.isHidden || compact ? 54 : 104),width:width,height:44)
        if compact && !relations.isHidden && !info.isHidden { info.frame.origin.y = tools.frame.maxY+4 }
        let top = tools.frame.maxY+8
        let bottom = safe.maxY-(compact ? 62 : 110)
        var area = CGRect(x:safe.minX+8,y:top,width:safe.width-16,height:max(100,bottom-top))
        if view.bounds.maxX-safe.maxX >= 76 && !compact { area.size.width = view.bounds.maxX-area.minX-8 }
        if canvas.workingBounds != area {
            canvas.workingBounds = area
            if let overlay = canvas.overlay { canvas.overlay = overlay }
        }
        positionBadge()
    }

    private func fitView() {
        if state.sketch.points.count < 2 { canvas.fit() }
        else { canvas.fitLoop(state.sketch.sampled ?? state.sketch.points) }
    }
    private func render(_ preview:Sketch? = nil) {
        let sketch = preview ?? state.sketch
        let locked = Set(sketch.edges.indices.filter { sketch.edges[$0] != Sketch.Relation() })
        let selected = state.closed ? state.selected : nil
        canvas.overlay = .init(sketch:sketch,closed:state.closed,selected:selected,constrained:locked)
        positionBadge()
        arcButton.setTitle(state.closed ? (selected.flatMap { sketch.edges[$0].arc } == nil ? "Arc" : "Line") : (drawingArc ? "Cancel" : "Arc"),for:.normal)
        arcButton.setTitleColor(drawingArc ? .systemOrange : .systemBlue,for:.normal)
        arcButton.accessibilityLabel = state.closed ? (arcButton.currentTitle == "Arc" ? "Bend edge" : "Straighten arc") : (drawingArc ? "Cancel arc" : "Draw a three-point arc")
        arcButton.isEnabled = !state.closed || selected != nil
        undo.isEnabled = !history.isEmpty || arcEnd != nil
        redo.isEnabled = !future.isEmpty
        relations.isHidden = openPath || !state.closed
        let complete = openPath ? sketch.points.count >= 2 : state.closed && sketch.valid
        confirm.alpha = complete ? 1 : 0.4
        view.setNeedsLayout()
        close.isEnabled = !drawingArc && sketch.points.count >= 2
        close.setTitle(state.closed ? "Open" : "Close",for:.normal)
        confirm.isEnabled = complete
        axis.isEnabled = state.selected != nil
        lengthButton.isEnabled = state.selected != nil
        lengthButton.setTitle("Length",for:.normal)
        info.textColor = .white
        close.isEnabled = close.isEnabled && linking == nil
        arcButton.isEnabled = arcButton.isEnabled && linking == nil
        options.isEnabled = linking == nil
        linkButton.showsMenuAsPrimaryAction = linking == nil
        linkButton.setImage(UIImage(systemName:linking == nil ? "link" : "xmark.circle.fill"),for:.normal)
        linkButton.accessibilityLabel = linking == nil ? "Sketch constraints" : "Cancel reference selection"
        if let linking {
            info.text = linking.rawValue+" · Tap a reference edge"
            badge.isHidden = true
            axis.isEnabled = false
            lengthButton.isEnabled = false
            confirm.isEnabled = false
            confirm.alpha = 0.4
            return
        }
        if openPath {
            info.text = "Tap to add points · Drag a point to move it\nHorizontal = local X, vertical = extrusion direction"
            return
        }
        if drawingArc {
            info.text = state.sketch.points.isEmpty ? "Tap the start of the arc" : (arcEnd == nil ? "Tap the end of the arc" : "Tap or drag through a third point to set the curve")
        } else if let i = state.selected {
            let rule = sketch.edges[i]
            let a = sketch.points[i], b = sketch.points[(i+1)%sketch.points.count]
            let l = String(format:"%.3f",length(b-a))
            axis.selectedSegmentIndex = Sketch.Relation.Axis.allCases.firstIndex(of:rule.axis)!
            var status = rule.arc?.tangent == true ? " · tangent" : (rule.distance == nil ? "" : " · locked")
            if rule.fixed != nil { status += " · fixed start" }
            if let angle = rule.angle { status += String(format:" · %.2f°",angle) }
            if let j = rule.equalTo { status += " · = E\(j+1)" }
            if let link = rule.alignment { status += (link.perpendicular ? " · ⊥" : " · ∥")+" E\(link.index+1)" }
            if let arc = rule.arc,let geometry = arc.geometry(from:a,to:b) {
                lengthButton.setTitle("Chord",for:.normal)
                let degrees = abs(geometry.sweep)*180/Double.pi
                let arcLength = Double(arc.radius)*abs(geometry.sweep)
                info.text = String(format:"%.1f° · Arc %.2f mm · Chord %.2f mm",degrees,arcLength,length(b-a))+status+"\nDrag the diamond or tap R to set the radius"
            } else {
                info.text = "Edge \(i+1)  ·  \(l) mm\(status)\nDrag the orange diamond to bend the edge"
            }
        } else {
            axis.selectedSegmentIndex = -1
            info.text = sketch.points.isEmpty ? (chainLines ? "Draw a line with Pencil or tap the first point" : "Tap to place the first point") : "\(sketch.points.count) points  ·  Tap to add or drag to move\nTap the orange start point to close"
        }
    }
    private func apply(_ next:State) {
        linking = nil
        if next != state { history.append(state); future.removeAll(); state = next }
        render()
    }
    private func reject(_ message:String) {
        render()
        info.textColor = .systemYellow
        info.text = message
    }
    private func toggleClosed() {
        if !state.closed && !state.sketch.valid {
            reject("Close a loop with three corners or a curved edge. Remove crossings or duplicate points.")
            return
        }
        var next = state
        next.closed.toggle()
        next.selected = next.closed ? 0 : nil
        if !next.closed {
            let last = next.sketch.edges.count-1
            next.sketch.remapLinks { $0 == last ? nil : $0 }
            next.sketch.edges[last] = .init(fixed:next.sketch.edges[last].fixed)
            if !next.sketch.edges.isEmpty {
                next.sketch.edges[0].arc?.tangent = nil
                let penultimate = next.sketch.edges.count-2
                next.sketch.edges[penultimate].arc?.tangent = nil
            }
        }
        apply(next)
    }
    private func deletePoint() {
        drawingArc = false; arcEnd = nil
        var next = state
        let i = next.selected ?? next.sketch.points.count-1
        guard next.sketch.edges[i].fixed == nil else { reject("Unfix this point before deleting it."); return }
        next.sketch.remove(i)
        for edge in next.sketch.edges.indices where next.sketch.edges[edge].arc?.tangent == true {
            if !next.sketch.tangentAtBothEnds(edge) {
                reject("Release tangency before deleting that point.")
                return
            }
        }
        next.closed = next.closed && next.sketch.valid
        next.selected = next.closed ? 0 : nil
        apply(next)
    }
    private func input(_ phase:UIGestureRecognizer.State,_ p:P,_ scale:Float,pencil:Bool = false) {
        guard entry.isHidden else { return }
        let pts = state.sketch.points
        if phase == .cancelled { moving = nil; bending = nil; chaining = false; render(); return }
        if let linking {
            if phase == .ended { linkPick(p,scale:scale,kind:linking) }
            return
        }
        if drawingArc { drawArc(phase,p,scale); return }
        if phase == .began {
            bending = nil
            chaining = !openPath && !state.closed && chainLines && pencil && (pts.last.map { length($0-p)*scale<=16 } ?? true)
            if chaining { origin = p; moving = nil; return }
            if let i = state.selected, let mid = midpoint(state.sketch,i),
               length(mid-p)*scale < 14 && pts.allSatisfy({ length(mid-p) < length($0-p) }) {
                bending = i
            }
            origin = p
            moving = pts.indices.min(by:{ length(pts[$0]-p) < length(pts[$1]-p) }).flatMap { length(pts[$0]-p)*scale < 14 ? $0 : nil }
            return
        }
        if chaining { strokeInput(phase,p,scale); return }
        if let i = bending {
            if phase == .ended { bending = nil }
            guard length(p-origin)*scale >= 3 else { render(); return }
            var next = state
            if let corner = state.sketch.tangentCorner(i), let mid = midpoint(state.sketch,i),
               let arc = state.sketch.edges[i].arc {
                let offset = mid-corner
                let value = arc.radius*dot(p-corner,offset)/max(0.000001,length_squared(offset))
                guard let result = state.sketch.driving(i,to:canvas.snap ? value.rounded() : value,radius:true) else {
                    reject("Choose a radius that fits between the adjacent corners.")
                    return
                }
                next.sketch = result
                if phase == .ended { apply(next) } else { render(result) }
                return
            }
            let a = pts[i],b = pts[(i+1)%pts.count]
            let arc = Sketch.Arc.through(p,from:a,to:b)
            if arc == nil && abs(Sketch.turn(a,b,p)) > 0.0001 { reject("Choose a smaller radius."); return }
            next.sketch.edges[i].arc = arc
            guard next.sketch.valid else { reject("That bend crosses another edge or collapses the profile."); return }
            if phase == .ended { apply(next) } else { render(next.sketch) }
            return
        }
        var next = state
        if let i = moving {
            if openPath && i == 0 { return }
            if length(p-origin)*scale < 3 {
                render()
                if phase == .ended {
                    if !state.closed && i == 0 && pts.count >= 2 { toggleClosed() }
                    else if state.closed { state.selected = i; render() }
                }
                return
            }
            if state.closed {
                guard let result = state.sketch.solved(pin:i,at:p) else { reject("The move conflicts with a dimension or crosses an edge."); return }
                next.sketch = result
            } else {
                if next.sketch.edges[i].fixed != nil { reject("This point is fixed."); return }
                next.sketch.points[i] = p
                guard next.sketch.sampled != nil else { reject("The chord is longer than the arc diameter."); return }
            }
        } else if !state.closed {
            next.sketch.append(p)
        } else {
            guard phase == .ended else { return }
            if let i = state.sketch.nearestEdge(to:p,closed:true,within:22/scale) {
                state.selected = i
                render()
            }
            return
        }
        if phase == .ended { apply(next) } else { render(next.sketch) }
    }
    private func reflect(_ acrossX:Bool) {
        guard let next = state.sketch.reflected(acrossX:acrossX) else {
            reject("Release fixed points away from the reflection axis.")
            return
        }
        apply(State(sketch:next,closed:true,selected:state.selected))
        fitView()
    }

    private func relationMenu() -> [UIMenuElement] {
        guard let i = state.selected else { return [] }
        let rule = state.sketch.edges[i]
        var items:[UIMenuElement] = []
        items.append(UIAction(title:rule.fixed == nil ? "Fix start point" : "Unfix start point",image:UIImage(systemName:"pin")) { [weak self] _ in
            guard let self else { return }
            var next = rule
            next.fixed = rule.fixed == nil ? state.sketch.points[i] : nil
            constrain(next)
        })
        if rule.arc == nil {
            items.append(UIAction(title:"Set angle from X…",image:UIImage(systemName:"angle")) { [weak self] _ in
                self?.beginEntry(radius:false,angle:true)
            })
            for kind in Sketch.LinkKind.allCases {
                let title = kind.rawValue+(kind == .equal && rule.distance != nil ? " · Replace length" : "")
                items.append(UIAction(title:title+"…") { [weak self] _ in
                    self?.linking = kind
                    self?.render()
                })
            }
            if let ref = rule.equalTo {
                items.append(UIAction(title:"Release equality with edge \(ref+1)") { [weak self] _ in
                    var next = rule
                    next.equalTo = nil
                    self?.constrain(next)
                })
            }
            if rule.angle != nil || rule.alignment != nil {
                items.append(UIAction(title:"Release direction") { [weak self] _ in
                    var next = rule
                    next.angle = nil
                    next.alignment = nil
                    self?.constrain(next)
                })
            }
        }
        return items
    }

    private func linkPick(_ p:P,scale:Float,kind:Sketch.LinkKind) {
        guard let i = state.selected,let j = state.sketch.nearestEdge(to:p,closed:true,within:20/scale),
              i != j,state.sketch.edges[j].arc == nil else {
            reject("Tap a different straight edge · × to cancel")
            return
        }
        guard let solution = state.sketch.linked(i,to:j,kind:kind) else {
            reject("Conflict with this edge · Try another or tap ×")
            return
        }
        linking = nil
        apply(State(sketch:solution,closed:true,selected:i))
    }

    private func strokeInput(_ phase:UIGestureRecognizer.State,_ p:P,_ scale:Float) {
        guard phase == .ended || phase == .changed else { return }
        if phase == .ended { chaining = false }
        guard length(p-origin)*scale>=5 else {
            if phase == .ended && state.sketch.points.isEmpty {
                var next = state
                next.sketch.append(origin)
                apply(next)
            } else { render() }
            return
        }
        guard let result = state.sketch.stroke(from:origin,to:p,scale:scale,infer:autoAxis) else {
            reject("That stroke would create an invalid loop.")
            return
        }
        let i = max(0,state.sketch.points.count-1)
        if phase == .ended {
            apply(State(sketch:result.sketch,closed:result.closed,selected:result.closed ? i : nil))
        } else {
            var preview = result.sketch
            if result.closed { preview.append(preview.points[0]) }
            render(preview)
            let axis = result.sketch.edges[i].axis
            let hint = result.closed ? "Release to close" : (axis == .free ? "Line" : axis.rawValue)
            info.text = String(format:"%@ · %.2f mm",hint,length(result.sketch.vector(i)))
        }
    }

    private func constrain(_ relation:Sketch.Relation) {
        guard let i = state.selected else { return }
        var next = state
        next.sketch.edges[i] = relation
        guard let solution = next.sketch.solved(pin:i,at:next.sketch.points[i]) else {
            reject("Conflicting dimensions or invalid corners. Release another constraint first.")
            return
        }
        next.sketch = solution
        apply(next)
    }
    private func setAxis() {
        guard let i = state.selected else { return }
        var rule = state.sketch.edges[i]
        rule.angle = nil
        rule.alignment = nil
        rule.axis = Sketch.Relation.Axis.allCases[axis.selectedSegmentIndex]
        constrain(rule)
    }
    private func midpoint(_ sketch:Sketch,_ i:Int) -> P? {
        guard let path = sketch.segment(i) else { return nil }
        return path.count == 2 ? (path[0]+path[1])/2 : path[path.count/2]
    }
    private func positionBadge() {
        badge.isHidden = true
        guard linking == nil,entry.isHidden, let overlay = canvas.overlay,let i = overlay.selected,
              let mid = midpoint(overlay.sketch,i),let plane = canvas.sketch else { return }
        let s = overlay.sketch
        let a = s.points[i], b = s.points[(i+1)%s.points.count]
        let arc = s.edges[i].arc
        let label = arc == nil ? "L" : "R"
        let value = arc?.radius ?? length(b-a)
        let text = String(format:"%@ %.2f mm",label,value)
        if badge.currentTitle != text { badge.setTitle(text,for:.normal) }
        let anchor = canvas.screen(plane.map(V(mid.x,mid.y,plane.offset)))
        var outward = mid-(a+b)/2
        if arc == nil { outward = P(b.y-a.y,a.x-b.x)*(s.signedArea >= 0 ? 1 : -1) }
        if length(outward) < tolerance { outward = P(0,1) }
        let n = normalize(outward)
        let w = badge.intrinsicContentSize.width+24
        badge.bounds.size = CGSize(width:w,height:38)
        let x = anchor.x+CGFloat(n.x)*(w/2+26)
        let y = anchor.y-CGFloat(n.y)*48
        let area = canvas.workingBounds ?? canvas.bounds
        badge.center = CGPoint(x:max(area.minX+w/2,min(area.maxX-w/2,x)),y:max(area.minY+20,min(area.maxY-20,y)))
        if abs(badge.center.y-anchor.y) < 24 && abs(badge.center.x-anchor.x) < w/2+8 {
            badge.center.y = anchor.y+(anchor.y < canvas.bounds.midY ? 48 : -48)
        }
        badge.isHidden = false
    }
    private func toggleArc() {
        if !state.closed {
            drawingArc.toggle()
            arcEnd = nil
            render()
            return
        }
        guard let i = state.selected else { return }
        var rule = state.sketch.edges[i]
        if rule.arc != nil { rule.arc = nil }
        else {
            let pts = state.sketch.points
            rule.arc = .init(radius:length(pts[i]-pts[(i+1)%pts.count]),clockwise:state.sketch.signedArea < 0)
        }
        constrain(rule)
    }
    private func drawArc(_ phase:UIGestureRecognizer.State,_ p:P,_ scale:Float) {
        guard phase == .ended || phase == .changed else { return }
        var next = state
        let pts = next.sketch.points
        guard let start = pts.last else {
            if phase == .ended { next.sketch.append(p); apply(next) }
            return
        }
        guard let end = arcEnd else {
            guard length(start-p)*scale > 3 else { return }
            let closeLoop = pts.count >= 2 && length(pts[0]-p)*scale < 14
            let endpoint = closeLoop ? pts[0] : p
            if phase == .ended { arcEnd = endpoint }
            next.sketch.append(endpoint)
            render(next.sketch)
            return
        }
        guard let arc = Sketch.Arc.through(p,from:start,to:end) else {
            reject("Move away from the line between the endpoints.")
            return
        }
        let i = pts.count-1
        let closing = pts.count >= 2 && end == pts[0]
        if !closing { next.sketch.append(end) }
        next.sketch.edges[i].arc = arc
        next.closed = closing
        next.selected = closing ? i : nil
        guard next.sketch.sampled != nil, !closing || next.sketch.valid else {
            reject("Adjust the arc to avoid crossing another edge.")
            return
        }
        if phase == .ended {
            arcEnd = nil
            drawingArc = false
            apply(next)
        } else {
            if closing {
                var preview = state.sketch
                preview.append(end)
                preview.edges[i].arc = arc
                render(preview)
            } else { render(next.sketch) }
            info.text = String(format:"R %.2f mm · Release to place the arc",arc.radius)
        }
    }

    private let prompt = UILabel()
    private let releaseLength = UIButton(type:.system)
    private func configureEntry() {
        entry.spacing = 6
        let back = UIButton(type:.system), accept = UIButton(type:.system)
        back.setImage(UIImage(systemName:"xmark"),for:.normal)
        accept.setImage(UIImage(systemName:"checkmark.circle.fill"),for:.normal)
        back.accessibilityLabel = "Cancel dimension"
        accept.accessibilityLabel = "Apply dimension"
        prompt.font = .systemFont(ofSize:14,weight:.semibold)
        field.font = .monospacedDigitSystemFont(ofSize:16,weight:.medium)
        field.textAlignment = .center
        field.keyboardType = .decimalPad
        field.borderStyle = .roundedRect
        releaseLength.setTitle("Unlock",for:.normal)
        for v in [back,prompt,field,releaseLength,accept] as [UIView] { entry.addArrangedSubview(v) }
        back.widthAnchor.constraint(equalToConstant:44).isActive = true
        accept.widthAnchor.constraint(equalToConstant:44).isActive = true
        back.addAction(UIAction { [weak self] _ in self?.endEntry() },for:.touchUpInside)
        accept.addAction(UIAction { [weak self] _ in self?.saveEntry() },for:.touchUpInside)
        field.addAction(UIAction { [weak self] _ in self?.saveEntry() },for:.editingDidEndOnExit)
        field.addAction(UIAction { [weak self] _ in self?.previewEntry() },for:.editingChanged)
        releaseLength.addAction(UIAction { [weak self] _ in
            guard let self,let i = state.selected else { return }
            var rule = state.sketch.edges[i]
            if enteringAngle { rule.angle = nil } else { rule.distance = nil }
            endEntry()
            constrain(rule)
        },for:.touchUpInside)
        entry.isHidden = true
    }
    private func setLength() { beginEntry(radius:false) }
    private func beginEntry(radius:Bool,corner:Finish.Kind? = nil,angle:Bool = false,offset:Bool = false,scale:Bool = false) {
        guard let i = state.selected else { return }
        let pts = state.sketch.points, rule = state.sketch.edges[i]
        if rule.equalTo != nil && !angle && !offset && !scale && corner == nil {
            reject("Release equal length or edit the reference edge.")
            return
        }
        enteringAngle = angle
        enteringOffset = offset
        enteringScale = scale
        field.keyboardType = angle || offset ? .numbersAndPunctuation : .decimalPad
        enteringRadius = radius
        cornerKind = corner
        prompt.textColor = .label
        prompt.text = radius ? "Radius (mm)" : (rule.arc == nil ? "Length (mm)" : "Chord (mm)")
        let value = radius ? rule.arc?.radius : rule.distance
        field.text = String(value ?? length(pts[i]-pts[(i+1)%pts.count]))
        if let corner {
            prompt.text = corner == .fillet ? "Fillet radius (mm)" : "Setback (mm)"
            field.text = "2"
        }
        if angle {
            prompt.text = "Angle (°)"
            let d = state.sketch.vector(i)
            field.text = String(rule.angle ?? atan2(d.y,d.x)*180/Float.pi)
        }
        if offset {
            prompt.text = "Offset (mm)"
            field.text = "1"
        }
        if scale {
            prompt.text = "Scale factor"
            field.text = "1.5"
        }
        linkButton.isEnabled = false
        field.textColor = .label
        releaseLength.isHidden = angle ? rule.angle == nil : (offset || scale || corner != nil || radius || rule.distance == nil)
        bar.isHidden = true
        entry.isHidden = false
        badge.isHidden = true
        axis.isEnabled = false
        lengthButton.isEnabled = false
        confirm.isEnabled = false
        if offset || scale { previewEntry() }
        field.becomeFirstResponder()
        field.selectAll(nil)
    }
    private func endEntry() {
        linkButton.isEnabled = true
        field.resignFirstResponder()
        entry.isHidden = true
        bar.isHidden = false
        render()
    }
    private func entrySolution() -> Sketch? {
        guard let i = state.selected,let value = Float((field.text ?? "").replacingOccurrences(of:",",with:".")),value.isFinite else { return nil }
        let sketch = state.sketch
        if enteringScale { return sketch.scaled(by:value) }
        if enteringOffset { return sketch.offsetLoop(value) }
        if enteringAngle { return sketch.angled(i,degrees:value) }
        if let cornerKind { return sketch.replacingCorner(i,kind:cornerKind,size:value) }
        return sketch.driving(i,to:value,radius:enteringRadius)
    }
    private func previewEntry() {
        guard !entry.isHidden else { return }
        let result = entrySolution()
        let sketch = result ?? state.sketch
        let locked = Set(sketch.edges.indices.filter { sketch.edges[$0] != Sketch.Relation() })
        canvas.overlay = .init(sketch:sketch,closed:true,selected:state.selected,constrained:locked)
        field.textColor = result == nil ? .systemRed : .label
        prompt.textColor = field.textColor
        if enteringOffset { info.text = "Positive expands · Negative shrinks" }
        if enteringScale { info.text = "Uniform scale around the outline center" }
    }
    private func saveEntry() {
        if let solved = entrySolution() {
            var next = state
            next.sketch = solved
            endEntry()
            apply(next)
            return
        }
        field.textColor = .systemRed
        field.selectAll(nil)
        prompt.textColor = .systemRed
        if enteringOffset { info.text = "Reduce the offset or release conflicting constraints."; return }
        if enteringScale { info.text = "Use a factor from 0.01 to 100 or release fixed points."; return }
        if enteringAngle { info.text = "Check constraints and enter an angle from −360° to 360°."; return }
        info.text = cornerKind == nil ? "Check constraints and crossings. Radius must be at least half the chord." : "Reduce the size or unlock adjacent edge lengths."
    }
}

#if DEBUG
extension SketchEditor {
    static func check(from host:Editor,completion:@escaping()->Void) {
        let editor = SketchEditor(plane:.top)
        let nav = UINavigationController(rootViewController:editor)
        nav.modalPresentationStyle = .fullScreen
        host.present(nav,animated:false) {
            let e = editor
            let strokePoints = [P(-25,-15),P(25,-14),P(25,15),P(-25,15),P(-25,-14)]
            for (a,b) in zip(strokePoints,strokePoints.dropFirst()) {
                e.input(.began,a,6,pencil:true)
                e.input(.changed,b,6,pencil:true)
                e.input(.ended,b,6,pencil:true)
            }
            let chainOK = e.state.closed && e.state.sketch.edges.map(\.axis) == [.horizontal,.vertical,.horizontal,.vertical]
            if chainOK {
                e.state.selected = 2
                e.linking = .equal
                e.input(.ended,P(0,-15),6)
                let equal = e.state.sketch.edges[2].equalTo == 0
                e.undo.sendActions(for:.touchUpInside)
                let undone = e.state.sketch.edges[2].equalTo == nil
                e.redo.sendActions(for:.touchUpInside)
                e.state.selected = 1
                e.beginEntry(radius:false,angle:true)
                e.field.text = "90"
                e.saveEntry()
                let entered = e.entry.isHidden && e.state.sketch.edges[1].angle == 90
                if !e.entry.isHidden { e.endEntry() }
                e.beginEntry(radius:false,offset:true)
                e.field.text = "2"
                e.previewEntry()
                let preview = e.canvas.overlay?.sketch.points.first == P(-27,-17)
                e.saveEntry()
                if !e.entry.isHidden { e.endEntry() }
                e.reflect(true)
                let changed = e.state.sketch.points.first == P(-27,17)
                print("MeshWorks: sketch offset and reflection",preview && changed ? "passed" : "failed")
                let area = abs(e.state.sketch.signedArea)
                e.beginEntry(radius:false,scale:true)
                e.field.text = "2"
                e.previewEntry()
                let scalePreview = e.canvas.overlay?.sketch != e.state.sketch
                e.saveEntry()
                let scaled = e.entry.isHidden && abs(abs(e.state.sketch.signedArea)-area*4)<0.01
                print("MeshWorks: sketch scale entry",scalePreview && scaled ? "passed" : "failed")
                print("MeshWorks: sketch chain, links, angle and undo",equal && undone && entered ? "passed" : "failed")
            } else { print("MeshWorks: sketch chain failed") }
            e.state = State(sketch:Sketch(),closed:false,selected:nil)
            e.history = []
            e.future = []
            e.linking = nil
            e.render()
            func tap(_ p:P) {
                e.input(.began,p,6)
                e.input(.ended,p,6)
            }
            tap(P(-20,-15))
            tap(P(20,-15))
            tap(P(20,5))
            e.arcButton.sendActions(for:.touchUpInside)
            tap(P(-20,5))
            tap(P(0,25))
            e.toggleClosed()
            tap(P(0,25))
            let selected = e.state.selected == 2
            e.input(.began,P(0,25),6)
            e.input(.changed,P(0,15),6)
            e.input(.ended,P(0,15),6)
            let dragged = e.state.sketch.edges[2].arc?.radius == 25
            e.badge.sendActions(for:.touchUpInside)
            e.field.text = "12"
            e.saveEntry()
            let rejected = !e.entry.isHidden && e.state.sketch.edges[2].arc?.radius == 25
            e.field.text = "21.5"
            e.saveEntry()
            e.state.selected = 0
            e.beginEntry(radius:false,corner:.fillet)
            e.field.text = "4"
            e.saveEntry()
            let tangent = e.state.sketch.tangentAtBothEnds(0)
            e.undo.sendActions(for:.touchUpInside)
            e.redo.sendActions(for:.touchUpInside)
            let roundTrip = e.state.sketch.tangentAtBothEnds(0)
            e.undo.sendActions(for:.touchUpInside)
            e.state.selected = 2
            e.render()
            e.fitView()
            print("MeshWorks: sketch fillet and undo check",tangent && roundTrip ? "passed" : "failed")
            let ok = selected && dragged && rejected && e.state.sketch.valid && e.state.sketch.edges[2].arc?.radius == 21.5
            print("MeshWorks: three-point arc, drag and radius check",ok ? "passed" : "failed")
            func finish() {
                e.dismiss(animated:false,completion:completion)
            }
            guard ProcessInfo.processInfo.arguments.contains("-ArcCheck") else { finish(); return }
            e.view.layoutIfNeeded()
            e.canvas.framebufferOnly = false
            e.canvas.capture = { frame in
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let image = UIGraphicsImageRenderer(bounds:nav.view.bounds,format:format).image { context in
                    frame.draw(in:e.canvas.frame)
                    for layer in [e.badge,e.tools,e.relations,e.info] as [UIView] where !layer.isHidden {
                        context.cgContext.saveGState()
                        context.cgContext.translateBy(x:layer.frame.minX,y:layer.frame.minY)
                        layer.layer.render(in:context.cgContext)
                        context.cgContext.restoreGState()
                    }
                }
                try? image.pngData()?.write(to:FileManager.default.temporaryDirectory.appendingPathComponent("arc.png"))
                finish()
            }
            e.canvas.setNeedsDisplay()
        }
    }
}
#endif
