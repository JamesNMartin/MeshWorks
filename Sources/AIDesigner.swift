import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

// Prompt to part with Apple's on-device model. The model fills in a small
// DesignPlan (base, bosses, cuts, holes); DesignPlan.features() turns it into
// ordinary linked sketches and features, so everything stays editable.

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable(description:"A simple mechanical part: a base block plus extra features. Millimetres. The origin is the centre of the base's bottom face; X right, Y back, Z up.")
struct GeneratedPlan {
    @Guide(description:"Short part name, 1 to 4 words")
    var name: String
    @Guide(description:"Material", .anyOf(["Aluminum","Steel","Brass","Titanium","ABS","PLA"]))
    var material: String
    @Guide(description:"The main block the part is built on")
    var base: GeneratedBase
    @Guide(description:"Every hole, pocket, slot, bore or raised boss the description mentions, in build order", .count(0...8))
    var features: [GeneratedStep]
    @Guide(description:"Only for turned lathe parts (shafts, pins, spacers, bushings, knobs): diameter sections stacked from the bottom up. Empty for blocks, plates, brackets and flanges.", .count(0...6))
    var turned: [GeneratedSection]
}

@available(iOS 26.0, *)
@Generable(description:"One section of a turned part")
struct GeneratedSection {
    @Guide(description:"Diameter in mm", .range(1...500))
    var diameter: Double
    @Guide(description:"Length along the part's axis in mm", .range(0.5...500))
    var length: Double
}

@available(iOS 26.0, *)
@Generable(description:"The base block, extruded up from z = 0")
struct GeneratedBase {
    @Guide(description:"Footprint shape", .anyOf(["rectangle","circle","hexagon"]))
    var shape: String
    @Guide(description:"Size along X in mm, or the diameter of a circle", .range(1...500))
    var width: Double
    @Guide(description:"Size along Y in mm. Use the width for circles.", .range(1...500))
    var length: Double
    @Guide(description:"Thickness along Z in mm", .range(0.5...300))
    var height: Double
    @Guide(description:"Corner radius in mm when the corners are rounded, else 0", .range(0...50))
    var cornerRadius: Double
}

@available(iOS 26.0, *)
@Generable(description:"One feature on the base. A boss adds material upward from the current top; a cut or hole removes material downward from the top.")
struct GeneratedStep {
    @Guide(description:"boss: raised feature on top. cut: pocket or slot. hole: round holes or a bore.", .anyOf(["boss","cut","hole"]))
    var kind: String
    @Guide(description:"Footprint shape", .anyOf(["rectangle","circle","slot","hexagon"]))
    var shape: String
    @Guide(description:"Short feature name such as Mounting Holes")
    var name: String
    @Guide(description:"Width along X in mm, or the diameter of a circle or hexagon", .range(0.5...500))
    var width: Double
    @Guide(description:"Length along Y in mm (rectangles and slots). Use the width for circles.", .range(0.5...500))
    var length: Double
    @Guide(description:"Height of a base or boss, or depth of a cut. Use 0 for a cut or hole that goes all the way through.", .range(0...300))
    var height: Double
    @Guide(description:"Centre X in mm", .range(-250...250))
    var x: Double
    @Guide(description:"Centre Y in mm", .range(-250...250))
    var y: Double
    @Guide(description:"Grid copies along X; 1 for none", .range(1...12))
    var columns: Int
    @Guide(description:"Grid copies along Y; 1 for none", .range(1...3))
    var rows: Int
    @Guide(description:"Distance between grid copies along X in mm; 0 when columns is 1", .range(0...500))
    var spacingX: Double
    @Guide(description:"Distance between grid copies along Y in mm; 0 when rows is 1", .range(0...500))
    var spacingY: Double
    @Guide(description:"Copies on a bolt circle around the centre; 1 for none", .range(1...12))
    var circularCount: Int
    @Guide(description:"Bolt circle radius in mm; 0 when circularCount is 1", .range(0...250))
    var circleRadius: Double
    @Guide(description:"Corner fillet radius for rectangles in mm; 0 for sharp", .range(0...50))
    var cornerRadius: Double
    @Guide(description:"Face of the base the feature is on: top for almost everything; front, back, left or right only for holes or features the description puts on a side", .anyOf(["top","front","back","left","right"]))
    var face: String
    @Guide(description:"Side features only: height of the feature's centre above the bottom of the base in mm; 0 for top features", .range(0...300))
    var z: Double
}

