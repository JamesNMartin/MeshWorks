import MetalKit

final class EdgeEditor: UIViewController {
    private let source: Feature
    private let canvas = try! Viewport(gpu:MTLCreateSystemDefaultDevice()!)
    private let kind = UISegmentedControl(items:["Sharp","Fillet","Chamfer"])
    private let group = UISegmentedControl(items:["Corners","Start rim","End rim","Both rims"])
    private let info = UILabel()
    private let amount = UITextField()
    private let unit = UILabel()
    private let all = UIButton(type:.system)
    private let step = UIStepper()
    private var selected = Set<Int>()
    private var draft: EdgeTreatment
    private var candidate: Feature?
    var save: ((Feature)->Void)?

    init(_ feature: Feature) {
        source = feature
        draft = feature.treatment ?? EdgeTreatment()
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder:NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Fillet & Chamfer"
        overrideUserInterfaceStyle = .light
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem:.cancel,primaryAction:UIAction { [weak self] _ in self?.dismiss(animated:true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem:.done,primaryAction:UIAction { [weak self] _ in
            guard let self, let result = candidate else { return }
            let callback = save
            dismiss(animated:true) { callback?(result) }
        })
        group.setEnabled(source.hasCorners,forSegmentAt:0)
        for i in 1...3 { group.setEnabled(source.endCondition != .through,forSegmentAt:i) }
        group.selectedSegmentIndex = source.hasCorners ? 0 : 2
        if source.hasCorners { selected = Set(source.cornerIndices.indices) }
        group.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if group.selectedSegmentIndex == 0 { selected = Set(source.cornerIndices.indices) }
            loadSelection()
        },for:.valueChanged)
        kind.addAction(UIAction { [weak self] _ in self?.update() },for:.valueChanged)
        all.setTitle("All corners",for:.normal)
        all.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            group.selectedSegmentIndex = 0
            selected = Set(source.cornerIndices.indices)
            loadSelection()
        },for:.touchUpInside)
        all.isEnabled = source.hasCorners
        let reset = UIButton(type:.system)
        reset.setTitle("Clear all",for:.normal)
        reset.addAction(UIAction { [weak self] _ in self?.draft = EdgeTreatment(); self?.loadSelection() },for:.touchUpInside)
        let fit = UIButton(type:.system)
        fit.setTitle("Fit",for:.normal)
        fit.addAction(UIAction { [weak self] _ in self?.canvas.fit() },for:.touchUpInside)
        let tools = UIStackView(arrangedSubviews:[all,fit,reset])
        tools.distribution = .fillEqually
        tools.heightAnchor.constraint(equalToConstant:38).isActive = true
        unit.font = .preferredFont(forTextStyle:.subheadline)
        amount.keyboardType = .decimalPad
        amount.borderStyle = .roundedRect
        amount.textAlignment = .right
        amount.clearsOnBeginEditing = true
        amount.addAction(UIAction { [weak self] _ in self?.update() },for:.editingChanged)
        let toolbar = UIToolbar()
        toolbar.sizeToFit()
        toolbar.items = [UIBarButtonItem(systemItem:.flexibleSpace),UIBarButtonItem(systemItem:.done,primaryAction:UIAction { [weak self] _ in self?.view.endEditing(true) })]
        amount.inputAccessoryView = toolbar
        step.minimumValue = 0.01
        step.maximumValue = 5000
        step.stepValue = 0.25
        step.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            amount.text = String(format:"%.6g",step.value)
            update()
        },for:.valueChanged)
        let row = UIStackView(arrangedSubviews:[unit,amount,step])
        row.spacing = 12
        row.alignment = .center
        info.numberOfLines = 2
        info.font = .systemFont(ofSize:13,weight:.medium)
        info.textAlignment = .center
        info.heightAnchor.constraint(equalToConstant:38).isActive = true
        let stack = UIStackView(arrangedSubviews:[tools,canvas,info,group,kind,row])
        stack.axis = .vertical
        stack.spacing = 8
        view.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo:safe.topAnchor),
            stack.leadingAnchor.constraint(equalTo:safe.leadingAnchor,constant:12),
            stack.trailingAnchor.constraint(equalTo:safe.trailingAnchor,constant:-12),
            stack.bottomAnchor.constraint(equalTo:view.keyboardLayoutGuide.topAnchor,constant:-8)])
        canvas.onGuide = { [weak self] id in self?.select(id) }
        let faces = source.solid(0)
        canvas.display(faces,boundaries:faces.boundaries(),volume:0)
        canvas.fit()
        loadSelection()
    }

    private func select(_ id:Int) {
        if id < 0 {
            group.selectedSegmentIndex = -id
        } else {
            if group.selectedSegmentIndex != 0 || selected.count == source.cornerIndices.count {
                selected = [id]
            } else if selected.contains(id) && selected.count > 1 {
                selected.remove(id)
            } else {
                selected.insert(id)
            }
            group.selectedSegmentIndex = 0
        }
        loadSelection()
    }

    private func loadSelection() {
        let finishes: [Finish?]
        switch group.selectedSegmentIndex {
        case 0: finishes = selected.sorted().map { draft.corners[$0] }
        case 1: finishes = [draft.start]
        case 2: finishes = [draft.end]
        default: finishes = [draft.start,draft.end]
        }
        let current = finishes.first ?? nil
        kind.selectedSegmentIndex = current == nil ? 0 : (current?.kind == .fillet ? 1 : 2)
        if finishes.contains(where: { $0 != current }) { kind.selectedSegmentIndex = -1 }
        amount.text = String(format:"%.6g",current?.size ?? 1)
        update()
    }

    private func update() {
        let which = group.selectedSegmentIndex
        let type = kind.selectedSegmentIndex
        unit.text = type == 2 ? "Distance (mm)" : "Radius (mm)"
        amount.isEnabled = type > 0
        step.isEnabled = type > 0
        let size = Float((amount.text ?? "").replacingOccurrences(of:",",with:".")) ?? 0
        if size.isFinite { step.value = Double(size) }
        var edit = draft
        if type >= 0 {
            let finish: Finish? = type == 0 ? nil : Finish(kind:type == 1 ? .fillet : .chamfer,size:size)
            if which == 0 { for i in selected { edit.corners[i] = finish } }
            if which == 1 || which == 3 { edit.start = finish }
            if which == 2 || which == 3 { edit.end = finish }
        }
        var next = source
        next.treatment = edit.empty ? nil : edit
        let valid = next.valid
        navigationItem.rightBarButtonItem?.isEnabled = valid
        candidate = valid ? next : nil
        if valid {
            draft = edit
            info.textColor = .label
            let label = which == 0 ? "\(selected.count) of \(source.cornerIndices.count) corners" : group.titleForSegment(at:which) ?? ""
            info.text = label + (type == -1 ? " · Mixed" : "") + "\nTap original edges to select. Drag to orbit."
            let faces = next.solid(0)
            canvas.display(faces,boundaries:faces.boundaries(),volume:0)
        } else {
            info.textColor = .systemRed
            info.text = "That size does not fit. Reduce it or clear overlapping treatments. Showing the last valid shape."
        }
        let path = source.outline
        func point(_ i:Int,_ z:Float) -> V { source.map(V(path[i].x,path[i].y,z)) }
        var lines = [Viewport.Guide]()
        if source.hasCorners {
            for (corner,i) in source.cornerIndices.enumerated() {
                lines.append(.init(a:point(i,source.startZ),b:point(i,source.endZ),group:corner,highlighted:which == 0 && selected.contains(corner)))
            }
        }
        for i in path.indices {
            if source.endCondition != .through {
                let j = (i+1)%path.count
                for (rim,z) in [(1,source.startZ),(2,source.endZ)] {
                    lines.append(.init(a:point(i,z),b:point(j,z),group:-rim,highlighted:which == rim || which == 3))
                }
            }
        }
        canvas.guides = lines
    }
}

