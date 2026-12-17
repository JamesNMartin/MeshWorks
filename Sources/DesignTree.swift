import PhotosUI
import UIKit
import simd

/// Design-tree commands: independent sketches that features link to.
extension Editor {
    /// 1-based sketch number, counted in history order.
    func sketchNumber(_ i:Int) -> Int { part.prefix(i+1).filter(\.isSketch).count }
    func treeName(_ i:Int) -> String {
        let f = part[i]
        if let label = f.label, !label.isEmpty { return label }
        if f.isSketch { return "Sketch \(sketchNumber(i))" }
        if f.isPlane { return "Plane \(part.prefix(i+1).filter(\.isPlane).count)" }
        let kind = f.treeKind
        return kind + " \(part.prefix(i+1).filter { $0.treeKind == kind }.count)"
    }
    func sketchIndex(_ id:UUID?) -> Int? {
        guard let id else { return nil }
        return part.firstIndex { $0.uid == id && $0.isSketch }
    }
    /// Steps whose profile comes from sketch `i`.
    func dependents(of i:Int) -> [Int] {
        guard let id = part[i].uid else { return [] }
        return part.indices.filter { part[$0].profile == id || part[$0].pathRef == id || part[$0].surface?.trimSketch == id || part[$0].surface?.to == id || part[$0].surface?.trimSurface == id }
    }

    /// Placement for new work on reference plane step `i`.
    func planeBase(_ i:Int) -> Feature? {
        guard part.indices.contains(i), part[i].isPlane, let id = part[i].uid else { return nil }
        let resolved = part.supported()?.steps[i] ?? part[i]
        var base = Feature(plane:resolved.plane)
        base.frame = resolved.frame
        base.offset = resolved.offset
        base.planeRef = id
        return base
    }
    /// Ask for a distance, then add an offset plane from an origin plane or a picked face.
    func addPlane(from origin:Feature,title:String) {
        let alert = UIAlertController(title:"Offset plane",message:"Distance from \(title) in mm",preferredStyle:.alert)
        alert.addTextField { $0.keyboardType = .numbersAndPunctuation; $0.text = "10" }
        alert.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        alert.addAction(UIAlertAction(title:"Add",style:.default) { [weak self,weak alert] _ in
            guard let self, let d = Float(alert?.textFields?.first?.text?.replacingOccurrences(of:",",with:".") ?? ""), abs(d) <= 5000 else {
                self?.message("Enter a distance between -5000 and 5000 mm."); return
            }
            guard let plane = Editor.offsetPlane(from:origin,distance:d) else { self.message("That plane is outside the supported range."); return }
            var next = self.part
            next.append(plane)
            self.faceStart = nil
            self.commit(next)
        })
        present(alert,animated:true)
    }
    /// A reference plane `d` mm from `origin`. Planes made from a reference
    /// plane link to it, like SolidWorks, so moving the parent moves them.
    static func offsetPlane(from origin:Feature,distance d:Float) -> Feature? {
        var plane = Feature(plane:origin.plane)
        plane.frame = origin.frame
        plane.support = origin.support
        plane.offset = origin.offset+d
        if let parent = origin.planeRef {
            plane.planeRef = parent
            plane.support = nil
            plane.planeDistance = d
        }
        plane.planeOnly = true
        plane.uid = UUID()
        return plane.valid ? plane : nil
    }
    func editPlaneOffset(_ i:Int) {
        guard part.indices.contains(i), part[i].isPlane else { return }
        let parent = part[i].planeRef.flatMap { id in part.firstIndex { $0.uid == id } }
        let alert = UIAlertController(title:"Plane offset",message:parent.map { "Distance from \(treeName($0)) in mm" } ?? "Distance along the plane normal in mm",preferredStyle:.alert)
        alert.addTextField { [weak self] in $0.keyboardType = .numbersAndPunctuation; $0.text = String(self.map { $0.part[i].planeDistance ?? $0.part[i].offset } ?? 0) }
        alert.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        alert.addAction(UIAlertAction(title:"Save",style:.default) { [weak self,weak alert] _ in
            guard let self, let d = Float(alert?.textFields?.first?.text?.replacingOccurrences(of:",",with:".") ?? ""), abs(d) <= 5000 else { return }
            var next = self.part
            if next[i].planeRef != nil { next[i].planeDistance = d } else { next[i].offset = d }
            self.commit(next)
        })
        present(alert,animated:true)
    }
    /// Delete a reference plane. Sketches on it keep their current placement.
    func deletePlane(_ i:Int) {
        guard part.indices.contains(i), let id = part[i].uid else { return }
        var next = part
        let resolved = part.supported()?.steps
        for j in next.indices where next[j].planeRef == id {
            // Bake the resolved placement so dependents stay where they are.
            if let r = resolved, r.indices.contains(j) {
                next[j].plane = r[j].plane
                next[j].frame = r[j].frame
                next[j].offset = r[j].offset
            }
            next[j].planeRef = nil
            next[j].planeDistance = nil
            next[j].planeAngle = nil
        }
        next.remove(at:i)
        commit(next)
    }
    /// Square outlines for visible reference planes.
    static func planeLines(_ steps:[Feature]) -> [(V,V)] {
        var lines = [(V,V)]()
        for f in steps where f.isPlane && !f.suppressed {
            let r:Float = 30
            let c = [P(-r,-r),P(r,-r),P(r,r),P(-r,r)].map { f.map(V($0.x,$0.y,f.offset)) }
            for k in 0..<4 { lines.append((c[k],c[(k+1)%4])) }
            lines.append((f.map(V(-r*0.3,0,f.offset)),f.map(V(r*0.3,0,f.offset))))
            lines.append((f.map(V(0,-r*0.3,f.offset)),f.map(V(0,r*0.3,f.offset))))
        }
        for f in steps where !f.suppressed { if let g = f.refGeometry { lines += g.lines(size:30) } }
        for f in steps where !f.suppressed {
            guard let source = f.sketch3DPath else { continue }
            let p = SweepPath(points:source.points,radius:source.radius).stations ?? source.points
            lines += zip(p,p.dropFirst()).map { ($0,$1) }
        }
        return lines
    }

    /// Opens the line and arc editor on a plane (or a picked face) and stores
    /// the result as a sketch step without creating a feature.
    func newSketch(on plane:Plane? = nil,base explicit:Feature? = nil) {
        guard direct == nil, pending == nil else { return }
        var base = explicit ?? plane.map { Feature(plane:$0) } ?? faceStart ?? Feature(plane:self.plane)
        base.center = .zero
        base.angle = 0
        base.sketch = nil
        let editor = SketchEditor(plane:base.plane,snap:canvas.snap,context:canvas.faces,reference:base)
        editor.done = { [weak self,weak editor] sketch in
            let picture = editor?.picture
            editor?.dismiss(animated:true) {
                guard let self else { return }
                var step = base
                step.picture = picture
                step.sketch = sketch
                step.sketchOnly = true
                step.uid = UUID()
                step.body = nil
                step.cut = false
                guard step.valid else { self.message("That sketch is outside the supported dimensions."); return }
                var next = self.part
                next.append(step)
                self.canvas.sketch = nil
                self.commit(next)
                self.canvas.selected = next.count-1
                self.bars()
            }
        }
        let nav = UINavigationController(rootViewController:editor)
        nav.modalPresentationStyle = .fullScreen
        present(nav,animated:true)
    }

    /// Edit a sketch step's geometry in the line and arc editor. Parametric
    /// profiles convert to lines and arcs on first edit.
    func editSketch(_ i:Int) {
        guard part.indices.contains(i), part[i].isSketch, direct == nil else { return }
        let step = part[i]
        guard let initial = step.placedSketch else { edit(step,i); return }
        var reference = step
        reference.center = .zero
        reference.angle = 0
        reference.sketch = nil
        reference.contours = nil
        reference.picture = nil
        let editor = SketchEditor(plane:step.plane,initial:initial,snap:canvas.snap,context:loopContext(step,skipping:0),reference:reference)
        editor.picture = step.picture
        editor.done = { [weak self,weak editor] sketch in
            let picture = editor?.picture
            editor?.dismiss(animated:true) {
                guard let self, self.part.indices.contains(i), self.part[i].uid == step.uid else { return }
                var next = self.part
                next[i].picture = picture
                next[i].sketch = sketch
                next[i].center = .zero
                next[i].angle = 0
                guard next[i].valid else { self.message("That sketch is outside the supported dimensions."); return }
                self.commit(next)
            }
        }
        let nav = UINavigationController(rootViewController:editor)
        nav.modalPresentationStyle = .fullScreen
        present(nav,animated:true)
    }

    /// Flat faces for a sketch's loops so the editor shows them as references.
    func loopContext(_ step:Feature,skipping skip:Int? = nil) -> [Face] {
        var faces = canvas.faces
        for (k,loop) in ([step.outline]+(step.contours ?? []).map { c -> [P] in
            var g = step; g.sketch = c; g.center = .zero; g.angle = 0; return g.outline
        }).enumerated() where k != skip {
            if let face = Face(loop.map { step.map(V($0.x,$0.y,step.offset)) },-1) { faces.append(face) }
        }
        return faces
    }
    /// Draw another closed loop in sketch `i` (contour 0 is the main loop).
    func editContour(_ i:Int,_ k:Int?) {
        guard part.indices.contains(i), part[i].isSketch, direct == nil else { return }
        let step = part[i]
        var reference = step
        reference.center = .zero
        reference.angle = 0
        reference.sketch = nil
        reference.contours = nil
        let initial = k.flatMap { step.contours?.indices.contains($0) == true ? step.contours?[$0] : nil }
        let editor = SketchEditor(plane:step.plane,initial:initial,snap:canvas.snap,context:loopContext(step,skipping:k.map { $0+1 }),reference:reference)
        editor.done = { [weak self,weak editor] sketch in
            editor?.dismiss(animated:true) {
                guard let self, self.part.indices.contains(i), self.part[i].uid == step.uid else { return }
                var next = self.part
                var loops = next[i].contours ?? []
                if let k, loops.indices.contains(k) { loops[k] = sketch } else { loops.append(sketch) }
                next[i].contours = loops
                guard !next[i].contoursCross else { self.message("That contour crosses or touches another loop of the sketch. Loops must sit inside one another or apart."); return }
                guard next[i].valid else { self.message("That contour is outside the supported dimensions."); return }
                self.commit(next)
            }
        }
        let nav = UINavigationController(rootViewController:editor)
        nav.modalPresentationStyle = .fullScreen
        present(nav,animated:true)
    }
    func removeContour(_ i:Int,_ k:Int) {
        var next = part
        guard var loops = next[i].contours, loops.indices.contains(k) else { return }
        loops.remove(at:k)
        next[i].contours = loops.isEmpty ? nil : loops
        commit(next)
    }