@available(iOS 26.0, *)
extension GeneratedPlan {
    var plan: DesignPlan {
        let b = DesignPlan.Step(kind:.base,shape:DesignPlan.Shape(rawValue:base.shape.lowercased()) ?? .rectangle,name:"Base",
            width:base.width,length:base.length,height:base.height,cornerRadius:base.cornerRadius > 0 ? base.cornerRadius : nil)
        var plan = DesignPlan(name:name,material:material,steps:[b] + features.compactMap { s in
            guard let kind = DesignPlan.Kind(rawValue:s.kind.lowercased()), kind != .base,
                  let shape = DesignPlan.Shape(rawValue:s.shape.lowercased()) else { return nil }
            return DesignPlan.Step(kind:kind,shape:shape,name:s.name,width:s.width,length:s.length,
                height:s.height > 0 ? s.height : nil,x:s.x,y:s.y,
                columns:s.columns > 1 ? s.columns : nil,rows:s.rows > 1 ? s.rows : nil,
                spacingX:s.spacingX > 0 ? s.spacingX : nil,spacingY:s.spacingY > 0 ? s.spacingY : nil,
                circularCount:s.circularCount > 1 ? s.circularCount : nil,circleRadius:s.circleRadius > 0 ? s.circleRadius : nil,
                cornerRadius:s.cornerRadius > 0 ? s.cornerRadius : nil,
                face:DesignPlan.Side(rawValue:s.face.lowercased()).flatMap { $0 == .top ? nil : $0 },z:s.z > 0 ? s.z : nil)
        })
        if !turned.isEmpty { plan.turned = turned.map { DesignPlan.Section(diameter:$0.diameter,length:$0.length) } }
        return plan
    }
}
#endif

enum AIDesigner {
    static let instructions = """
    You design simple machined or 3D-printed parts for a CAD app. Turn the description into a base block plus a list of features.
    Put EVERY hole, bore, pocket, slot and boss the description mentions into features. Never leave features empty when the description mentions any.
    Rounded corners on the base: set cornerRadius (about 10% of the smaller side). Otherwise 0.
    Holes are circles. Corner holes: one hole feature with columns 2, rows 2, x 0, y 0, spacingX = base width - 2 × inset, spacingY = base length - 2 × inset, where the inset is about 6 mm.
    Bolt circles: one hole feature with circularCount and circleRadius. A centre bore: one hole at x 0, y 0.
    Keep features inside the base footprint. Through holes and through cuts use height 0.
    Features go on the top face (face top). Only a hole or feature the description places on a side (cross hole, side hole, hole through the front) uses face front, back, left or right, with x (front/back) or y (left/right) across that face and z its height above the bottom.
    Only include features the description actually asks for. Never invent extra holes or bosses, and never repeat the base as a feature.
    A round, disc or flange part uses a circle base: width = diameter, height = thickness.
    A turned part (shaft, pin, spacer, bushing, knob with steps) also lists its diameter sections in turned, from the bottom up; the base is then a circle as wide as the widest section and as tall as all sections together. Leave turned empty for everything else.
    """
    /// Nil when the model can be used; otherwise a sentence for the person.
    static var unavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.deviceNotEligible): return "This device doesn't support Apple Intelligence, so on-device design isn't available here."
            case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in Settings to design parts from a prompt."
            case .unavailable(.modelNotReady): return "The on-device model is still downloading. Try again in a little while."
            default: return "The on-device model isn't available right now."
            }
        }
        #endif
        return "Designing from a prompt needs iOS 26 or later."
    }
    /// `existing`: the open part's size as a base step (Edit with AI). The
    /// model is told the base already exists and its size wins.
    static func plan(for prompt:String,existing:DesignPlan.Step? = nil) async throws -> DesignPlan {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(instructions:instructions)
            var asked = prompt
            if let b = existing {
                asked = String(format:"The part already exists: a %g × %g mm footprint, %g mm tall, with its bottom at 0. Set the base to exactly that size. Add only these features to it: ",b.width,b.length ?? b.width,b.height ?? 10)+prompt
            }
            let response = try await session.respond(to:asked,generating:GeneratedPlan.self,options:GenerationOptions(temperature:0.3))
            var raw = response.content.plan
            if let b = existing {
                raw.turned = nil
                raw.steps = [b] + raw.steps.filter { $0.kind != .base }
            }
            let plan = raw.sanitized(prompt:prompt,fixedBase:existing != nil)
            #if DEBUG
            if let json = try? JSONEncoder().encode(plan) { print("MeshWorks: ai plan (cleaned)",String(decoding:json,as:UTF8.self)) }
            #endif
            return plan
        }
        #endif
        throw CocoaError(.featureUnsupported)
    }
    static func describe(_ error:Error) -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), let e = error as? LanguageModelSession.GenerationError {
            switch e {
            case .guardrailViolation: return "The on-device model declined that prompt. Try describing the part differently."
            case .exceededContextWindowSize: return "That prompt is too long. Try a shorter description."
            default: break
            }
        }
        #endif
        return "The design couldn't be generated. \(error.localizedDescription)"
    }
}

