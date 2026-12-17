import UIKit
import UniformTypeIdentifiers

final class ProjectBrowser: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate, UIDocumentPickerDelegate, UISearchBarDelegate {
    private let store = ProjectStore(directory:.documentsDirectory)
    private let grid = UICollectionView(frame:.zero,collectionViewLayout:ProjectBrowser.layout())
    private let filter = UISegmentedControl(items:["All","Parts","Assemblies"])
    private let search = UISearchBar()
    private var allProjects = [ProjectStore.Entry]()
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
        title.text = "MeshWorks"
        title.font = .systemFont(ofSize:34,weight:.bold)
        let subtitle = UILabel()
        subtitle.text = "Parts and assemblies on this device"
        subtitle.font = .preferredFont(forTextStyle:.subheadline)
        subtitle.textColor = .secondaryLabel
        let titles = UIStackView(arrangedSubviews:[title,subtitle])
        titles.axis = .vertical
        titles.spacing = 2

        func toolbarButton(_ name:String,_ icon:String,filled:Bool,_ handler:@escaping(ProjectBrowser)->Void) -> UIButton {
            var config = filled ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
            config.title = name
            config.image = UIImage(systemName:icon)
            config.imagePadding = 8
            config.cornerStyle = .large
            // One line always: a title never breaks across letters.
            config.titleLineBreakMode = .byClipping
            let b = UIButton(configuration:config)
            b.addAction(UIAction { [weak self] _ in if let self { handler(self) } },for:.touchUpInside)
            b.heightAnchor.constraint(equalToConstant:46).isActive = true
            // Buttons never get squashed; the title and subtitle give way.
            b.setContentCompressionResistancePriority(.required,for:.horizontal)
            b.setContentHuggingPriority(.required,for:.horizontal)
            self.toolbarButtons.append((b,name))
            return b
        }
        let newButton = toolbarButton("New","plus",filled:true) { $0.showNewDocument() }
        newButton.accessibilityLabel = "New document"
        let openButton = toolbarButton("Open","folder",filled:false) { $0.importFromFiles() }
        openButton.accessibilityLabel = "Open from Files"
        let settings = UIButton(type:.system)
        settings.setImage(UIImage(systemName:"gearshape",withConfiguration:UIImage.SymbolConfiguration(pointSize:20)),for:.normal)
        settings.accessibilityLabel = "Settings and sample designs"
        settings.widthAnchor.constraint(equalToConstant:44).isActive = true
        settings.showsMenuAsPrimaryAction = true
        settings.menu = UIMenu(children:[
            UIAction(title:"Default units for new documents…",image:UIImage(systemName:"ruler")) { [weak self] _ in
                guard let self else { return }
                DocumentPropertiesController.present(from:self,units:DocumentUnits.newDocumentDefault,name:"Defaults for new documents") { units,_ in
                    DocumentUnits.newDocumentDefault = units
                }
            },
            UIAction(title:"Add sample designs",image:UIImage(systemName:"square.stack.3d.up")) { [weak self] _ in self?.addSamples() }
        ])
        let aiButton = toolbarButton("AI","sparkles",filled:false) { $0.showAIDesign() }
        aiButton.accessibilityLabel = "Design with AI"
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.7
        for label in [title,subtitle] { label.setContentCompressionResistancePriority(.defaultLow,for:.horizontal) }
        settings.setContentCompressionResistancePriority(.required,for:.horizontal)
        self.titleLabel = title
        self.subtitleLabel = subtitle
        let header = UIStackView(arrangedSubviews:[titles,UIView(),settings,aiButton,openButton,newButton])
        header.spacing = 10
        header.alignment = .center

        filter.selectedSegmentIndex = 0
        filter.addAction(UIAction { [weak self] _ in self?.applyFilter() },for:.valueChanged)
        search.placeholder = "Search documents"
        search.searchBarStyle = .minimal
        search.delegate = self
        let tools = UIStackView(arrangedSubviews:[filter,search])
        tools.spacing = 12
        tools.alignment = .center
        filter.setContentHuggingPriority(.required,for:.horizontal)

