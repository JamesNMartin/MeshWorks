import UIKit

extension Editor {
    func combineBody(_ selected:UUID? = nil) {
        guard solidIDs.count >= 2 else {
            message("Add a second solid with Tools → New body or choose New body in a boss preview.")
            return
        }
        let target = selected.flatMap { solidIDs.contains($0) ? $0 : nil } ?? solidIDs[0]
        guard let tool = solidIDs.first(where:{$0 != target}) else { return }
        isolatedBody = nil
        edit(Feature(body:target,boolean:BodyBoolean(operation:.union,tool:tool)))
    }

    func bodyMenu() -> UIMenu {
        let layout = part.bodyLayout
        var entries:[UIMenuElement] = [
            item("Show all bodies") { e in e.isolatedBody = nil; e.rebuild(fit:true) },
            item("New body") { e in e.newBody() }
        ]
        if solidIDs.count > 1 {
            entries.append(item("Combine bodies") { $0.combineBody() })
            for id in solidIDs {
                let name = layout.name(id)
                entries.append(UIMenu(title:name,children:[
                    item("Isolate") { e in e.isolatedBody = id; e.rebuild(fit:true) },
                    item("Add boss") { e in e.edit(Feature(plane:e.plane,body:id)) },
                    item("Cut") { e in e.edit(Feature(shape:.circle,plane:e.plane,width:10,cut:true,endCondition:.through,body:id)) },
                    item("Combine as target") { $0.combineBody(id) },
                    item("Export this body as STL") { e in e.exportBody(id) }
                ]))
            }
        }
        return UIMenu(title:"Bodies (\(solidIDs.count))",image:UIImage(systemName:"cube.transparent"),children:entries)
    }

    func newBody() {
        let id = UUID()
        edit(Feature(plane:plane,width:30,height:20,depth:18,uid:id,body:id))
    }

    private func exportBody(_ id:UUID) {
        let title = part.bodyLayout.name(id)
        let snapshot = part
        worker.async { [weak self] in
            guard let faces = snapshot.rebuildBodies().solids[id], !faces.isEmpty else { return }
            let data = faces.stl()
            DispatchQueue.main.async {
                guard let self else { return }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(title+".stl")
                do {
                    try data.write(to:url,options:.atomic)
                    let sheet = UIActivityViewController(activityItems:[url],applicationActivities:nil)
                    sheet.popoverPresentationController?.sourceView = self.header
                    self.present(sheet,animated:true)
                } catch { self.message(error.localizedDescription) }
            }
        }
    }
}

extension Editor {
    func beginHole(_ base:Feature,hit:V,planeOnly:Bool = false) {
        var f = base
        f.shape = .circle
        f.center = f.project(hit,direction:f.axis) ?? .zero
        f.width = 6
        f.height = 6
        f.depth = !planeOnly && base.depth > 0 ? -12 : 12
        f.cut = true
        f.endCondition = .through
        f.hole = HoleSpec(kind:.simple,diameter:10,recess:3)
        edit(f)
    }
}
