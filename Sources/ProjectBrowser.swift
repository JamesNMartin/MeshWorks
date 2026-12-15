import UIKit
import UniformTypeIdentifiers

final class ProjectBrowser: UIViewController, UITableViewDataSource, UITableViewDelegate, UIDocumentPickerDelegate {
    private let store = ProjectStore(directory:.documentsDirectory)
    private let table = UITableView(frame:.zero,style:.insetGrouped)
    private var projects = [ProjectStore.Entry]()
    private var pendingError:String?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red:0.93,green:0.95,blue:0.98,alpha:1)
        overrideUserInterfaceStyle = .light
        if !UserDefaults.standard.bool(forKey:"MeshWorksProjectsReset") {
            do {
                try store.removeOldProjects()
                UserDefaults.standard.removeObject(forKey:"lastFile")
                UserDefaults.standard.set(true,forKey:"MeshWorksProjectsReset")
            } catch { pendingError = "Some older MeshWorks files could not be cleared. \(error.localizedDescription)" }
        }

        let title = UILabel()
        title.text = "Projects"
        title.font = .systemFont(ofSize:34,weight:.bold)
        title.textColor = .label
        let subtitle = UILabel()
        subtitle.text = "Create a part, then sketch on a plane or a model face."
        subtitle.font = .preferredFont(forTextStyle:.subheadline)
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 0

        var primary = UIButton.Configuration.filled()
        primary.title = "New Part"
        primary.image = UIImage(systemName:"plus.square.fill")
        primary.imagePadding = 12
        primary.cornerStyle = .large
        let newPart = UIButton(configuration:primary)
        newPart.accessibilityLabel = "Create a new part project"
        newPart.addAction(UIAction { [weak self] _ in self?.create(.part) },for:.touchUpInside)

        var secondary = UIButton.Configuration.tinted()
        secondary.title = "New Assembly"
        secondary.image = UIImage(systemName:"cube.transparent")
        secondary.imagePadding = 12
        secondary.cornerStyle = .large
        let newAssembly = UIButton(configuration:secondary)
        newAssembly.addAction(UIAction { [weak self] _ in self?.create(.assembly) },for:.touchUpInside)

        let importButton = UIButton(type:.system)
        importButton.setTitle("Import from Files",for:.normal)
        importButton.setImage(UIImage(systemName:"square.and.arrow.down"),for:.normal)
        importButton.addAction(UIAction { [weak self] _ in self?.importFromFiles() },for:.touchUpInside)

        let section = UILabel()
        section.text = "RECENT PROJECTS"
        section.font = .systemFont(ofSize:12,weight:.semibold)
        section.textColor = .secondaryLabel
        let top = UIStackView(arrangedSubviews:[title,subtitle,newPart,newAssembly,importButton,section])
        top.axis = .vertical
        top.spacing = 12
        top.setCustomSpacing(22,after:subtitle)
        top.setCustomSpacing(22,after:importButton)
        newPart.heightAnchor.constraint(equalToConstant:58).isActive = true
        newAssembly.heightAnchor.constraint(equalToConstant:52).isActive = true
        importButton.heightAnchor.constraint(equalToConstant:38).isActive = true

        table.backgroundColor = .clear
        table.separatorStyle = .singleLine
        table.rowHeight = 70
        table.dataSource = self
        table.delegate = self
        let stack = UIStackView(arrangedSubviews:[top,table])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo:view.safeAreaLayoutGuide.topAnchor,constant:24),
            stack.bottomAnchor.constraint(equalTo:view.safeAreaLayoutGuide.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo:view.safeAreaLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant:660),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo:view.safeAreaLayoutGuide.leadingAnchor,constant:16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo:view.safeAreaLayoutGuide.trailingAnchor,constant:-16),
            stack.widthAnchor.constraint(equalTo:view.safeAreaLayoutGuide.widthAnchor,constant:-32).withPriority(.defaultHigh)
        ])
        reload()
    }

    override func viewWillAppear(_ animated:Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true,animated:animated)
        reload()
    }
    override func viewDidAppear(_ animated:Bool) {
        super.viewDidAppear(animated)
        if let pendingError { self.pendingError = nil; alert(pendingError) }
    }
    private func reload() {
        do { projects = try store.entries() }
        catch { projects = []; pendingError = error.localizedDescription }
        table.reloadData()
        let empty = UILabel()
        empty.text = "No projects yet\nTap New Part to start sketching."
        empty.textAlignment = .center
        empty.numberOfLines = 0
        empty.textColor = .secondaryLabel
        empty.font = .preferredFont(forTextStyle:.body)
        table.backgroundView = projects.isEmpty ? empty : nil
    }
    private func alert(_ text:String) {
        let a = UIAlertController(title:"Projects",message:text,preferredStyle:.alert)
        a.addAction(UIAlertAction(title:"OK",style:.default))
        present(a,animated:true)
    }
    private func create(_ kind:ProjectStore.Kind) {
        let a = UIAlertController(title:"New \(kind.title)",message:"Name this project before opening the workspace.",preferredStyle:.alert)
        a.addTextField { [self] in $0.text = store.availableName(kind.title,kind:kind) ?? kind.title }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Create",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            do {
                let url = try store.create(kind,named:a?.textFields?.first?.text ?? "")
                reload()
                open(url,kind:kind)
            } catch { alert("Choose a valid name. \(error.localizedDescription)") }
        })
        present(a,animated:true)
    }
    private func open(_ url:URL,kind:ProjectStore.Kind) {
        if kind == .part {
            navigationController?.pushViewController(Editor(file:url),animated:true)
        } else {
            do {
                let model = try JSONDecoder().decode(Assembly.self,from:Data(contentsOf:url))
                guard model.valid else { throw CocoaError(.fileReadCorruptFile) }
                let nav = UINavigationController(rootViewController:AssemblyEditor(model,url:url))
                nav.modalPresentationStyle = .fullScreen
                present(nav,animated:true)
            } catch { alert(error.localizedDescription) }
        }
    }
    private func importFromFiles() {
        let types = ["meshworks","mwassembly"].compactMap { UTType(filenameExtension:$0) }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes:types.isEmpty ? [.data] : types,asCopy:true)
        picker.delegate = self
        present(picker,animated:true)
    }
    func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        guard let source = urls.first else { return }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        do {
            let target = try store.importDocument(source)
            reload()
            if let kind = ProjectStore.Kind(rawValue:target.pathExtension) { open(target,kind:kind) }
        } catch { alert(error.localizedDescription) }
    }

    func tableView(_ tableView:UITableView,numberOfRowsInSection section:Int) -> Int { projects.count }
    func tableView(_ tableView:UITableView,cellForRowAt indexPath:IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier:"Project") ?? UITableViewCell(style:.subtitle,reuseIdentifier:"Project")
        let project = projects[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = project.name
        content.secondaryText = "\(project.kind.title) · \(project.modified.formatted(date:.abbreviated,time:.shortened))"
        content.image = UIImage(systemName:project.kind == .part ? "cube" : "cube.transparent")
        content.imageProperties.tintColor = .systemBlue
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        cell.backgroundColor = .white
        return cell
    }
    func tableView(_ tableView:UITableView,didSelectRowAt indexPath:IndexPath) {
        tableView.deselectRow(at:indexPath,animated:true)
        let project = projects[indexPath.row]
        open(project.url,kind:project.kind)
    }
    func tableView(_ tableView:UITableView,trailingSwipeActionsConfigurationForRowAt indexPath:IndexPath) -> UISwipeActionsConfiguration? {
        let project = projects[indexPath.row]
        let delete = UIContextualAction(style:.destructive,title:"Delete") { [weak self] _,_,finish in
            guard let self else { finish(false); return }
            let a = UIAlertController(title:"Delete \(project.name)?",message:"This removes the project from this device.",preferredStyle:.alert)
            a.addAction(UIAlertAction(title:"Cancel",style:.cancel) { _ in finish(false) })
            a.addAction(UIAlertAction(title:"Delete",style:.destructive) { _ in
                do { try FileManager.default.removeItem(at:project.url); self.reload(); finish(true) }
                catch { self.alert(error.localizedDescription); finish(false) }
            })
            self.present(a,animated:true)
        }
        return UISwipeActionsConfiguration(actions:[delete])
    }
}

private extension NSLayoutConstraint {
    func withPriority(_ priority:UILayoutPriority) -> NSLayoutConstraint { self.priority = priority; return self }
}
