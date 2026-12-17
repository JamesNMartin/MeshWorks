import UIKit

/// Display/Delete Relations, as in SolidWorks: every sketch relation in a
/// list. Tap one to highlight its edge; swipe or Delete All to remove.
final class RelationsSheet: UITableViewController {
    private var sketch: Sketch
    private var items: [Sketch.RelationItem] { sketch.relationList }
    var onChange: ((Sketch) -> Void)?
    var onSelect: ((Int) -> Void)?

    init(sketch: Sketch) {
        self.sketch = sketch
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Display/Delete Relations"
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        updateDeleteAll()
    }
    private func updateDeleteAll() {
        let all = UIBarButtonItem(title: "Delete All", primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            sketch = sketch.removingAllRelations()
            onChange?(sketch)
            tableView.reloadData()
            updateDeleteAll()
        })
        all.tintColor = .systemRed
        all.isEnabled = !items.isEmpty
        navigationItem.rightBarButtonItem = all
    }
    static func icon(_ kind: Sketch.RelationKind) -> String {
        switch kind {
        case .horizontal: "arrow.left.and.right"
        case .vertical: "arrow.up.and.down"
        case .length: "ruler"
        case .radius: "circle.dashed"
        case .fixed: "pin.fill"
        case .angle: "angle"
        case .equal: "equal"
        case .parallel: "pause"
        case .perpendicular: "perpendicular"
        case .tangent: "point.topleft.down.to.point.bottomright.curvepath"
        }
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        items.isEmpty ? "This sketch has no relations. Geometry moves freely." : "Tap a relation to highlight its edge. Swipe to delete it; the geometry stays where it is."
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        let item = items[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = item.kind.rawValue
        content.secondaryText = item.text
        content.image = UIImage(systemName: Self.icon(item.kind)) ?? UIImage(systemName: "link")
        content.imageProperties.tintColor = .systemGreen
        cell.contentConfiguration = content
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        onSelect?(items[indexPath.row].edge)
    }
    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete else { return }
        sketch = sketch.removing(items[indexPath.row])
        onChange?(sketch)
        tableView.deleteRows(at: [indexPath], with: .automatic)
        updateDeleteAll()
    }
}
