import Foundation

struct ProjectStore {
    enum Kind:String {
        case part = "meshworks"
        case assembly = "mwassembly"
        var title:String { self == .part ? "Part" : "Assembly" }
    }
    struct Entry {
        let url:URL
        let kind:Kind
        let modified:Date
        var name:String { url.deletingPathExtension().lastPathComponent }
    }

    let directory:URL

    func entries() throws -> [Entry] {
        let files = try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.contentModificationDateKey,.isRegularFileKey])
        return files.compactMap { url in
            guard let kind = Kind(rawValue:url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys:[.contentModificationDateKey,.isRegularFileKey]),
                  values.isRegularFile == true else { return nil }
            return Entry(url:url,kind:kind,modified:values.contentModificationDate ?? .distantPast)
        }.sorted { $0.modified > $1.modified }
    }

    func availableName(_ requested:String,kind:Kind) -> String? {
        let base = requested.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !base.isEmpty,!base.hasPrefix("."),!base.contains("/"),!base.contains("\\"),!base.contains(":"),base.count <= 80 else { return nil }
        var candidate = base
        var copy = 2
        while FileManager.default.fileExists(atPath:directory.appendingPathComponent(candidate).appendingPathExtension(kind.rawValue).path) {
            candidate = "\(base) \(copy)"
            copy += 1
        }
        return candidate
    }

    func create(_ kind:Kind,named requested:String,units:DocumentUnits? = nil) throws -> URL {
        guard let name = availableName(requested,kind:kind) else { throw CocoaError(.fileWriteInvalidFileName) }
        let url = directory.appendingPathComponent(name).appendingPathExtension(kind.rawValue)
        let data = try kind == .part ? JSONEncoder().encode([Feature]()) : JSONEncoder().encode(Assembly())
        try data.write(to:url,options:.withoutOverwriting)
        if let units { try units.save(for:url) }
        return url
    }
    /// Delete a document and its units file.
    func remove(_ entry:Entry) throws {
        try FileManager.default.removeItem(at:entry.url)
        try? FileManager.default.removeItem(at:DocumentUnits.url(for:entry.url))
        try? FileManager.default.removeItem(at:CustomProperties.url(for:entry.url))
    }
    func rename(_ entry:Entry,to requested:String) throws -> URL {
        guard requested.trimmingCharacters(in:.whitespacesAndNewlines) != entry.name else { return entry.url }
        guard let name = availableName(requested,kind:entry.kind) else { throw CocoaError(.fileWriteInvalidFileName) }
        let url = directory.appendingPathComponent(name).appendingPathExtension(entry.kind.rawValue)
        try FileManager.default.moveItem(at:entry.url,to:url)
        let units = DocumentUnits.url(for:entry.url)
        if FileManager.default.fileExists(atPath:units.path) { try? FileManager.default.moveItem(at:units,to:DocumentUnits.url(for:url)) }
        let props = CustomProperties.url(for:entry.url)
        if FileManager.default.fileExists(atPath:props.path) { try? FileManager.default.moveItem(at:props,to:CustomProperties.url(for:url)) }
        return url
    }
    func duplicate(_ entry:Entry) throws -> URL {
        guard let name = availableName(entry.name+" copy",kind:entry.kind) else { throw CocoaError(.fileWriteInvalidFileName) }
        let url = directory.appendingPathComponent(name).appendingPathExtension(entry.kind.rawValue)
        try FileManager.default.copyItem(at:entry.url,to:url)
        let units = DocumentUnits.url(for:entry.url)
        if FileManager.default.fileExists(atPath:units.path) { try? FileManager.default.copyItem(at:units,to:DocumentUnits.url(for:url)) }
        let props = CustomProperties.url(for:entry.url)
        if FileManager.default.fileExists(atPath:props.path) { try? FileManager.default.copyItem(at:props,to:CustomProperties.url(for:url)) }
        return url
    }

    func importDocument(_ source:URL) throws -> URL {
        guard let kind = Kind(rawValue:source.pathExtension.lowercased()),
              let name = availableName(source.deletingPathExtension().lastPathComponent,kind:kind) else {
            throw CocoaError(.fileReadUnknown)
        }
        let data = try Data(contentsOf:source)
        if kind == .part { _ = try JSONDecoder().decode([Feature].self,from:data) }
        else {
            let assembly = try JSONDecoder().decode(Assembly.self,from:data)
            guard assembly.valid else { throw CocoaError(.fileReadCorruptFile) }
        }
        let target = directory.appendingPathComponent(name).appendingPathExtension(kind.rawValue)
        try data.write(to:target,options:.withoutOverwriting)
        return target
    }

    func removeOldProjects() throws {
        for entry in try entries() { try FileManager.default.removeItem(at:entry.url) }
    }
}