/// "Design with AI": prompt, generate, review the plan, create the part.
final class AIDesignController: UIViewController {
    var onCreate: ((URL) -> Void)?
    /// Edit with AI: the open part to add to, and where the result goes.
    var editPart: [Feature]?
    var onEdit: (([Feature]) -> Void)?
    private let store: ProjectStore
    private let prompt = UITextView()
    private let status = UILabel()
    private let preview = UITextView()
    private let generate = UIButton(configuration:.filled())
    private let spinner = UIActivityIndicatorView(style:.medium)
    private var result: (plan:DesignPlan,built:DesignPlan.Result)?
    private var task: Task<Void,Never>?
    static let examples = ["A 60 × 40 mm aluminum mounting plate, 5 mm thick, rounded corners, with four corner holes",
                           "A round steel flange 80 mm across and 8 mm thick with a 30 mm bore and six bolt holes",
                           "A PLA phone stand base 90 × 70 × 6 mm with a slot for a cable"]
    init(store:ProjectStore,initial:String? = nil) {
        self.store = store
        super.init(nibName:nil,bundle:nil)
        prompt.text = initial ?? ""
    }
    required init?(coder:NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = editPart == nil ? "Design with AI" : "Edit with AI"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem:.cancel,primaryAction:UIAction { [weak self] _ in self?.dismiss(animated:true) })
        let create = UIBarButtonItem(title:editPart == nil ? "Create" : "Add",primaryAction:UIAction { [weak self] _ in self?.createPart() })
        if #available(iOS 26.0, *) { create.style = .prominent } else { create.style = .done }
        create.isEnabled = false
        navigationItem.rightBarButtonItem = create

        let intro = UILabel()
        intro.text = editPart == nil ? "Describe a part. Apple's on-device model drafts it as named sketches and features you can edit like any other. Nothing leaves this device."
            : "Describe what to add to this part: holes, pockets, slots, bosses, on its top or a side. Positions are from the centre of its footprint. Apple's on-device model drafts them as features at the end of the tree; nothing leaves this device."
        intro.numberOfLines = 0
        intro.font = .preferredFont(forTextStyle:.subheadline)
        intro.textColor = .secondaryLabel
        prompt.font = .preferredFont(forTextStyle:.body)
        prompt.layer.cornerRadius = 12
        prompt.backgroundColor = .secondarySystemGroupedBackground
        prompt.textContainerInset = UIEdgeInsets(top:12,left:8,bottom:12,right:8)
        prompt.accessibilityLabel = "Part description"
        prompt.heightAnchor.constraint(equalToConstant:110).isActive = true

        let examples = UIStackView(arrangedSubviews:Self.examples.map { text in
            var c = UIButton.Configuration.tinted()
            c.title = text
            c.titleLineBreakMode = .byTruncatingTail
            c.cornerStyle = .capsule
            c.buttonSize = .small
            let b = UIButton(configuration:c,primaryAction:UIAction { [weak self] _ in self?.prompt.text = text })
            b.contentHorizontalAlignment = .leading
            return b
        })
        examples.axis = .vertical
        examples.spacing = 6
        examples.alignment = .fill

        generate.configuration?.title = "Generate"
        generate.configuration?.image = UIImage(systemName:"sparkles")
        generate.configuration?.imagePadding = 8
        generate.configuration?.cornerStyle = .large
        generate.addAction(UIAction { [weak self] _ in self?.run() },for:.touchUpInside)
        let row = UIStackView(arrangedSubviews:[generate,spinner,UIView()])
        row.spacing = 12
        row.alignment = .center

        status.numberOfLines = 0
        status.font = .preferredFont(forTextStyle:.footnote)
        status.textColor = .secondaryLabel
        preview.isEditable = false
        preview.font = .monospacedSystemFont(ofSize:14,weight:.regular)
        preview.backgroundColor = .secondarySystemGroupedBackground
        preview.layer.cornerRadius = 12
        preview.textContainerInset = UIEdgeInsets(top:12,left:8,bottom:12,right:8)
        preview.isHidden = true

