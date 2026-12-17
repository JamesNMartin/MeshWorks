import UIKit

/// File → Properties → Custom: a table of name/value pairs. Tap a row to
/// edit it, swipe to delete, + to add (standard SolidWorks names offered).
final class CustomPropertiesController: UITableViewController {
    private var properties: CustomProperties
    private let documentName: String
    var onSave: ((CustomProperties) -> Void)?

    init(properties: CustomProperties, documentName: String) {
        self.properties = properties
        self.documentName = documentName
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { nil }

    static func present(from host: UIViewController, properties: CustomProperties, name: String, save: @escaping (CustomProperties) -> Void) {
        let controller = CustomPropertiesController(properties: properties, documentName: name)
        controller.onSave = save
        let nav = UINavigationController(rootViewController: controller)
        nav.overrideUserInterfaceStyle = .light
        nav.modalPresentationStyle = .formSheet
        host.present(nav, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Custom Properties"
        navigationItem.prompt = documentName
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        updateBars()
    }
    private func updateBars() {
        let ok = UIBarButtonItem(title: "OK", primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            onSave?(properties)
            dismiss(animated: true)
        })
        ok.style = .done
        let unused = CustomProperties.standardNames.filter { properties[$0] == nil }
        let add = UIBarButtonItem(systemItem: .add, menu: UIMenu(children:
            unused.map { name in UIAction(title: name) { [weak self] _ in self?.edit(name: name, value: "") } } +
            [UIAction(title: "Other name…", image: UIImage(systemName: "plus")) { [weak self] _ in self?.edit(name: nil, value: "") }]))
        navigationItem.rightBarButtonItems = [ok, add]
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { max(1, properties.entries.count) }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "PartNo, Description and Revision appear in drawing title blocks. Tap + for the standard SolidWorks names."
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        if properties.entries.isEmpty {
            cell.textLabel?.text = "No properties yet"
            cell.textLabel?.textColor = .secondaryLabel
            cell.selectionStyle = .none
        } else {
            let e = properties.entries[indexPath.row]
            cell.textLabel?.text = e.name
            cell.detailTextLabel?.text = e.value
        }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard properties.entries.indices.contains(indexPath.row) else { return }
        let e = properties.entries[indexPath.row]
        edit(name: e.name, value: e.value)
    }
    override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool { !properties.entries.isEmpty }
    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete, properties.entries.indices.contains(indexPath.row) else { return }
        properties.entries.remove(at: indexPath.row)
        reload()
    }
    private func reload() {
        tableView.reloadData()
        updateBars()
    }
    /// Edit or add one property (name nil = ask for it).
    private func edit(name: String?, value: String) {
        let a = UIAlertController(title: name ?? "New property", message: nil, preferredStyle: .alert)
        if name == nil { a.addTextField { $0.placeholder = "Name" } }
        a.addTextField { $0.placeholder = "Value"; $0.text = value }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        a.addAction(UIAlertAction(title: "Set", style: .default) { [weak self, weak a] _ in
            guard let self, let fields = a?.textFields else { return }
            let n = name ?? fields[0].text ?? ""
            var next = properties
            next.set(n, fields.last?.text)
            guard next.valid, !n.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            properties = next
            reload()
        })
        present(a, animated: true)
    }
}
