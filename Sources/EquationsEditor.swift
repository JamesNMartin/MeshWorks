import UIKit

/// Global variables and equations for a part, plus the dimensions bound to them.
final class EquationsEditor: UITableViewController {
    private weak var editor:Editor?
    private var variables:[Variable]
    init(_ editor:Editor) {
        self.editor = editor
        variables = editor.variableList
        super.init(style:.insetGrouped)
        title = "Equations"
    }
    required init?(coder:NSCoder) { fatalError() }
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem:.done,primaryAction:UIAction { [weak self] _ in self?.dismiss(animated:true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem:.add,primaryAction:UIAction { [weak self] _ in self?.edit(nil) })
        tableView.register(UITableViewCell.self,forCellReuseIdentifier:"cell")
    }
    private var values:[String:Double] { (try? variables.values()) ?? [:] }
    override func numberOfSections(in tableView:UITableView) -> Int { 2 }
    override func tableView(_ tableView:UITableView,titleForHeaderInSection section:Int) -> String? {
        section == 0 ? "Global variables" : "Bound dimensions"
    }
    override func tableView(_ tableView:UITableView,titleForFooterInSection section:Int) -> String? {
        section == 0 ? "Use variables, + − × ÷ ^, parentheses and sin, cos, tan (degrees), sqrt, abs, min, max, round, pi. A variable may use the ones above it." :
            "Bind a dimension by typing =expression in its value field, for example =thickness*2. Typing a plain number removes the binding. Bound lengths are in the document unit (\(DocumentUnits.current.length.symbol)) when you bind them; angles in degrees."
    }
    override func tableView(_ tableView:UITableView,numberOfRowsInSection section:Int) -> Int {
        section == 0 ? max(variables.count,1) : max(editor?.boundDimensions.count ?? 0,1)
    }
    override func tableView(_ tableView:UITableView,cellForRowAt indexPath:IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier:"cell",for:indexPath)
        var content = UIListContentConfiguration.valueCell()
        content.textProperties.font = .monospacedSystemFont(ofSize:15,weight:.medium)
        if indexPath.section == 0 {
            if variables.isEmpty {
                content = .cell()
                content.text = "No variables yet. Tap + to add one."
                content.textProperties.color = .secondaryLabel
            } else {
                let v = variables[indexPath.row]
                content.text = "\(v.name) = \(v.expression)"
                content.secondaryText = values[v.name].map { String(format:"%.4g",$0) } ?? "—"
            }
            cell.accessoryType = variables.isEmpty ? .none : .disclosureIndicator
        } else {
            let bound = editor?.boundDimensions ?? []
            if bound.isEmpty {
                content = .cell()
                content.text = "No bound dimensions."
                content.textProperties.color = .secondaryLabel
            } else {
                let b = bound[indexPath.row]
                content.text = "\(b.step) · \(b.key)"
                content.secondaryText = "= \(b.expression)"
            }
            cell.accessoryType = .none
        }
        cell.contentConfiguration = content
        return cell
    }
    override func tableView(_ tableView:UITableView,didSelectRowAt indexPath:IndexPath) {
        tableView.deselectRow(at:indexPath,animated:true)
        if indexPath.section == 0 && !variables.isEmpty { edit(indexPath.row) }
    }
    override func tableView(_ tableView:UITableView,trailingSwipeActionsConfigurationForRowAt indexPath:IndexPath) -> UISwipeActionsConfiguration? {
        guard indexPath.section == 0, !variables.isEmpty else { return nil }
        return UISwipeActionsConfiguration(actions:[UIContextualAction(style:.destructive,title:"Delete") { [weak self] _,_,done in
            guard let self else { done(false); return }
            var next = variables
            next.remove(at:indexPath.row)
            done(apply(next))
        }])
    }
    @discardableResult func apply(_ next:[Variable]) -> Bool {
        if let problem = editor?.setVariables(next) {
            let alert = UIAlertController(title:"Equations",message:problem,preferredStyle:.alert)
            alert.addAction(UIAlertAction(title:"OK",style:.default))
            present(alert,animated:true)
            return false
        }
        variables = next
        tableView.reloadData()
        return true
    }
    private func edit(_ row:Int?) {
        let current = row.map { variables[$0] }
        let alert = UIAlertController(title:current == nil ? "New variable" : "Edit variable",message:nil,preferredStyle:.alert)
        alert.addTextField { $0.placeholder = "name"; $0.text = current?.name; $0.autocapitalizationType = .none; $0.autocorrectionType = .no }
        alert.addTextField { $0.placeholder = "expression, e.g. 8 or width/2"; $0.text = current?.expression; $0.autocapitalizationType = .none; $0.autocorrectionType = .no; $0.keyboardType = .numbersAndPunctuation }
        alert.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        alert.addAction(UIAlertAction(title:"Save",style:.default) { [weak self,weak alert] _ in
            guard let self, let fields = alert?.textFields else { return }
            let name = fields[0].text?.trimmingCharacters(in:.whitespaces) ?? ""
            let expression = fields[1].text?.trimmingCharacters(in:.whitespaces) ?? ""
            guard Expression.isName(name) else {
                let problem = UIAlertController(title:"Equations",message:"Names start with a letter and use letters, digits or _. Function names and pi are reserved.",preferredStyle:.alert)
                problem.addAction(UIAlertAction(title:"OK",style:.default))
                present(problem,animated:true)
                return
            }
            var next = variables
            let entry = Variable(name:name,expression:expression)
            if let row { next[row] = entry } else { next.append(entry) }
            apply(next)
        })
        present(alert,animated:true)
    }
}
