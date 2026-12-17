import MetalKit
import PhotosUI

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
    /// Freehand (Shapr3D-style): a closed stroke becomes the profile.
    private var freehand = false
    private var freehandStroke:[P] = []
    /// Centerline tool: drag from start to end to add construction geometry.
    private var drawingCenterline = false
    private var centerStart:P?
    /// Shapr3D-style shape tools: drag a corner rectangle (corner to corner)
    /// or a circle (center to rim); the shape becomes the outline.
    private enum ShapeTool:String { case rectangle = "Rectangle", circle = "Circle" }
    private var shapeTool:ShapeTool?
    private var shapeStart:P?
    /// Always-visible labelled tool column on the left, like Shapr3D.
    private let toolColumn = UIStackView()
    private var toolButtons:[(name:String,button:UIButton)] = []
    /// Live dimensions drawn beside a shape while it is dragged.
    private let liveA = UILabel(), liveB = UILabel()
    private var arcEnd:P?
    private var bending:Int?
    /// Spline through-point being dragged: (edge, index in its spline).
    private var splineHandle:(edge:Int,point:Int)?
    /// Tap mode for centerlines: true = Trim, false = Extend.
    private var trimMode:Bool?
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
    /// Sketch Picture shown under the sketch for tracing; read back on finish.
    var picture: SketchPicture? { didSet { pictureView.image = picture.flatMap { UIImage(data:$0.image) }; layoutPicture() } }
    private let pictureView = UIImageView()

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
            guard let self, openPath ? state.sketch.points.count >= 2 : (state.closed || state.sketch.isOpen) && state.sketch.valid else { return }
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
        canvas.updateDimensions = { [weak self] in self?.positionBadge(); self?.layoutPicture() }
        pictureView.isUserInteractionEnabled = false
        pictureView.contentMode = .scaleToFill
        canvas.insertSubview(pictureView,at:0)
        if let picture { self.picture = picture }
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
            if !self.openPath {
                items.append(UIAction(title:self.picture == nil ? "Sketch Picture…" : "Replace Sketch Picture…",image:UIImage(systemName:"photo")) { [weak self] _ in self?.choosePicture() })
                if self.picture != nil {
                    items.append(UIAction(title:"Picture size and position…",image:UIImage(systemName:"arrow.up.left.and.arrow.down.right")) { [weak self] _ in self?.askPictureSize() })
                    items.append(UIAction(title:"Remove picture",image:UIImage(systemName:"photo.badge.minus"),attributes:.destructive) { [weak self] _ in self?.picture = nil })
                }
            }
            if !self.openPath && self.state.closed {
                let count = self.state.sketch.relationList.count
                items.append(UIAction(title:"Display/Delete Relations… (\(count))",image:UIImage(systemName:"link")) { [weak self] _ in self?.showRelations() })
            }
            if !self.openPath {
                items.append(UIAction(title:"Freehand (draw a closed shape)",image:UIImage(systemName:"scribble.variable"),state:self.freehand ? .on : .off) { [weak self] _ in
                    guard let self else { return }
                    freehand.toggle(); freehandStroke = []; shapeTool = nil
                    drawingCenterline = false; trimMode = nil; drawingArc = false
                    info.text = freehand ? "Draw a closed shape · Sharp turns become corners" : ""
                    render()
                })
                items.append(UIAction(title:"Centerline",image:UIImage(systemName:"line.diagonal"),state:self.drawingCenterline ? .on : .off) { [weak self] _ in
                    guard let self else { return }
                    drawingCenterline.toggle()
                    freehand = false; shapeTool = nil
                    trimMode = nil
                    drawingArc = false
                    centerStart = nil
                    render()
                })
                // Construction toggle (SolidWorks "For construction").
                if self.state.closed, let lines = self.state.sketch.outlineToConstruction() {
                    items.append(UIAction(title:"Outline → construction",image:UIImage(systemName:"square.dashed")) { [weak self] _ in
                        guard let self else { return }
                        var next = state; next.sketch = lines; next.closed = false; next.selected = nil
                        apply(next)
                        info.text = "The outline is now centerlines · Use them as a rib or sweep path, or turn them back"
                    })
                }
                // One edge for construction: the edge selected (straight
                // outlines), or any one centerline.
                if self.state.closed, let k = self.state.selected, let one = self.state.sketch.edgeToConstruction(k) {
                    items.append(UIAction(title:"Selected edge → construction",image:UIImage(systemName:"line.diagonal")) { [weak self] _ in
                        guard let self else { return }
                        var next = state; next.sketch = one; next.closed = false; next.selected = nil
                        apply(next)
                        info.text = "That edge is now construction (grey) · The rest is an open path for a thin feature or sweep"
                    })
                }
                if let lines = self.state.sketch.construction, !lines.isEmpty, !self.state.closed {
                    items.append(UIMenu(title:"Construction (reference only)",image:UIImage(systemName:"line.diagonal"),children:lines.indices.map { j in
                        UIAction(title:"Centerline \(j+1)",state:lines[j].reference == true ? .on : .off) { [weak self] _ in
                            guard let self, let next = self.state.sketch.togglingReference(j) else { return }
                            var s = state; s.sketch = next
                            apply(s)
                        }
                    }))
                }
                if let outline = self.state.sketch.constructionToOutline() {
                    items.append(UIAction(title:"Centerline loop → outline",image:UIImage(systemName:"square")) { [weak self] _ in
                        guard let self else { return }
                        var next = state; next.sketch = outline; next.closed = true; next.selected = nil
                        apply(next)
                    })
                }
                let lines = self.state.sketch.construction ?? []
                if !lines.isEmpty {
                    items.append(UIAction(title:"Trim (tap a centerline piece or outline past one)",image:UIImage(systemName:"scissors"),state:self.trimMode == true ? .on : .off) { [weak self] _ in
                        guard let self else { return }
                        trimMode = trimMode == true ? nil : true
                        drawingCenterline = false; drawingArc = false
                        render()
                    })
                    items.append(UIAction(title:"Extend centerlines (tap near an end)",image:UIImage(systemName:"arrow.left.and.right"),state:self.trimMode == false ? .on : .off) { [weak self] _ in
                        guard let self else { return }
                        trimMode = trimMode == false ? nil : false
                        drawingCenterline = false; drawingArc = false
                        render()
                    })
                }
                if self.state.closed && !lines.isEmpty {
                    items.append(UIMenu(title:"Mirror across centerline",image:UIImage(systemName:"arrow.left.and.right.righttriangle.left.righttriangle.right"),children:lines.indices.map { k in
                        UIAction(title:"Centerline \(k+1)") { [weak self] _ in self?.mirror(across:k) }
                    }))
                }
                if !lines.isEmpty {
                    items.append(UIAction(title:"Delete centerlines",image:UIImage(systemName:"trash")) { [weak self] _ in
                        guard let self else { return }
                        var next = state
                        next.sketch.construction = nil
                        apply(next)
                    })
                }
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
                if sketch.edges[index].spline != nil {
                    items.append(UIAction(title:"Add spline point",image:UIImage(systemName:"plus.circle")) { [weak self] _ in
                        guard let self, let result = sketch.addingSplinePoint(index) else { self?.reject("This spline already has the most points."); return }
                        var next = self.state; next.sketch = result; self.apply(next)
                    })
                    items.append(UIAction(title:"Make straight",image:UIImage(systemName:"line.diagonal")) { [weak self] _ in
                        guard let self else { return }
                        var next = self.state; next.sketch.edges[index].spline = nil
                        guard next.sketch.valid else { self.reject("Straightening this edge would cross another edge."); return }
                        self.apply(next)
                    })
                } else if sketch.edges[index].arc == nil {
                    items.append(UIAction(title:"Convert to spline",image:UIImage(systemName:"scribble")) { [weak self] _ in
                        guard let self, let result = sketch.splined(index) else { self?.reject("This edge can't become a spline here."); return }
                        var next = self.state; next.sketch = result; self.apply(next)
                    })
                    items.append(UIAction(title:"Convert to partial ellipse…",image:UIImage(systemName:"oval.portrait.bottomhalf.filled")) { [weak self] _ in
                        guard let self else { return }
                        let a = UIAlertController(title:"Partial ellipse",message:"How far the curve bulges from this edge (negative bulges inward), and how much of the ellipse it covers: 180° is a half ellipse, smaller is flatter, larger wraps past the ends (20–320°).",preferredStyle:.alert)
                        let chord = length(sketch.points[(index+1)%sketch.points.count]-sketch.points[index])
                        a.addTextField { $0.placeholder = "Bulge (mm)"; $0.text = String(format:"%g",(chord*0.3*10).rounded()/10); $0.keyboardType = .numbersAndPunctuation; CalculatorPad.attach(to:$0) }
                        a.addTextField { $0.placeholder = "Sweep (°)"; $0.text = "180"; $0.keyboardType = .decimalPad; CalculatorPad.attach(to:$0) }
                        a.addAction(UIAlertAction(title:"Convert",style:.default) { [weak self,weak a] _ in
                            let fields = (a?.textFields ?? []).map { DocumentUnits.parseNumber($0.text ?? "").map(Float.init) }
                            guard let self, fields.count == 2, let depth = fields[0], let sweep = fields[1],
                                  let result = sketch.partialEllipse(index,depth:depth,sweep:sweep) else { self?.reject("That ellipse doesn't fit: the sweep must be 20–320° and the curve mustn't cross another edge."); return }
                            var next = self.state; next.sketch = result; self.apply(next)
                        })
                        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
                        self.present(a,animated:true)
                    })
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
        setUpToolColumn()
        for panel in [tools,relations,toolColumn] {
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
        if !toolColumn.isHidden {
            // Labels when there is room (iPad, unfolded Duo); icons otherwise.
            let labelled = safe.width >= 700 && area.height >= CGFloat(toolButtons.count)*50+12
            let rowHeight:CGFloat = min(50,max(36,(area.height-12)/CGFloat(max(1,toolButtons.count))))
            for (name,b) in toolButtons {
                var c = b.configuration ?? .plain()
                c.title = labelled ? name : nil
                b.configuration = c
            }
            let w:CGFloat = labelled ? 152 : 52
            let h = rowHeight*CGFloat(toolButtons.count)+8
            toolColumn.frame = CGRect(x:safe.minX+8,y:max(top,area.midY-h/2),width:w,height:h)
            area.origin.x = toolColumn.frame.maxX+8
            area.size.width = max(100,safe.maxX-8-area.minX)
            tools.frame.origin.x = max(tools.frame.minX,toolColumn.frame.maxX+8)
        }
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
        syncToolColumn()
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
        if drawingCenterline {
            let n = sketch.construction?.count ?? 0
            info.text = "Centerline · Drag from start to end" + (n == 0 ? "" : " · \(n) placed") + "\nChoose Centerline in ⋯ again to finish"
        } else if drawingArc {
            info.text = state.sketch.points.isEmpty ? "Tap the start of the arc" : (arcEnd == nil ? "Tap the end of the arc" : "Tap or drag through a third point to set the curve")
        } else if let i = state.selected {
            let rule = sketch.edges[i]
            let a = sketch.points[i], b = sketch.points[(i+1)%sketch.points.count]
            let l = DocumentUnits.current.length(Double(length(b-a)))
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
                let u = DocumentUnits.current
                info.text = String(format:"%.1f° · Arc ",degrees)+u.length(arcLength)+" · Chord "+u.length(Double(length(b-a)))+status+"\nDrag the diamond or tap R to set the radius"
            } else {
                info.text = "Edge \(i+1)  ·  \(l)\(status)\nDrag the orange diamond to bend the edge"
            }
        } else {
            axis.selectedSegmentIndex = -1
            info.text = sketch.points.isEmpty ? (chainLines ? "Draw a line with Pencil or tap the first point" : "Tap to place the first point") : state.closed ? "\(sketch.definition.title)\nTap an edge to dimension or constrain it" : "\(sketch.points.count) points  ·  Tap to add or drag to move\nTap the orange start point to close"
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
        if phase == .cancelled { moving = nil; bending = nil; splineHandle = nil; chaining = false; render(); return }
        if let linking {
            if phase == .ended { linkPick(p,scale:scale,kind:linking) }
            return
        }
        if let trim = trimMode {
            guard phase == .ended else { return }
            guard let k = state.sketch.nearestCenterline(to:p,within:22/scale) else {
                // Tapping the profile beyond a centerline trims the outline to it.
                if trim, state.closed, let lines = state.sketch.construction {
                    let order = lines.indices.sorted { a,b in
                        func dist(_ c:Sketch.Centerline) -> Float { let d = normalize(c.b-c.a); return abs((p-c.a).x*d.y-(p-c.a).y*d.x) }
                        return dist(lines[a]) < dist(lines[b])
                    }
                    for k in order {
                        if let result = state.sketch.trimmingOutline(by:k,removing:p) {
                            var next = state; next.sketch = result; next.selected = nil; apply(next)
                            return
                        }
                    }
                }
                reject(trim ? "Tap a centerline piece, or the part of the outline past a centerline." : "Tap a centerline.")
                return
            }
            let result = trim ? state.sketch.trimmingCenterline(k,near:p) : state.sketch.extendingCenterline(k,near:p)
            guard let result else { reject(trim ? "Nothing to trim there." : "No line or edge to extend to."); return }
            var next = state; next.sketch = result; apply(next)
            return
        }
        if let shapeTool { drawShape(phase,p,scale,shapeTool); return }
        if freehand { drawFreehand(phase,p,scale); return }
        if drawingCenterline { drawCenterline(phase,p,scale); return }
        if drawingArc { drawArc(phase,p,scale); return }
        if phase == .began, let i = state.selected, state.closed, let spline = state.sketch.edges[i].spline,
           let k = spline.indices.min(by:{ length(spline[$0]-p) < length(spline[$1]-p) }), length(spline[k]-p)*scale < 18 {
            splineHandle = (i,k)
            origin = p
            moving = nil
            bending = nil
            return
        }
        if let handle = splineHandle {
            if phase == .ended { splineHandle = nil }
            var next = state
            next.sketch.edges[handle.edge].spline?[handle.point] = canvas.snap ? P(p.x.rounded(),p.y.rounded()) : p
            guard next.sketch.valid else { reject("That spline would cross another edge."); return }
            if phase == .ended { apply(next) } else { render(next.sketch) }
            return
        }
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
    // MARK: Tool column (Shapr3D-style)
    private func setUpToolColumn() {
        toolColumn.axis = .vertical
        toolColumn.distribution = .fillEqually
        toolColumn.spacing = 0
        toolColumn.isHidden = openPath
        let entries:[(String,String)] = [("Line","line.diagonal"),
            ("Arc","point.topleft.down.curvedto.point.bottomright.up"),
            ("Rectangle","rectangle"),("Circle","circle"),
            ("Freehand","scribble.variable"),("Centerline","line.diagonal.arrow")]
        for (name,icon) in entries {
            var c = UIButton.Configuration.plain()
            c.image = UIImage(systemName:icon,withConfiguration:UIImage.SymbolConfiguration(pointSize:17,weight:.medium))
            c.imagePadding = 10
            c.title = name
            c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
                var a = a; a.font = .systemFont(ofSize:15,weight:.semibold); return a
            }
            c.contentInsets = NSDirectionalEdgeInsets(top:4,leading:10,bottom:4,trailing:8)
            c.background.cornerRadius = 12
            let b = UIButton(configuration:c)
            b.contentHorizontalAlignment = .leading
            b.accessibilityLabel = name
            b.addAction(UIAction { [weak self] _ in self?.selectTool(name) },for:.touchUpInside)
            toolButtons.append((name,b))
            toolColumn.addArrangedSubview(b)
        }
        for live in [liveA,liveB] {
            live.font = .monospacedDigitSystemFont(ofSize:14,weight:.semibold)
            live.textColor = .label
            live.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.92)
            live.textAlignment = .center
            live.layer.cornerRadius = 10
            live.clipsToBounds = true
            live.isHidden = true
            live.isUserInteractionEnabled = false
            view.addSubview(live)
        }
    }
    private var currentTool:String {
        if let shapeTool { return shapeTool.rawValue }
        if freehand { return "Freehand" }
        if drawingCenterline { return "Centerline" }
        return drawingArc ? "Arc" : "Line"
    }
    private func syncToolColumn() {
        let current = currentTool
        for (name,b) in toolButtons {
            var c = b.configuration ?? .plain()
            c.background.backgroundColor = name == current ? UIColor.systemBlue.withAlphaComponent(0.14) : .clear
            c.baseForegroundColor = name == current ? .systemBlue : .label
            b.configuration = c
            b.isSelected = name == current
        }
    }
    private func selectTool(_ name:String) {
        guard entry.isHidden else { return }
        freehand = false; freehandStroke = []
        drawingCenterline = false; centerStart = nil
        trimMode = nil; linking = nil
        drawingArc = false; arcEnd = nil
        shapeTool = nil; shapeStart = nil
        info.textColor = .white
        switch name {
        case "Arc":
            if state.closed { info.text = "Select an edge, then Arc bends it"; render(); return }
            drawingArc = true
        case "Rectangle": shapeTool = .rectangle
        case "Circle": shapeTool = .circle
        case "Freehand": freehand = true
        case "Centerline": drawingCenterline = true
        default: break
        }
        render()
        let replaces = state.sketch.points.isEmpty ? "" : " · Replaces the outline"
        switch name {
        case "Rectangle": info.text = "Drag from corner to corner"+replaces
        case "Circle": info.text = "Drag from the center to the rim"+replaces
        case "Freehand": info.text = "Draw a closed shape · Sharp turns become corners"
        case "Centerline": info.text = "Drag to draw a centerline"
        case "Line" where state.closed: info.text = "Outline closed · Tap an edge, then its dimension to type it"
        default: break
        }
    }
    /// Drag a rectangle or circle with live dimensions; on release it
    /// becomes the closed outline, with its first edge selected so its
    /// dimension can be tapped and typed on the keypad.
    private func drawShape(_ phase:UIGestureRecognizer.State,_ p:P,_ scale:Float,_ tool:ShapeTool) {
        let anchors = state.sketch.points + (state.sketch.construction ?? []).flatMap { [$0.a,$0.b] } + [.zero]
        let q = anchors.min(by:{ length($0-p) < length($1-p) }).flatMap { length($0-p)*scale < 14 ? $0 : nil } ?? p
        func build(_ a:P) -> Sketch? {
            tool == .rectangle ? Sketch.rectangle(a,q) : Sketch.circle(center:a,radius:length(q-a))
        }
        switch phase {
        case .began: shapeStart = q
        case .changed:
            guard let a = shapeStart else { shapeStart = q; return }
            guard var shape = build(a) else { hideLive(); return }
            shape.construction = (state.sketch.construction ?? []) + (tool == .circle ? [Sketch.Centerline(a:a,b:q)] : [])
            canvas.overlay = .init(sketch:shape,closed:true,selected:nil,constrained:[])
            showLive(tool,a,q)
        case .ended:
            hideLive()
            guard let a = shapeStart else { return }
            shapeStart = nil
            guard var shape = build(a) else { reject("Drag farther to draw the "+tool.rawValue.lowercased()+"."); return }
            shape.construction = state.sketch.construction
            var next = state
            next.sketch = shape; next.closed = true; next.selected = 0
            apply(next)
            info.text = tool.rawValue+" placed · Tap its dimension to type an exact value"
        default:
            shapeStart = nil; hideLive(); render()
        }
    }
    private func showLive(_ tool:ShapeTool,_ a:P,_ q:P) {
        guard let plane = canvas.sketch else { return }
        func screen(_ x:P) -> CGPoint { canvas.screen(plane.map(V(x.x,x.y,plane.offset))) }
        func place(_ label:UILabel,_ text:String,_ at:CGPoint) {
            label.text = text
            let size = CGSize(width:label.intrinsicContentSize.width+18,height:28)
            label.bounds.size = size
            label.center = at
            label.isHidden = false
        }
        let units = DocumentUnits.current
        if tool == .circle {
            place(liveA,"R "+units.length(Double(length(q-a))),screen((a+q)/2))
            liveB.isHidden = true
            return
        }
        let lo = simd_min(a,q), hi = simd_max(a,q)
        var bottom = screen(P((lo.x+hi.x)/2,lo.y)); bottom.y += 22
        var side = screen(P(hi.x,(lo.y+hi.y)/2)); side.x += 14
        place(liveA,units.length(Double(hi.x-lo.x)),bottom)
        place(liveB,units.length(Double(hi.y-lo.y)),side)
        liveB.center.x += liveB.bounds.width/2
    }
    private func hideLive() { liveA.isHidden = true; liveB.isHidden = true }
    /// Collect a freehand stroke; on release fit it (corners, lines and
    /// splines within about 2 points on screen) and make it the profile.
    func drawFreehand(_ phase:UIGestureRecognizer.State,_ p:P,_ scale:Float) {
        switch phase {
        case .began: freehandStroke = [p]
        case .changed:
            guard let last = freehandStroke.last, length(p-last)*scale > 1.5 else { return }
            freehandStroke.append(p)
            var preview = Sketch(freehandStroke)
            preview.construction = state.sketch.construction
            canvas.overlay = .init(sketch:preview,closed:false,selected:nil,constrained:[])
        case .ended:
            freehandStroke.append(p)
            defer { freehandStroke = [] }
            guard var shape = Sketch.freehand(freehandStroke,tolerance:max(0.05,2/scale)) else {
                reject("Draw a closed shape that ends near its start and doesn't cross itself."); return
            }
            shape.construction = state.sketch.construction
            var next = state
            next.sketch = shape; next.closed = true; next.selected = nil
            apply(next)
            let splines = shape.edges.filter { $0.spline != nil }.count
            info.text = "Freehand: \(shape.points.count) corners · \(shape.points.count-splines) lines · \(splines) splines"
        default: freehandStroke = []; render()
        }
    }
    private func drawCenterline(_ phase:UIGestureRecognizer.State,_ p:P,_ scale:Float) {
        // Snap ends to sketch points and centerline ends within a fingertip.
        let anchors = state.sketch.points + (state.sketch.construction ?? []).flatMap { [$0.a,$0.b] } + [.zero]
        let q = anchors.min(by:{ length($0-p) < length($1-p) }).flatMap { length($0-p)*scale < 14 ? $0 : nil } ?? p
        switch phase {
        case .began: centerStart = q; render()
        case .changed:
            guard let a = centerStart else { return }
            var preview = state.sketch
            preview.construction = (preview.construction ?? []) + [Sketch.Centerline(a:a,b:q)]
            render(preview)
            info.text = "Centerline "+DocumentUnits.current.length(Double(length(q-a)))+" · Release to place"
        case .ended:
            guard let a = centerStart else { return }
            centerStart = nil
            guard length(q-a)*scale > 8 else { render(); return }
            var next = state
            next.sketch.construction = (next.sketch.construction ?? []) + [Sketch.Centerline(a:a,b:q)]
            apply(next)
        default: centerStart = nil; render()
        }
    }
    #if DEBUG
    func debugRelations() -> String {
        var next = state
        next.sketch.edges[0].axis = .horizontal
        next.sketch.edges[1].distance = length(next.sketch.vector(1))
        apply(next)
        showRelations()
        return "\(state.sketch.relationList.count) relations"
    }
    /// Draw a vertical centerline at x = -20 and mirror the outline across it.
    func debugCenterline() -> String {
        drawingCenterline = true
        drawCenterline(.began,P(-20,-30),10)
        drawCenterline(.changed,P(-20,30),10)
        drawCenterline(.ended,P(-20,30),10)
        drawingCenterline = false
        let before = state.sketch.points
        mirror(across:0)
        let ok = state.sketch.construction?.count == 1 && zip(before,state.sketch.points).allSatisfy { abs($1.x-(-40-$0.x)) < 1e-3 && abs($1.y-$0.y) < 1e-3 }
        render()
        return ok ? "passed" : "FAILED \(state.sketch.points)"
    }
    #endif
    func showRelations() {
        let sheet = RelationsSheet(sketch:state.sketch)
        sheet.onChange = { [weak self] sketch in
            guard let self else { return }
            var next = state
            next.sketch = sketch
            apply(next)
        }
        sheet.onSelect = { [weak self] edge in
            guard let self else { return }
            state.selected = edge
            render()
        }
        let nav = UINavigationController(rootViewController:sheet)
        nav.overrideUserInterfaceStyle = .light
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(),.large()]
            sheet.prefersGrabberVisible = true
            sheet.largestUndimmedDetentIdentifier = .medium
        }
        present(nav,animated:true)
    }
    private func mirror(across k:Int) {
        guard let line = state.sketch.construction?[k], let next = state.sketch.reflected(across:line) else {
            reject("This outline can't be mirrored across that centerline. Release fixed points first.")
            return
        }
        apply(State(sketch:next,closed:true,selected:state.selected))
        fitView()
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
            info.text = hint+" · "+DocumentUnits.current.length(Double(length(result.sketch.vector(i))))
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
    /// Map the picture's corners on the sketch plane to the screen.
    private func layoutPicture() {
        guard let picture, let image = pictureView.image, let plane = canvas.sketch, image.size.width > 0 else { pictureView.isHidden = true; return }
        pictureView.isHidden = false
        pictureView.alpha = CGFloat(picture.opacity)
        let w = picture.width, h = w*Float(image.size.height/image.size.width), c = picture.center
        func screen(_ x:Float,_ y:Float) -> CGPoint { canvas.screen(plane.map(V(c.x+x,c.y+y,plane.offset))) }
        let tl = screen(-w/2,h/2), tr = screen(w/2,h/2), bl = screen(-w/2,-h/2)
        let size = image.size
        pictureView.transform = .identity
        pictureView.bounds = CGRect(origin:.zero,size:size)
        pictureView.center = CGPoint(x:(tr.x+bl.x)/2,y:(tr.y+bl.y)/2)
        pictureView.transform = CGAffineTransform(a:(tr.x-tl.x)/size.width,b:(tr.y-tl.y)/size.width,c:(bl.x-tl.x)/size.height,d:(bl.y-tl.y)/size.height,tx:0,ty:0)
    }
    private func choosePicture() {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration:config)
        picker.delegate = self
        present(picker,animated:true)
    }
    fileprivate func usePicture(_ image:UIImage) {
        // Keep documents small: at most 1600 px on the long side, JPEG.
        let longest = max(image.size.width,image.size.height)
        let k = min(1,1600/max(longest,1))
        let size = CGSize(width:(image.size.width*k).rounded(),height:(image.size.height*k).rounded())
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let scaled = UIGraphicsImageRenderer(size:size,format:format).image { _ in image.draw(in:CGRect(origin:.zero,size:size)) }
        guard let data = scaled.jpegData(compressionQuality:0.7) else { return }
        picture = SketchPicture(image:data,center:picture?.center ?? .zero,width:picture?.width ?? 100,opacity:picture?.opacity ?? 0.4)
        askPictureSize()
    }
    private func askPictureSize() {
        guard let current = picture else { return }
        let a = UIAlertController(title:"Sketch Picture",message:"Width in mm (height follows the image), centre on the sketch plane, and opacity.",preferredStyle:.alert)
        for (title,value) in [("Width (mm)",current.width),("Centre X (mm)",current.center.x),("Centre Y (mm)",current.center.y),("Opacity (%)",current.opacity*100)] {
            a.addTextField { $0.placeholder = title; $0.text = String(format:"%g",value); $0.keyboardType = .numbersAndPunctuation }
        }
        a.addAction(UIAlertAction(title:"Apply",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let v = (a?.textFields ?? []).map { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan }
            var next = current
            next.width = v[0]; next.center = P(v[1],v[2]); next.opacity = v[3]/100
            if next.valid { picture = next }
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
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
        let text = label+" "+DocumentUnits.current.length(Double(value))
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
        shapeTool = nil; freehand = false; drawingCenterline = false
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
            info.text = "R "+DocumentUnits.current.length(Double(arc.radius))+" · Release to place the arc"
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
        CalculatorPad.attach(to:field)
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
        if !(field.inputView is CalculatorPad) { CalculatorPad.attach(to:field) }
        enteringRadius = radius
        cornerKind = corner
        prompt.textColor = .label
        // Lengths are shown and typed in the document unit (geometry stays in mm).
        let units = DocumentUnits.current, sym = units.length.symbol
        func shown(_ mm:Float) -> String { String(format:"%g",(units.toDisplay(mm:Double(mm))*10000).rounded()/10000) }
        prompt.text = (radius ? "Radius" : (rule.arc == nil ? "Length" : "Chord"))+" (\(sym))"
        let value = radius ? rule.arc?.radius : rule.distance
        field.text = shown(value ?? length(pts[i]-pts[(i+1)%pts.count]))
        if let corner {
            prompt.text = (corner == .fillet ? "Fillet radius" : "Setback")+" (\(sym))"
            field.text = shown(2)
        }
        if angle {
            prompt.text = "Angle (°)"
            let d = state.sketch.vector(i)
            field.text = String(rule.angle ?? atan2(d.y,d.x)*180/Float.pi)
        }
        if offset {
            prompt.text = "Offset (\(sym))"
            field.text = shown(1)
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
        guard let i = state.selected else { return nil }
        let sketch = state.sketch
        let plain = DocumentUnits.parseNumber(field.text ?? "").map { Float($0) }
        if enteringScale { return plain.flatMap { $0.isFinite ? sketch.scaled(by:$0) : nil } }
        if enteringAngle { return plain.flatMap { $0.isFinite ? sketch.angled(i,degrees:$0) : nil } }
        // Lengths: the document unit, or a typed symbol such as "10 mm" / "2 in".
        guard let mm = DocumentUnits.current.parseLength(field.text ?? "").map({ Float($0) }), mm.isFinite else { return nil }
        let value = mm
        if enteringOffset { return sketch.offsetLoop(value) }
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
            // Document units: in inches the entry shows and takes inches;
            // a typed "mm" still works.
            let savedUnits = DocumentUnits.current
            DocumentUnits.current.length = .inches
            e.state.selected = 0
            e.beginEntry(radius:false)
            let inchPrompt = e.prompt.text ?? ""
            e.field.text = "2"
            e.saveEntry()
            let inchLength = length(e.state.sketch.vector(0))
            e.beginEntry(radius:false)
            e.field.text = "40 mm"
            e.saveEntry()
            let mmLength = length(e.state.sketch.vector(0))
            e.undo.sendActions(for:.touchUpInside); e.undo.sendActions(for:.touchUpInside)
            DocumentUnits.current = savedUnits
            print("MeshWorks: sketch units entry",String(format:"%@ · 2 in → %.2f mm · 40 mm → %.2f mm",inchPrompt,inchLength,mmLength),inchPrompt.contains("(in)") && abs(inchLength-50.8) < 0.01 && abs(mmLength-40) < 0.01 ? "passed" : "failed")
            // Freehand: a wobbly 40 mm circle drawn with the Pencil becomes a
            // closed spline profile; undo restores the previous outline.
            let beforeFreehand = e.state
            var wobble:[P] = []
            for k in 0...90 {
                let t = Float(k)/90*2*Float.pi
                let r:Float = 20+sin(t*5)*0.3
                wobble.append(P(cos(t)*r+5,sin(t)*r))
            }
            e.drawFreehand(.began,wobble[0],6)
            for q in wobble.dropFirst().dropLast() { e.drawFreehand(.changed,q,6) }
            e.drawFreehand(.ended,wobble.last!,6)
            let fh = e.state.sketch
            let fhArea = abs(fh.signedArea)
            let fhOK = e.state.closed && fh.edges.contains { $0.spline != nil } && abs(fhArea-Double.pi*400)/(Double.pi*400) < 0.05
            e.undo.sendActions(for:.touchUpInside)
            let fhUndo = e.state.sketch == beforeFreehand.sketch
            print("MeshWorks: sketch freehand",String(format:"%d corners area %.0f",fh.points.count,fhArea),fhOK && fhUndo ? "passed" : "failed")
            // Tool column: Rectangle and Circle tools drag a shape that
            // becomes the outline; the keypad's arithmetic sets a length.
            let beforeShapes = e.state
            e.selectTool("Rectangle")
            e.input(.began,P(0,0),6); e.input(.changed,P(15,5),6); e.input(.ended,P(30,10),6)
            let rect = e.state.sketch
            let rectOK = e.state.closed && rect.points.count == 4 && abs(abs(rect.signedArea)-300) < 0.5 && e.state.selected == 0
            e.beginEntry(radius:false)
            e.field.text = "40/2+5"
            e.saveEntry()
            let typedOK = abs(length(e.state.sketch.vector(0))-25) < 0.01
            e.selectTool("Circle")
            e.input(.began,P(5,5),6); e.input(.changed,P(10,5),6); e.input(.ended,P(17,5),6)
            let circleOK = e.state.sketch.points.count == 2 && abs(abs(e.state.sketch.signedArea)-Double.pi*144) < 3
            let columnOK = e.toolColumn.isHidden == e.openPath && e.currentTool == "Circle" && e.field.inputView is CalculatorPad
            e.selectTool("Line")
            for _ in 0..<3 { e.undo.sendActions(for:.touchUpInside) }
            let shapesUndo = e.state.sketch == beforeShapes.sketch
            print("MeshWorks: sketch shape tools",rectOK,typedOK,circleOK,columnOK,shapesUndo,rectOK && typedOK && circleOK && columnOK && shapesUndo ? "passed" : "failed")
            e.state.selected = 2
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

extension SketchEditor: PHPickerViewControllerDelegate {
    func picker(_ picker:PHPickerViewController,didFinishPicking results:[PHPickerResult]) {
        picker.dismiss(animated:true)
        guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass:UIImage.self) else { return }
        provider.loadObject(ofClass:UIImage.self) { [weak self] object,_ in
            guard let image = object as? UIImage else { return }
            DispatchQueue.main.async { self?.usePicture(image) }
        }
    }
}