#if DEBUG
extension EdgeEditor {
    // Run against a temporary feature. No save callback or file access.
    func checkControls() -> Bool {
        loadViewIfNeeded()
        view.layoutIfNeeded()
        guard source.hasCorners, canvas.bounds.width > 0, canvas.bounds.height > 0 else { return false }
        canvas.onGuide?(0)
        kind.selectedSegmentIndex = 1
        kind.sendActions(for:.valueChanged)
        amount.text = "3.5"
        amount.sendActions(for:.editingChanged)
        guard candidate?.treatment?.corners == [0:Finish(kind:.fillet,size:3.5)] else { return false }
        canvas.onGuide?(-2)
        kind.selectedSegmentIndex = 2
        kind.sendActions(for:.valueChanged)
        amount.text = "1"
        amount.sendActions(for:.editingChanged)
        guard candidate?.treatment?.end == Finish(kind:.chamfer,size:1), candidate?.treatment?.corners[0]?.size == 3.5 else { return false }
        amount.text = "100"
        amount.sendActions(for:.editingChanged)
        guard candidate == nil, navigationItem.rightBarButtonItem?.isEnabled == false else { return false }
        amount.text = "1"
        amount.sendActions(for:.editingChanged)
        return candidate?.valid == true && !canvas.faces.isEmpty
    }
}
#endif