        let section = UILabel()
        section.text = "RECENT DOCUMENTS"
        section.font = .systemFont(ofSize:12,weight:.semibold)
        section.textColor = .secondaryLabel

        grid.backgroundColor = .clear
        grid.dataSource = self
        grid.delegate = self
        grid.register(DocumentCell.self,forCellWithReuseIdentifier:"Document")
        grid.alwaysBounceVertical = true
        let stack = UIStackView(arrangedSubviews:[header,tools,section,grid])
        stack.axis = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(18,after:header)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo:view.safeAreaLayoutGuide.topAnchor,constant:20),
            stack.bottomAnchor.constraint(equalTo:view.safeAreaLayoutGuide.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo:view.safeAreaLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant:1100),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo:view.safeAreaLayoutGuide.leadingAnchor,constant:16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo:view.safeAreaLayoutGuide.trailingAnchor,constant:-16),
            stack.widthAnchor.constraint(equalTo:view.safeAreaLayoutGuide.widthAnchor,constant:-32).withPriority(.defaultHigh)
        ])
        // First launch: three sample parts that show how the app works.
        if !UserDefaults.standard.bool(forKey:"MeshWorksSamplesInstalled") {
            UserDefaults.standard.set(true,forKey:"MeshWorksSamplesInstalled")
            do { try SampleDesigns.install(in:store) }
            catch { pendingError = "Couldn't add the sample designs. \(error.localizedDescription)" }
        }
        reload()
    }
    private var toolbarButtons = [(UIButton,String)]()
    private weak var titleLabel: UILabel?, subtitleLabel: UILabel?
    private var narrowHeader: Int?
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Labels only when the whole row fits (title ~210 pt + four labelled
        // buttons); otherwise icon-only buttons, and on the narrowest widths
        // (folded iPhone Duo portrait) the subtitle goes too.
        let width = view.safeAreaLayoutGuide.layoutFrame.width-32
        // Measure the labelled row instead of guessing a width: the title at
        // its smallest scale, the gear, and every button with its label.
        var labelled:CGFloat = 44+10*5
        for (b,title) in toolbarButtons {
            guard var c = b.configuration else { continue }
            c.title = title; c.imagePadding = 8; c.contentInsets = .init(top:8,leading:16,bottom:8,trailing:16)
            labelled += UIButton(configuration:c).intrinsicContentSize.width
        }
        if let t = titleLabel { labelled += (t.text as NSString? ?? "").size(withAttributes:[.font:UIFont.systemFont(ofSize:34,weight:.bold)]).width*0.75 }
        let level = width >= labelled ? 0 : width >= 420 ? 1 : 2
        guard level != narrowHeader else { return }
        narrowHeader = level
        for (b,title) in toolbarButtons {
            b.configuration?.title = level == 0 ? title : nil
            b.configuration?.imagePadding = level == 0 ? 8 : 0
            b.configuration?.contentInsets = level == 0 ? .init(top:8,leading:16,bottom:8,trailing:16) : .init(top:8,leading:11,bottom:8,trailing:11)
            b.invalidateIntrinsicContentSize()
        }
        // This runs inside a layout pass: lay out again so the row takes the
        // buttons' new widths instead of keeping the old (icon-only) ones.
        DispatchQueue.main.async { [weak self] in
            self?.view.setNeedsLayout()
            self?.view.layoutIfNeeded()
        }
        titleLabel?.font = .systemFont(ofSize:level == 2 ? 28 : 34,weight:.bold)
        subtitleLabel?.isHidden = level == 2
    }
    private func addSamples() {
        do {
            try SampleDesigns.install(in:store)
            reload()
        } catch { alert("Couldn't add the sample designs. \(error.localizedDescription)") }
    }

    override func viewWillAppear(_ animated:Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true,animated:animated)
        reload()
    }
    override func viewDidAppear(_ animated:Bool) {
        super.viewDidAppear(animated)
        if let pendingError { self.pendingError = nil; alert(pendingError) }
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        // -MeshWorksSAMPLE0/1/2 opens that sample design.
        if let arg = args.first(where:{ $0.hasPrefix("-MeshWorksSAMPLE") }), let k = Int(arg.dropFirst(16)),
           SampleDesigns.all.indices.contains(k), navigationController?.topViewController === self {
            let name = SampleDesigns.all[k].name
            print("MeshWorks: browser samples",allProjects.filter { $0.name.hasPrefix("Sample – ") }.map(\.name))
            if let entry = allProjects.first(where:{ $0.name == name }) {
                DispatchQueue.main.asyncAfter(deadline:.now()+1.5) { self.open(entry.url,kind:entry.kind) }
            } else { print("MeshWorks: sample FAILED missing",name) }
        }
        // -MeshWorksAI [-MeshWorksAI1/2] runs an example prompt; -MeshWorksAICREATE also creates the part.
        if args.contains("-MeshWorksAI") && presentedViewController == nil && navigationController?.topViewController === self && !Self.aiCheckStarted {
            Self.aiCheckStarted = true
            let k = args.compactMap { $0.hasPrefix("-MeshWorksAI") ? Int($0.dropFirst(12)) : nil }.first ?? 0
            print("MeshWorks: ai check · availability",AIDesigner.unavailableReason ?? "available")
            DispatchQueue.main.asyncAfter(deadline:.now()+1) { self.showAIDesign(prompt:AIDesignController.examples[min(k,2)]) }
        }
        if args.contains("-MeshWorksNEW") && presentedViewController == nil {
            DispatchQueue.main.asyncAfter(deadline:.now()+1) { self.showNewDocument() }
        }
        if args.contains("-MeshWorksUNITS") && presentedViewController == nil {
            DispatchQueue.main.asyncAfter(deadline:.now()+1) {
                var u = DocumentUnits.newDocumentDefault
                u.apply(.ips)
                DocumentPropertiesController.present(from:self,units:u,name:"Preview") { _,_ in }
            }
        }
        if args.contains("-MeshWorksSEED") && allProjects.isEmpty {
            for (name,kind,system) in [("Bracket",ProjectStore.Kind.part,DocumentUnits.System.mmgs),("Shaft",.part,.ips),("Gearbox",.assembly,.cgs)] {
                var u = DocumentUnits(); u.apply(system)
                _ = try? store.create(kind,named:name,units:u)
            }
            reload()
        }
        print("MeshWorks: browser ·",allProjects.count,"documents")
        #endif
    }
    private static func layout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { _,env in
            let width = env.container.effectiveContentSize.width
            let columns = max(1,Int(width/250))
            let item = NSCollectionLayoutItem(layoutSize:.init(widthDimension:.fractionalWidth(1/CGFloat(columns)),heightDimension:.fractionalHeight(1)))
            item.contentInsets = .init(top:6,leading:6,bottom:6,trailing:6)
            let group = NSCollectionLayoutGroup.horizontal(layoutSize:.init(widthDimension:.fractionalWidth(1),heightDimension:.absolute(columns == 1 ? 92 : 196)),repeatingSubitem:item,count:columns)
            return NSCollectionLayoutSection(group:group)
        }
    }
    private func reload() {
        do { allProjects = try store.entries() }
        catch { allProjects = []; pendingError = error.localizedDescription }
        applyFilter()
    }
    private func applyFilter() {
        let query = (search.text ?? "").trimmingCharacters(in:.whitespaces).lowercased()
        projects = allProjects.filter { entry in
            (filter.selectedSegmentIndex == 0 || (filter.selectedSegmentIndex == 1) == (entry.kind == .part)) &&
            (query.isEmpty || entry.name.lowercased().contains(query))
        }
        grid.reloadData()
        let empty = UILabel()
        empty.text = allProjects.isEmpty ? "No documents yet\nTap New to create a part or assembly." : "No matching documents"
        empty.textAlignment = .center
        empty.numberOfLines = 0
        empty.textColor = .secondaryLabel
        empty.font = .preferredFont(forTextStyle:.body)
        grid.backgroundView = projects.isEmpty ? empty : nil
    }
    func searchBar(_ searchBar:UISearchBar,textDidChange searchText:String) { applyFilter() }
    func searchBarSearchButtonClicked(_ searchBar:UISearchBar) { searchBar.resignFirstResponder() }
    #if DEBUG
    static var aiCheckStarted = false
    #endif
    private func showAIDesign(prompt:String? = nil) {
        let controller = AIDesignController(store:store,initial:prompt)
        controller.onCreate = { [weak self] url in
            self?.reload()
            self?.open(url,kind:.part)
        }
        let nav = UINavigationController(rootViewController:controller)
        nav.overrideUserInterfaceStyle = .light
        nav.modalPresentationStyle = .formSheet
        present(nav,animated:true)
    }
    private func showNewDocument() {
        let controller = NewDocumentController(store:store)
        controller.onCreate = { [weak self] url,kind in
            self?.reload()
            self?.open(url,kind:kind)
        }
        let nav = UINavigationController(rootViewController:controller)
        nav.overrideUserInterfaceStyle = .light
        nav.modalPresentationStyle = .formSheet
        present(nav,animated:true)
    }
    private func rename(_ project:ProjectStore.Entry) {
        let a = UIAlertController(title:"Rename",message:nil,preferredStyle:.alert)
        a.addTextField { $0.text = project.name }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Rename",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            do { _ = try store.rename(project,to:a?.textFields?.first?.text ?? ""); reload() }
            catch { alert("Choose a valid name. \(error.localizedDescription)") }
        })
        present(a,animated:true)
    }
    private func confirmDelete(_ project:ProjectStore.Entry) {
        let a = UIAlertController(title:"Delete \(project.name)?",message:"This removes the document from this device.",preferredStyle:.alert)
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Delete",style:.destructive) { [weak self] _ in
            guard let self else { return }
            do { try store.remove(project); reload() } catch { alert(error.localizedDescription) }
        })
        present(a,animated:true)
    }
    private func alert(_ text:String) {
        let a = UIAlertController(title:"Projects",message:text,preferredStyle:.alert)
        a.addAction(UIAlertAction(title:"OK",style:.default))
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
        let types = ["meshworks","mwassembly","stl","step","stp","igs","iges"].compactMap { UTType(filenameExtension:$0) }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes:types.isEmpty ? [.data] : types,asCopy:true)
        picker.delegate = self
        present(picker,animated:true)
    }
    func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        guard let source = urls.first else { return }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let ext = source.pathExtension.lowercased()
        if ["stl","step","stp","igs","iges"].contains(ext) { importMesh(source,ext:ext); return }
        do {
            let target = try store.importDocument(source)
            reload()
            if let kind = ProjectStore.Kind(rawValue:target.pathExtension) { open(target,kind:kind) }
        } catch { alert(error.localizedDescription) }
    }

    /// STL or faceted STEP → a new part whose first step is the imported
    /// body, ready for cuts, bosses and measurements on top.
    private func importMesh(_ source:URL,ext:String) {
        do {
            let data = try Data(contentsOf:source)
            let iges = ext == "igs" || ext == "iges"
            var body = Feature()
            do {
                body.mesh = ext == "stl" ? try MeshImport.stl(data) : iges ? try IGES.solid(data) : try MeshImport.step(String(decoding:data,as:UTF8.self))
            } catch MeshImport.Problem.notClosed where ext != "stl" {
                // Not watertight: keep it as a surface body (Knit can close it).
                body.surfaceMesh = iges ? try IGES.solid(data,open:true) : try MeshImport.step(String(decoding:data,as:UTF8.self),open:true)
            }
            body.uid = UUID()
            body.label = "Imported "+(iges ? "IGES" : ext.uppercased())+(body.surfaceMesh != nil ? " Surface" : "")
            guard body.valid else { throw MeshImport.Problem.tooLarge }
            let url = try store.create(.part,named:source.deletingPathExtension().lastPathComponent,units:DocumentUnits.newDocumentDefault)
            try JSONEncoder().encode([body]).write(to:url,options:.atomic)
            reload()
            open(url,kind:.part)
        } catch let problem as MeshImport.Problem {
            switch problem {
            case .empty where ["igs","iges"].contains(ext): alert("This IGES file has no solid or closed set of trimmed surfaces (MeshWorks reads IGES solids, entity 186, and trimmed surfaces, entity 144). For a flat outline, open a part and use ⋯ → File → Import DXF or IGES profile.")
            case .curvedSurfaces: alert("This file has curved surfaces MeshWorks can't read yet (flat, cylindrical, conical, spherical, toroidal, spline, extruded, revolved and offset faces work). Export it from the other app as STL instead.")
            case .notClosed: alert("That model isn't a closed solid (it has holes in its surface), so it can't be used as a body.")
            case .facesWithHoles: alert("Some faces in this file have a shape MeshWorks can't triangulate. Try exporting it as STL.")
            case .tooLarge: alert("That model has too many triangles (over 400,000).")
            case .notSTEP: alert("That file isn't a STEP file.")
            case .empty, .malformed: alert("Couldn't read any solid geometry from that file.")
            }
        } catch { alert(error.localizedDescription) }
    }

    func collectionView(_ collectionView:UICollectionView,numberOfItemsInSection section:Int) -> Int { projects.count }
    func collectionView(_ collectionView:UICollectionView,cellForItemAt indexPath:IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier:"Document",for:indexPath) as! DocumentCell
        cell.show(projects[indexPath.item],compact:collectionView.bounds.width < 500)
        return cell
    }
    func collectionView(_ collectionView:UICollectionView,didSelectItemAt indexPath:IndexPath) {
        collectionView.deselectItem(at:indexPath,animated:true)
        let project = projects[indexPath.item]
        open(project.url,kind:project.kind)
    }
    func collectionView(_ collectionView:UICollectionView,contextMenuConfigurationForItemsAt indexPaths:[IndexPath],point:CGPoint) -> UIContextMenuConfiguration? {
        guard let i = indexPaths.first?.item, projects.indices.contains(i) else { return nil }
        let project = projects[i]
        return UIContextMenuConfiguration(actionProvider:{ [weak self] _ in
            UIMenu(children:[
                UIAction(title:"Open",image:UIImage(systemName:"arrow.up.forward.square")) { _ in self?.open(project.url,kind:project.kind) },
                UIAction(title:"Rename",image:UIImage(systemName:"pencil")) { _ in self?.rename(project) },
                UIAction(title:"Duplicate",image:UIImage(systemName:"plus.square.on.square")) { _ in
                    guard let self else { return }
                    do { _ = try self.store.duplicate(project); self.reload() } catch { self.alert(error.localizedDescription) }
                },
                UIAction(title:"Document Properties…",image:UIImage(systemName:"ruler")) { _ in
                    guard let self else { return }
                    DocumentPropertiesController.present(from:self,units:DocumentUnits.load(for:project.url),name:project.name) { units,makeDefault in
                        try? units.save(for:project.url)
                        if makeDefault { DocumentUnits.newDocumentDefault = units }
                        self.reload()
                    }
                },
                UIAction(title:"Delete",image:UIImage(systemName:"trash"),attributes:.destructive) { _ in self?.confirmDelete(project) }
            ])
        })
    }
}