extension Feature {
    /// SolidWorks Insert Part (as a copy): another part's solid as a new
    /// body in this one. Nil when that part has no solid.
    static func insertedPart(_ steps:[Feature],name:String) -> Feature? {
        let faces = steps.rebuild().filter { $0.bodySlot != Face.surfaceSlot }
        let tris = faces.flatMap { $0.triangles }
        guard !tris.isEmpty else { return nil }
        var f = Feature()
        f.mesh = tris
        f.uid = UUID()
        f.body = f.uid
        f.label = "Insert · "+name
        return f.valid ? f : nil
    }
}

extension Array where Element == Feature {
    /// SolidWorks Save Bodies: each solid body as the steps of its own part
    /// (one imported-body step), named after the part and body number.
    func savedBodies(name:String) -> [(name:String,steps:[Feature])] {
        let result = rebuildBodies()
        return result.ids.enumerated().compactMap { k,id in
            let tris = (result.solids[id] ?? []).filter { $0.bodySlot != Face.surfaceSlot }.flatMap { $0.triangles }
            guard !tris.isEmpty else { return nil }
            var f = Feature(); f.mesh = tris; f.uid = UUID(); f.label = "Body \(k+1)"
            guard f.valid else { return nil }
            return ("\(name) - Body \(k+1)",[f])
        }
    }
}
extension ProjectStore {
    /// Writes `steps` as a new part named `requested` (or the next free name).
    func save(_ steps:[Feature],named requested:String) throws -> URL {
        guard let name = availableName(requested,kind:.part) else { throw CocoaError(.fileWriteInvalidFileName) }
        let url = directory.appendingPathComponent(name).appendingPathExtension(Kind.part.rawValue)
        try JSONEncoder().encode(steps).write(to:url,options:.withoutOverwriting)
        return url
    }
}

/// SolidWorks Library Feature: a sketch with the features built from it,
/// saved to reuse in other parts. Inserted copies get fresh ids (every
/// link between the copied steps is rewritten) and drop links to faces,
/// planes or bodies outside the set, landing on their own sketch planes.
enum LibraryFeature {
    static let fileExtension = "mwfeature"
    static func directory(in documents:URL) -> URL { documents.appendingPathComponent("Library Features",isDirectory:true) }
    /// Steps `indices` of `part`, detached from anything outside them.
    static func extract(_ part:[Feature],indices:[Int]) -> [Feature]? {
        let resolved = part.supported()?.steps ?? part
        let chosen = Array(Set(indices)).sorted().filter { resolved.indices.contains($0) }.map { resolved[$0] }
        guard !chosen.isEmpty else { return nil }
        let ids = Set(chosen.compactMap(\.uid))
        let out = chosen.map { f -> Feature? in
            var g = f
            if let s = g.support, !ids.contains(s.parent) { g.support = nil }
            if let p = g.planeRef, !ids.contains(p) { g.planeRef = nil }
            if let b = g.body, !ids.contains(b) { g.body = nil }
            if let p = g.profile, !ids.contains(p) { return nil }
            return g
        }.compactMap { $0 }
        return out.count == chosen.count && out.supported() != nil ? out : nil
    }
    /// A copy with new ids, ready to append to a part.
    static func instance(_ steps:[Feature]) -> [Feature]? {
        guard var json = try? String(decoding:JSONEncoder().encode(steps),as:UTF8.self) else { return nil }
        for id in steps.compactMap(\.uid) {
            json = json.replacingOccurrences(of:id.uuidString,with:UUID().uuidString)
        }
        guard let copy = try? JSONDecoder().decode([Feature].self,from:Data(json.utf8)), copy.allSatisfy(\.valid) else { return nil }
        return copy
    }
}