        let stack = UIStackView(arrangedSubviews:[intro,prompt,examples,row,status,preview])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo:g.topAnchor,constant:16),
            stack.leadingAnchor.constraint(equalTo:g.leadingAnchor,constant:20),
            stack.trailingAnchor.constraint(equalTo:g.trailingAnchor,constant:-20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo:g.bottomAnchor,constant:-16),
            preview.heightAnchor.constraint(greaterThanOrEqualToConstant:120),
        ])
        if let reason = AIDesigner.unavailableReason {
            status.text = reason
            generate.isEnabled = false
        }
    }
    override func viewDidAppear(_ animated:Bool) {
        super.viewDidAppear(animated)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-MeshWorksAI"), task == nil, !prompt.text.isEmpty { run() }
        #endif
    }
    override func viewWillDisappear(_ animated:Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed { task?.cancel() }
    }

    private func run() {
        let text = prompt.text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else { status.text = "Describe the part first."; return }
        prompt.resignFirstResponder()
        generate.isEnabled = false
        spinner.startAnimating()
        status.text = "Designing on device…"
        navigationItem.rightBarButtonItem?.isEnabled = false
        result = nil
        let started = Date()
        task = Task { [weak self] in
            do {
                let existing = await MainActor.run { self?.editPart }
                let plan = try await AIDesigner.plan(for:text,existing:existing.flatMap { DesignPlan.baseStep(for:$0) })
                guard let self, !Task.isCancelled else { return }
                let seconds = Date().timeIntervalSince(started)
                guard let built = plan.features(existing:existing ?? []) else {
                    self.finish("The model's plan had no usable base. Try adding sizes, e.g. \"60 × 40 × 5 mm\".")
                    print("MeshWorks: ai check · FAILED no base",plan)
                    return
                }
                self.result = (plan,built)
                self.show(plan,built,seconds:seconds)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.finish(AIDesigner.describe(error))
                print("MeshWorks: ai check · FAILED",error)
            }
        }
    }
    private func finish(_ text:String) {
        spinner.stopAnimating()
        generate.isEnabled = AIDesigner.unavailableReason == nil
        status.text = text
    }
    private func show(_ plan:DesignPlan,_ built:DesignPlan.Result,seconds:Double) {
        // Editing: list only what's new.
        let features = built.steps.dropFirst(editPart?.count ?? 0).filter { !$0.isSketch }
        let volume = built.steps.rebuildBodies().faces.volume
        var lines = ["\(plan.name) · \(plan.material ?? "no material")",""]
        for f in features {
            if f.revolution != nil, let t = plan.turned {
                lines.append("• \(f.label ?? "Turned Body") — turned, "+t.map { String(format:"Ø%g × %g",$0.diameter,$0.length) }.joined(separator:", "))
                continue
            }
            let kind = f.cut ? "Cut" : "Boss"
            let depth = f.endCondition == .through ? "through" : String(format:"%.1f mm",abs(f.depth))
            let copies = f.count > 1 ? " × \(f.count)\(f.patternLayout.map { "×\($0.rows)" } ?? "")" : ""
            lines.append("• \(f.label ?? kind) — \(f.shape.rawValue.lowercased()) \(String(format:"%.0f",f.width))×\(String(format:"%.0f",f.height)), \(depth)\(copies)")
        }
        lines += built.notes.map { "⚠︎ \($0)" }
        preview.text = lines.joined(separator:"\n")
        preview.isHidden = false
        finish(String(format:"Drafted %d features in %.1f s · %.0f mm³. Review, then tap Create.",features.count,seconds,volume))
        navigationItem.rightBarButtonItem?.isEnabled = true
        print("MeshWorks: ai check · plan \(plan.name) \(features.count) features \(built.notes.count) notes volume \(Int(volume)) \(String(format:"%.1f",seconds))s passed")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-MeshWorksAICREATE") {
            DispatchQueue.main.asyncAfter(deadline:.now()+4) { self.createPart() }
        }
        #endif
    }
    private func createPart() {
        guard let result else { return }
        if let editing = editPart {
            guard result.built.steps.count > editing.count else { status.text = "Nothing new to add."; return }
            let done = onEdit, steps = result.built.steps
            dismiss(animated:true) { done?(steps) }
            return
        }
        do {
            let name = result.plan.name.trimmingCharacters(in:.whitespacesAndNewlines)
            let url = try store.create(.part,named:name.isEmpty ? "AI Part" : String(name.prefix(40)),units:DocumentUnits.newDocumentDefault)
            try JSONEncoder().encode(result.built.steps).write(to:url,options:.atomic)
            let done = onCreate
            dismiss(animated:true) { done?(url) }
        } catch {
            status.text = "Couldn't save the part. \(error.localizedDescription)"
        }
    }
}

extension Editor {
    /// Edit with AI: add prompt-drafted features to the open part, as one
    /// undoable change at the end of the tree.
    func editWithAI() {
        guard !part.rebuild().isEmpty else { message("Add a solid first; Edit with AI adds features to an existing part."); return }
        let controller = AIDesignController(store:ProjectStore(directory:.documentsDirectory))
        controller.editPart = part
        controller.onEdit = { [weak self] steps in
            guard let self else { return }
            let added = steps.dropFirst(self.part.count).filter { !$0.isSketch }.count
            self.commit(steps)
            self.message("Added \(added) feature\(added == 1 ? "" : "s") from the prompt. Undo removes them.")
        }
        let nav = UINavigationController(rootViewController:controller)
        nav.modalPresentationStyle = .formSheet
        present(nav,animated:true)
    }
}
