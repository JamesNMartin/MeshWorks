import UIKit

/// "New Document" in the style of SolidWorks: pick Part or Assembly
/// (Drawing comes from a part), name it, and choose its units.
final class NewDocumentController: UIViewController {
    private var kind = ProjectStore.Kind.part
    private var units = DocumentUnits.newDocumentDefault
    private let store: ProjectStore
    private let name = UITextField()
    private var tiles = [UIButton]()
    private let systems = UISegmentedControl(items: ["MMGS", "CGS", "MKS", "IPS"])
    private let unitsSummary = UILabel()
    var onCreate: ((URL, ProjectStore.Kind) -> Void)?

    init(store: ProjectStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        title = "New Document"
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Create", primaryAction: UIAction { [weak self] _ in self?.create() })
        navigationItem.rightBarButtonItem?.style = .done

        let row = UIStackView()
        row.spacing = 12
        row.distribution = .fillEqually
        let choices: [(ProjectStore.Kind?, String, String, String)] = [
            (.part, "Part", "cube", "A 3D representation of a single design component"),
            (.assembly, "Assembly", "cube.transparent", "A 3D arrangement of parts and other assemblies"),
            (nil, "Drawing", "doc.richtext", "A 2D drawing, made from a part with Export → Drawing")
        ]
        for (k, title, icon, detail) in choices {
            var config = UIButton.Configuration.plain()
            config.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .regular))
            config.imagePlacement = .top
            config.imagePadding = 10
            config.title = title
            config.subtitle = detail
            config.titleAlignment = .center
            config.titleTextAttributesTransformer = .init { var o = $0; o.font = .systemFont(ofSize: 17, weight: .semibold); return o }
            config.subtitleTextAttributesTransformer = .init { var o = $0; o.font = .systemFont(ofSize: 12); o.foregroundColor = .secondaryLabel; return o }
            config.contentInsets = .init(top: 16, leading: 10, bottom: 16, trailing: 10)
            config.background.backgroundColor = .white
            config.background.cornerRadius = 14
            let b = UIButton(configuration: config)
            b.isEnabled = k != nil
            b.accessibilityLabel = title
            if let k { b.addAction(UIAction { [weak self] _ in self?.select(k) }, for: .touchUpInside) }
            tiles.append(b)
            row.addArrangedSubview(b)
        }

        name.borderStyle = .roundedRect
        name.font = .systemFont(ofSize: 17)
        name.clearButtonMode = .whileEditing
        name.accessibilityLabel = "Document name"
        name.heightAnchor.constraint(equalToConstant: 44).isActive = true

        systems.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            units.apply([.mmgs, .cgs, .mks, .ips][systems.selectedSegmentIndex])
            updateUnits()
        }, for: .valueChanged)
        unitsSummary.font = .preferredFont(forTextStyle: .footnote)
        unitsSummary.textColor = .secondaryLabel
        unitsSummary.numberOfLines = 0
        var more = UIButton.Configuration.plain()
        more.title = "Document Properties…"
        more.image = UIImage(systemName: "gearshape")
        more.imagePadding = 6
        let advanced = UIButton(configuration: more)
        advanced.contentHorizontalAlignment = .leading
        advanced.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            DocumentPropertiesController.present(from: self, units: units, name: name.text ?? "New document") { [weak self] next, makeDefault in
                self?.units = next
                if makeDefault { DocumentUnits.newDocumentDefault = next }
                self?.updateUnits()
            }
        }, for: .touchUpInside)

        func caption(_ text: String) -> UILabel {
            let l = UILabel()
            l.text = text.uppercased()
            l.font = .systemFont(ofSize: 12, weight: .semibold)
            l.textColor = .secondaryLabel
            return l
        }
        let stack = UIStackView(arrangedSubviews: [caption("Type"), row, caption("Name"), name, caption("Units"), systems, unitsSummary, advanced])
        stack.axis = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(20, after: row)
        stack.setCustomSpacing(20, after: name)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.keyboardDismissMode = .interactive
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 150)
        ])
        select(.part)
        updateUnits()
    }

    private func select(_ next: ProjectStore.Kind) {
        kind = next
        for (i, tile) in tiles.enumerated() {
            let on = (i == 0 && next == .part) || (i == 1 && next == .assembly)
            tile.configuration?.background.strokeColor = on ? view.tintColor : .clear
            tile.configuration?.background.strokeWidth = on ? 2.5 : 0
            tile.accessibilityTraits = on ? [.button, .selected] : .button
        }
        name.text = store.availableName(next.title, kind: next) ?? next.title
    }
    private func updateUnits() {
        let index = [DocumentUnits.System.mmgs, .cgs, .mks, .ips].firstIndex(of: units.system)
        systems.selectedSegmentIndex = index ?? UISegmentedControl.noSegment
        unitsSummary.text = "\(units.system.rawValue) (\(units.system.detail)) · length \(units.length.rawValue), \(units.lengthDecimals) decimals · mass \(units.mass.rawValue)" + (units.dualLength.map { " · dual \($0.rawValue)" } ?? "")
    }
    private func create() {
        do {
            let url = try store.create(kind, named: name.text ?? "", units: units)
            let kind = kind
            dismiss(animated: true) { [weak self] in self?.onCreate?(url, kind) }
        } catch {
            let a = UIAlertController(title: "New Document", message: "Choose a valid name. \(error.localizedDescription)", preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "OK", style: .default))
            present(a, animated: true)
        }
    }
}
