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

    func create(_ kind:Kind,named requested:String) throws -> URL {
        guard let name = availableName(requested,kind:kind) else { throw CocoaError(.fileWriteInvalidFileName) }
        let url = directory.appendingPathComponent(name).appendingPathExtension(kind.rawValue)
        let data = try kind == .part ? JSONEncoder().encode([Feature]()) : JSONEncoder().encode(Assembly())
        try data.write(to:url,options:.withoutOverwriting)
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