/// A document card: kind icon, name, type, date and unit system.
private final class DocumentCell: UICollectionViewCell {
    private let icon = UIImageView()
    private let preview = UIImageView()
    private var showing: URL?
    private let name = UILabel()
    private let detail = UILabel()
    private let badge = UILabel()
    private let tile = UIView()
    private let stack = UIStackView()
    private var sizing = [NSLayoutConstraint]()
    override init(frame:CGRect) {
        super.init(frame:frame)
        contentView.backgroundColor = .white
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.08
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width:0,height:3)
        tile.backgroundColor = UIColor(red:0.88,green:0.92,blue:0.98,alpha:1)
        tile.layer.cornerRadius = 12
        icon.tintColor = .systemBlue
        icon.contentMode = .scaleAspectFit
        tile.addSubview(icon)
        preview.contentMode = .scaleAspectFit
        preview.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(preview)
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            preview.topAnchor.constraint(equalTo:tile.topAnchor,constant:4),
            preview.bottomAnchor.constraint(equalTo:tile.bottomAnchor,constant:-4),
            preview.leadingAnchor.constraint(equalTo:tile.leadingAnchor,constant:4),
            preview.trailingAnchor.constraint(equalTo:tile.trailingAnchor,constant:-4),
            icon.centerXAnchor.constraint(equalTo:tile.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo:tile.centerYAnchor),
            icon.heightAnchor.constraint(equalTo:tile.heightAnchor,multiplier:0.5),
            icon.widthAnchor.constraint(equalTo:icon.heightAnchor)
        ])
        name.font = .systemFont(ofSize:16,weight:.semibold)
        detail.font = .systemFont(ofSize:12)
        detail.textColor = .secondaryLabel
        detail.numberOfLines = 2
        badge.font = .systemFont(ofSize:11,weight:.semibold)
        badge.textColor = .systemBlue
        let text = UIStackView(arrangedSubviews:[name,detail,badge])
        text.axis = .vertical
        text.spacing = 3
        stack.addArrangedSubview(tile)
        stack.addArrangedSubview(text)
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo:contentView.topAnchor,constant:12),
            stack.bottomAnchor.constraint(equalTo:contentView.bottomAnchor,constant:-12),
            stack.leadingAnchor.constraint(equalTo:contentView.leadingAnchor,constant:12),
            stack.trailingAnchor.constraint(equalTo:contentView.trailingAnchor,constant:-12)
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
    required init?(coder:NSCoder) { nil }
    private var compact: Bool?
    override func layoutSubviews() {
        // The row height says which layout the grid chose (it can change
        // when an iPhone Duo folds without the cell being reconfigured).
        let fits = bounds.height < 140
        if fits != compact { arrange(compact:fits) }
        super.layoutSubviews()
    }
    func show(_ entry:ProjectStore.Entry,compact:Bool) {
        arrange(compact:compact)
        fill(entry)
    }
    private func arrange(compact:Bool) {
        self.compact = compact
        stack.axis = compact ? .horizontal : .vertical
        stack.alignment = compact ? .center : .fill
        NSLayoutConstraint.deactivate(sizing)
        sizing = compact ? [tile.widthAnchor.constraint(equalToConstant:64),tile.heightAnchor.constraint(equalToConstant:64)]
                         : [tile.heightAnchor.constraint(equalToConstant:92)]
        NSLayoutConstraint.activate(sizing)
    }
    private func fill(_ entry:ProjectStore.Entry) {
        icon.image = UIImage(systemName:entry.kind == .part ? "cube.fill" : "cube.transparent.fill")
        icon.isHidden = false
        preview.image = nil
        showing = entry.url
        if entry.kind == .part {
            Thumbnails.image(for:entry.url,modified:entry.modified,scale:traitCollection.displayScale) { [weak self] image in
                guard let self, self.showing == entry.url, let image else { return }
                self.preview.image = image
                self.icon.isHidden = true
            }
        }
        name.text = entry.name
        detail.text = entry.kind.title+" · "+entry.modified.formatted(date:.abbreviated,time:.shortened)
        let units = DocumentUnits.load(for:entry.url)
        badge.text = units.system.rawValue+" · "+units.length.symbol
        accessibilityLabel = "\(entry.name), \(entry.kind.title), \(units.system.rawValue) units"
    }
}

private extension NSLayoutConstraint {
    func withPriority(_ priority:UILayoutPriority) -> NSLayoutConstraint { self.priority = priority; return self }
}
