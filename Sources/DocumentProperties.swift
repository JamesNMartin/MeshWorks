import UIKit

/// Document Properties → Units, laid out like the SolidWorks dialog:
/// unit system, basic units, mass/section properties and decimal rounding.
final class DocumentPropertiesController: UITableViewController {
    private var units: DocumentUnits
    private let documentName: String
    private var makeDefault = false
    var onSave: ((DocumentUnits, Bool) -> Void)?

    init(units: DocumentUnits, documentName: String) {
        self.units = units
        self.documentName = documentName
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { nil }

    static func present(from host: UIViewController, units: DocumentUnits, name: String, save: @escaping (DocumentUnits, Bool) -> Void) {
        let controller = DocumentPropertiesController(units: units, documentName: name)
        controller.onSave = save
        let nav = UINavigationController(rootViewController: controller)
        nav.overrideUserInterfaceStyle = .light
        nav.modalPresentationStyle = .formSheet
        host.present(nav, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Document Properties – Units"
        navigationItem.prompt = documentName
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "OK", primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            onSave?(units, makeDefault)
            dismiss(animated: true)
        })
        navigationItem.rightBarButtonItem?.style = .done
    }

    private enum Section: Int, CaseIterable { case system, basic, mass, rounding, preview, template }
    override func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        ["Unit system", "Basic units", "Mass/Section properties", "Decimal rounding", "Preview", nil][section]
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .basic: "Geometry is stored in millimetres. Units change how dimensions are shown and typed. Type a symbol such as \"10 mm\" or \"2 in\" to enter another unit."
        case .template: "New parts and assemblies start with these units."
        default: nil
        }
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .system: DocumentUnits.System.allCases.count
        case .basic: 6
        case .mass: 4
        case .rounding: DocumentUnits.Rounding.allCases.count
        case .preview: 1
        case .template: 1
        }
    }

    private func decimalsTitle(_ n: Int) -> String { n == 0 ? "None" : "." + String("123456789".prefix(n)) }
    private func menuButton(_ title: String, _ actions: [UIAction]) -> UIButton {
        var config = UIButton.Configuration.gray()
        config.title = title
        config.image = UIImage(systemName: "chevron.up.chevron.down")
        config.imagePlacement = .trailing
        config.imagePadding = 4
        config.baseForegroundColor = .label
        let b = UIButton(configuration: config)
        b.menu = UIMenu(children: actions)
        b.showsMenuAsPrimaryAction = true
        b.sizeToFit()
        return b
    }
    private func change(_ body: (inout DocumentUnits) -> Void, settle: Bool = false) {
        body(&units)
        if settle { units.settle() }
        tableView.reloadData()
    }
    private func decimalsMenu(_ current: Int, _ set: @escaping (inout DocumentUnits, Int) -> Void) -> UIButton {
        menuButton(decimalsTitle(current), DocumentUnits.decimalRange.map { n in
            UIAction(title: decimalsTitle(n), state: n == current ? .on : .off) { [weak self] _ in self?.change { set(&$0, n) } }
        })
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        cell.selectionStyle = .none
        let u = units
        switch Section(rawValue: indexPath.section)! {
        case .system:
            let s = DocumentUnits.System.allCases[indexPath.row]
            content.text = s.rawValue
            content.secondaryText = s.detail
            content.secondaryTextProperties.color = .secondaryLabel
            cell.accessoryType = u.system == s ? .checkmark : .none
            cell.selectionStyle = .default
        case .basic:
            switch indexPath.row {
            case 0:
                content.text = "Length"
                cell.accessoryView = menuButton(u.length.rawValue, DocumentUnits.Length.allCases.map { l in
                    UIAction(title: l.rawValue, state: l == u.length ? .on : .off) { [weak self] _ in self?.change({ $0.length = l }, settle: true) }
                })
            case 1:
                content.text = "Length decimals"
                cell.accessoryView = decimalsMenu(u.lengthDecimals) { $0.lengthDecimals = $1 }
            case 2:
                content.text = "Dual dimension length"
                var actions = [UIAction(title: "None", state: u.dualLength == nil ? .on : .off) { [weak self] _ in self?.change { $0.dualLength = nil } }]
                actions += DocumentUnits.Length.allCases.map { l in
                    UIAction(title: l.rawValue, state: l == u.dualLength ? .on : .off) { [weak self] _ in self?.change { $0.dualLength = l } }
                }
                cell.accessoryView = menuButton(u.dualLength?.rawValue ?? "None", actions)
            case 3:
                content.text = "Dual decimals"
                cell.accessoryView = decimalsMenu(u.dualDecimals) { $0.dualDecimals = $1 }
            case 4:
                content.text = "Angle"
                cell.accessoryView = menuButton(u.angle.rawValue, DocumentUnits.Angle.allCases.map { a in
                    UIAction(title: a.rawValue, state: a == u.angle ? .on : .off) { [weak self] _ in self?.change { $0.angle = a } }
                })
            default:
                content.text = "Angle decimals"
                cell.accessoryView = decimalsMenu(u.angleDecimals) { $0.angleDecimals = $1 }
            }
        case .mass:
            switch indexPath.row {
            case 0:
                content.text = "Length"
                content.secondaryText = u.length.rawValue
            case 1:
                content.text = "Mass"
                cell.accessoryView = menuButton(u.mass.rawValue, DocumentUnits.Mass.allCases.map { m in
                    UIAction(title: m.rawValue, state: m == u.mass ? .on : .off) { [weak self] _ in self?.change({ $0.mass = m }, settle: true) }
                })
            case 2:
                content.text = "Mass decimals"
                cell.accessoryView = decimalsMenu(u.massDecimals) { $0.massDecimals = $1 }
            default:
                content.text = "Per unit volume"
                content.secondaryText = u.length.rawValue + "^3"
            }
        case .rounding:
            let r = DocumentUnits.Rounding.allCases[indexPath.row]
            content.text = r.rawValue
            cell.accessoryType = u.rounding == r ? .checkmark : .none
            cell.selectionStyle = .default
        case .preview:
            content.text = "25.4 mm"
            content.secondaryText = u.length(25.4) + (u.dual(25.4).map { "  [" + $0 + "]" } ?? "") + "   ·   " + u.angle(45)
        case .template:
            content.text = "Use as default for new documents"
            let toggle = UISwitch()
            toggle.isOn = makeDefault
            toggle.addAction(UIAction { [weak self, weak toggle] _ in self?.makeDefault = toggle?.isOn ?? false }, for: .valueChanged)
            cell.accessoryView = toggle
        }
        cell.contentConfiguration = content
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section)! {
        case .system: change { $0.apply(DocumentUnits.System.allCases[indexPath.row]) }
        case .rounding: change { $0.rounding = DocumentUnits.Rounding.allCases[indexPath.row] }
        default: break
        }
    }
}
