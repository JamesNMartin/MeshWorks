import Foundation

/// SolidWorks-style custom properties (File → Properties → Custom): named
/// text values kept beside the part file ("Name.meshworks.props").
struct CustomProperties: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var name: String
        var value: String
    }
    var entries: [Entry] = []

    /// The usual SolidWorks property names, offered first.
    static let standardNames = ["Description","PartNo","Revision","Material","Finish","Vendor","DrawnBy","CheckedBy","Project","Weight"]

    subscript(name: String) -> String? {
        entries.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map(\.value)
    }
    /// Sets (or with nil/empty, removes) a property; names are unique,
    /// case-insensitively, and keep their first spelling.
    mutating func set(_ name: String, _ value: String?) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        let v = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let k = entries.firstIndex(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) {
            if v.isEmpty { entries.remove(at: k) } else { entries[k].value = v }
        } else if !v.isEmpty {
            entries.append(Entry(name: n, value: v))
        }
    }
    var valid: Bool {
        entries.count <= 100 && entries.allSatisfy { !$0.name.isEmpty && $0.name.count <= 64 && $0.value.count <= 500 } &&
            Set(entries.map { $0.name.lowercased() }).count == entries.count
    }
    /// Title block text: "PartNo – Description", either alone, or nil.
    var titleLine: String? {
        let parts = [self["PartNo"], self["Description"]].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " – ")
    }

    // MARK: Storage
    static func url(for document: URL) -> URL { document.appendingPathExtension("props") }
    static func load(for document: URL) -> CustomProperties {
        guard let data = try? Data(contentsOf: url(for: document)),
              let p = try? JSONDecoder().decode(CustomProperties.self, from: data), p.valid else { return CustomProperties() }
        return p
    }
    func save(for document: URL) throws {
        let target = Self.url(for: document)
        if entries.isEmpty { try? FileManager.default.removeItem(at: target); return }
        try JSONEncoder().encode(self).write(to: target, options: .atomic)
    }
    /// Properties of the open document (drawings read them for the title block).
    static var current = CustomProperties()
}