    /// Mirror Entities: keep the sketch's loop and add its mirror image.
    func mirrorCopy(_ i:Int,across k:Int) {
        guard part.indices.contains(i), let next = part[i].mirroringCopy(across:k) else {
            message("The mirrored copy would touch the original or another loop. Mirror across a centerline clear of the shape.")
            return
        }
        var steps = part; steps[i] = next; commit(steps)
    }
    /// Linear Sketch Pattern: copies of the sketch's loop in a grid.
    func askLinearSketchPattern(_ i:Int) {
        let alert = UIAlertController(title:"Linear Sketch Pattern",message:"Copies of the main loop. Spacing in \(DocumentUnits.current.length.symbol).",preferredStyle:.alert)
        let fields = [("Columns (X)","3"),("Spacing X","20"),("Rows (Y)","1"),("Spacing Y","20")]
        for (name,value) in fields { alert.addTextField { $0.placeholder = name; $0.text = value; $0.keyboardType = .decimalPad; $0.accessibilityLabel = name } }
        alert.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        alert.addAction(UIAlertAction(title:"Pattern",style:.default) { [weak self,weak alert] _ in
            guard let self, let f = alert?.textFields?.map({ Double($0.text ?? "") }) else { return }
            guard let c = f[0], let dx = f[1], let r = f[2], let dy = f[3] else { self.message("Enter numbers for all four fields."); return }
            let u = DocumentUnits.current
            self.linearSketchPattern(i,columns:Int(c),rows:Int(r),dx:Float(u.fromDisplay(dx)),dy:Float(u.fromDisplay(dy)))
        })
        present(alert,animated:true)
    }
    /// Circular Sketch Pattern about the sketch origin.
    func askCircularSketchPattern(_ i:Int) {
        let alert = UIAlertController(title:"Circular Sketch Pattern",message:"Copies of the main loop around the sketch origin.",preferredStyle:.alert)
        for (name,value) in [("Instances","6"),("Total angle (°)","360")] { alert.addTextField { $0.placeholder = name; $0.text = value; $0.keyboardType = .decimalPad; $0.accessibilityLabel = name } }
        alert.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        alert.addAction(UIAlertAction(title:"Pattern",style:.default) { [weak self,weak alert] _ in
            guard let self, let f = alert?.textFields?.map({ Double($0.text ?? "") }), let n = f[0], let a = f[1] else { self?.message("Enter numbers for both fields."); return }
            guard self.part.indices.contains(i), let next = self.part[i].circularSketchPattern(count:Int(n),degrees:Float(a)) else {
                self.message("The copies would overlap the original or each other, or the values are out of range (2–36 instances, up to 360°).")
                return
            }
            var steps = self.part; steps[i] = next; self.commit(steps)
        })
        present(alert,animated:true)
    }
    func linearSketchPattern(_ i:Int,columns:Int,rows:Int,dx:Float,dy:Float) {
        guard part.indices.contains(i), let next = part[i].linearSketchPattern(columns:columns,rows:rows,dx:dx,dy:dy) else {
            message("The copies would overlap the original or each other, or the count is out of range (1–25 each way). Increase the spacing.")
            return
        }
        var steps = part; steps[i] = next; commit(steps)
    }
    /// SolidWorks Convert Entities: the tapped face's outline and holes
    /// become a new sketch on that face, listed in the design tree.
    func convertEntities() {
        guard var base = faceStart, let hit = pickedLocation else { message("Tap a flat face first."); return }
        base.center = .zero
        base.angle = 0
        base.sketch = nil
        base.contours = nil
        let n = base.direction(V(0,0,1))
        guard let loops = canvas.faces.convertedLoops(at:hit,normal:n,base:base) ?? canvas.faces.convertedLoops(at:hit,normal:-n,base:base) else {
            message("Convert Entities needs a flat face.")
            return
        }
        var step = base
        step.sketch = Sketch(loops.outer)
        step.contours = loops.holes.isEmpty ? nil : loops.holes.map { Sketch($0) }
        step.sketchOnly = true
        step.uid = UUID()
        step.body = nil
        step.cut = false
        step.label = "Converted Sketch"
        guard step.valid else { message("That face outline can't become a sketch (too complex or self-touching)."); return }
        var next = part
        next.append(step)
        faceStart = nil
        commit(next)
        canvas.selected = next.count-1
        bars()
    }
    /// Wrap a sketch around a cylinder whose axis runs along the sketch's
    /// vertical direction and touches the sketch plane at its vertical axis.
    /// SolidWorks Split Line / Scribe on a flat face: the closed sketch is
    /// drawn onto its plane as lines, adding no solid.
    func scribe(from i:Int,projected:Bool = false) {
        guard part.indices.contains(i), part[i].isSketch, let id = part[i].uid, part[i].sketch?.isOpen != true else { return }
        var f = part[i]
        f.sketchOnly = nil; f.picture = nil; f.suppressed = false; f.uid = nil
        f.profile = id; f.label = projected ? "Split Line · Projection" : "Split Line"; f.scribe = true; f.depth = 1; f.cut = false
        f.scribeProject = projected ? true : nil
        if projected, (part+[f]).scribeLines().isEmpty { message("The sketch doesn't project onto any face. Place it over the model (it projects both ways along its normal)."); return }
        guard f.valid else { message("This sketch cannot be scribed."); return }
        var next = part; next.append(f); commit(next)
    }
    /// Emboss or deboss the sketch onto whatever faces lie under it along
    /// its normal (any face, freeform included), standing along each face.
    func askProjectedEmboss(from i:Int) {
        guard part.indices.contains(i), part[i].isSketch, let id = part[i].uid, part[i].sketch?.isOpen != true else { return }
        let a = UIAlertController(title:"Projected emboss",message:"The sketch is projected along its normal onto the faces under it (either side, nearest wins) and raised or sunk along each face. All of the outline must land on the model.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Height or depth (mm)"; $0.text = "1"; $0.keyboardType = .decimalPad; CalculatorPad.attach(to:$0) }
        for (title,cut) in [("Emboss (raise)",false),("Deboss (cut in)",true)] {
            a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                guard let self, let text = a?.textFields?.first?.text, let h = DocumentUnits.parseNumber(text).map(Float.init), h > 0, h <= 100 else {
                    self?.message("Enter a height from 0 to 100 mm."); return
                }
                var f = self.part[i]
                f.sketchOnly = nil; f.picture = nil; f.suppressed = false; f.uid = UUID(); f.support = nil; f.planeRef = nil
                f.profile = id; f.cut = cut; f.depth = cut ? -h : h; f.embossProject = true
                f.label = cut ? "Deboss · Projected" : "Emboss · Projected"
                var next = self.part; next.append(f)
                guard f.valid, next.supported() != nil else {
                    self.message("Part of the sketch misses the model. Move the sketch so all of it lies over a face."); return
                }
                self.commit(next)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    func askWrap(from i:Int) {
        guard part.indices.contains(i), part[i].isSketch, let id = part[i].uid else { return }
        let a = UIAlertController(title:"Wrap",message:"Bend this sketch around a cylinder or cone. Place the sketch plane on top of it, with the sketch's vertical axis along its top line. For a cone, give the radius under the sketch origin and the half-angle (positive when it widens toward the sketch's +Y).",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Radius (mm)"; $0.keyboardType = .decimalPad }
        a.addTextField { $0.placeholder = "Height or depth (mm), e.g. 1"; $0.keyboardType = .decimalPad; $0.text = "1" }
        a.addTextField { $0.placeholder = "Cone half-angle °, or S for a sphere (blank = cylinder)"; $0.keyboardType = .numbersAndPunctuation }
        for (title,cut,scribe) in [("Emboss (raise)",false,false),("Deboss (cut in)",true,false),("Scribe (lines only)",false,true)] {
            a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                guard let self, let fields = a?.textFields else { return }
                let numbers = fields.map { Float(($0.text ?? "").replacingOccurrences(of:",",with:".").trimmingCharacters(in:.whitespaces)) }
                let taper = numbers.count > 2 ? numbers[2] : nil
                let sphere = fields.count > 2 && (fields[2].text ?? "").trimmingCharacters(in:.whitespaces).lowercased().hasPrefix("s")
                guard let radius = numbers[0], let height = numbers[1], radius > 0, height > 0 || scribe else {
                    self.message("Enter a radius and a height greater than zero.")
                    return
                }
                var f = self.part[i]
                f.sketchOnly = nil; f.picture = nil; f.suppressed = false; f.support = nil; f.uid = nil; f.planeRef = nil
                f.profile = id
                f.label = scribe ? "Wrap · Scribe" : cut ? "Wrap · Deboss" : "Wrap · Emboss"
                f.cut = cut
                f.depth = cut ? -height : (scribe ? 1 : height)
                f.wrap = radius
                f.wrapTaper = sphere ? nil : taper.flatMap { $0 == 0 ? nil : $0 }
                f.wrapSphere = sphere ? true : nil
                if scribe {
                    // Lines only: nothing to drag, so add it straight to the tree.
                    f.scribe = true
                    guard f.valid else { self.message("The sketch must fit within half the circumference (at the cone's narrow end), and a cone's half-angle must be 60° or less."); return }
                    var next = self.part; next.append(f); self.commit(next)
                    return
                }
                guard f.valid else {
                    self.message("The sketch must fit within half the circumference (at a cone's narrow end), the height must be less than the radius there, and a cone's half-angle must be 60° or less.")
                    return
                }
                self.beginDirect(f,nil)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    enum SketchFeature { case boss, cut, revolve, revolveCut, rib }
    /// Build a feature from a sketch step; the feature stays linked to it.
    func feature(from i:Int,_ kind:SketchFeature) {
        guard part.indices.contains(i), part[i].isSketch, let id = part[i].uid else { return }
        var f = part[i]
        f.sketchOnly = nil; f.picture = nil
        f.label = nil
        f.suppressed = false
        f.support = nil
        f.uid = nil
        f.planeRef = nil
        f.profile = id
        f.cut = kind == .cut || kind == .revolveCut
        switch kind {
        case .rib:
            // Like SolidWorks: the wall runs to the part, normal to the sketch.
            guard f.sketch?.construction?.isEmpty == false else { message("Draw the rib path as centerlines in this sketch first (Sketch ⋯ → Centerline)."); return }
            f.rib = 3
            f.label = "Rib"
            var trial = f
            for (condition,depth) in [(Feature.Extent.upToNext,Float(10)),(.upToNext,-10),(.blind,10)] {
                trial.endCondition = condition == .blind ? nil : condition
                trial.depth = depth
                var test = part; test.append(trial)
                if trial.valid, test.supported() != nil { f = trial; break }
            }
        case _ where f.sketch?.isOpen == true:
            // SolidWorks open contour → Thin Feature: the centerline path
            // becomes a 2 mm wall, extruded or revolved (about the sketch's
            // vertical axis, since the centerlines are the path).
            f.rib = 2
            f.depth = kind == .cut ? -10 : 10
            if kind == .revolve || kind == .revolveCut {
                f.revolution = 360; f.depth = 2; f.endCondition = .symmetric
                // Like SolidWorks: a centerline apart from the path is the axis.
                if !f.valid, let lines = f.sketch?.construction {
                    for k in lines.indices {
                        var trial = f; trial.revolveAxis = k
                        if trial.valid { f = trial; break }
                    }
                }
            }
            f.label = ["Thin-Extrude","Thin Cut-Extrude","Thin-Revolve","Thin Cut-Revolve"][[SketchFeature.boss,.cut,.revolve,.revolveCut].firstIndex(of:kind)!]
        case .boss: f.depth = 10
        case .cut: f.depth = -10
        case .revolve,.revolveCut:
            f.depth = 10; f.revolution = 360
            // Like SolidWorks, a single centerline becomes the axis automatically.
            if f.sketch?.construction?.isEmpty == false { f.revolveAxis = 0 }
        }
        guard f.valid else {
            message(f.rib != nil && f.revolution != nil ? "Keep the open path on one side of the sketch's vertical axis to revolve it." : f.rib != nil ? "The centerlines need to join end to end, each longer than the rib is thick, without sharp hairpin turns." : f.revolution != nil ? (f.revolveAxis != nil ? "Keep the profile on one side of the centerline to revolve it." : "Keep the profile on one side of the sketch's vertical axis, or draw a centerline, to revolve it.") : "This sketch cannot form a solid profile.")
            return
        }
        beginDirect(f,nil)
    }

    func toggleSketchVisibility(_ i:Int) {
        var next = part
        next[i].suppressed.toggle()
        commit(next)
    }

    /// Delete a sketch. Linked features keep their last profile as their own.
    func deleteSketch(_ i:Int) {
        guard part.indices.contains(i), let id = part[i].uid else { return }
        var next = part
        for j in next.indices where next[j].profile == id { next[j].profile = nil }
        // Trims by this sketch are dropped (the surface goes back to untrimmed).
        for j in next.indices where next[j].surface?.trimSketch == id { next[j].surface?.trimSketch = nil; next[j].surface?.keepInside = nil }
        next.remove(at:i)
        commit(next)
    }

    func detachProfile(_ i:Int) {
        var next = part
        next[i].profile = nil
        commit(next)
    }

    /// Outlines of visible sketches that no active feature consumes.
    static func sketchLines(_ steps:[Feature],inactive:Set<Int>) -> [(V,V)] {
        var used = Set<UUID>()
        for (j,f) in steps.enumerated() where !inactive.contains(j) { if let p = f.profile { used.insert(p) } }
        var lines = [(V,V)]()
        for f in steps where f.isSketch && !f.suppressed {
            if let id = f.uid, used.contains(id) { continue }
            for loop in f.regionLoops {
                let pts = loop.feature.outline.map { f.map(V($0.x,$0.y,f.offset)) }
                for k in pts.indices { lines.append((pts[k],pts[(k+1)%pts.count])) }
            }
            // Centerlines draw dashed.
            for c in f.placedSketch?.construction ?? [] {
                let n = max(1,Int(c.length/3))
                for k in stride(from:0,to:n,by:2) {
                    let a = c.a+(c.b-c.a)*Float(k)/Float(n), b = c.a+(c.b-c.a)*Float(min(k+1,n))/Float(n)
                    lines.append((f.map(V(a.x,a.y,f.offset)),f.map(V(b.x,b.y,f.offset))))
                }
            }
        }
        return lines
    }
}


#if DEBUG
extension Editor {
    /// Extrude end conditions: a boss from z = 30 down to the base top face, then Direction 2.
    func extrudeStage(log:@escaping(String)->Void,after:@escaping(Double,@escaping()->Void)->Void) {
        guard let b = part.firstIndex(where:{ !$0.isReference && $0.boolean == nil && $0.uid != nil && !$0.cut }),
              let id = part[b].uid else { log("FAILED no base"); return }
        let top = part[b].endZ
        beginDirect(Feature(shape:.circle,plane:.top,center:P(0,0),width:8,offset:30,depth:5),nil)
        after(3) {
            guard let edit = self.direct else { log("FAILED no editor"); return }
            edit.debugUpTo(.upToSurface,Feature.UpTo(face:FaceLink(parent:id,instance:0,surface:.end)))
            after(3) {
                let ok1 = abs(edit.feature.depth-(top-30)) < 0.01
                log("extrude up to surface depth \(edit.feature.depth) \(ok1 ? "passed" : "FAILED")")
                edit.debugDirection2(4)
                after(3) {
                    edit.apply()
                    after(4) {
                        let f = self.part.last!
                        let ok2 = f.endCondition == .upToSurface && f.depth2 == 4 && abs(self.canvas.faces.bounds.high.z-34) < 0.01
                        log("extrude direction 2 top \(self.canvas.faces.bounds.high.z) \(ok2 ? "passed" : "FAILED")")
                        var taller = self.part
                        taller[b].depth += 2
                        self.commit(taller)
                        after(4) {
                            let d = self.part.last!.depth
                            log("extrude follows target depth \(d) \(abs(d-(top+2-30)) < 0.01 ? "passed" : "FAILED")")
                            log("done")
                        }
                    }
                }
            }
        }
    }
    /// Convert the demo plate's top face into a sketch.
    func convertStage(log:@escaping(String)->Void,after:@escaping(Double,@escaping()->Void)->Void) {
        guard let i = part.firstIndex(where:{ !$0.isReference && !$0.cut }) else { log("FAILED no base"); return }
        let hit = V(-28,0,part[i].endZ), n = V(0,0,1)
        canvas.selected = i
        pickedLocation = hit
        faceStart = sketchBase(i,hit,n,quickShape)
        let before = part.count
        convertEntities()
        after(2) {
            let s = self.part.last!
            let ok = self.part.count == before+1 && s.isSketch && s.label == "Converted Sketch" && (s.contours?.count ?? 0) >= 1
            log("convert entities \(s.sketch?.points.count ?? 0) points \(s.contours?.count ?? 0) holes \(ok ? "passed" : "FAILED")")
            log("done")
        }
    }
    /// Direction 1 and 2 Up To Next: a pillar at z = 20 between the demo plate
    /// (top z = 8) and a roof at z = 40 fills both gaps.
    func direction2Stage(log:@escaping(String)->Void,after:@escaping(Double,@escaping()->Void)->Void) {
        var roof = Feature(shape:.rectangle,plane:.top,center:P(0,0),width:64,height:42,offset:40,depth:4)
        roof.label = "Roof"
        var next = part; next.append(roof); commit(next)
        after(2) {
            self.beginDirect(Feature(shape:.circle,plane:.top,center:P(20,0),width:8,offset:20,depth:5),nil)
            after(3) {
                guard let edit = self.direct else { log("FAILED no editor"); return }
                edit.update { $0.endCondition = .upToNext }
                edit.debugDirection2Next()
                after(2) {
                    let f = edit.feature
                    let ok = abs(f.depth-20) < 0.01 && abs((f.depth2 ?? 0)-12) < 0.01 && f.endCondition2 == .upToNext
                    log("direction 2 up to next depth \(f.depth) depth2 \(f.depth2 ?? 0) \(ok ? "passed" : "FAILED")")
                    log("done")
                }
            }
        }
    }
    /// Mirror copy and linear sketch pattern on a fresh sketch: 1 mirror + 2 pattern copies.
    func sketchToolsStage(log:@escaping(String)->Void,after:@escaping(Double,@escaping()->Void)->Void) {
        var loop = Sketch([P(45,30),P(52,30),P(52,36),P(45,36)])
        loop.construction = [Sketch.Centerline(a:P(42,20),b:P(42,50))]
        var step = Feature(plane:.top,offset:12)
        step.sketch = loop; step.sketchOnly = true; step.uid = UUID(); step.label = "Pattern sketch"
        var next = part; next.append(step); commit(next)
        let i = part.count-1
        after(1) {
            self.mirrorCopy(i,across:0)
            self.linearSketchPattern(i,columns:3,rows:1,dx:10,dy:0)
            after(1) {
                let n = self.part[i].contours?.count ?? 0
                log("sketch tools contours \(n) \(n == 3 ? "passed" : "FAILED")")
                log("done")
            }
        }
    }
    /// Rib: a top-plane sketch at z 0 with a centerline across the demo
    /// plate's slot area becomes a rib that runs up to the plate.
    func ribStage(log:@escaping(String)->Void,after:@escaping(Double,@escaping()->Void)->Void) {
        var s = Sketch([P(-40,-40),P(-36,-40),P(-36,-36),P(-40,-36)])
        s.construction = [Sketch.Centerline(a:P(-20,30),b:P(20,30))]
        var step = Feature(plane:.top,offset:-20)
        step.sketch = s; step.sketchOnly = true; step.uid = UUID(); step.label = "Rib sketch"
        var next = part; next.append(step); commit(next)
        let i = part.count-1
        let before = canvas.volume
        after(2) {
            self.feature(from:i,.rib)
            after(3) {
                guard let edit = self.direct else { log("FAILED no editor"); return }
                let f = edit.feature
                // Up to next is resolved on rebuild: read the resolved depth.
                let depth = (self.part+[f]).supported()?.steps.last?.depth ?? f.depth
                log("rib depth \(depth) end \(f.endCondition?.rawValue ?? "blind") \(f.rib != nil && abs(abs(depth)-20) < 0.01 ? "passed" : "FAILED")")
                // Rib draft through the editor (Draft = 3°): 3 thick at the
                // sketch plane, 3+2·tan3°·20 at the part.
                edit.enableDraft()
                after(2) {
                    let drafted = edit.feature
                    edit.apply()
                    after(3) {
                        let added = self.canvas.volume-before
                        let wide = 3+2*tan(Float(3)*Float.pi/180)*abs(drafted.depth)
                        let expected = 40*(3+wide)/2*abs(drafted.depth)
                        log(String(format:"rib draft %g° added %.1f mm³ expected %.1f %@",drafted.draft ?? 0,added,expected,drafted.draft == 3 && abs(added-expected) < 10 ? "passed" : "FAILED"))
                        // Parallel to sketch: a second rib on the same sketch,
                        // 40 long, 10 reach, 3 thick about the plane = 1200 mm³,
                        // less where it overlaps the drafted rib (its half-width
                        // 1.5+tan3°·s over the 1.5 mm above the plane).
                        let before2 = self.canvas.volume
                        self.feature(from:i,.rib)
                        after(3) {
                            guard let e2 = self.direct else { log("FAILED no editor"); return }
                            e2.setRibParallel(true)
                            after(2) {
                                let par = e2.feature
                                e2.apply()
                                after(3) {
                                    let added2 = self.canvas.volume-before2
                                    let overlap = 40*(1.5*1.5+tan(Float(3)*Float.pi/180)*1.5*1.5/2)
                                    log(String(format:"parallel rib reach %g added %.1f mm³ expected %.1f %@",par.ribReach ?? 0,added2,1200-overlap,par.ribReach == 10 && abs(added2-(1200-overlap)) < 2 ? "passed" : "FAILED"))
                                    // Open sketch → Revolved boss makes a Thin-Revolve.
                                    var open = Sketch()
                                    open.construction = [Sketch.Centerline(a:P(80,0),b:P(80,10)),Sketch.Centerline(a:P(80,10),b:P(90,10))]
                                    var step = Feature(plane:.front)
                                    step.sketch = open; step.sketchOnly = true; step.uid = UUID(); step.label = "Open sketch"
                                    var next = self.part; next.append(step); self.commit(next)
                                    let k = self.part.count-1
                                    let before3 = self.canvas.volume
                                    after(2) {
                                        self.feature(from:k,.revolve)
                                        after(2) {
                                            guard let e3 = self.direct else { log("thin revolve FAILED no editor"); log("done"); return }
                                            let thin = e3.feature
                                            e3.apply()
                                            after(3) {
                                                let added3 = self.canvas.volume-before3
                                                let ok = thin.rib == 2 && thin.revolution == 360 && thin.label == "Thin-Revolve" && added3 > 1000
                                                log(String(format:"open sketch thin revolve added %.1f mm³ %@",added3,ok ? "passed" : "FAILED"))
                                                log("done")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    /// Thin Feature: a 30 × 20 boss, 10 tall, wall 2 adds (600 − 416)·10 = 1840 mm³.
    func thinStage(log:@escaping(String)->Void,after:@escaping(Double,@escaping()->Void)->Void) {
        let before = canvas.volume
        beginDirect(Feature(shape:.rectangle,plane:.top,center:P(0,60),width:30,height:20,offset:0,depth:10),nil)
        after(3) {
            guard let edit = self.direct else { log("FAILED no editor"); return }
            edit.update { $0.thin = 2 }
            after(2) {
                edit.apply()
                after(2) {
                    let added = self.canvas.volume-before
                    log(String(format:"thin feature added %.1f mm³ %@",added,abs(added-1840) < 5 ? "passed" : "FAILED"))
                    log("done")
                }
            }
        }
    }
    /// Up to body: a separate roof body at z 40 and a separate shelf at
    /// z 28; a boss at z 20 chosen to stop at the roof gets depth 20.
    func upToBodyStage(log:@escaping(String)->Void,after:@escaping(Double,@escaping()->Void)->Void) {
        let shelfID = UUID(), roofID = UUID()
        var shelf = Feature(shape:.rectangle,plane:.top,center:P(20,0),width:20,height:20,offset:28,depth:3)
        shelf.uid = shelfID; shelf.body = shelfID; shelf.label = "Shelf"
        var roof = Feature(shape:.rectangle,plane:.top,center:P(0,0),width:64,height:42,offset:40,depth:4)
        roof.uid = roofID; roof.body = roofID; roof.label = "Roof"
        var next = part; next += [shelf,roof]; commit(next)
        after(2) {
            self.beginDirect(Feature(shape:.circle,plane:.top,center:P(20,0),width:8,offset:20,depth:5),nil)
            after(3) {
                guard let edit = self.direct else { log("FAILED no editor"); return }
                let names = edit.bodyTargets.map(\.name)
                guard let roofTarget = edit.bodyTargets.first(where:{ $0.id == roofID }) else { log("FAILED targets \(names)"); return }
                edit.upToBody(roofTarget.id)
                after(2) {
                    let f = edit.feature
                    let ok = abs(f.depth-20) < 0.01 && f.endCondition == .upToBody && names.count == 3
                    log("up to body targets \(names) depth \(f.depth) \(ok ? "passed" : "FAILED")")
                    log("done")
                }
            }
        }
    }
    /// Revolve a sketch about its centerline at x = 60 (front plane): a tube of radii 3 and 5.
    func revolveStage(log:@escaping(String)->Void,after:@escaping(Double,@escaping()->Void)->Void) {
        var sketch = Sketch([P(63,0),P(65,0),P(65,4),P(63,4)])
        sketch.construction = [Sketch.Centerline(a:P(60,-5),b:P(60,10))]
        var step = Feature(plane:.front)
        step.sketch = sketch; step.sketchOnly = true; step.uid = UUID(); step.label = "Revolve sketch"
        var next = part; next.append(step); commit(next)
        let i = part.count-1
        let before = canvas.volume
        after(2) {
            self.feature(from:i,.revolve)
            after(3) {
                guard let edit = self.direct else { log("FAILED no editor"); return }
                // The Revolve PropertyManager shows on wide screens; a half
                // turn set through it halves the ring.
                let wide = self.view.safeAreaLayoutGuide.layoutFrame.width > 740
                log("revolve panel \(edit.propertyPanel != nil ? "shown" : "missing") \(wide == (edit.propertyPanel != nil) ? "passed" : "FAILED")")
                edit.update { $0.revolution = 180 }
                after(ProcessInfo.processInfo.arguments.contains("-MeshWorksHOLD") ? 12 : 2) {
                edit.apply()
                after(4) {
                    let f = self.part.last!
                    let added = self.canvas.volume-before
                    let ok = f.revolveAxis == 0 && f.revolution == 180 && abs(added-Float.pi*16*4/2) < 3
                    log("revolve about centerline axis \(String(describing:f.revolveAxis)) added \(added) \(ok ? "passed" : "FAILED")")
                    log("done")
                }
                }
            }
        }
    }
    /// Stage 8: measure origin → plane-sketch corner, then set ΔX = 20 mm.
    func measureStage(log:@escaping(String)->Void,after:@escaping(Double,@escaping()->Void)->Void) {
        measurePart()
        after(5) {
            guard let tool = self.rulerTool,
                  let sketch = self.part.lastIndex(where:\.isSketch),
                  let origin = tool.snaps.first(where:{ $0.kind == .origin && $0.owner == nil }),
                  let corner = tool.snaps.filter({ $0.owner == sketch && $0.kind == .corner }).max(by:{ $0.point.x+$0.point.y < $1.point.x+$1.point.y }) else {
                log("FAILED no snaps"); return
            }
            let counts = Dictionary(grouping:tool.snaps,by:\.kind).mapValues(\.count)
            log("stage 8 snaps corner \(counts[.corner] ?? 0) mid \(counts[.midpoint] ?? 0) center \(counts[.center] ?? 0)")
            tool.add(MeasurePick(kind:.point(.origin),point:origin.point,owner:nil,label:origin.label))
            tool.add(MeasurePick(kind:.point(.corner),point:corner.point,owner:sketch,label:corner.label))
            after(6) {
                let before = self.part[sketch].center.x
                let dx = corner.point.x
                tool.apply(.x,value:20,target:sketch)
                after(4) {
                    let moved = self.part[sketch].center.x-before
                    let ok = abs(moved-(20-dx)) < 0.001
                    log("stage 8 measure set ΔX moved sketch \(moved) \(ok ? "passed" : "FAILED")")
                    log("done")
                }
            }
        }
    }
    /// Stage 7: variable → bind plate depth with =expr → change variable.
    func equationStage(log:@escaping(String)->Void,after:@escaping(Double,@escaping()->Void)->Void) {
        if let problem = setVariables([Variable(name:"thick",expression:"8")]) { log("FAILED \(problem)"); return }
        after(4) {
            guard let i = self.part.firstIndex(where:{ !$0.isReference }) else { log("FAILED no feature"); return }
            self.edit(self.part[i],i)
            after(3) {
                guard let direct = self.direct else { log("FAILED no editor"); return }
                direct.enter("=thick*1.5",for:.depth)
                direct.apply()
                after(4) {
                    let bound = self.part[i].bindings?["depth"] == "thick*1.5" && self.part[i].depth == 12
                    _ = self.setVariables([Variable(name:"thick",expression:"4")])
                    after(4) {
                        let ok = bound && self.part[i].depth == 6
                        log("stage 7 bound depth \(self.part[i].depth) \(ok ? "passed" : "FAILED")")
                        // In an inch document "=thick*0.1" (thick = 4) is 0.4 in = 10.16 mm.
                        let savedUnits = DocumentUnits.current
                        DocumentUnits.current.length = .inches
                        self.edit(self.part[i],i)
                        after(3) {
                            guard let d2 = self.direct else { log("FAILED no editor"); return }
                            d2.enter("=thick*0.1",for:.depth)
                            d2.apply()
                            after(4) {
                                DocumentUnits.current = savedUnits
                                let inch = abs(abs(self.part[i].depth)-10.16) < 0.01 && self.part[i].bindingUnit == 25.4
                                log("stage 7 inch-bound depth \(self.part[i].depth) \(inch ? "passed" : "FAILED")")
                                self.openEquations()
                                after(5) {
                                    self.presentedViewController?.dismiss(animated:false)
                                    self.measureStage(log:log,after:after)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    /// Stage 6: offset plane → sketch on it → boss → move plane.
    func planeStage(log:@escaping(String)->Void,after:@escaping(Double,@escaping()->Void)->Void) {
        var plane = Feature(plane:.top,offset:30)
        plane.planeOnly = true
        plane.uid = UUID()
        var next = part
        next.append(plane)
        commit(next)
        after(4) {
            let i = self.part.count-1
            guard let base = self.planeBase(i) else { log("FAILED no plane"); return }
            self.newSketch(base:base)
            after(5) {
                guard let nav = self.presentedViewController as? UINavigationController,
                      let editor = nav.viewControllers.first as? SketchEditor else { log("FAILED no plane sketch editor"); return }
                editor.done?(Sketch([P(-5,-5),P(5,-5),P(5,5),P(-5,5)]))
                after(4) {
                    self.feature(from:self.part.count-1,.boss)
                    after(4) {
                        self.direct?.apply()
                        after(4) {
                            let top = self.canvas.faces.bounds.high.z
                            var moved = self.part
                            moved[i].offset = 40
                            self.commit(moved)
                            after(4) {
                                let shift = self.canvas.faces.bounds.high.z-top
                                let ok = abs(top-40) < 0.01 && abs(shift-10) < 0.01
                                log("stage 6 plane top \(top) moved \(shift) \(ok ? "passed" : "FAILED")")
                                guard let base = self.planeBase(i), let child = Editor.offsetPlane(from:base,distance:5) else { log("FAILED child plane"); return }
                                var chained = self.part
                                chained.append(child)
                                chained[i].offset = 50
                                self.commit(chained)
                                after(4) {
                                    let z = self.part.supported()?.steps.last?.offset ?? 0
                                    let drawn = self.canvas.planeLines.contains { abs($0.0.z-55) < 0.01 }
                                    log("stage 6b linked plane at \(z) \(abs(z-55) < 0.01 && drawn ? "passed" : "FAILED")")
                                    guard let b2 = self.planeBase(i), let tilted = Editor.angledPlane(from:b2,degrees:90,hinge:0,aboutY:false,title:"check") else { log("FAILED angle plane"); return }
                                    var withAngle = self.part
                                    withAngle.append(tilted)
                                    withAngle[i].offset = 60
                                    self.commit(withAngle)
                                    after(4) {
                                        let r = self.part.supported()?.steps.last
                                        let zz = r?.map(.zero).z ?? 0, nz = r?.axis.z ?? 1
                                        log("stage 6c angle plane origin z \(zz) normal z \(nz) \(abs(zz-60) < 0.01 && abs(nz) < 1e-3 ? "passed" : "FAILED")")
                                        self.equationStage(log:log,after:after)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    /// Scripted design-tree walkthrough for device verification (`-TreeCheck`).
    /// Each stage waits so the screen can be captured from the Mac.
    func treeCheck() {
        func log(_ s:String) { print("MeshWorks: tree check ·",s); fflush(stdout) }
        func after(_ t:Double,_ body:@escaping()->Void) { DispatchQueue.main.asyncAfter(deadline:.now()+t,execute:body) }
        guard let spare = part.lastIndex(where:\.isSketch), let slot = part.firstIndex(where:\.isSketch) else { log("FAILED no sketches"); return }
        let before = canvas.volume
        log("stage 1 extrude \(treeName(spare)) volume \(before)")
        feature(from:spare,.boss)
        after(6) {
            guard let direct = self.direct else { log("FAILED no extrude editor"); return }
            direct.apply()
            after(4) {
                let ok = self.part.last?.profile == self.part[spare].uid && self.canvas.volume > before + 1
                log("stage 2 extruded \(self.part.count) steps volume \(self.canvas.volume) \(ok ? "passed" : "FAILED")")
                let cutVolume = self.canvas.volume
                self.editSketch(slot)
                after(6) {
                    guard let nav = self.presentedViewController as? UINavigationController,
                          let editor = nav.viewControllers.first as? SketchEditor,
                          var sketch = self.part[slot].placedSketch else { log("FAILED no sketch editor"); return }
                    // Lengthen the slot: move the right-hand points 6 mm in +X.
                    for k in sketch.points.indices where sketch.points[k].x > 0 { sketch.points[k].x += 6 }
                    editor.done?(sketch)
                    after(5) {
                        let linked = self.part.first { $0.profile == self.part[slot].uid }
                        let ok = self.part[slot].sketch != nil && self.canvas.volume < cutVolume - 1 && linked != nil
                        log("stage 3 edited \(self.treeName(slot)) volume \(self.canvas.volume) \(ok ? "passed" : "FAILED")")
                        self.toggleSketchVisibility(slot)
                        after(4) {
                            let ok = self.canvas.volume > cutVolume
                            log("stage 4 hid \(self.treeName(slot)) volume \(self.canvas.volume) \(ok ? "passed" : "FAILED")")
                            self.toggleSketchVisibility(slot)
                            after(4) {
                                let solidVolume = self.canvas.volume
                                self.editContour(spare,nil)
                                after(6) {
                                    guard let nav = self.presentedViewController as? UINavigationController,
                                          let editor = nav.viewControllers.first as? SketchEditor else { log("FAILED no contour editor"); return }
                                    var hole = Sketch([P(3,0),P(-3,0)])
                                    hole.edges[0].arc = .init(radius:3,clockwise:false)
                                    hole.edges[1].arc = .init(radius:3,clockwise:false)
                                    editor.done?(hole)
                                    after(5) {
                                        let removed = solidVolume-self.canvas.volume
                                        let ok = (270...290).contains(removed) && self.part[spare].contours?.count == 1
                                        log("stage 5 contour hole removed \(removed) mm³ \(ok ? "passed" : "FAILED")")
                                        self.planeStage(log:log,after:after)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
#endif

extension Editor {
    var variableList:[Variable] { part.first(where:\.isEquations)?.variables ?? [] }
    func variableValues() -> [String:Double]? { try? variableList.values() }
    /// Replace the part's global variables, keeping a single Equations step first.
    func setVariables(_ variables:[Variable]) -> String? {
        do { _ = try variables.values() } catch { return error.localizedDescription }
        var next = part
        if let i = next.firstIndex(where:\.isEquations) {
            if variables.isEmpty { next.remove(at:i) } else { next[i].variables = variables }
        } else if !variables.isEmpty {
            var step = Feature()
            step.variables = variables
            step.uid = UUID()
            next.insert(step,at:0)
        }
        guard next.supported() != nil else { return "A bound dimension uses a variable that is missing or gives an unsupported value." }
        commit(next)
        return nil
    }
    func openEquations() {
        let editor = EquationsEditor(self)
        let nav = UINavigationController(rootViewController:editor)
        nav.overrideUserInterfaceStyle = .light
        nav.modalPresentationStyle = .formSheet
        present(nav,animated:true)
    }
    /// Steps with dimensions bound to equations, for the Equations editor.
    var boundDimensions:[(step:String,key:String,expression:String)] {
        part.indices.flatMap { i in (part[i].bindings ?? [:]).sorted { $0.key < $1.key }.map { (treeName(i),$0.key,$0.value) } }
    }
}

extension Editor {
    /// Use an open centerline sketch as loft i's guide curve: its points
    /// read as (half-width, height) — draw it on the Front plane.
    func askGuide(_ i:Int,depth:Bool) {
        let candidates = part.indices.filter { part[$0].isSketch && part[$0].sketch?.isOpen == true }
        guard !candidates.isEmpty else {
            message("Draw a guide first: a new sketch on the \(depth ? "Right" : "Front") plane with centerlines tracing the loft's side (horizontal = half-\(depth ? "depth" : "width"), vertical = height), then choose this again.")
            return
        }
        let a = UIAlertController(title:depth ? "Depth guide" : "Width guide",message:"Choose an open sketch. Its centerlines give the loft's half-\(depth ? "depth" : "width") at each height.",preferredStyle:.actionSheet)
        for k in candidates {
            a.addAction(UIAlertAction(title:part[k].label ?? part[k].name,style:.default) { [weak self] _ in
                guard let self, let lines = part[k].sketch?.construction else { return }
                var pts = [P]()
                for p in lines.flatMap({ [$0.a,$0.b] }).sorted(by:{ $0.y < $1.y }) where !pts.contains(where:{ length($0-P(abs(p.x),p.y)) < 0.01 }) {
                    pts.append(P(abs(p.x),p.y))
                }
                var next = part
                if depth { next[i].guideY = pts } else { next[i].guide = pts }
                guard next[i].valid else { message("That sketch can't guide this loft: it needs at least two points away from the centre line, spanning some height."); return }
                commit(next)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.popoverPresentationController?.sourceView = actions
        present(a,animated:true)
    }
}

extension Editor {
    /// Copy feature i to a sketch's points, or fill a closed sketch with a grid.
    func askSketchPattern(_ i:Int,fill:Bool) {
        let candidates = part.indices.filter { k in
            k != i && part[k].isSketch && (fill ? part[k].sketch?.isOpen != true : !part[k].patternTargets.isEmpty)
        }
        guard !candidates.isEmpty else {
            message(fill ? "Draw a closed sketch for the region to fill first." : "Draw a sketch first: its centerline endpoints (or its corners) become the copy positions.")
            return
        }
        let a = UIAlertController(title:fill ? "Fill pattern" : "Sketch-driven pattern",message:fill ? "Choose the region to fill." : "Choose the sketch whose points get a copy.",preferredStyle:.actionSheet)
        for k in candidates {
            a.addAction(UIAlertAction(title:part[k].label ?? part[k].name,style:.default) { [weak self] _ in
                guard let self else { return }
                if fill { askFill(i,region:k) } else { applyPattern(i,points:part[k].patternTargets) }
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        a.popoverPresentationController?.sourceView = actions
        present(a,animated:true)
    }
    private func askFill(_ i:Int,region k:Int) {
        let a = UIAlertController(title:"Fill pattern",message:"Spacing between copies and the clear margin from the region's edge (mm).",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Spacing (mm)"; $0.text = "10"; $0.keyboardType = .decimalPad }
        a.addTextField { $0.placeholder = "Margin (mm)"; $0.text = "3"; $0.keyboardType = .decimalPad }
        func run(_ stagger:Bool) {
            let values = (a.textFields ?? []).map { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) }
            guard values.count == 2, let pitch = values[0], let margin = values[1], pitch >= 0.5, margin >= 0 else { message("Enter a spacing of at least 0.5 mm and a margin of 0 or more."); return }
            applyPattern(i,points:part[k].fillTargets(pitch:pitch,margin:margin,stagger:stagger))
        }
        a.addAction(UIAlertAction(title:"Square grid",style:.default) { _ in run(false) })
        a.addAction(UIAlertAction(title:"Staggered",style:.default) { _ in run(true) })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    /// Evenly spaced copies along a sketch's centerline path (or outline).
    func askCurvePattern(_ i:Int) {
        let candidates = part.indices.filter { k in k != i && part[k].isSketch && part[k].sketch != nil }
        guard !candidates.isEmpty else { message("Draw the path first: a sketch with connected centerlines (or a closed outline)."); return }
        let a = UIAlertController(title:"Pattern along curve",message:"Total number of instances, spaced evenly from the path's start. Put the feature at the start of the path.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Instances"; $0.text = "6"; $0.keyboardType = .numberPad }
        for k in candidates {
            a.addAction(UIAlertAction(title:part[k].label ?? part[k].name,style:.default) { [weak self,weak a] _ in
                guard let self else { return }
                guard let n = Int(a?.textFields?.first?.text ?? ""), (2...(PatternLayout.limit*3+1)).contains(n) else { message("Enter 2 to \(PatternLayout.limit*3+1) instances."); return }
                applyPattern(i,points:part[k].curveTargets(count:n))
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    /// SolidWorks Table Driven Pattern: copies at typed X, Y offsets.
    func askTablePattern(_ i:Int) {
        let a = UIAlertController(title:"Table driven pattern",message:"One copy per \"X, Y\" offset (mm) from the feature, on its sketch plane. Separate rows with ;",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "e.g. 20, 0; 0, 15; 20, 15"; $0.text = "20, 0; 0, 15; 20, 15"; $0.keyboardType = .numbersAndPunctuation }
        a.addAction(UIAlertAction(title:"Pattern",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            guard let offsets = PatternTable.parse(a?.textFields?.first?.text ?? "") else { message("Enter rows of two numbers, like 20, 0; 0, 15."); return }
            let o = part[i].pathOrigin
            applyPattern(i,points:[P(o.x,o.y)]+offsets.map { P(o.x,o.y)+$0 })
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    private func applyPattern(_ i:Int,points:[P]) {
        // The feature keeps its place; copies go to the other points.
        let origin = part[i].pathOrigin
        let others = points.filter { length($0-P(origin.x,origin.y)) > 0.01 }
        guard !others.isEmpty else { message("No positions to copy to."); return }
        guard others.count <= PatternLayout.limit*3 else { message("That gives \(others.count+1) copies; the limit is \(PatternLayout.limit*3+1). Use a larger spacing."); return }
        var next = part
        next[i].editPattern { $0.points = others; $0.skipped = [] }
        guard next[i].valid else { message("That pattern isn't valid for this feature."); return }
        commit(next)
    }
}

extension Editor {
    /// Text as a sketch step (letters are separate loops, counters holes)
    /// on the picked face or the current plane. Extrude it to emboss, or
    /// as a cut to engrave.
    func askTextSketch() {
        let a = UIAlertController(title:"Text sketch",message:"Letters become sketch outlines you can extrude (emboss) or cut (engrave).",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Text"; $0.autocapitalizationType = .allCharacters }
        a.addTextField { $0.placeholder = "Letter height (mm)"; $0.text = "10"; $0.keyboardType = .decimalPad }
        for (title,font) in [("Bold",SketchText.fonts[0]),("Regular",SketchText.fonts[1]),("Monospace",SketchText.fonts[3])] {
            a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                guard let self else { return }
                let text = a?.textFields?[0].text ?? ""
                guard let height = Float((a?.textFields?[1].text ?? "").replacingOccurrences(of:",",with:".")), height >= 1, height <= 1000 else { message("Enter a letter height from 1 to 1000 mm."); return }
                let loops = SketchText.loops(text,height:height,font:font).sorted { abs($0.signedArea) > abs($1.signedArea) }
                guard let first = loops.first else { message("Type up to 40 characters to make a text sketch."); return }
                var step = faceStart ?? Feature(plane:plane)
                if faceStart != nil { step.center = .zero; step.angle = 0 }
                step.sketch = first
                step.contours = loops.count > 1 ? Array(loops.dropFirst()) : nil
                step.sketchOnly = true
                step.uid = UUID()
                step.body = nil
                step.cut = false
                step.label = "Text “\(text.prefix(20))”"
                guard step.valid else { message("That text couldn't become a sketch. Try a larger height or another font."); return }
                var next = part
                next.append(step)
                faceStart = nil
                commit(next)
                canvas.selected = next.count-1
                bars()
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Smooth dome over the far end of extrusion i.
    func askDome(_ i:Int) {
        let a = UIAlertController(title:"Dome",message:"Raise the top of this extrusion into a smooth dome. Height above the current top:",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Height (mm)"; $0.text = "5"; $0.keyboardType = .decimalPad }
        a.addAction(UIAlertAction(title:"Add dome",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            guard let h = Float((a?.textFields?.first?.text ?? "").replacingOccurrences(of:",",with:".")), h > 0, h <= 5000 else { message("Enter a height above 0 mm."); return }
            var next = part
            next[i].dome = h
            guard next[i].valid else { message("Dome works on a plain extrusion growing upward (no draft, shell, thin wall or fillets on it, and no holes in the profile)."); return }
            commit(next)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Colour faces by draft against a pull direction: green has at least
    /// the angle toward the pull, red away from it, yellow needs draft.
    func askDraftAnalysis() {
        let a = UIAlertController(title:"Draft analysis",message:"Minimum draft angle and pull direction. Green faces release toward the pull, red away from it, yellow are steeper than the angle.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Draft angle (°)"; $0.text = "1"; $0.keyboardType = .decimalPad }
        for (title,pull) in [("Pull up (+Z)",V(0,0,1)),("Pull down (−Z)",V(0,0,-1)),("Pull along +Y",V(0,1,0)),("Pull along +X",V(1,0,0))] {
            a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                guard let self else { return }
                guard let deg = Float((a?.textFields?.first?.text ?? "").replacingOccurrences(of:",",with:".")), deg >= 0, deg < 90 else { message("Enter an angle from 0 to 89°."); return }
                canvas.analysis = .draft(pull:pull,degrees:deg)
                bars()
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Base flange from an open centerline sketch (its path is the sheet's
    /// mid-plane), or edit an existing one's parameters.
    func askSheetMetal(from sketchIndex:Int? = nil,editing:Int? = nil) {
        let current = editing.flatMap { part[$0].sheet }
        let path: [P]
        if let current { path = current.path }
        else if let k = sketchIndex, let chain = part[k].sketch?.chainedPath { path = chain }
        else { message("Sheet metal needs a sketch of connected centerlines (no branches or gaps) tracing the sheet's profile."); return }
        let a = UIAlertController(title:"Sheet metal",message:"The centerlines are the middle of the sheet. Width is how far it extends out of the sketch plane.",preferredStyle:.alert)
        let defaults = [current.map { String(format:"%g",$0.thickness) } ?? "2",
                        current.map { String(format:"%g",$0.radius) } ?? "2",
                        editing.map { String(format:"%g",abs(part[$0].depth)) } ?? "20",
                        current.map { String(format:"%g",$0.kFactor) } ?? "0.44"]
        for (k,title) in ["Thickness (mm)","Inside bend radius (mm)","Width (mm)","K-factor (0–1)"].enumerated() {
            a.addTextField { $0.placeholder = title; $0.text = defaults[k]; $0.keyboardType = .decimalPad }
        }
        a.addAction(UIAlertAction(title:editing == nil ? "Create" : "Update",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let v = (a?.textFields ?? []).map { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) }
            guard v.count == 4, let t = v[0], let r = v[1], let w = v[2], let k = v[3], w > 0, w <= 5000 else { message("Enter numbers for all four values."); return }
            let spec = SheetMetal(path:path,thickness:t,radius:r,kFactor:k)
            guard spec.valid, let loop = spec.outline else { message("Those values don't fit this profile: each straight part must be longer than the bends at its ends (try a smaller radius or thickness)."); return }
            var next = part
            if let i = editing {
                next[i].sheet = spec; next[i].sketch = Sketch(loop); next[i].depth = w
                guard next[i].valid else { message("That sheet can't be built."); return }
            } else if let s = sketchIndex {
                var f = part[s]
                f.sketchOnly = nil; f.picture = nil; f.sketch = Sketch(loop); f.contours = nil
                f.depth = w; f.cut = false; f.uid = UUID(); f.sheet = spec
                f.label = "Base flange"
                guard f.valid else { message("That sheet can't be built."); return }
                next.append(f)
            }
            commit(next)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    func shareFlatPattern(_ i:Int) {
        guard let sheet = part[i].sheet else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(part[i].label ?? "Sheet") flat pattern.dxf")
        do {
            try sheet.flatDXF(width:abs(part[i].depth)).write(to:url,options:.atomic)
            let sheetView = UIActivityViewController(activityItems:[url],applicationActivities:nil)
            sheetView.popoverPresentationController?.sourceView = actions
            present(sheetView,animated:true)
        } catch { message(error.localizedDescription) }
    }
}

extension Editor {
    /// Sweep a standard profile along a centerline sketch (mitred corners).
    func askWeldment(from k:Int) {
        if let points = part[k].sketch3DPath?.points {
            let pick = UIAlertController(title:"Structural member",message:"Profile type",preferredStyle:.actionSheet)
            for kind in WeldProfile.Kind.allCases {
                pick.addAction(UIAlertAction(title:kind.rawValue,style:.default) { [weak self] _ in self?.askWeldSize(kind,path:[],sketch:k,points3D:points) })
            }
            pick.addAction(UIAlertAction(title:"Cancel",style:.cancel))
            pick.popoverPresentationController?.sourceView = actions
            present(pick,animated:true)
            return
        }
        guard let raw = part[k].sketch?.chainedPath else { message("Structural members follow connected centerlines (no branches or gaps). Draw the frame's centre lines first."); return }
        let f = part[k], t = f.angle * .pi/180
        let path = raw.map { f.center+P(cos(t)*$0.x-sin(t)*$0.y,sin(t)*$0.x+cos(t)*$0.y) }
        let pick = UIAlertController(title:"Structural member",message:"Profile type",preferredStyle:.actionSheet)
        for kind in WeldProfile.Kind.allCases {
            pick.addAction(UIAlertAction(title:kind.rawValue,style:.default) { [weak self] _ in self?.askWeldSize(kind,path:path,sketch:k) })
        }
        pick.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        pick.popoverPresentationController?.sourceView = actions
        present(pick,animated:true)
    }
    private func askWeldSize(_ kind:WeldProfile.Kind,path:[P],sketch k:Int,points3D:[V]? = nil) {
        let a = UIAlertController(title:kind.rawValue,message:"Size in mm.",preferredStyle:.alert)
        let fields:[(String,String)] = {
            switch kind {
            case .squareTube: return [("Width","25"),("Wall","2")]
            case .rectTube: return [("Width","40"),("Height","20"),("Wall","2")]
            case .pipe: return [("Outside diameter","26.9"),("Wall","2.6")]
            case .bar: return [("Width","25"),("Height","6")]
            case .round: return [("Diameter","12")]
            }
        }()
        for (title,value) in fields { a.addTextField { $0.placeholder = title+" (mm)"; $0.text = value; $0.keyboardType = .decimalPad } }
        a.addAction(UIAlertAction(title:"Create",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let v = (a?.textFields ?? []).compactMap { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) }
            guard v.count == fields.count else { message("Enter every size."); return }
            let profile: WeldProfile
            switch kind {
            case .squareTube: profile = WeldProfile(kind:kind,width:v[0],height:v[0],wall:v[1])
            case .rectTube: profile = WeldProfile(kind:kind,width:v[0],height:v[1],wall:v[2])
            case .pipe: profile = WeldProfile(kind:kind,width:v[0],height:v[0],wall:v[1])
            case .bar: profile = WeldProfile(kind:kind,width:v[0],height:v[1],wall:0)
            case .round: profile = WeldProfile(kind:kind,width:v[0],height:v[0],wall:0)
            }
            let s = part[k]
            // Butt against existing members, in any of the main planes.
            let boxes = part.compactMap(Weldment.box)
            if let points3D {
                let world = Weldment.trimmed3D(path:points3D,against:boxes)
                let steps = Weldment.members(points:world.path,plane:.top,offset:0,profile:profile,label:profile.name,trimStart:world.start,trimEnd:world.end,radius:s.sketch3DPath?.radius ?? 0)
                guard !steps.isEmpty, steps.allSatisfy(\.valid) else { message("That member can't follow this 3D sketch: corners may be too sharp for the profile, or the size is invalid."); return }
                commit(part+steps)
                return
            }
            let world = Weldment.trimmed3D(path:path.map { s.plane.map(V($0.x,$0.y,s.offset)) },against:boxes)
            let trim = (path:world.path.map { w -> P in let l = s.plane.unmap(w); return P(l.x,l.y) },start:world.start,end:world.end)
            let steps = Weldment.members(path:trim.path,plane:s.plane,offset:s.offset,profile:profile,label:profile.name,trimStart:trim.start,trimEnd:trim.end)
            guard !steps.isEmpty, steps.allSatisfy(\.valid) else { message("That member can't follow this path: corners may be too sharp for the profile, or the size is invalid."); return }
            commit(part+steps)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    func shareCutList() {
        let items = part.weldmentCutList
        guard !items.isEmpty else { message("No structural members in this part."); return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Cut list.csv")
        do {
            try Data(Weldment.csv(items).utf8).write(to:url,options:.atomic)
            let sheet = UIActivityViewController(activityItems:[url],applicationActivities:nil)
            sheet.popoverPresentationController?.sourceView = actions
            present(sheet,animated:true)
        } catch { message(error.localizedDescription) }
    }
}

extension Editor {
    /// Add a bent leg at either end of a sheet metal flange.
    func askEdgeFlange(_ i:Int) {
        guard let sheet = part[i].sheet else { return }
        let a = UIAlertController(title:"Edge flange",message:"Length of the new leg and its bend angle (1–150°). A negative angle bends the other way.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Length (mm)"; $0.text = "15"; $0.keyboardType = .decimalPad }
        a.addTextField { $0.placeholder = "Angle (°)"; $0.text = "90"; $0.keyboardType = .numbersAndPunctuation }
        for (title,atEnd) in [("At the end",true),("At the start",false)] {
            a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                guard let self else { return }
                let v = (a?.textFields ?? []).map { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) }
                guard v.count == 2, let len = v[0], let deg = v[1] else { message("Enter a length and an angle."); return }
                guard let next = sheet.addingFlange(atEnd:atEnd,degrees:deg,length:len), let loop = next.outline else {
                    message("That flange doesn't fit: the leg must be longer than the bend, the angle 1–150°, and it mustn't run into the sheet.")
                    return
                }
                var steps = part
                steps[i].sheet = next
                steps[i].sketch = Sketch(loop)
                guard steps[i].valid else { message("That flange can't be built."); return }
                commit(steps)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// 180° hem at either end of a sheet metal flange (replaces one there).
    func askHem(_ i:Int) {
        guard let sheet = part[i].sheet else { return }
        let a = UIAlertController(title:"Hem",message:"Folded-back length and inside radius. Choose the end and which side it folds to (left or right of the sheet's direction at that end).",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Length (mm)"; $0.text = "8"; $0.keyboardType = .decimalPad }
        a.addTextField { $0.placeholder = "Inside radius (mm)"; $0.text = String(format:"%g",max(0.5,sheet.thickness/2)); $0.keyboardType = .decimalPad }
        for (title,atEnd,side) in [("End · fold left",true,Float(1)),("End · fold right",true,-1),("Start · fold left",false,1),("Start · fold right",false,-1)] {
            a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                guard let self else { return }
                let v = (a?.textFields ?? []).map { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) }
                guard v.count == 2, let len = v[0], let r = v[1] else { message("Enter a length and a radius."); return }
                var next = sheet
                next.hems = (sheet.hems ?? []).filter { $0.atEnd != atEnd }+[.init(atEnd:atEnd,length:len,radius:r,side:side)]
                guard next.valid, let loop = next.outline else { message("That hem doesn't fit: it would run into the sheet. Try the other side, a shorter length or a larger radius."); return }
                var steps = part
                steps[i].sheet = next
                steps[i].sketch = Sketch(loop)
                guard steps[i].valid else { message("That hem can't be built."); return }
                commit(steps)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// The angled plane step; linked to the parent when `base` is a
    /// reference plane (it then follows the parent when that moves).
    static func angledPlane(from base:Feature,degrees deg:Float,hinge:Float,aboutY:Bool,title:String) -> Feature? {
        guard var named = base.angledPlane(degrees:deg,hinge:hinge,aboutY:aboutY) else { return nil }
        named.label = String(format:"Plane %g° from %@",deg,title)
        if let parent = base.planeRef {
            named.planeRef = parent
            named.planeDistance = 0
            named.planeAngle = [deg,hinge,aboutY ? 1 : 0]
        }
        return named
    }
    /// Reference plane turned about a line lying in `base` (SolidWorks "At angle").
    func askAngledPlane(from base:Feature,title:String) {
        let a = UIAlertController(title:"Plane at angle",message:"Turn \(title) about a hinge line in it. The line runs along the plane's X or Y axis, offset by the given distance.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Angle (°)"; $0.text = "45"; $0.keyboardType = .numbersAndPunctuation }
        a.addTextField { $0.placeholder = "Hinge offset (mm)"; $0.text = "0"; $0.keyboardType = .numbersAndPunctuation }
        for (label,aboutY) in [("Hinge along X",false),("Hinge along Y",true)] {
            a.addAction(UIAlertAction(title:label,style:.default) { [weak self,weak a] _ in
                guard let self else { return }
                let v = (a?.textFields ?? []).map { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) }
                guard v.count == 2, let deg = v[0], let hinge = v[1], let named = Editor.angledPlane(from:base,degrees:deg,hinge:hinge,aboutY:aboutY,title:title) else {
                    message("Enter an angle within ±180° and a hinge offset within ±5000 mm."); return
                }
                var next = part
                next.append(named)
                commit(next,fit:true)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Reference plane through three typed model points ("x, y, z" each).
    func askThreePointPlane() {
        let a = UIAlertController(title:"Plane through 3 points",message:"Model coordinates in mm as x, y, z. The plane's origin is the first point and its X axis points to the second.",preferredStyle:.alert)
        for (k,value) in ["0, 0, 0","10, 0, 0","0, 10, 0"].enumerated() {
            a.addTextField { $0.placeholder = "Point \(k+1)"; $0.text = value; $0.keyboardType = .numbersAndPunctuation }
        }
        a.addAction(UIAlertAction(title:"Add",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let pts = (a?.textFields ?? []).compactMap { field -> V? in
                let n = (field.text ?? "").split(whereSeparator:{ $0 == "," || $0 == ";" || $0 == " " }).compactMap { Float($0) }
                return n.count == 3 ? V(n[0],n[1],n[2]) : nil
            }
            guard pts.count == 3, var plane = Feature.planeThrough(pts[0],pts[1],pts[2]) else {
                message("Enter three points as x, y, z that don't lie on one line."); return
            }
            plane.label = "Plane (3 points)"
            commit(part+[plane],fit:true)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Flex the body built so far (or edit an existing flex step).
    func askFlex(editing:Int? = nil) {
        guard !canvas.faces.isEmpty || editing != nil else { message("Build a solid first; Flex deforms the body made by the steps before it."); return }
        let current = editing.flatMap { part[$0].flex }
        let a = UIAlertController(title:"Flex",message:"Twist: degrees end to end. Taper: end size in % of the start. Bend: degrees of arc. The deformation runs along the chosen model axis across the whole body.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Amount"; $0.text = current.map { String(format:"%g",$0.amount) } ?? "45"; $0.keyboardType = .numbersAndPunctuation }
        a.addTextField { $0.placeholder = "Axis (X, Y or Z)"; $0.text = ["X","Y","Z"][current?.axis ?? 2]; $0.autocapitalizationType = .allCharacters }
        if current?.mode == .deform, let i = editing { askDeform(editing:i); return }
        for mode in Flex.Mode.allCases where mode != .deform {
            a.addAction(UIAlertAction(title:mode.rawValue,style:.default) { [weak self,weak a] _ in
                guard let self else { return }
                let amount = Float((a?.textFields?.first?.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan
                let axis = ["X","Y","Z"].firstIndex(of:(a?.textFields?.last?.text ?? "Z").trimmingCharacters(in:.whitespaces).uppercased()) ?? 2
                let flex = Flex(mode:mode,amount:amount,axis:axis)
                guard flex.valid else { message("Twist takes ±1080°, taper 1–1000% (not 100), bend ±300° (not 0)."); return }
                var next = part
                if let i = editing { next[i].flex = flex; next[i].label = flex.title }
                else {
                    var step = Feature()
                    step.flex = flex
                    step.uid = UUID()
                    step.label = flex.title
                    if let body = isolatedBody { step.body = body }
                    next.append(step)
                }
                commit(next)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Push or pull the surface around a point with a smooth falloff.
    func askDeform(editing:Int? = nil) {
        let current = editing.flatMap { part[$0].flex }
        let b = canvas.faces.bounds
        let top = canvas.faces.isEmpty ? V.zero : V((b.low.x+b.high.x)/2,(b.low.y+b.high.y)/2,b.high.z)
        let p = current?.point ?? top
        let a = UIAlertController(title:"Point deform",message:"Moves the surface within the radius of the point (model mm), most at the point, along the axis. A negative distance pushes in.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Point x, y, z"; $0.text = String(format:"%g, %g, %g",p.x,p.y,p.z); $0.keyboardType = .numbersAndPunctuation }
        a.addTextField { $0.placeholder = "Radius (mm)"; $0.text = String(format:"%g",current?.radius ?? 10); $0.keyboardType = .decimalPad }
        a.addTextField { $0.placeholder = "Distance (mm)"; $0.text = String(format:"%g",current?.amount ?? 2); $0.keyboardType = .numbersAndPunctuation }
        a.addTextField { $0.placeholder = "Axis (X, Y or Z)"; $0.text = ["X","Y","Z"][current?.axis ?? 2]; $0.autocapitalizationType = .allCharacters }
        a.addAction(UIAlertAction(title:editing == nil ? "Add" : "Update",style:.default) { [weak self,weak a] _ in
            guard let self, let fields = a?.textFields, fields.count == 4 else { return }
            let n = (fields[0].text ?? "").split(whereSeparator:{ $0 == "," || $0 == ";" || $0 == " " }).compactMap { Float($0) }
            let r = Float((fields[1].text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan
            let d = Float((fields[2].text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan
            let axis = ["X","Y","Z"].firstIndex(of:(fields[3].text ?? "Z").trimmingCharacters(in:.whitespaces).uppercased()) ?? 2
            let flex = Flex(mode:.deform,amount:d,axis:axis,point:n.count == 3 ? V(n[0],n[1],n[2]) : nil,radius:r)
            guard flex.valid else { message("Enter a point as x, y, z, a radius of at least 0.5 mm, and a non-zero distance no larger than the radius."); return }
            var next = part
            if let i = editing { next[i].flex = flex; next[i].label = flex.title }
            else {
                var step = Feature()
                step.flex = flex; step.uid = UUID(); step.label = flex.title
                if let body = isolatedBody { step.body = body }
                next.append(step)
            }
            commit(next)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Close both ends of a structural member run with plates.
    func askEndCaps(_ i:Int) {
        guard let profile = part[i].weld, let pts = part[i].sweepPath?.points else { return }
        let a = UIAlertController(title:"End caps",message:"Plate thickness in mm. Caps are flush with the profile's outside and sit beyond the ends of the run.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Thickness (mm)"; $0.text = "3"; $0.keyboardType = .decimalPad }
        a.addAction(UIAlertAction(title:"Add",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let t = Float((a?.textFields?.first?.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan
            let f = part[i]
            let caps = Weldment.endCaps(path:pts.map { P($0.x,$0.y) },plane:f.plane,offset:f.offset,profile:profile,thickness:t)
            guard caps.count == 2, caps.allSatisfy(\.valid) else { message("Enter a thickness from 0.2 to 100 mm."); return }
            commit(part+caps.map { var c = $0; c.body = f.body; return c })
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    private func parseVector(_ text:String?) -> V? {
        let n = (text ?? "").split(whereSeparator:{ $0 == "," || $0 == ";" || $0 == " " }).compactMap { Float($0) }
        return n.count == 3 ? V(n[0],n[1],n[2]) : nil
    }
    private func addReference(_ g:RefGeometry,label:String) {
        var step = Feature()
        step.refGeometry = g
        step.uid = UUID()
        step.label = label
        guard step.valid else { message("Those values are outside the supported range."); return }
        commit(part+[step])
    }
    /// Reference axis through two points.
    func askReferenceAxis() {
        let a = UIAlertController(title:"Reference axis",message:"Through two model points (x, y, z in mm).",preferredStyle:.alert)
        for value in ["0, 0, 0","0, 0, 10"] { a.addTextField { $0.text = value; $0.keyboardType = .numbersAndPunctuation } }
        a.addAction(UIAlertAction(title:"Add",style:.default) { [weak self,weak a] _ in
            guard let self, let p = parseVector(a?.textFields?[0].text), let q = parseVector(a?.textFields?[1].text), length(q-p) > 0.001 else { self?.message("Enter two different points as x, y, z."); return }
            addReference(.axis(origin:p,direction:normalize(q-p)),label:"Axis\(part.filter { $0.refGeometry?.kind == "Axis" }.count+1)")
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    func askReferencePoint() {
        let a = UIAlertController(title:"Reference point",message:"Model coordinates x, y, z in mm.",preferredStyle:.alert)
        a.addTextField { $0.text = "0, 0, 0"; $0.keyboardType = .numbersAndPunctuation }
        a.addAction(UIAlertAction(title:"Add",style:.default) { [weak self,weak a] _ in
            guard let self, let p = parseVector(a?.textFields?.first?.text) else { self?.message("Enter a point as x, y, z."); return }
            addReference(.point(p),label:"Point\(part.filter { $0.refGeometry?.kind == "Point" }.count+1)")
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    /// Coordinate system: origin plus rotations about X, Y, Z (degrees).
    func askCoordinateSystem() {
        let a = UIAlertController(title:"Coordinate system",message:"Origin x, y, z (mm) and rotations about X, Y, Z (degrees).",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Origin"; $0.text = "0, 0, 0"; $0.keyboardType = .numbersAndPunctuation }
        a.addTextField { $0.placeholder = "Rotations"; $0.text = "0, 0, 0"; $0.keyboardType = .numbersAndPunctuation }
        a.addAction(UIAlertAction(title:"Add",style:.default) { [weak self,weak a] _ in
            guard let self, let o = parseVector(a?.textFields?[0].text), let r = parseVector(a?.textFields?[1].text), abs(r).max() <= 360 else { self?.message("Enter an origin and three rotations as x, y, z."); return }
            var pose = Placement(translation:o)
            pose.move(by:.zero,degrees:r)
            addReference(.coordinateSystem(pose),label:"Coordinate System\(part.filter { $0.refGeometry?.kind == "Coordinate System" }.count+1)")
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    /// Sketch base on a coordinate system's XY plane.
    func coordinateSystemBase(_ i:Int) -> Feature? {
        guard part.indices.contains(i), case .coordinateSystem(let pose)? = part[i].refGeometry else { return nil }
        var base = Feature(plane:.top)
        base.frame = pose
        return base
    }
}

extension Editor {
    /// Blend every filleted corner edge from one radius at the start of the
    /// extrusion to another at its end (equal values = constant radius).
    func askVariableFillet(_ i:Int) {
        guard let treatment = part[i].treatment, let sample = treatment.corners.values.first(where:{ $0.kind == .fillet }) else { return }
        let a = UIAlertController(title:"Variable-radius fillet",message:"Radius at the start and at the end of each filleted corner edge. Use the same value for a constant radius.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Start radius (mm)"; $0.text = String(format:"%g",sample.size); $0.keyboardType = .decimalPad }
        a.addTextField { $0.placeholder = "End radius (mm)"; $0.text = String(format:"%g",sample.endSize ?? sample.size*2); $0.keyboardType = .decimalPad }
        a.addAction(UIAlertAction(title:"Apply",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let v = (a?.textFields ?? []).map { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan }
            var next = part
            var t = treatment
            for (k,f) in t.corners where f.kind == .fillet {
                t.corners[k] = Finish(kind:.fillet,size:v[0],endSize:v[0] == v[1] ? nil : v[1])
            }
            next[i].treatment = t
            guard next[i].valid else { message("Those radii don't fit: each must leave room along the neighbouring edges, and rim fillets can't be combined with a variable radius."); return }
            commit(next)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Copy a reference axis into a sketch as a centerline (for revolves,
    /// mirrors and ribs).
    func addAxisCenterline(sketch i:Int,axis j:Int) {
        guard part.indices.contains(i), part.indices.contains(j), case .axis(let o,let d)? = part[j].refGeometry,
              let step = part.supported()?.steps[i] else { return }
        guard let line = step.centerline(throughAxis:o,direction:d) else { message("\(treeName(j)) doesn't lie in this sketch's plane, so it can't become a centerline here."); return }
        var next = part
        if next[i].sketch == nil { next[i].sketch = next[i].placedSketch.map { var s = $0; s.points = s.points.map { $0-next[i].center }; return s } }
        guard next[i].sketch != nil else { return }
        next[i].sketch!.construction = (next[i].sketch!.construction ?? [])+[line]
        guard next[i].valid else { message("That centerline can't be added to this sketch."); return }
        commit(next)
        message("Added \(treeName(j)) as centerline \(next[i].sketch!.construction!.count). Choose it as the revolve axis when revolving this sketch.")
    }
}

extension Editor {
    /// Triangular gusset plates in every corner of a member run.
    func askGussets(_ i:Int) {
        guard let profile = part[i].weld, let pts = part[i].sweepPath?.points else { return }
        guard pts.count >= 3 else { message("This run is straight; gussets go in the corners between members."); return }
        let a = UIAlertController(title:"Gussets",message:"Leg length along each member and plate thickness, in mm. Plates sit inside every corner of the run, centred on the frame.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Leg length (mm)"; $0.text = String(format:"%g",(profile.width*1.5).rounded()); $0.keyboardType = .decimalPad }
        a.addTextField { $0.placeholder = "Thickness (mm)"; $0.text = "5"; $0.keyboardType = .decimalPad }
        a.addAction(UIAlertAction(title:"Add",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let v = (a?.textFields ?? []).map { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan }
            let f = part[i]
            let plates = Weldment.gussets(path:pts.map { P($0.x,$0.y) },plane:f.plane,offset:f.offset,profile:profile,size:v[0],thickness:v[1])
            guard !plates.isEmpty, plates.allSatisfy(\.valid) else { message("Enter a leg length from 1 mm and a thickness from 0.2 to 100 mm; corners must be between about 6° and 177°."); return }
            commit(part+plates.map { var g = $0; g.body = f.body; return g })
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Thicken the picked face (and faces smoothly joined to it) into a new body.
    func askThicken() {
        guard let id = canvas.selected, let hit = pickedLocation, let normal = pickedNormal else { message("Tap a face first."); return }
        let faces = canvas.faces
        guard let start = faces.indices.filter({ faces[$0].id == id && dot(normalize(faces[$0].normal),normalize(normal)) > 0.99 })
                .min(by:{ abs(dot(hit-faces[$0].points[0],normalize(faces[$0].normal))) < abs(dot(hit-faces[$1].points[0],normalize(faces[$1].normal))) }) else {
            message("Couldn't find that face; tap it again."); return
        }
        let patch = faces.smoothPatch(from:start)
        let a = UIAlertController(title:"Thicken",message:"Makes a new body by thickening this face (\(patch.count) facet\(patch.count == 1 ? "" : "s")) along its normal. A negative thickness goes into the part.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Thickness (mm)"; $0.text = "2"; $0.keyboardType = .numbersAndPunctuation }
        a.addAction(UIAlertAction(title:"Thicken",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let t = Float((a?.textFields?.first?.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan
            guard abs(t) <= 1000, let solid = patch.thickened(by:t,id:0) else { message("Enter a non-zero thickness up to 1000 mm."); return }
            var step = Feature()
            step.mesh = solid.flatMap { $0.triangles }
            let uid = UUID()
            step.uid = uid
            step.body = uid
            step.label = String(format:"Thicken %g mm",t)
            guard step.valid else { message("That thickened body is too large to keep."); return }
            faceStart = nil
            commit(part+[step])
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    enum TapReference { case point, axis, planePoint, sketchPoint }
    /// The last tap snapped to a nearby model corner, edge midpoint or
    /// sketch point (within 3% of the model's size).
    func snappedTap() -> (point:V,snapped:Bool)? {
        guard let hit = pickedLocation else { return nil }
        let b = canvas.faces.bounds
        let radius = max(0.5,length(b.high-b.low)*0.03)
        var candidates = part.measureSnaps(names:{ self.treeName($0) }).map(\.point)
        for f in canvas.faces { candidates += f.points }
        return SnapPoint.snapped(hit,to:candidates,radius:radius)
    }
    func referenceFromTap(_ kind:TapReference) {
        guard let (p,snapped) = snappedTap() else { message("Tap a face first."); return }
        let at = String(format:"%.4g, %.4g, %.4g",p.x,p.y,p.z)+(snapped ? " (snapped)" : "")
        var step = Feature()
        step.uid = UUID()
        switch kind {
        case .point:
            step.refGeometry = .point(p)
            step.label = "Point\(part.filter { $0.refGeometry?.kind == "Point" }.count+1)"
        case .axis:
            guard let n = pickedNormal else { return }
            step.refGeometry = .axis(origin:p,direction:normalize(n))
            step.label = "Axis\(part.filter { $0.refGeometry?.kind == "Axis" }.count+1)"
        case .sketchPoint:
            sketchPicks.append(p)
            message("3D sketch point \(sketchPicks.count) at \(at). Tap the next point and add it, or finish from the Origin menu.")
            bars(); return
        case .planePoint:
            planePicks.append(p)
            guard planePicks.count == 3 else {
                message("Point \(planePicks.count) of 3 at \(at). Tap the next point on the model and choose this again.")
                bars(); return
            }
            let pts = planePicks
            planePicks = []
            guard var plane = Feature.planeThrough(pts[0],pts[1],pts[2]) else { message("Those three points lie on one line; start again."); bars(); return }
            plane.label = "Plane (3 points)"
            faceStart = nil
            commit(part+[plane],fit:true)
            return
        }
        guard step.valid else { return }
        commit(part+[step])
        message("Added \(step.label ?? "reference") at \(at).")
    }
}

extension Editor {
    func askNormalPlane(_ i:Int) {
        guard part[i].sketch?.chainedPath != nil, let step = part.supported()?.steps[i] else { message("This needs a sketch of connected centerlines (a path)."); return }
        let a = UIAlertController(title:"Plane normal to path",message:"Where along the centerline path, in % of its length from the start.",preferredStyle:.alert)
        a.addTextField { $0.text = "0"; $0.keyboardType = .decimalPad }
        a.addAction(UIAlertAction(title:"Add",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let pct = Float((a?.textFields?.first?.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan
            guard var plane = step.planeNormalToPath(at:pct/100) else { message("Enter 0 to 100 %."); return }
            plane.label = String(format:"Plane normal at %g%%",pct)
            commit(part+[plane],fit:true)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Flange bent up from the sheet's top or bottom side edge along one leg.
    func askSideFlange(_ i:Int) {
        guard let sheet = part[i].sheet, sheet.flattened != true else { message("Fold the sheet first (Fold · show formed)."); return }
        let legs = sheet.path.count-1
        let a = UIAlertController(title:"Side flange",message:"Leg 1–\(legs) (in drawing order) and flange height in mm. It bends 90° from the side edge with the sheet's radius.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Leg"; $0.text = "1"; $0.keyboardType = .numberPad }
        a.addTextField { $0.placeholder = "Height (mm)"; $0.text = "10"; $0.keyboardType = .decimalPad }
        for (title,top,side) in [("Top edge · left",true,Float(1)),("Top edge · right",true,-1),("Bottom edge · left",false,1),("Bottom edge · right",false,-1)] {
            a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                guard let self, let fields = a?.textFields else { return }
                let leg = (Int(fields[0].text ?? "") ?? 0)-1
                let h = Float((fields[1].text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan
                let f = part[i]
                guard var flange = sheet.sideFlange(leg:leg,height:h,top:top,side:side,width:abs(f.depth),plane:f.plane,offset:f.offset) else {
                    message("That flange doesn't fit: pick a leg 1–\(legs) and a height larger than the bend (radius + thickness)."); return
                }
                flange.body = f.body
                flange.sheetParent = f.uid
                var next = part
                next[i].sheet?.sideTabs = (sheet.sideTabs ?? [])+[.init(leg:leg,height:h,top:top)]
                commit(next+[flange])
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Surface from a sketch's centerline path (extruded or revolved), or edit one.
    func askSurface(from k:Int? = nil,_ kind:SurfaceSpec.Kind = .extrude,editing:Int? = nil) {
        let current = editing.flatMap { part[$0].surface }
        let kind = current?.kind ?? kind
        if let k, part[k].sketch?.chainedPath == nil { message("Surfaces follow connected centerlines (an open path). Draw the curve as centerlines first."); return }
        let a = UIAlertController(title:kind == .extrude ? "Extruded surface" : "Revolved surface",
                                  message:kind == .extrude ? "Distance along the sketch normal (mm)." : "Angle about the sketch's vertical axis (°).",preferredStyle:.alert)
        a.addTextField { $0.text = String(format:"%g",current?.amount ?? (kind == .extrude ? 20 : 360)); $0.keyboardType = .numbersAndPunctuation }
        a.addAction(UIAlertAction(title:editing == nil ? "Create" : "Update",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let v = Float((a?.textFields?.first?.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan
            let spec = SurfaceSpec(kind:kind,amount:v)
            var next = part
            if let i = editing { next[i].surface = spec }
            else if let k {
                var step = part[k]
                step.sketchOnly = nil; step.picture = nil; step.surface = spec
                step.uid = UUID(); step.label = nil; step.body = nil; step.cut = false; step.contours = nil
                next.append(step)
            }
            guard spec.valid, next.last?.valid != false, editing.map({ next[$0].valid }) != false else { message(kind == .extrude ? "Enter a non-zero distance up to 5000 mm." : "Enter a non-zero angle up to 360°."); return }
            commit(next)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    func loftSurface(from i:Int,to j:Int) {
        guard let target = part[j].uid else { return }
        var step = part[i]
        step.sketchOnly = nil; step.picture = nil; step.uid = UUID(); step.label = nil; step.body = nil; step.contours = nil
        step.surface = SurfaceSpec(kind:.loft,amount:0,to:target)
        guard step.valid else { message("Both sketches need connected centerlines."); return }
        commit(part+[step])
    }
}

extension Editor {
    /// Knit every visible surface into a closed solid body (flat open
    /// boundaries are capped); the surfaces are hidden afterwards.
    func knitSurfaces() {
        let sets = part.surfaceSets()
        guard !sets.isEmpty else { message("Show at least one surface first."); return }
        guard let solid = Knit.solid(sets,id:0) else {
            message("Those surfaces don't close up. Knit needs surfaces that meet edge to edge, leaving only flat openings to cap (like a revolved profile's ends).")
            return
        }
        var step = Feature()
        step.mesh = solid.flatMap { $0.triangles }
        let uid = UUID()
        step.uid = uid; step.body = uid; step.label = "Knit"
        guard step.valid else { message("That knitted body is too large to keep."); return }
        var next = part
        for k in next.indices where (next[k].surface != nil || next[k].surfaceMesh != nil) && !next[k].suppressed { next[k].suppressed = true }
        commit(next+[step])
    }
}

extension Editor {
    /// Trim a surface by a default plane at an offset, keeping one side.
    func askTrimSurface(_ i:Int,plane:Plane) {
        let a = UIAlertController(title:"Trim by \(plane.rawValue) plane",message:"Plane offset along its normal (mm). Choose which side of the surface to keep.",preferredStyle:.alert)
        a.addTextField { $0.text = "0"; $0.keyboardType = .numbersAndPunctuation }
        for (title,sign) in [("Keep positive side",Float(1)),("Keep negative side",-1)] {
            a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                guard let self else { return }
                let d = Float((a?.textFields?.first?.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan
                let n = plane.map(V(0,0,1))
                guard d.isFinite, abs(d) < 50000 else { message("Enter a numeric offset."); return }
                var next = part
                next[i].surface?.trim = Datum(point:n*d,normal:n*sign)
                guard next.surfaceFaces().contains(where:{ $0.id == i }) else { message("That trim removes the whole surface; keep the other side or change the offset."); return }
                commit(next)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Hole or slot drawn on the flat blank (x along it, y across), cut
    /// through the sheet whether it's shown folded or flat.
    func askFlatCut(_ i:Int) {
        guard let sheet = part[i].sheet else { return }
        let width = abs(part[i].depth)
        let a = UIAlertController(title:"Cut on flat pattern",message:String(format:"Centre X (0–%.1f along the blank) and Y (0–%.1f across), then size. Cuts may cross bends and hems.",sheet.flatLength,width),preferredStyle:.alert)
        for (p,v) in [("Centre X (mm)","10"),("Centre Y (mm)",String(format:"%g",width/2)),("Width or diameter (mm)","4"),("Height (mm, rectangles)","4")] {
            a.addTextField { $0.placeholder = p; $0.text = v; $0.keyboardType = .numbersAndPunctuation }
        }
        for round in [false,true] {
            a.addAction(UIAlertAction(title:round ? "Round hole" : "Rectangular cut",style:.default) { [weak self,weak a] _ in
                guard let self, let fields = a?.textFields else { return }
                let v = fields.map { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan }
                guard v.allSatisfy(\.isFinite), v[2] > 0.1, round || v[3] > 0.1 else { message("Enter numeric centre and size."); return }
                let c = P(v[0],v[1])
                let loop:[P] = round ? (0..<32).map { k in let t = Float(k)/32*2*Float.pi; return c+P(cos(t),sin(t))*(v[2]/2) }
                                     : [c+P(-v[2]/2,-v[3]/2),c+P(v[2]/2,-v[3]/2),c+P(v[2]/2,v[3]/2),c+P(-v[2]/2,v[3]/2)]
                let span = Float(0)...sheet.flatLength
                guard loop.allSatisfy({ (0...width).contains($0.y) && span.contains($0.x) }) else {
                    message(String(format:"That cut runs off the blank. Keep X within %.1f–%.1f.",span.lowerBound,span.upperBound)); return
                }
                var next = part
                next[i].sheet?.flatCuts = (sheet.flatCuts ?? [])+[loop]
                commit(next)
            })
        }
        if sheet.flatCuts?.isEmpty == false {
            a.addAction(UIAlertAction(title:"Remove all flat cuts",style:.destructive) { [weak self] _ in
                guard let self else { return }
                var next = part; next[i].sheet?.flatCuts = nil; commit(next)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Two taps: the first face, then the second; then ask the radius.
    func faceFilletTap() {
        guard let id = canvas.selected, let hit = pickedLocation, let normal = pickedNormal else { message("Tap a face first."); return }
        let faces = canvas.faces
        guard let start = faces.indices.filter({ faces[$0].id == id && dot(normalize(faces[$0].normal),normalize(normal)) > 0.99 })
                .min(by:{ abs(dot(hit-faces[$0].points[0],normalize(faces[$0].normal))) < abs(dot(hit-faces[$1].points[0],normalize(faces[$1].normal))) }) else {
            message("Couldn't find that face; tap it again."); return
        }
        let patch = faces.smoothPatch(from:start)
        let points = patch.flatMap(\.points), normals = patch.map(\.normal)
        guard let first = filletFace else {
            filletFace = (points,hit,normal,id,normals)
            message("First face picked. Tap the second face (a wall meeting it, even across a gap), then choose Face fillet again.")
            bars()
            return
        }
        filletFace = nil
        let a = UIAlertController(title:"Face fillet",message:"Rounds between the two faces. A concave corner gets material added; a convex one is rounded off.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Radius (mm)"; $0.text = "2"; $0.keyboardType = .decimalPad }
        a.addAction(UIAlertAction(title:"Fillet",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let r = Float((a?.textFields?.first?.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan
            // Two flat faces, or a flat face and a cylinder standing on it
            // (either picked first).
            guard var f = FaceFillet.feature(face1:first.points,pick1:first.pick,normal1:first.normal,face2:points,pick2:hit,normal2:normal,radius:r)
                    ?? FaceFillet.cylinderFeature(plane:first.points,planePick:first.pick,planeNormal:first.normal,cylinder:points,cylinderPick:hit,cylinderNormal:normal,radius:r)
                    ?? FaceFillet.cylinderFeature(plane:points,planePick:hit,planeNormal:normal,cylinder:first.points,cylinderPick:first.pick,cylinderNormal:first.normal,radius:r)
                    ?? FaceFillet.tiltedFeature(plane:first.points,planePick:first.pick,planeNormal:first.normal,cylinder:points,cylinderNormals:normals,cylinderPick:hit,cylinderNormal:normal,radius:r)
                    ?? FaceFillet.tiltedFeature(plane:points,planePick:hit,planeNormal:normal,cylinder:first.points,cylinderNormals:first.normals,cylinderPick:first.pick,cylinderNormal:first.normal,radius:r)
                    ?? FaceFillet.cylindersFeature(a:first.points,normalsA:first.normals,pickA:first.pick,normalA:first.normal,b:points,normalsB:normals,pickB:hit,normalB:normal,radius:r) else {
                message("Those faces can't take that fillet: pick two flat faces that aren't parallel, or a flat face and a cylinder or cone meeting it, and a radius that fits."); return
            }
            if part.indices.contains(first.id) { f.body = part[first.id].body }
            commit(part+[f])
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// SolidWorks Draft on the tapped flat face: it tilts about its edge on
    /// the neutral plane (the face's lowest point along the pull direction).
    func askFaceDraft() {
        guard let id = canvas.selected, let hit = pickedLocation, let normal = pickedNormal else { message("Tap a face first."); return }
        let n = normalize(normal)
        let faces = canvas.faces
        let patch = faces.filter { $0.id == id && dot(normalize($0.normal),n) > 0.999 && abs(dot($0.points[0]-hit,n)) < 1e-3 }.flatMap(\.points)
        let pulls = [("Z",V(0,0,1)),("Y",V(0,1,0)),("X",V(1,0,0))].filter { abs(dot($0.1,n)) < 0.2 }
        guard !patch.isEmpty, !pulls.isEmpty else { message("Draft works on a flat side wall: a face roughly parallel to the X, Y or Z direction."); return }
        let a = UIAlertController(title:"Draft",message:"Angle in degrees. The face tilts about its edge nearest the start of the pull direction; positive tapers inward, negative outward.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Angle (°)"; $0.text = "3"; $0.keyboardType = .numbersAndPunctuation }
        for (name,pull) in pulls {
            a.addAction(UIAlertAction(title:"Pull along +\(name)",style:.default) { [weak self,weak a] _ in
                guard let self else { return }
                let deg = Float((a?.textFields?.first?.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan
                var step = Feature()
                step.faceDraft = FaceDraft(point:hit,normal:n,pull:pull,neutral:patch.map { dot($0,pull) }.min()!,degrees:deg)
                step.uid = UUID()
                if part.indices.contains(id) { step.body = part[id].body }
                guard step.valid else { message("Enter an angle between −45° and 45° (not zero)."); return }
                commit(part+[step])
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Multi-thickness shell: a wall thickness per outline side and one for
    /// the closed bottom (sides are named by the way they face in the sketch).
    func askShellSides(_ i:Int) {
        guard let shell = part[i].shell, var path = part[i].shellLoops()?.outer else { message("Shell this feature first."); return }
        if Sketch(path).signedArea < 0 { path.reverse() }
        guard path.count <= 8 else { message("Per-side thickness works on outlines with up to 8 sides."); return }
        func name(_ k:Int) -> String {
            let d = normalize(path[(k+1)%path.count]-path[k]), out = P(d.y,-d.x)
            return abs(out.x) >= abs(out.y) ? (out.x > 0 ? "+X side" : "−X side") : (out.y > 0 ? "+Y side" : "−Y side")
        }
        let a = UIAlertController(title:"Shell thickness per side",message:"Wall thickness for each side (mm), then the closed bottom. Leave a side at the shell's thickness to keep it uniform.",preferredStyle:.alert)
        for k in path.indices {
            a.addTextField { $0.placeholder = name(k); $0.text = String(format:"%g",shell.side(k)); $0.keyboardType = .decimalPad }
        }
        a.addTextField { $0.placeholder = "Bottom"; $0.text = String(format:"%g",shell.floor ?? shell.thickness); $0.keyboardType = .decimalPad }
        a.addAction(UIAlertAction(title:"Apply",style:.default) { [weak self,weak a] _ in
            guard let self, let fields = a?.textFields else { return }
            let v = fields.map { Float(($0.text ?? "").replacingOccurrences(of:",",with:".")) ?? .nan }
            var next = part
            var sides = [Int:Float]()
            for k in path.indices where abs(v[k]-shell.thickness) > 1e-6 { sides[k] = v[k] }
            next[i].shell?.sides = sides.isEmpty ? nil : sides
            next[i].shell?.floor = abs(v[path.count]-shell.thickness) > 1e-6 ? v[path.count] : nil
            guard next[i].shellLoops() != nil, next[i].valid else { message("Those thicknesses don't fit: keep every wall positive and thinner than the part."); return }
            commit(next)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// 3D sketch from typed coordinates: "x, y, z" per line (or separated by ";").
    func ask3DSketch(editing i:Int? = nil) {
        let current = i.flatMap { part[$0].sketch3D } ?? []
        let a = UIAlertController(title:"3D Sketch",message:"Points in model space, one \"x, y, z\" per entry, separated by semicolons. Lines join them in order.",preferredStyle:.alert)
        a.addTextField { $0.text = current.isEmpty ? "0,0,0; 50,0,0; 50,40,30" : current.map { String(format:"%g,%g,%g",$0.x,$0.y,$0.z) }.joined(separator:"; "); $0.keyboardType = .numbersAndPunctuation }
        a.addAction(UIAlertAction(title:i == nil ? "Create" : "Update",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let text = a?.textFields?.first?.text ?? ""
            let pts = text.split(whereSeparator:{ $0 == ";" || $0 == "\n" }).compactMap { entry -> V? in
                let v = entry.split(separator:",").compactMap { Float($0.trimmingCharacters(in:.whitespaces)) }
                return v.count == 3 ? V(v[0],v[1],v[2]) : nil
            }
            self.commit3DSketch(pts,editing:i)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    /// Uses the points collected with "Reference from tap → Plane through 3
    /// tapped points" style picks (snapped) as a 3D sketch.
    func finish3DSketchFromTaps() {
        if sketchPicks.count < 2 {
            message("Tap points on the model and add each with Selected face → Reference from tap → Add point to 3D sketch (at least two), then choose this again.")
            return
        }
        let pts = sketchPicks
        sketchPicks = []
        commit3DSketch(pts,editing:nil)
    }
    private func commit3DSketch(_ pts:[V],editing i:Int?) {
        var next = part
        if let i {
            if next[i].sketch3DAlong?.count != pts.count-1 { next[i].sketch3DAlong = nil }
            if let on = next[i].sketch3DOnFace?.filter({ $0.key < pts.count }) { next[i].sketch3DOnFace = on.isEmpty ? nil : on }
            if let h = next[i].sketch3DHandles, h.count != 2, h.count != pts.count { next[i].sketch3DHandles = [h.first!,h.last!] }
            if next[i].sketch3DHandleWeights?.count != pts.count { next[i].sketch3DHandleWeights = nil }
            next[i].helix = nil   // edited by points: a plain 3D sketch now
            next[i].sketch3D = next[i].related3D(pts)
        }
        else {
            var step = Feature(); step.sketch3D = pts; step.uid = UUID()
            step.label = "3DSketch\(part.filter { $0.sketch3D != nil }.count+1)"
            next.append(step)
        }
        guard next[i ?? next.count-1].valid else { message("A 3D sketch needs at least two distinct points (up to 200)."); return }
        commit(next)
    }
}

extension Editor {
    /// Swept boss or cut: the sketch step `i`'s profile along the 3D sketch `j`.
    /// The profile stays linked to its sketch; the path is copied.
    func sweep(_ i:Int,along j:Int,cut:Bool) {
        guard part.indices.contains(i), part.indices.contains(j), i != j, part[i].isSketch, let id = part[i].uid, let source = part[j].anySweepPath else { return }
        var f = part[i]
        f.sketchOnly = nil; f.picture = nil; f.suppressed = false; f.support = nil; f.uid = nil; f.planeRef = nil
        f.profile = id
        f.cut = cut
        f.label = nil
        f.depth = 1
        f.sweepPath = f.sweepPath(along:source.points,radius:source.radius)
        f.pathRef = part[j].uid
        guard f.sweepPath != nil, f.valid else { message("This profile can't follow that path: a line may be too short or turn back on itself."); return }
        beginDirect(f,nil)
    }
}

extension Editor {
    /// Sketch fillet on every corner of 3D sketch `i` (0 removes it).
    func ask3DSketchFillet(_ i:Int) {
        let a = UIAlertController(title:"Sketch fillet",message:"Radius for every corner of the 3D sketch (mm). 0 removes the fillets. Sweeps along it follow.",preferredStyle:.alert)
        a.addTextField { $0.text = self.part[i].sketch3DRadius.map { String(format:"%g",$0) } ?? "5"; $0.keyboardType = .decimalPad }
        a.addAction(UIAlertAction(title:"Apply",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            guard let r = Float((a?.textFields?.first?.text ?? "").replacingOccurrences(of:",",with:".")), r >= 0 else { self.message("Enter a radius of zero or more."); return }
            var next = self.part
            next[i].sketch3DRadius = r > 0 ? r : nil
            guard next[i].valid else { self.message("That radius doesn't fit: the lines next to a corner are too short for it."); return }
            guard next.supported() != nil else { self.message("A sweep along this 3D sketch can't follow that radius."); return }
            self.commit(next)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Driving dimensions for a 3D sketch: one length per line; "=expression"
    /// binds a length to the global variables (Equations).
    func ask3DSketchLengths(_ i:Int) {
        let f = part[i]
        let lengths = f.sketch3DLengths
        guard !lengths.isEmpty, lengths.count <= 12 else { message("Dimensions are available for 3D sketches with up to 12 lines."); return }
        let angles = f.sketch3DAngles
        let a = UIAlertController(title:"3D sketch dimensions",message:"Length of each line (mm), then the angle at each corner (°, between the lines meeting there). Later points move with the line before them. Type =expression to drive a value from the equations.",preferredStyle:.alert)
        for (k,l) in lengths.enumerated() {
            a.addTextField { t in
                t.placeholder = "Line \(k+1)"
                t.text = f.bindings?["L\(k+1)"].map { "="+$0 } ?? String(format:"%g",(l*100).rounded()/100)
                t.keyboardType = .numbersAndPunctuation
            }
        }
        for (k,angle) in angles.enumerated() {
            a.addTextField { t in
                t.placeholder = "Corner \(k+1) angle (°)"
                t.text = f.bindings?["A\(k+1)"].map { "="+$0 } ?? String(format:"%g",(angle*100).rounded()/100)
                t.keyboardType = .numbersAndPunctuation
            }
        }
        a.addAction(UIAlertAction(title:"Apply",style:.default) { [weak self,weak a] _ in
            guard let self, let all = a?.textFields else { return }
            let fields = Array(all.prefix(lengths.count)), angleFields = Array(all.dropFirst(lengths.count))
            var step = self.part[i]
            var bindings = step.bindings ?? [:]
            var values = lengths
            for (k,field) in fields.enumerated() {
                let text = (field.text ?? "").trimmingCharacters(in:.whitespaces)
                if text.hasPrefix("=") { bindings["L\(k+1)"] = String(text.dropFirst()); continue }
                bindings["L\(k+1)"] = nil
                guard let v = Float(text.replacingOccurrences(of:",",with:".")) else { self.message("Line \(k+1): enter a length or =expression."); return }
                values[k] = v
            }
            guard let points = step.sketch3D(withLengths:values) else { self.message("Every line needs a length greater than 0.01 mm."); return }
            step.sketch3D = step.related3D(points)
            for (k,field) in angleFields.enumerated() {
                let text = (field.text ?? "").trimmingCharacters(in:.whitespaces)
                if text.hasPrefix("=") { bindings["A\(k+1)"] = String(text.dropFirst()); continue }
                bindings["A\(k+1)"] = nil
                guard let v = Float(text.replacingOccurrences(of:",",with:".")) else { self.message("Corner \(k+1): enter an angle or =expression."); return }
                guard abs(v-step.sketch3DAngles[k]) > 0.001 else { continue }
                guard let turned = step.sketch3D(corner:k,degrees:v) else { self.message("Corner angles must be between 0.5° and 179.5°."); return }
                step.sketch3D = step.related3D(turned)
            }
            step.bindings = bindings.isEmpty ? nil : bindings
            step.bindingUnit = step.bindings == nil ? nil : Feature.currentBindingUnit
            var next = self.part
            next[i] = step
            guard next[i].valid, next.supported() != nil else { self.message("Those dimensions don't work: an expression may use an unknown variable, or a sweep or fillet can't follow the new shape."); return }
            self.commit(next)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Along X/Y/Z relation on line `k` of 3D sketch `i` ("" removes it).
    /// The feature (before step `limit`) whose face holds the tapped point.
    func tappedFeature(_ hit:V,before limit:Int) -> UUID? {
        let steps = Array(part.prefix(limit))
        let faces = steps.rebuild()
        let n = pickedNormal.map { normalize($0) }
        let under = faces.first { f in
            let fn = normalize(f.normal)
            return (n.map { dot(fn,$0) > 0.99 } ?? true) && abs(dot(hit-f.points[0],fn)) < 1e-2 && Feature.inside(hit,f.points,normal:fn)
        }
        return under.flatMap { steps.indices.contains($0.id) ? steps[$0.id].uid : nil }
    }
    func set3DRelation(_ i:Int,line k:Int,_ axis:String) {
        guard let pts = part[i].sketch3D, k < pts.count-1 else { return }
        var next = part
        var rel = next[i].sketch3DAlong ?? Array(repeating:"",count:pts.count-1)
        rel[k] = axis
        next[i].sketch3DAlong = rel.allSatisfy(\.isEmpty) ? nil : rel
        next[i].sketch3D = next[i].related3D(pts)
        guard next[i].valid, next.supported() != nil else { message("That relation doesn't work here: a fillet or sweep can't follow the new shape."); return }
        commit(next)
    }
}

extension Editor {
    /// Spline handles: the direction the spline leaves its first point and
    /// arrives at its last ("x, y, z"; blank = free).
    func ask3DSplineHandles(_ i:Int) {
        let count = part[i].sketch3D?.count ?? 2
        let h = Feature.spreadHandles(part[i].sketch3DHandles,count:count)
        let w = part[i].sketch3DHandleWeights
        func text(_ v:V?,_ k:Int) -> String {
            let weight = w?.count == count ? w![k] : 1
            return v.flatMap { length($0) > 1e-6 ? String(format:"%g, %g, %g",$0.x,$0.y,$0.z)+(weight == 1 ? "" : String(format:", %g",weight)) : nil } ?? ""
        }
        guard count <= 20 else { message("Handles can be set on splines of up to 20 points."); return }
        let a = UIAlertController(title:"Spline handles",message:"The direction the spline takes through each point, as x, y, z (model axes), and optionally a fourth number for the handle's strength (0.1–10, 1 = normal; larger carries the direction further). Leave blank for free.",preferredStyle:.alert)
        for k in 0..<count {
            let name = k == 0 ? "Start (point 1)" : k == count-1 ? "End (point \(count))" : "Point \(k+1)"
            a.addTextField { $0.placeholder = "\(name) (free)"; $0.text = text(h?[k],k); $0.keyboardType = .numbersAndPunctuation }
        }
        a.addAction(UIAlertAction(title:"Apply",style:.default) { [weak self,weak a] _ in
            guard let self, let fields = a?.textFields else { return }
            var dirs = [V](), weights = [Float]()
            for f in fields {
                let t = (f.text ?? "").trimmingCharacters(in:.whitespaces)
                if t.isEmpty { dirs.append(.zero); weights.append(1); continue }
                let v = t.split(separator:",").compactMap { Float($0.trimmingCharacters(in:.whitespaces)) }
                guard v.count == 3 || v.count == 4, length(V(v[0],v[1],v[2])) > 1e-6, v.count == 3 || (0.1...10).contains(v[3]) else {
                    self.message("Enter each direction as three numbers, e.g. 0, 0, 1, with an optional strength from 0.1 to 10 (or leave it blank)."); return
                }
                dirs.append(V(v[0],v[1],v[2])); weights.append(v.count == 4 ? v[3] : 1)
            }
            var next = self.part
            next[i].sketch3DHandles = dirs.allSatisfy { length($0) < 1e-6 } ? nil : dirs
            next[i].sketch3DHandleWeights = next[i].sketch3DHandles == nil || weights.allSatisfy({ $0 == 1 }) ? nil : weights
            guard next[i].valid, next.supported() != nil else { self.message("The spline can't take those directions: it would fold back on itself, or a sweep along it can't follow."); return }
            self.commit(next)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Direction of the model edge nearest the last tap (within 5% of the
    /// model's size), or nil.
    func tappedEdgeDirection() -> V? {
        guard let hit = pickedLocation else { return nil }
        let b = canvas.faces.bounds
        var best:(Float,V)?
        for (a,c) in canvas.edges {
            let d = c-a, l2 = dot(d,d)
            guard l2 > 1e-8 else { continue }
            let t = Swift.max(0,Swift.min(1,dot(hit-a,d)/l2))
            let dist = length(a+d*t-hit)
            if best == nil || dist < best!.0 { best = (dist,normalize(d)) }
        }
        guard let best, best.0 <= Swift.max(0.5,length(b.high-b.low)*0.05) else { return nil }
        return best.1
    }
    /// Relations to the model: line k normal to the tapped face ("F"), in
    /// its plane ("T"), or parallel to the tapped edge ("E").
    func set3DModelRelation(_ i:Int,line k:Int,_ kind:Character) {
        let dir:V?
        switch kind {
        case "E": dir = tappedEdgeDirection()
        default: dir = pickedNormal.map { normalize($0) }
        }
        guard let dir else { message(kind == "E" ? "Tap the model next to an edge first." : "Tap a face of the model first."); return }
        // Remember which feature was tapped, so the relation follows it.
        let anchor = pickedLocation.flatMap { hit in tappedFeature(hit,before:i).map { (feature:$0,at:hit) } }
        set3DRelation(i,line:k,Feature.modelRelation(kind,dir,anchor:anchor))
    }
}

extension Editor {
    /// Point k of a 3D sketch on the tapped face's plane (nil = free).
    func set3DOnFace(_ i:Int,point k:Int,on:Bool) {
        guard let pts = part[i].sketch3D, pts.indices.contains(k) else { return }
        var next = part
        var faces = next[i].sketch3DOnFace ?? [:]
        if on {
            guard let hit = pickedLocation, let n = pickedNormal, length(n) > 1e-6 else { message("Tap a face of the model first."); return }
            let u = normalize(n)
            // Keep the face's own edges too, so the point stays on the face.
            faces[k] = Feature.encode(plane:hit,normal:u,region:Feature.faceRegion(part.rebuild(),hit:hit,normal:u))
            var refs = next[i].sketch3DOnFaceRef ?? [:]
            refs[k] = tappedFeature(hit,before:i)
            next[i].sketch3DOnFaceRef = refs.isEmpty ? nil : refs
        } else {
            faces[k] = nil
            next[i].sketch3DOnFaceRef?[k] = nil
            if next[i].sketch3DOnFaceRef?.isEmpty == true { next[i].sketch3DOnFaceRef = nil }
        }
        next[i].sketch3DOnFace = faces.isEmpty ? nil : faces
        next[i].sketch3D = next[i].related3D(pts)
        guard next[i].valid, next.supported() != nil else { message("That point can't go onto that face with the sketch's other relations, or a sweep can't follow."); return }
        commit(next)
    }
}

extension Editor {
    func refreshSplineHandles() {
        guard let id = splineHandleStep, let i = part.firstIndex(where:{ $0.uid == id }), let tips = part[i].splineHandleTips else {
            splineHandleStep = nil
            canvas.splineEdit = []; canvas.onSplineTip = nil
            return
        }
        canvas.splineEdit = tips
        canvas.onSplineTip = { [weak self] k,tip in
            guard let self, let i = self.part.firstIndex(where:{ $0.uid == id }), let f = self.part[i].settingSplineTip(k,tip) else { self?.refreshSplineHandles(); return }
            var next = self.part; next[i] = f
            guard f.valid else { self.message("That handle can't be used."); self.refreshSplineHandles(); return }
            self.commit(next)
        }
    }
}

extension Editor {
    /// SolidWorks Helix and Spiral: new about Z, around a round sketch (its
    /// centre, radius and normal), or editing an existing one.
    func askHelix(editing i:Int? = nil,fromCircle c:Int? = nil) {
        var h = Helix(center:.zero,axis:V(0,0,1),start:V(1,0,0),radius:10,pitch:5,turns:5)
        if let i { guard part.indices.contains(i), let existing = part[i].helix else { return }; h = existing }
        if let c {
            guard part.indices.contains(c) else { return }
            let f = part[c], ring = f.outline
            guard ring.count >= 8 else { message("Draw a circle in this sketch first."); return }
            let mid = ring.reduce(P.zero,+)/Float(ring.count)
            let r = ring.map { simd_length($0-mid) }.reduce(0,+)/Float(ring.count)
            guard r > 0.01, ring.allSatisfy({ abs(simd_length($0-mid)-r) < r*0.03 }) else { message("This sketch isn't a circle. Helix from this circle needs a sketch that is one circle."); return }
            h.center = f.map(V(mid.x,mid.y,f.offset))
            h.axis = normalize(f.direction(V(0,0,1)))
            h.start = normalize(f.direction(V(1,0,0)))
            h.radius = r
        }
        let a = UIAlertController(title:i == nil ? "Helix/Spiral" : "Edit helix",message:"Radius, pitch (rise per turn, or growth per turn for a spiral), turns and taper (° , + widens). Sweep a circle sketch along it for a spring.",preferredStyle:.alert)
        let values = [h.radius,h.pitch,h.turns,h.taper]
        for (k,name) in ["Radius (mm)","Pitch (mm)","Turns","Taper (°)"].enumerated() {
            a.addTextField { $0.placeholder = name; $0.text = String(format:"%g",values[k]); $0.keyboardType = .numbersAndPunctuation; CalculatorPad.attach(to:$0) }
        }
        for (title,clockwise,spiral) in [("Helix · counter-clockwise",false,false),("Helix · clockwise",true,false),("Flat spiral",h.clockwise,true)] {
            a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                guard let self, let fields = a?.textFields else { return }
                let v = fields.map { DocumentUnits.parseNumber($0.text ?? "").map(Float.init) }
                guard v.allSatisfy({ $0 != nil }) else { self.message("Enter a number in every field."); return }
                var next = h
                next.radius = v[0]!; next.pitch = v[1]!; next.turns = v[2]!; next.taper = v[3]!
                next.clockwise = clockwise; next.spiral = spiral
                guard next.valid else { self.message("Use a radius and pitch above zero, up to 100 turns, and a taper under 80° that keeps the radius above zero."); return }
                var steps = self.part
                if let i {
                    steps[i].helix = next; steps[i].sketch3D = next.controlPoints
                } else {
                    var f = Feature(); f.uid = UUID(); f.helix = next; f.sketch3D = next.controlPoints
                    f.label = (spiral ? "Spiral" : "Helix")+"\(self.part.filter { $0.helix != nil }.count+1)"
                    steps.append(f)
                }
                self.commit(steps)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// SolidWorks Move/Copy Body on the isolated body (or the main body).
    func askMoveBody(editing:Int? = nil) {
        guard !canvas.faces.isEmpty || editing != nil else { message("Build a solid first."); return }
        let current = editing.flatMap { part[$0].bodyMove } ?? BodyMove()
        let a = UIAlertController(title:"Move/Copy body",message:"Moves \(isolatedBody == nil ? "the main body" : "the isolated body") by X, Y, Z (mm), after turning it by an angle (°) about a model axis through a point. Copy keeps the original and makes a new body.",preferredStyle:.alert)
        let axisName = current.axis == V(1,0,0) ? "X" : current.axis == V(0,1,0) ? "Y" : "Z"
        let fields: [(String,String)] = [("Move X, Y, Z",String(format:"%g, %g, %g",current.translation.x,current.translation.y,current.translation.z)),
                                         ("Turn angle (°)",String(format:"%g",current.angle)),("About axis (X, Y or Z)",axisName),
                                         ("Through point X, Y, Z",String(format:"%g, %g, %g",current.pivot.x,current.pivot.y,current.pivot.z))]
        for (name,text) in fields { a.addTextField { $0.placeholder = name; $0.text = text; $0.keyboardType = .numbersAndPunctuation; $0.autocapitalizationType = .allCharacters } }
        let choices: [(String,Bool)] = editing != nil ? [("Apply",part[editing!].bodyMove?.copyOf != nil)] : [("Move",false),("Copy",true)]
        for (title,copy) in choices {
            a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                guard let self, let f = a?.textFields else { return }
                func triple(_ s:String?) -> V? {
                    let v = (s ?? "").split(whereSeparator:{ $0 == "," || $0 == ";" }).map { DocumentUnits.parseNumber(String($0).trimmingCharacters(in:.whitespaces)).map(Float.init) }
                    guard v.count == 3, v.allSatisfy({ $0 != nil }) else { return nil }
                    return V(v[0]!,v[1]!,v[2]!)
                }
                let axes = ["X":V(1,0,0),"Y":V(0,1,0),"Z":V(0,0,1)]
                guard let t = triple(f[0].text), let angle = DocumentUnits.parseNumber(f[1].text ?? "").map(Float.init),
                      let axis = axes[(f[2].text ?? "").trimmingCharacters(in:.whitespaces).uppercased()], let pivot = triple(f[3].text) else {
                    self.message("Enter X, Y, Z as three numbers, an angle, and X, Y or Z for the axis."); return
                }
                var move = BodyMove(translation:t,axis:axis,angle:angle,pivot:pivot)
                var next = self.part
                if let i = editing {
                    move.copyOf = next[i].bodyMove?.copyOf
                    next[i].bodyMove = move
                } else {
                    var step = Feature(); step.uid = UUID()
                    if copy { step.body = step.uid; move.copyOf = self.isolatedBody ?? .primarySolid; step.label = "Body-Move/Copy (copy)" }
                    else { if let body = self.isolatedBody { step.body = body }; step.label = "Body-Move/Copy" }
                    step.bodyMove = move
                    next.append(step)
                }
                guard next.last?.valid != false, editing.map({ next[$0].valid }) != false else { self.message("Enter a move or a turn (not both zero), up to 360°."); return }
                self.commit(next)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// SolidWorks Mounting Boss on a circle extrusion: centre hole and gussets.
    func askMountingBoss(_ i:Int) {
        guard part.indices.contains(i) else { return }
        let mb = part[i].mountingBoss ?? MountingBoss(hole:Swift.max(0.5,part[i].width*0.4),holeDepth:Swift.min(part[i].depth,part[i].depth*0.8),gussets:4,gussetLength:part[i].width*0.5,gussetHeight:part[i].depth*0.6,gussetThickness:Swift.max(0.5,part[i].width*0.15))
        let a = UIAlertController(title:"Mounting boss",message:"Hole diameter and depth (0 for none), then gussets: how many (0–12), length out from the boss, height up it, and thickness (mm).",preferredStyle:.alert)
        let values: [(String,Float)] = [("Hole Ø",mb.hole),("Hole depth",mb.holeDepth),("Gussets",Float(mb.gussets)),("Gusset length",mb.gussetLength),("Gusset height",mb.gussetHeight),("Gusset thickness",mb.gussetThickness)]
        for (name,v) in values { a.addTextField { $0.placeholder = name; $0.text = String(format:"%g",v); $0.keyboardType = .decimalPad; CalculatorPad.attach(to:$0) } }
        a.addAction(UIAlertAction(title:"Apply",style:.default) { [weak self,weak a] _ in
            guard let self, let f = a?.textFields else { return }
            let v = f.map { DocumentUnits.parseNumber($0.text ?? "").map(Float.init) }
            guard v.allSatisfy({ $0 != nil }) else { self.message("Enter a number in every field."); return }
            let next = MountingBoss(hole:v[0]!,holeDepth:v[0]! == 0 ? 0 : v[1]!,gussets:Int(v[2]!.rounded()),gussetLength:v[3]!,gussetHeight:v[4]!,gussetThickness:v[5]!)
            var steps = self.part
            steps[i].mountingBoss = next
            guard steps[i].valid else { self.message("The hole must be narrower than the boss and no deeper than it; gussets need a length, height and thickness above zero."); return }
            self.commit(steps)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// SolidWorks Snap Hook standing on the tapped face (or editing one).
    func askSnapHook(editing i:Int? = nil) {
        var hook: SnapHook
        if let i { guard part.indices.contains(i), let h = part[i].snapHook else { return }; hook = h }
        else {
            guard let hit = pickedLocation, let normal = pickedNormal else { message("Tap a face first."); return }
            let up = normalize(normal)
            hook = SnapHook(base:hit,up:up,facing:Cam.basis(up).0)
        }
        let a = UIAlertController(title:"Snap hook",message:"Beam height, thickness and width, hook depth and hook height (mm), and which way the hook faces (° turned about the face normal).",preferredStyle:.alert)
        let values: [(String,Float)] = [("Height",hook.height),("Thickness",hook.thickness),("Width",hook.width),("Hook depth",hook.hookDepth),("Hook height",hook.hookHeight),("Turn hook (°)",0)]
        for (name,v) in values { a.addTextField { $0.placeholder = name; $0.text = String(format:"%g",v); $0.keyboardType = .numbersAndPunctuation; CalculatorPad.attach(to:$0) } }
        a.addAction(UIAlertAction(title:i == nil ? "Add" : "Apply",style:.default) { [weak self,weak a] _ in
            guard let self, let f = a?.textFields else { return }
            let v = f.map { DocumentUnits.parseNumber($0.text ?? "").map(Float.init) }
            guard v.allSatisfy({ $0 != nil }) else { self.message("Enter a number in every field."); return }
            var next = hook
            next.height = v[0]!; next.thickness = v[1]!; next.width = v[2]!; next.hookDepth = v[3]!; next.hookHeight = v[4]!
            next.facing = normalize(simd_quatf(angle:v[5]!*Float.pi/180,axis:next.up).act(next.facing))
            guard var g = next.feature() else { self.message("Use sizes above zero, with the hook height below the beam height."); return }
            var steps = self.part
            if let i { g.uid = steps[i].uid; g.body = steps[i].body; g.label = steps[i].label; steps[i] = g }
            else {
                g.uid = UUID()
                if let id = self.canvas.selected, steps.indices.contains(id) { g.body = steps[id].body }
                steps.append(g)
            }
            self.commit(steps)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// SolidWorks Delete Face (Delete and Fill) on the tapped face.
    func deleteTappedFace() {
        guard let hit = pickedLocation, let normal = pickedNormal else { message("Tap a face first."); return }
        var step = Feature(); step.uid = UUID()
        step.deleteFace = DeleteFace(point:hit,normal:normalize(normal))
        step.label = "Delete Face"
        if let id = canvas.selected, part.indices.contains(id) { step.body = part[id].body }
        var next = part; next.append(step)
        let errors = next.rebuildBodies().errors
        guard errors[next.count-1] == nil else { message(errors[next.count-1]!); return }
        commit(next)
    }
}

extension Editor {
    /// SolidWorks Split: the isolated (or main) body becomes two bodies.
    func splitBody(point:V,normal:V) {
        var step = Feature(); step.uid = UUID(); step.body = step.uid
        step.splitBody = SplitBody(point:point,normal:normal,source:isolatedBody ?? .primarySolid)
        step.label = "Split"
        var next = part; next.append(step)
        guard step.valid else { return }
        if let error = next.rebuildBodies().errors[next.count-1] { message(error); return }
        commit(next)
    }
    func askSplitBody() {
        let a = UIAlertController(title:"Split body",message:"Cuts \(isolatedBody == nil ? "the main body" : "the isolated body") into two bodies with a plane square to X, Y or Z at a distance from the origin (mm). Combine them again with a Boolean.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Square to (X, Y or Z)"; $0.text = "X"; $0.autocapitalizationType = .allCharacters }
        a.addTextField { $0.placeholder = "At (mm)"; $0.text = "0"; $0.keyboardType = .numbersAndPunctuation; CalculatorPad.attach(to:$0) }
        a.addAction(UIAlertAction(title:"Split",style:.default) { [weak self,weak a] _ in
            guard let self, let f = a?.textFields else { return }
            let axes = ["X":V(1,0,0),"Y":V(0,1,0),"Z":V(0,0,1)]
            guard let n = axes[(f[0].text ?? "").trimmingCharacters(in:.whitespaces).uppercased()], let d = DocumentUnits.parseNumber(f[1].text ?? "").map(Float.init) else {
                self.message("Enter X, Y or Z and a distance."); return
            }
            self.splitBody(point:n*d,normal:n)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// SolidWorks Ruled Surface along 3D sketch `i`.
    func askRuledSurface(_ i:Int) {
        guard part.indices.contains(i), let path = part[i].sketch3DPath?.points else { return }
        let a = UIAlertController(title:"Ruled surface",message:"A ribbon along the 3D sketch. Width (mm, negative for the other side), the reference direction (X, Y or Z), and a taper angle from that direction (blank: square to it and to the curve).",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Width (mm)"; $0.text = "10"; $0.keyboardType = .numbersAndPunctuation; CalculatorPad.attach(to:$0) }
        a.addTextField { $0.placeholder = "Direction (X, Y or Z)"; $0.text = "Z"; $0.autocapitalizationType = .allCharacters }
        a.addTextField { $0.placeholder = "Taper (°, optional)"; $0.keyboardType = .numbersAndPunctuation }
        a.addAction(UIAlertAction(title:"Add",style:.default) { [weak self,weak a] _ in
            guard let self, let f = a?.textFields else { return }
            let axes = ["X":V(1,0,0),"Y":V(0,1,0),"Z":V(0,0,1)]
            guard let w = DocumentUnits.parseNumber(f[0].text ?? "").map(Float.init), let dir = axes[(f[1].text ?? "").trimmingCharacters(in:.whitespaces).uppercased()] else {
                self.message("Enter a width and X, Y or Z."); return
            }
            let taperText = (f[2].text ?? "").trimmingCharacters(in:.whitespaces)
            let taper = taperText.isEmpty ? nil : DocumentUnits.parseNumber(taperText).map(Float.init)
            guard taperText.isEmpty || taper != nil, let tris = RuledSurface.triangles(path:path,vector:dir,width:w,taper:taper) else {
                self.message("That direction runs along part of the curve. Pick another direction."); return
            }
            var step = Feature(); step.uid = UUID(); step.surfaceMesh = tris; step.label = "Surface-Ruled"
            var next = self.part; next.append(step); self.commit(next)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// SolidWorks Intersection Curve: each loop where a plane cuts the
    /// model becomes a 3D sketch (up to four, longest first).
    func addIntersectionCurves(point:V,normal:V) {
        // Nudge inside so a picked face's own plane cuts the walls next to it.
        let loops = solidFaces.intersectionLoops(point:point-normal*0.01,normal:normal)
        guard !loops.isEmpty else { message("That plane doesn't cut through the model."); return }
        var next = part
        for (k,loop) in loops.prefix(4).enumerated() {
            var step = Feature(); step.uid = UUID(); step.sketch3D = loop
            step.label = "Intersection curve\(loops.count > 1 ? " \(k+1)" : "")"
            guard step.valid else { continue }
            next.append(step)
        }
        commit(next)
    }
}

extension Editor {
    /// SolidWorks Insert Part: pick another part; its solid joins as a body.
    func askInsertPart() {
        let store = ProjectStore(directory:URL.documentsDirectory)
        let parts = ((try? store.entries()) ?? []).filter { $0.kind == .part && $0.url.standardizedFileURL != file.standardizedFileURL }
        guard !parts.isEmpty else { message("There are no other parts to insert. Make one in Projects first."); return }
        let sheet = UIAlertController(title:"Insert part",message:"Its solid is copied in as a new body (later changes to that part don't follow). Use Move/Copy body to place it, and a Boolean to join it.",preferredStyle:.actionSheet)
        for entry in parts.prefix(15) {
            sheet.addAction(UIAlertAction(title:entry.name,style:.default) { [weak self] _ in
                guard let self else { return }
                guard let data = try? Data(contentsOf:entry.url), let steps = try? JSONDecoder().decode([Feature].self,from:data),
                      let f = Feature.insertedPart(steps,name:entry.name) else { self.message("\(entry.name) has no solid to insert."); return }
                self.commit(self.part+[f])
            })
        }
        sheet.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        sheet.popoverPresentationController?.sourceView = header
        present(sheet,animated:true)
    }
}

extension Editor {
    /// SolidWorks Save Bodies: each body becomes its own part in Projects.
    func saveBodies() {
        let name = file.deletingPathExtension().lastPathComponent
        let bodies = part.savedBodies(name:name)
        guard bodies.count >= 2 else { message("Save bodies needs a part with two or more solid bodies."); return }
        let store = ProjectStore(directory:URL.documentsDirectory)
        var saved = [String]()
        for body in bodies {
            if let url = try? store.save(body.steps,named:body.name) { saved.append(url.deletingPathExtension().lastPathComponent) }
        }
        message(saved.isEmpty ? "Couldn't save the bodies." : "Saved \(saved.count) parts in Projects: "+saved.joined(separator:", ")+".")
    }
}

extension Editor {
    /// SolidWorks-style mate between two bodies of this part: first tap the
    /// face on the body to move, then a face on the body to mate it to.
    func mateTap() {
        guard let id = canvas.selected, let hit = pickedLocation, let normal = pickedNormal else { message("Tap a face first."); return }
        let faces = canvas.faces
        guard let start = faces.indices.filter({ faces[$0].id == id && dot(normalize(faces[$0].normal),normalize(normal)) > 0.99 })
                .min(by:{ abs(dot(hit-faces[$0].points[0],normalize(faces[$0].normal))) < abs(dot(hit-faces[$1].points[0],normalize(faces[$1].normal))) }) else {
            message("Couldn't find that face; tap it again."); return
        }
        guard faces[start].bodySlot != Face.surfaceSlot else { message("Mates work on solid bodies, not surfaces."); return }
        let order = part.rebuildBodies().order
        let body = order.indices.contains(faces[start].bodySlot) ? order[faces[start].bodySlot] : .primarySolid
        let pick = BodyMate.pick(faces,start:start,hit:hit)
        guard let first = mateFirst else {
            mateFirst = (pick,body,id)
            bars()
            return
        }
        // Same body: move the step (or its sketch) that made the first face.
        var sameBodyStep: Int?
        if body == first.body {
            guard let k = BodyMate.movableStep(part,index:first.step), BodyMate.movableStep(part,index:id) != k, id != first.step else {
                mateMode = false; mateFirst = nil; bars()
                message("Both faces are on the same body, and the first face's feature can't be moved on its own (it's attached to a face or plane, or it's the same feature). Make the part to move its own body with New body, then mate again.")
                return
            }
            sameBodyStep = k
        }
        mateMode = false
        let kinds = BodyMate.kinds(first.pick,pick)
        guard !kinds.isEmpty else {
            mateFirst = nil; bars()
            message("A flat face first and a round face second has no mate. For Tangent, tap the round face first, then the flat face."); return
        }
        if let kind = mateAutoKind {
            mateAutoKind = nil
            applyMate(first:first,target:pick,kind:kind,gap:0,sameBodyStep:sameBodyStep)
            return
        }
        let a = UIAlertController(title:"Mate",message:"Moves the first body so its face lines up with this one. Each mate is a Body-Move step in the tree; mate again to add another (concentric, then coincident seats a boss over a hole).",preferredStyle:.alert)
        if kinds.contains(.distance) {
            a.addTextField { $0.placeholder = "Distance (mm) or angle (°)"; $0.text = "0"; $0.keyboardType = .numbersAndPunctuation; CalculatorPad.attach(to:$0) }
        }
        for kind in kinds {
            a.addAction(UIAlertAction(title:kind.rawValue,style:.default) { [weak self,weak a] _ in
                guard let self else { return }
                var gap: Float = 0
                if kind == .distance || kind == .angle {
                    guard let d = DocumentUnits.parseNumber(a?.textFields?.first?.text ?? "").map(Float.init), kind == .distance || (0...180).contains(d) else {
                        self.message(kind == .angle ? "Enter an angle from 0 to 180° in the field." : "Enter a distance."); return
                    }
                    gap = d
                }
                self.applyMate(first:first,target:pick,kind:kind,gap:gap,sameBodyStep:sameBodyStep)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel) { [weak self] _ in self?.mateFirst = nil; self?.bars() })
        present(a,animated:true)
    }
    /// Applies a chosen mate: a Body-Move step, or (same body) moves the step.
    func applyMate(first:(pick:BodyMate.Pick,body:UUID,step:Int),target pick:BodyMate.Pick,kind:BodyMate.Kind,gap:Float,sameBodyStep:Int?) {
        guard let move = BodyMate.move(first.pick,to:pick,kind:kind,distance:gap) else {
            message("Those faces already satisfy that mate."); mateFirst = nil; bars(); return
        }
        if let k = sameBodyStep {
            var next = part
            next[k] = BodyMate.moved(next[k],by:move)
            guard next[k].valid else { message("That would move the feature too far."); return }
            mateFirst = nil
            commit(next)
            return
        }
        var step = Feature(); step.uid = UUID()
        if first.body != .primarySolid { step.body = first.body }
        step.bodyMove = move
        step.label = "Mate · "+kind.rawValue+(kind == .distance ? String(format:" %g mm",gap) : kind == .angle ? String(format:" %g°",gap) : "")
        mateFirst = nil
        commit(part+[step])
    }
    #if DEBUG
    /// -MeshWorksMATE: the screenshot case through the real editor. A
    /// floating, off-centre boss in the plate's own body is mated Concentric
    /// to the plate hole, then Coincident to the plate top.
    func mateStage(log:@escaping (String)->Void,after:@escaping (Double,@escaping ()->Void)->Void) {
        var boss = Feature(shape:.circle,width:20,height:20,offset:10,depth:10); boss.center = P(7,-4)
        commit([Feature(width:60,height:40,offset:0,depth:2),Feature(shape:.circle,width:10,height:10,offset:2,depth:-2,cut:true),boss])
        func tap(_ i:Int,_ p:V,_ n:V) { canvas.selected = i; pickedLocation = p; pickedNormal = n; mateTap() }
        after(2) {
            tap(2,V(17,-4,15),V(1,0,0))
            self.mateAutoKind = .concentric
            tap(1,V(-5,0,1),V(1,0,0))
            after(2) {
                let c = self.part[2].origin
                log(String(format:"after concentric boss origin (%.2f, %.2f, %.2f)",c.x,c.y,c.z))
                tap(2,V(0,8,10),V(0,0,-1))
                self.mateAutoKind = .coincident
                tap(0,V(20,10,2),V(0,0,1))
                after(2) {
                    let b = self.canvas.faces.bounds, v = self.canvas.faces.volume
                    let want = 60*40*2-Float.pi*25*2+Float.pi*100*10
                    log(String(format:"seated: top z %.3f (want 12), volume %.1f (want %.1f), %d steps",b.high.z,v,want,self.part.count))
                    log(abs(b.high.z-12) < 0.01 && abs(v-want) < 15 && self.part.count == 3 ? "passed" : "failed")
                }
            }
        }
    }
    #endif
}

extension Editor {
    /// SolidWorks Library Feature: save sketch `i` and the steps built from it.
    func askSaveLibraryFeature(sketch i:Int) {
        guard part.indices.contains(i), let uid = part[i].uid else { return }
        let users = part.indices.filter { $0 != i && part[$0].profile == uid }
        guard let steps = LibraryFeature.extract(part,indices:[i]+users) else {
            message("Couldn't save that sketch and its features as a library feature."); return
        }
        let a = UIAlertController(title:"Save library feature",message:"Saves this sketch\(users.isEmpty ? "" : " and the \(users.count) feature\(users.count == 1 ? "" : "s") built from it") to reuse in other parts with Insert library feature. Links to faces or planes outside it are dropped.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Name"; $0.text = self.part[i].label ?? "Library feature" }
        a.addAction(UIAlertAction(title:"Save",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let name = (a?.textFields?.first?.text ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            guard !name.isEmpty, !name.contains("/"), !name.contains(":"), !name.hasPrefix("."), name.count <= 80 else { self.message("Enter a name without / or :."); return }
            let dir = LibraryFeature.directory(in:URL.documentsDirectory)
            do {
                try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
                try JSONEncoder().encode(steps).write(to:dir.appendingPathComponent(name).appendingPathExtension(LibraryFeature.fileExtension))
                self.message("Saved library feature \(name).")
            } catch { self.message("Couldn't save: \(error.localizedDescription)") }
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    func askInsertLibraryFeature() {
        let dir = LibraryFeature.directory(in:URL.documentsDirectory)
        let files = ((try? FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil)) ?? [])
            .filter { $0.pathExtension == LibraryFeature.fileExtension }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { message("No library features yet. On a sketch's row in the tree, choose Save as library feature."); return }
        let sheet = UIAlertController(title:"Insert library feature",message:"Adds a copy of the sketch and its features at the end of the tree. Edit the copy's sketch to place it.",preferredStyle:.actionSheet)
        for url in files.prefix(20) {
            let name = url.deletingPathExtension().lastPathComponent
            sheet.addAction(UIAlertAction(title:name,style:.default) { [weak self] _ in
                guard let self else { return }
                guard let data = try? Data(contentsOf:url), let saved = try? JSONDecoder().decode([Feature].self,from:data),
                      let copy = LibraryFeature.instance(saved) else { self.message("Couldn't read \(name)."); return }
                self.commit(self.part+copy)
            })
        }
        sheet.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        sheet.popoverPresentationController?.sourceView = header
        present(sheet,animated:true)
    }
}

extension Editor {
    private func addMoveFace(_ move:MoveFace,body:UUID?,label:String) {
        var step = Feature(); step.uid = UUID(); step.moveFace = move; step.body = body; step.label = label
        var next = part; next.append(step)
        guard step.valid else { message("Enter a distance up to 5000 mm."); return }
        if let error = next.rebuildBodies().errors[next.count-1] { message(error); return }
        commit(next)
    }
    /// SolidWorks Move Face (offset) / Shapr3D push-pull on the tapped face.
    func askMoveFace() {
        guard let hit = pickedLocation, let normal = pickedNormal else { message("Tap a face first."); return }
        let body = canvas.selected.flatMap { part.indices.contains($0) ? part[$0].body : nil }
        let a = UIAlertController(title:"Move face",message:"Moves the face out (positive) or in (negative) along its normal; the walls around it follow. Flat faces only.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Distance (mm)"; $0.text = "5"; $0.keyboardType = .numbersAndPunctuation; CalculatorPad.attach(to:$0) }
        a.addAction(UIAlertAction(title:"Move",style:.default) { [weak self,weak a] _ in
            guard let self, let d = DocumentUnits.parseNumber(a?.textFields?.first?.text ?? "").map(Float.init), d != 0 else { self?.message("Enter a non-zero distance."); return }
            self.addMoveFace(MoveFace(point:hit,normal:normalize(normal),distance:d),body:body,label:String(format:"Move Face %g mm",d))
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    /// SolidWorks Replace Face: first the face to move, then a parallel face
    /// whose plane it moves to.
    func replaceFaceTap() {
        guard let hit = pickedLocation, let normal = pickedNormal else { message("Tap a face first."); return }
        guard let first = replaceFirst else {
            replaceFirst = (hit,normalize(normal),canvas.selected.flatMap { part.indices.contains($0) ? part[$0].body : nil })
            message("Face to replace picked. Tap the face whose plane it should move to, then choose Replace face again.")
            bars(); return
        }
        replaceFirst = nil
        guard let move = MoveFace.replacing(point:first.point,normal:first.normal,onto:hit,targetNormal:normal) else {
            message("The two faces must be parallel (and not already in line)."); bars(); return
        }
        addMoveFace(move,body:first.body,label:"Replace Face")
    }
}

extension Editor {
    func setAppearance(step i:Int,_ color:V?) {
        guard part.indices.contains(i) else { return }
        var next = part; next[i].appearance = color; commit(next)
    }
    func setAppearance(body:UUID,_ color:V?) { commit(part.settingBodyAppearance(body,color)) }
    /// Feature-row submenu: colour this feature or its whole body.
    func appearanceMenu(step i:Int,body:UUID) -> UIMenu {
        var mine = [UIMenuElement](), whole = [UIMenuElement]()
        for preset in Appearance.presets {
            let color = preset.color
            mine.append(item(preset.name) { e in e.setAppearance(step:i,color) })
            whole.append(item(preset.name) { e in e.setAppearance(body:body,color) })
        }
        mine.append(item("Default colour") { e in e.setAppearance(step:i,nil) })
        whole.append(item("Default colour") { e in e.setAppearance(body:body,nil) })
        return UIMenu(title:"Appearance",image:UIImage(systemName:"paintpalette"),children:[
            UIMenu(title:"This feature",children:mine),UIMenu(title:"Whole body",children:whole)])
    }
}

extension Editor {
    /// SolidWorks Mirror / Pattern / Delete body on the isolated (or main) body.
    func askBodyOp(_ kind:BodyOp.Kind) {
        let source = isolatedBody ?? .primarySolid
        let which = isolatedBody == nil ? "the main body" : "the isolated body"
        func add(_ op:BodyOp,newBody:Bool) {
            var step = Feature(); step.uid = UUID(); step.bodyOp = op
            if newBody { step.body = step.uid } else if source != .primarySolid { step.body = source }
            step.label = "Body-"+op.kind.rawValue
            guard step.valid else { message("Check the numbers: 2–100 instances and a non-zero spacing."); return }
            var next = part; next.append(step)
            if let error = next.rebuildBodies().errors[next.count-1] { message(error); return }
            commit(next)
        }
        let axes = ["X":V(1,0,0),"Y":V(0,1,0),"Z":V(0,0,1)]
        func axis(_ t:UITextField?) -> V? { axes[(t?.text ?? "").trimmingCharacters(in:.whitespaces).uppercased()] }
        func number(_ t:UITextField?) -> Float? { DocumentUnits.parseNumber(t?.text ?? "").map(Float.init) }
        switch kind {
        case .scale:
            let a = UIAlertController(title:"Scale body",message:"Scales \(which) by one factor, or by X, Y, Z factors (three numbers), about its centre or the origin.",preferredStyle:.alert)
            a.addTextField { $0.placeholder = "Factor, or X, Y, Z factors"; $0.text = "1.5"; $0.keyboardType = .numbersAndPunctuation }
            for (title,centre) in [("About centre",true),("About origin",false)] {
                a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                    let parts = (a?.textFields?.first?.text ?? "").split(whereSeparator:{ $0 == "," || $0 == ";" }).map { DocumentUnits.parseNumber(String($0).trimmingCharacters(in:.whitespaces)).map(Float.init) }
                    guard parts.allSatisfy({ $0 != nil }), parts.count == 1 || parts.count == 3 else { self?.message("Enter one factor or three (X, Y, Z)."); return }
                    let f = parts.count == 1 ? V(repeating:parts[0]!) : V(parts[0]!,parts[1]!,parts[2]!)
                    var op = BodyOp(kind:.scale,source:source); op.factors = f; op.aboutCentre = centre
                    guard op.valid else { self?.message("Factors must be between 0.001 and 1000."); return }
                    add(op,newBody:false)
                })
            }
            a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
            present(a,animated:true)
        case .delete:
            let a = UIAlertController(title:"Delete body",message:"Removes \(which) from here on (a Delete Body step; delete the step to bring it back).",preferredStyle:.alert)
            a.addAction(UIAlertAction(title:"Delete body",style:.destructive) { _ in add(BodyOp(kind:.delete,source:source),newBody:false) })
            a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
            present(a,animated:true)
        case .mirror:
            let a = UIAlertController(title:"Mirror body",message:"Mirrors \(which) across a plane square to X, Y or Z at a distance from the origin. Merge joins the mirror to it; New body keeps it separate.",preferredStyle:.alert)
            a.addTextField { $0.placeholder = "Plane square to (X, Y or Z)"; $0.text = "X"; $0.autocapitalizationType = .allCharacters }
            a.addTextField { $0.placeholder = "At (mm)"; $0.text = "0"; $0.keyboardType = .numbersAndPunctuation; CalculatorPad.attach(to:$0) }
            for (title,newBody) in [("Merge",false),("New body",true)] {
                a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                    guard let f = a?.textFields, let n = axis(f[0]), let d = number(f[1]) else { self?.message("Enter X, Y or Z and a distance."); return }
                    add(BodyOp(kind:.mirror,source:source,point:n*d,direction:n),newBody:newBody)
                })
            }
            a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
            present(a,animated:true)
        case .linear,.circular:
            let linear = kind == .linear
            let a = UIAlertController(title:linear ? "Linear pattern body" : "Circular pattern body",
                                      message:linear ? "Copies \(which) along X, Y or Z. Count includes the original." : "Copies \(which) round an axis through the origin. Count includes the original; the angle is between copies.",preferredStyle:.alert)
            a.addTextField { $0.placeholder = linear ? "Direction (X, Y or Z)" : "Axis (X, Y or Z)"; $0.text = linear ? "X" : "Z"; $0.autocapitalizationType = .allCharacters }
            a.addTextField { $0.placeholder = "Count"; $0.text = linear ? "3" : "4"; $0.keyboardType = .numberPad }
            a.addTextField { $0.placeholder = linear ? "Spacing (mm)" : "Angle between (°)"; $0.text = linear ? "20" : "90"; $0.keyboardType = .numbersAndPunctuation; CalculatorPad.attach(to:$0) }
            for (title,newBody) in [("Merge",false),("New body",true)] {
                a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                    guard let f = a?.textFields, let n = axis(f[0]), let count = Int(f[1].text ?? ""), let spacing = number(f[2]) else { self?.message("Enter an axis, a count and a spacing."); return }
                    add(BodyOp(kind:kind,source:source,direction:n,count:count,spacing:spacing),newBody:newBody)
                })
            }
            a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
            present(a,animated:true)
        }
    }
}

extension Editor {
    /// SolidWorks Sensor: watch mass, volume, area or overall size.
    func askSensor(editing:Int? = nil) {
        let current = editing.flatMap { part[$0].sensor }
        let sheet = UIAlertController(title:"Sensor",message:"What should it watch? It warns when the value passes your limit, and shows the value in the tree.",preferredStyle:.actionSheet)
        for kind in Sensor.Kind.allCases {
            sheet.addAction(UIAlertAction(title:kind.rawValue+" ("+kind.unit+")",style:.default) { [weak self] _ in self?.askSensorLimit(kind,editing:editing,current:current) })
        }
        sheet.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        sheet.popoverPresentationController?.sourceView = actions
        present(sheet,animated:true)
    }
    private func askSensorLimit(_ kind:Sensor.Kind,editing:Int?,current:Sensor?) {
        let a = UIAlertController(title:"Sensor - "+kind.rawValue,message:"Limit in "+kind.unit+(kind == .mass ? " (needs a material on every body)" : "")+".",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Limit ("+kind.unit+")"; $0.text = current.map { String(format:"%g",$0.limit) }; $0.keyboardType = .numbersAndPunctuation; CalculatorPad.attach(to:$0) }
        for (title,above) in [("Alert when above",true),("Alert when below",false)] {
            a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                guard let self, let limit = DocumentUnits.parseNumber(a?.textFields?.first?.text ?? "") else { self?.message("Enter a limit."); return }
                let sensor = Sensor(kind:kind,above:above,limit:limit)
                guard sensor.valid else { self.message("Enter a smaller limit."); return }
                var next = self.part
                if let i = editing { next[i].sensor = sensor }
                else { var step = Feature(); step.uid = UUID(); step.sensor = sensor; next.append(step) }
                self.commit(next)
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// Sheet metal Sketched Bend / Jog at a distance along the bend path.
    func askSheetBend(_ i:Int,jog:Bool) {
        guard let sheet = part[i].sheet else { return }
        let total = sheet.pathLength
        let a = UIAlertController(title:jog ? "Jog" : "Sketched bend",
            message:(jog ? "Steps the rest of the sheet sideways by the offset with two opposite bends; it carries on parallel." : "Bends the sheet at a line across it; everything after the line turns.")+String(format:" Distance is measured along the sheet from its start (0–%.1f mm). A negative %@ goes the other way.",total,jog ? "offset" : "angle"),
            preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Distance from start (mm)"; $0.text = String(format:"%g",(total/2).rounded()); $0.keyboardType = .decimalPad; CalculatorPad.attach(to:$0) }
        if jog { a.addTextField { $0.placeholder = "Offset (mm)"; $0.text = String(format:"%g",max(5,sheet.thickness*3)); $0.keyboardType = .numbersAndPunctuation; CalculatorPad.attach(to:$0) } }
        a.addTextField { $0.placeholder = "Angle (°)"; $0.text = "90"; $0.keyboardType = .numbersAndPunctuation; CalculatorPad.attach(to:$0) }
        a.addAction(UIAlertAction(title:jog ? "Jog" : "Bend",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let v = (a?.textFields ?? []).map { DocumentUnits.parseNumber($0.text ?? "").map(Float.init) }
            guard v.allSatisfy({ $0 != nil }) else { message("Fill in every value."); return }
            let next = jog ? sheet.jogged(at:v[0]!,offset:v[1]!,degrees:v[2]!) : sheet.bent(at:v[0]!,degrees:v[1]!)
            guard let next, let loop = next.outline else {
                message("That doesn't fit: the line must be on a flat part of the sheet with room for the bend radius, the angle 1–150°, and the sheet mustn't run into itself.")
                return
            }
            var steps = part
            steps[i].sheet = next
            steps[i].sketch = Sketch(loop)
            guard steps[i].valid else { message("That can't be built."); return }
            commit(steps)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// SolidWorks Advanced Hole: stacked near-side and far-side elements
    /// around the selected drilled circle.
    func askAdvancedHole(_ f:Feature,apply:@escaping (HoleSpec?) -> Void) {
        let a = UIAlertController(title:"Advanced hole",message:String(format:"Bore Ø%g. List elements from the face inward, separated by commas:\n11x5  counterbore Ø11, 5 deep\n12v90  countersink Ø12 at 90°\n9-7x4  taper Ø9 to Ø7 over 4\nLeave a side empty for none.",f.width),preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Near side, e.g. 11x5"; $0.text = HoleSpec.describe(f.hole?.near); $0.autocapitalizationType = .none }
        a.addTextField { $0.placeholder = "Far side, e.g. 12v90"; $0.text = HoleSpec.describe(f.hole?.far); $0.autocapitalizationType = .none }
        a.addAction(UIAlertAction(title:"Apply",style:.default) { [weak self,weak a] _ in
            guard let self else { return }
            let texts = (a?.textFields ?? []).map { $0.text ?? "" }
            guard texts.count == 2, let near = HoleSpec.parseElements(texts[0],bore:f.width), let far = HoleSpec.parseElements(texts[1],bore:f.width) else {
                message("Couldn't read that. Use 11x5 for a counterbore, 12v90 for a countersink (wider than the bore), 9-7x4 for a taper.")
                return
            }
            var next = f
            next.hole = near.isEmpty && far.isEmpty ? nil : HoleSpec(kind:.simple,diameter:f.width,recess:1,near:near.isEmpty ? nil : near,far:far.isEmpty ? nil : far)
            guard next.valid else { message("Those elements are longer than the hole is deep."); return }
            apply(next.hole)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// SolidWorks Parting Line (mold tools): where faces releasing up the
    /// pull meet the rest, added as 3D sketch curves.
    func askPartingLine() {
        let sheet = UIAlertController(title:"Parting line",message:"Pick the direction the mold opens. The line runs where faces that release up the pull meet the rest; it's added as 3D sketch curves.",preferredStyle:.actionSheet)
        for (title,pull) in [("Pull up (+Z)",V(0,0,1)),("Pull down (−Z)",V(0,0,-1)),("Pull along +Y",V(0,1,0)),("Pull along −Y",V(0,-1,0)),("Pull along +X",V(1,0,0)),("Pull along −X",V(-1,0,0))] {
            sheet.addAction(UIAlertAction(title:title,style:.default) { [weak self] _ in self?.addPartingLine(pull:pull) })
        }
        sheet.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        sheet.popoverPresentationController?.sourceView = actions
        present(sheet,animated:true)
    }
    func addPartingLine(pull:V) {
                let result = solidFaces.partingLines(pull:pull)
                guard !result.loops.isEmpty else { message("No closed parting line for that pull: the faces don't split cleanly into two sides."); return }
                var next = part
                for (k,loop) in result.loops.prefix(4).enumerated() {
                    var step = Feature(); step.uid = UUID(); step.sketch3D = loop
                    step.label = "Parting Line\(result.loops.count > 1 ? " \(k+1)" : "")"
                    if step.valid { next.append(step) }
                }
                commit(next)
                canvas.analysis = .draft(pull:pull,degrees:1)
                bars()
                var note = result.planarAt.map { String(format:"Flat parting line at %.2f mm along the pull.",DocumentUnits.current.toDisplay(mm:Double($0))) } ?? "The parting line isn't flat (it steps along the pull)."
                if result.undrafted > 0.0005 { note += String(format:" %.0f%% of the surface is square to the pull and needs draft (yellow).",max(1,result.undrafted*100)) }
                message(note)
    }
}

extension Editor {
    /// SolidWorks Tooling Split: core and cavity bodies from a block round
    /// the main body, split at its flat parting line (pull up or down).
    func askToolingSplit() {
        let a = UIAlertController(title:"Tooling split",message:"Makes a mold block round the main body, removes the part from it, and splits it at the parting line into core and cavity bodies. The parting line must be flat and square to Z. Margin is the block's wall round the part.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Margin (mm)"; $0.text = "10"; $0.keyboardType = .decimalPad; CalculatorPad.attach(to:$0) }
        for (title,up) in [("Mold opens up (+Z)",true),("Mold opens down (−Z)",false)] {
            a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                guard let self else { return }
                guard let margin = DocumentUnits.parseNumber(a?.textFields?.first?.text ?? "").map(Float.init) else { message("Enter a margin."); return }
                let main = part.rebuildBodies().solids[.primarySolid] ?? []
                guard let z = main.partingLines(pull:V(0,0,up ? 1 : -1)).planarAt else {
                    message("The parting line for that direction isn't flat, so it can't split with one plane. Check it with Evaluate → Parting line.")
                    return
                }
                guard let steps = ToolingSplit.steps(for:part,pullUp:up,at:z,margin:margin) else { message("That tooling split can't be built. Try a different margin."); return }
                let next = part+steps
                let before = part.count
                if let error = next.rebuildBodies().errors.first(where:{ $0.key >= before })?.value { message(error); return }
                commit(next)
                message(String(format:"Core and cavity split at %.2f mm. Hide the part body to see the cavity.",DocumentUnits.current.toDisplay(mm:Double(z))))
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

/// Keeps the photo picker's delegate alive while it's on screen.
private final class DecalPicker: NSObject, PHPickerViewControllerDelegate {
    var done:((UIImage?) -> Void)?
    func picker(_ picker:PHPickerViewController,didFinishPicking results:[PHPickerResult]) {
        picker.dismiss(animated:true)
        guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass:UIImage.self) else { done?(nil); done = nil; return }
        provider.loadObject(ofClass:UIImage.self) { [weak self] object,_ in
            DispatchQueue.main.async { self?.done?(object as? UIImage); self?.done = nil }
        }
    }
}
private var activeDecalPicker: DecalPicker?

extension Editor {
    /// Decal: pick a picture and lay it on the tapped face.
    func pickDecal() {
        guard let hit = pickedLocation, let n = pickedNormal else { message("Tap a face first."); return }
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration:config)
        let delegate = DecalPicker()
        activeDecalPicker = delegate
        picker.delegate = delegate
        delegate.done = { [weak self] image in
            activeDecalPicker = nil
            guard let self, let image else { return }
            self.placeDecal(image,at:hit,normal:normalize(n))
        }
        present(picker,animated:true)
    }
    /// The picture, at most 1024 px on its longer side, as PNG.
    static func decalPNG(_ image:UIImage) -> Data? {
        let longest = max(image.size.width,image.size.height)
        guard longest > 0 else { return nil }
        let k = min(1,1024/longest)
        let size = CGSize(width:max(1,(image.size.width*k).rounded()),height:max(1,(image.size.height*k).rounded()))
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size:size,format:format).pngData { _ in image.draw(in:CGRect(origin:.zero,size:size)) }
    }
    func placeDecal(_ image:UIImage,at point:V,normal:V) {
        guard let png = Self.decalPNG(image), image.size.width > 0 else { message("That picture can't be used."); return }
        let b = solidFaces.bounds
        let suggested = max(1,(length(b.high-b.low)/3).rounded())
        let a = UIAlertController(title:"Decal",message:"Width of the picture on the face (its height follows the picture).",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Width (mm)"; $0.text = String(format:"%g",suggested); $0.keyboardType = .decimalPad; CalculatorPad.attach(to:$0) }
        a.addAction(UIAlertAction(title:"Place",style:.default) { [weak self,weak a] _ in
            guard let self, let w = DocumentUnits.parseNumber(a?.textFields?.first?.text ?? "").map(Float.init),
                  let decal = Decal.placed(png:png,at:point,normal:normal,width:w,aspect:Float(image.size.height/image.size.width)) else { self?.message("Enter a width from 0.1 mm."); return }
            var step = Feature(); step.uid = UUID(); step.decal = decal
            self.commit(self.part+[step])
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
    func askDecalSize(_ i:Int) {
        guard let d = part[i].decal else { return }
        let a = UIAlertController(title:"Decal size",message:"Width in mm; the height keeps the picture's shape.",preferredStyle:.alert)
        a.addTextField { $0.text = String(format:"%g",d.width); $0.keyboardType = .decimalPad; CalculatorPad.attach(to:$0) }
        a.addAction(UIAlertAction(title:"Resize",style:.default) { [weak self,weak a] _ in
            guard let self, let w = DocumentUnits.parseNumber(a?.textFields?.first?.text ?? "").map(Float.init), (0.1...20000).contains(w) else { self?.message("Enter a width from 0.1 mm."); return }
            var next = self.part
            next[i].decal?.height = d.height*w/d.width
            next[i].decal?.width = w
            guard next[i].valid else { self.message("That size can't be used."); return }
            self.commit(next)
        })
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}

extension Editor {
    /// SolidWorks Parting Surface from a closed parting line (3D sketch).
    func askPartingSurface(_ i:Int) {
        guard part.indices.contains(i), let loop = part[i].sketch3D else { return }
        let a = UIAlertController(title:"Parting surface",message:"A surface running outward from this closed curve, square to the direction the mold opens. Width in mm.",preferredStyle:.alert)
        a.addTextField { $0.placeholder = "Width (mm)"; $0.text = "15"; $0.keyboardType = .decimalPad; CalculatorPad.attach(to:$0) }
        for (title,pull) in [("Mold opens along Z",V(0,0,1)),("Mold opens along Y",V(0,1,0)),("Mold opens along X",V(1,0,0))] {
            a.addAction(UIAlertAction(title:title,style:.default) { [weak self,weak a] _ in
                guard let self else { return }
                guard let w = DocumentUnits.parseNumber(a?.textFields?.first?.text ?? "").map(Float.init),
                      let tris = PartingSurface.triangles(loop:loop,pull:pull,width:w) else {
                    self.message("This needs a closed curve (like a parting line) that never runs along the opening direction, and a width from 0.1 mm."); return
                }
                var step = Feature(); step.uid = UUID(); step.surfaceMesh = tris; step.label = "Parting Surface"
                self.commit(self.part+[step])
            })
        }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel))
        present(a,animated:true)
    }
}
