import UIKit
import UniformTypeIdentifiers

/// ConfigurationManager: switch, add, delete configurations and choose
/// which features each one suppresses.
extension Editor {
    private var equationsIndex: Int? { part.firstIndex(where:\.isEquations) }
    var activeConfigurationName: String? { equationsIndex.flatMap { part[$0].activeConfiguration } }
    func configurationMenu() -> UIMenu {
        let configs = equationsIndex.flatMap { part[$0].configurations } ?? []
        let active = activeConfigurationName
        var items = [UIMenuElement]()
        let switching = ([nil] + configs.map(\.name)).map { name -> UIMenuElement in
            let a = item(name ?? "Default") { $0.switchConfiguration(name) }
            a.state = name == active ? .on : .off
            return a
        }
        items.append(UIMenu(title:"Show",options:.displayInline,children:switching))
        items.append(item("Add configuration…") { $0.askNewConfiguration() })
        if let active, let i = index, part.indices.contains(i), let uid = part[i].uid, !part[i].isEquations {
            let off = configs.first { $0.name == active }?.suppressed.contains(uid) == true
            items.append(item(off ? "Unsuppress \(treeName(i)) in \(active)" : "Suppress \(treeName(i)) in \(active)") { $0.toggleConfigSuppression(uid) })
        }
        items.append(UIMenu(title:"Design table",options:.displayInline,children:[
            item("Export design table (CSV)…") { $0.exportDesignTable() },
            item("Import design table…") { $0.importDesignTable() }
        ]))
        if let active {
            items.append(item("Set variable values for \(active)…") { $0.askConfigurationValues(active) })
            let remove = item("Delete \(active)") { $0.deleteConfiguration(active) }
            remove.attributes = .destructive
            items.append(remove)
        }
        return UIMenu(title:"Configurations · "+(active ?? "Default"),image:UIImage(systemName:"square.stack.3d.down.right"),children:items)
    }
    func switchConfiguration(_ name:String?) { commit(part.activating(configuration:name)) }
    /// Set a plain dimension of step i for the active configuration only.
    func askConfigDimension(_ i:Int) {
        guard let active = activeConfigurationName else {
            message("Switch to a configuration other than Default first (⋯ → Configurations).")
            return
        }
        guard part.indices.contains(i), let uid = part[i].uid else { message("This step can't be configured."); return }
        let f = part[i]
        var choices:[(String,String,Float)] = [("width","Width",f.width),("height","Height",f.height),("depth","Depth",abs(f.depth))]
        if f.isSketch { choices.removeAll { $0.0 == "depth" } }
        // A linked feature takes its size from its sketch: configure that.
        if f.profile != nil { choices.removeAll { $0.0 != "depth" } }
        if f.shape == .circle && f.sketch == nil { choices = choices.filter { $0.0 != "height" }; choices[0].1 = "Diameter" }
        let a = UIAlertController(title:"Configure dimension",message:"Value used only in “\(active)”. Default keeps its own value.",preferredStyle:.alert)
        let units = DocumentUnits.current
        a.addTextField { $0.placeholder = "Value (\(units.length.symbol))"; $0.keyboardType = .numbersAndPunctuation }
        for (key,title,current) in choices where f.bindings?[key] == nil {
            a.addAction(UIAlertAction(title:"\(title) (now \(units.length(Double(current))))",style:.default) { [weak self,weak a] _ in
                guard let self else { return }
                guard let value = units.parseLength(a?.textFields?.first?.text ?? ""), value.isFinite, value > 0, value <= 5000 else {
                    self.message("Enter a positive value up to "+units.length(5000)+".")
                    return
                }
                let k = Configuration.key(uid,key)
                self.updateConfigurations { eq in
                    if eq.dimensionDefaults?[k] == nil {
                        // The Default value is what the part has before any override.
                        let defaultValue = eq.configurations?.contains(where:{ $0.dimensions?[k] != nil }) == true ? nil : Double(current)
                        if let defaultValue { eq.dimensionDefaults = (eq.dimensionDefaults ?? [:]).merging([k:defaultValue]) { $1 } }
                    }
                    if let c = eq.configurations?.firstIndex(where:{ $0.name == active }) {
                        eq.configurations![c].dimensions = (eq.configurations![c].dimensions ?? [:]).merging([k:value]) { $1 }
                    }
                }
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    private func updateConfigurations(_ change:(inout Feature)->Void) {
        var next = part
        if let k = next.firstIndex(where:\.isEquations) { change(&next[k]) }
        else {
            var eq = Feature()
            eq.variables = []
            eq.uid = UUID()
            change(&eq)
            next.insert(eq,at:0)
        }
        guard next.first(where:\.isEquations)?.valid == true else { message("That configuration isn't valid: check names and values."); return }
        commit(next)
    }
    func askNewConfiguration() {
        let a = UIAlertController(title:"New configuration",message:"A named variant of this part. It starts like Default; then set variable values and suppress features for it.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Name, e.g. Large" }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Add",style:.default) { [weak self,weak a] _ in
            let name = a?.textFields?.first?.text?.trimmingCharacters(in:.whitespaces) ?? ""
            guard let self, !name.isEmpty, name != "Default" else { self?.message("Choose a name other than Default."); return }
            self.updateConfigurations { eq in
                eq.configurations = (eq.configurations ?? []) + [Configuration(name:name)]
                eq.activeConfiguration = name
            }
        })
        present(a,animated:true)
    }
    func askConfigurationValues(_ name:String) {
        guard let k = equationsIndex, let config = part[k].configurations?.first(where:{ $0.name == name }) else { return }
        let vars = part[k].variables ?? []
        guard !vars.isEmpty else { message("Add global variables in Equations first; configurations override their values."); return }
        let a = UIAlertController(title:"Values for \(name)",message:"Leave a field empty to use the Default value.",preferredStyle:.alert)
        for v in vars {
            a.addTextField { f in
                f.placeholder = "\(v.name) (default \(v.expression))"
                f.text = config.values[v.name]
                f.accessibilityLabel = v.name
            }
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.addAction(UIAlertAction(title:"Save",style:.default) { [weak self,weak a] _ in
            guard let self, let fields = a?.textFields else { return }
            var values = [String:String]()
            for (v,f) in zip(vars,fields) {
                let t = f.text?.trimmingCharacters(in:.whitespaces) ?? ""
                if !t.isEmpty { values[v.name] = t }
            }
            self.updateConfigurations { eq in
                if let j = eq.configurations?.firstIndex(where:{ $0.name == name }) { eq.configurations?[j].values = values }
            }
        })
        present(a,animated:true)
    }
    func toggleConfigSuppression(_ uid:UUID) {
        guard let active = activeConfigurationName else { return }
        updateConfigurations { eq in
            guard let j = eq.configurations?.firstIndex(where:{ $0.name == active }) else { return }
            if let at = eq.configurations?[j].suppressed.firstIndex(of:uid) { eq.configurations?[j].suppressed.remove(at:at) }
            else { eq.configurations?[j].suppressed.append(uid) }
        }
    }
    func exportDesignTable() {
        let k = equationsIndex
        let vars = k.flatMap { part[$0].variables } ?? []
        guard !vars.isEmpty else { message("Add global variables in Equations first; a design table has one column per variable."); return }
        let text = DesignTable.csv(k.flatMap { part[$0].configurations } ?? [],variables:vars)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(file.deletingPathExtension().lastPathComponent+" design table.csv")
        do { try text.write(to:url,atomically:true,encoding:.utf8) } catch { message(error.localizedDescription); return }
        let share = UIActivityViewController(activityItems:[url],applicationActivities:nil)
        share.popoverPresentationController?.sourceView = view
        share.popoverPresentationController?.sourceRect = CGRect(x:view.bounds.midX,y:80,width:1,height:1)
        present(share,animated:true)
    }
    func importDesignTable() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes:[.commaSeparatedText,.plainText])
        let delegate = DesignTablePicker { [weak self] url in self?.loadDesignTable(url) }
        objc_setAssociatedObject(picker,&DesignTablePicker.key,delegate,.OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        picker.delegate = delegate
        present(picker,animated:true)
    }
    func loadDesignTable(_ url:URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf:url,encoding:.utf8) else { message("Couldn't read that file as text."); return }
        let k = equationsIndex
        let vars = k.flatMap { part[$0].variables } ?? []
        do {
            let configs = try DesignTable.parse(text,variables:vars,existing:k.flatMap { part[$0].configurations } ?? [])
            updateConfigurations { eq in
                eq.configurations = configs.isEmpty ? nil : configs
                if let a = eq.activeConfiguration, !configs.contains(where:{ $0.name == a }) { eq.activeConfiguration = nil }
            }
        } catch let problem as DesignTable.Problem {
            switch problem {
            case .empty: message("The design table is empty.")
            case .noNameColumn: message("The first column must hold configuration names.")
            case .unknownVariable(let v): message("Column \"\(v)\" isn't a global variable. Add it in Equations or rename the column.")
            case .badRow(let r): message("Row \(r) has no name or too many cells.")
            case .duplicate(let n): message("Configuration \"\(n)\" appears twice.")
            case .invalidValue(let n): message("A value in \"\(n)\" isn't a valid number or expression.")
            }
        } catch { message(error.localizedDescription) }
    }
    func deleteConfiguration(_ name:String) {
        updateConfigurations { eq in
            eq.configurations?.removeAll { $0.name == name }
            if eq.configurations?.isEmpty == true { eq.configurations = nil }
            if eq.activeConfiguration == name { eq.activeConfiguration = nil }
        }
    }
    #if DEBUG
    /// Add a "Wide" configuration that doubles the first variable and
    /// suppresses the last feature, switch to it and back.
    func configurationStage(log:@escaping(String)->Void,after:@escaping(Double,@escaping()->Void)->Void) {
        let before = canvas.volume
        guard let last = part.lastIndex(where:{ !$0.isReference }), let uid = part[last].uid else { log("FAILED no feature"); return }
        updateConfigurations { eq in
            eq.configurations = [Configuration(name:"Wide",values:[:],suppressed:[uid])]
            eq.activeConfiguration = "Wide"
        }
        after(2) {
            let wide = self.canvas.volume
            self.switchConfiguration(nil)
            after(2) {
                let back = self.canvas.volume
                let ok = abs(wide-before) > 1 && abs(back-before) < 0.5
                log(String(format:"configuration default %.1f wide %.1f back %.1f %@",before,wide,back,ok ? "passed" : "FAILED"))
                log("done")
            }
        }
    }
    #endif
}

final class DesignTablePicker: NSObject, UIDocumentPickerDelegate {
    nonisolated(unsafe) static var key = 0
    let picked: (URL) -> Void
    init(_ picked:@escaping(URL)->Void) { self.picked = picked }
    func documentPicker(_ controller:UIDocumentPickerViewController, didPickDocumentsAt urls:[URL]) {
        if let url = urls.first { picked(url) }
    }
}
