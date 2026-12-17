import MetalKit

final class PlaneEditor: UIViewController {
    private let canvas = try! Viewport(gpu:MTLCreateSystemDefaultDevice()!)
    private let reference:Placement
    private let fields: [UITextField] = (0..<6).map { _ in UITextField() }
    private let inputs = UIStackView()
    private let split = UIStackView()
    private let note = UILabel()
    private let span:Float
    private var candidate: Placement?
    var save: ((Placement)->Void)?

    init(reference:Placement,faces:[Face]) {
        self.reference = reference
        let bounds = faces.bounds
        span = faces.isEmpty ? 30 : max(10,length(bounds.high-bounds.low)*0.54)
        super.init(nibName:nil,bundle:nil)
        canvas.display(faces,boundaries:faces.boundaries(),volume:0)
        canvas.fit()
    }
    required init?(coder:NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Sketch plane"
        overrideUserInterfaceStyle = .light
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem:.cancel,primaryAction:UIAction { [weak self] _ in self?.dismiss(animated:true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem:.done,primaryAction:UIAction { [weak self] _ in
            guard let self,let pose = candidate else { return }
            let callback = save
            dismiss(animated:true) { callback?(pose) }
        })
        let scroll = UIScrollView()
        scroll.keyboardDismissMode = .interactive
        inputs.axis = .vertical
        inputs.spacing = 8
        let toolbar = UIToolbar()
        toolbar.sizeToFit()
        toolbar.items = [UIBarButtonItem(systemItem:.flexibleSpace),UIBarButtonItem(systemItem:.done,primaryAction:UIAction { [weak self] _ in self?.view.endEditing(true) })]
        for (i,name) in ["Origin X (mm)","Origin Y (mm)","Origin Z (mm)","Rotate X (°)","Rotate Y (°)","Rotate Z (°)"].enumerated() {
            let label = UILabel()
            label.text = name
            label.font = .systemFont(ofSize:15,weight:.medium)
            let input = fields[i]
            input.text = i < 3 ? String(reference.translation[i]) : "0"
            input.keyboardType = .numbersAndPunctuation
            input.accessibilityLabel = name
            input.clearsOnBeginEditing = true
            input.textAlignment = .right
            input.borderStyle = .roundedRect
            input.inputAccessoryView = toolbar
            input.addAction(UIAction { [weak self] _ in self?.refresh() },for:.editingChanged)
            let row = UIStackView(arrangedSubviews:[label,input])
            row.distribution = .fillEqually
            row.heightAnchor.constraint(equalToConstant:42).isActive = true
            inputs.addArrangedSubview(row)
        }
        note.numberOfLines = 0
        note.font = .preferredFont(forTextStyle:.footnote)
        inputs.addArrangedSubview(note)
        scroll.addSubview(inputs)
        inputs.translatesAutoresizingMaskIntoConstraints = false
        split.spacing = 12
        split.distribution = .fillEqually
        split.addArrangedSubview(canvas)
        split.addArrangedSubview(scroll)
        view.addSubview(split)
        split.translatesAutoresizingMaskIntoConstraints = false
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            split.leadingAnchor.constraint(equalTo:safe.leadingAnchor,constant:12),
            split.trailingAnchor.constraint(equalTo:safe.trailingAnchor,constant:-12),
            split.topAnchor.constraint(equalTo:safe.topAnchor,constant:8),
            split.bottomAnchor.constraint(equalTo:view.keyboardLayoutGuide.topAnchor,constant:-6),
            inputs.leadingAnchor.constraint(equalTo:scroll.contentLayoutGuide.leadingAnchor),
            inputs.trailingAnchor.constraint(equalTo:scroll.contentLayoutGuide.trailingAnchor),
            inputs.topAnchor.constraint(equalTo:scroll.contentLayoutGuide.topAnchor),
            inputs.bottomAnchor.constraint(equalTo:scroll.contentLayoutGuide.bottomAnchor),
            inputs.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor)
        ])
        refresh()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        split.axis = view.bounds.width > 610 ? .horizontal : .vertical
        canvas.isHidden = split.bounds.height < 210
    }
    private func refresh() {
        let values = fields.map { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan }
        guard values.allSatisfy({ abs($0) <= 5000 }) else {
            note.text = "Enter finite values within ±5000."
            note.textColor = .systemRed
            candidate = nil
            navigationItem.rightBarButtonItem?.isEnabled = false
            return
        }
        var pose = reference
        pose.translation = V(values[0],values[1],values[2])
        let delta = Placement.angled(on:.top,origin:.zero,angles:V(values[3],values[4],values[5]))
        pose.orientation = simd_normalize(reference.rotation*delta.rotation).vector
        candidate = pose
        navigationItem.rightBarButtonItem?.isEnabled = true
        note.textColor = .secondaryLabel
        note.text = "The origin uses model coordinates. Rotations are relative to the starting plane. The orange line points along the positive normal."
        var lines = [Viewport.Guide]()
        for i in -4...4 {
            let d = Float(i)*span/4
            lines.append(.init(a:pose.point(V(d,-span,0)),b:pose.point(V(d,span,0)),group:0,highlighted:false))
            lines.append(.init(a:pose.point(V(-span,d,0)),b:pose.point(V(span,d,0)),group:0,highlighted:false))
        }
        let tip = V(0,0,span*0.65)
        for p in [V.zero,V(-span*0.06,0,span*0.52),V(span*0.06,0,span*0.52)] {
            lines.append(.init(a:pose.point(p),b:pose.point(tip),group:0,highlighted:true))
        }
        canvas.guides = lines
        canvas.fit(points:lines.flatMap { [$0.a,$0.b] })
    }

    #if DEBUG
    static func check(from parent:UIViewController) {
        let base = Feature(width:40,height:20,depth:10,angle:45,uid:UUID())
        let editor = PlaneEditor(reference:Placement(),faces:base.solid(0))
        parent.present(UINavigationController(rootViewController:editor),animated:false) {
            editor.fields[3].text = "45"
            editor.fields[3].sendActions(for:.editingChanged)
            let n = normalize(V(1,1,0))
            let child = base.supportingSketch(hit:n*20+V(0,0,5),normal:n,shape:.circle)
            let tilted = editor.candidate?.rotation.act(V(0,0,1)) ?? .zero
            var wider = base
            wider.width = 60
            let moved = child.flatMap { [wider,$0].supported()?.steps.last }
            let error = length((moved?.origin ?? .zero)-(n*30+V(0,0,5)))
            let valid = abs(tilted.z-sqrt(0.5)) < tolerance && error < tolerance
            print("MeshWorks: sketch plane check",valid ? "passed" : "failed")
            DispatchQueue.main.asyncAfter(deadline:.now()+0.6) { editor.dismiss(animated:false) }
        }
    }
    #endif
}

extension Editor {
    func customPlane(index:Int? = nil) {
        let start = index.map { part[$0].frame } ?? canvas.sketch?.frame
        let reference = start ?? Placement.angled(on:plane,origin:.zero,angles:.zero)
        let editor = PlaneEditor(reference:reference,faces:canvas.faces)
        editor.save = { [weak self] pose in
            guard let self else { return }
            if let index {
                var next = part
                next[index].frame = pose
                commit(next,fit:true)
            } else {
                faceStart = Feature(shape:quickShape,frame:pose)
                startSketch(quickShape)
            }
        }
        let nav = UINavigationController(rootViewController:editor)
        nav.modalPresentationStyle = .fullScreen
        present(nav,animated:true)
    }
}
