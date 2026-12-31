import AppKit
import UniformTypeIdentifiers

/// Finds files with Spotlight. Claude gets names, folders and dates, never what is inside.
/// It can only open files from its latest search.
final class Files {
    private var found: [URL] = []

    private static let kinds = [
        "pdf": "com.adobe.pdf", "image": "public.image", "video": "public.movie", "audio": "public.audio",
        "document": "public.composite-content", "spreadsheet": "public.spreadsheet", "presentation": "public.presentation",
        "folder": "public.folder",
    ]
    /// Opening these could run something.
    private static let runnable: Set<String> = [
        "app", "command", "sh", "zsh", "bash", "tool", "pkg", "mpkg", "dmg", "iso", "scpt", "scptd", "applescript", "workflow",
        "jar", "py", "rb", "pl", "js", "terminal", "shortcut", "mobileconfig", "prefpane", "action", "plugin", "exe", "webloc",
        "inetloc", "fileloc", "url", "service", "saver", "kext", "osax", "xip",
    ]

    static func mayOpen(_ url: URL) -> Bool { !runnable.contains(url.pathExtension.lowercased()) }

    /// Builds the Spotlight search. Quotes and stars are removed, so words can't change the search itself.
    static func search(name: String, kind: String?) -> String? {
        let words = name.components(separatedBy: CharacterSet(charactersIn: "\"'\\*?()&|=<>!@#$%^{}[]` \n\t,.")).filter { !$0.isEmpty }
        var parts = words.prefix(6).map { "kMDItemFSName == \"*\($0)*\"cd" }
        if let kind = kind.flatMap({ kinds[$0.lowercased()] }) { parts.append("kMDItemContentTypeTree == \"\(kind)\"") }
        return parts.isEmpty ? nil : parts.joined(separator: " && ")
    }

    func find(name: String, kind: String?) -> Tools.Reply {
        guard let search = Self.search(name: name, kind: kind) else { return Tools.Reply(ok: false, text: "Give part of a name, or a kind of file.") }
        guard let query = MDQueryCreate(nil, search as CFString, nil, [kMDItemFSContentChangeDate] as CFArray) else {
            return Tools.Reply(ok: false, text: "The search didn't work.")
        }
        MDQuerySetSearchScope(query, [NSHomeDirectory()] as CFArray, 0)
        MDQuerySetSortOptionFlagsForAttribute(query, kMDItemFSContentChangeDate, UInt32(kMDQueryReverseSortOrderFlag.rawValue))
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return Tools.Reply(ok: false, text: "The search didn't work.") }

        let home = NSHomeDirectory()
        var all: [URL: Date] = [:]
        for index in 0..<min(MDQueryGetResultCount(query), 400) {
            let item = Unmanaged<MDItem>.fromOpaque(MDQueryGetResultAtIndex(query, index)).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String, path.hasPrefix(home + "/") else { continue }
            let folders = path.dropFirst(home.count + 1).components(separatedBy: "/")
            if folders[0] == "Library" || folders.contains(where: { $0.hasPrefix(".") || $0 == "node_modules" || $0.hasSuffix(".app") }) { continue }
            all[URL(fileURLWithPath: path)] = MDItemCopyAttribute(item, kMDItemFSContentChangeDate) as? Date ?? .distantPast
        }
        // Spotlight leaves these out, so look in them directly. macOS asks you about each one the first time.
        var closed: [String] = []
        for folder in ["Desktop", "Documents", "Downloads"] {
            guard let inside = Self.look(in: URL(fileURLWithPath: home + "/" + folder), name: name, kind: kind) else {
                closed.append(folder)
                continue
            }
            all.merge(inside) { first, _ in first }
        }
        let best = all.sorted { $0.value > $1.value }.prefix(15)
        found = best.map(\.key)
        let format = DateFormatter()
        format.dateFormat = "d MMM yyyy, h:mm a"
        var lines = best.enumerated().map { number, file in
            let folder = file.key.deletingLastPathComponent().path.dropFirst(home.count + 1)
            return "[\(number + 1)] \(file.key.lastPathComponent) (in \(folder.isEmpty ? "home folder" : String(folder)), changed \(format.string(from: file.value)))"
        }
        lines.insert(lines.isEmpty ? "No files found." : "Newest first:", at: 0)
        if !closed.isEmpty { lines.append("Momo isn't allowed to look in: \(closed.joined(separator: ", ")). Only the user can change that.") }
        return Tools.Reply(ok: true, text: lines.joined(separator: "\n"))
    }

    /// Nil if macOS doesn't let Momo look in this folder.
    private static func look(in folder: URL, name: String, kind: String?) -> [URL: Date]? {
        guard (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil else { return nil }
        let words = AppMatcher.words(in: name)
        let wanted = kind.flatMap { kinds[$0.lowercased()] }.flatMap { UTType($0) }
        let keys: [URLResourceKey] = [.contentTypeKey, .contentModificationDateKey]
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var result: [URL: Date] = [:]
        var seen = 0
        while let url = files?.nextObject() as? URL, seen < 30_000 {
            seen += 1
            if url.lastPathComponent == "node_modules" { files?.skipDescendants() }
            let file = url.lastPathComponent.lowercased()
            guard words.allSatisfy({ file.contains($0) }), let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if let wanted, values.contentType?.conforms(to: wanted) != true { continue }
            result[URL(fileURLWithPath: url.path)] = values.contentModificationDate ?? .distantPast
        }
        return result
    }

    func open(_ number: Int, inFinder: Bool) -> Tools.Reply {
        guard found.indices.contains(number - 1) else { return Tools.Reply(ok: false, text: "Search for the file first.") }
        let url = found[number - 1]
        if inFinder {
            DispatchQueue.main.sync { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            return Tools.Reply(ok: true, text: "Showed \(url.lastPathComponent) in Finder.")
        }
        guard Self.mayOpen(url) else {
            return Tools.Reply(ok: false, text: "Momo doesn't open files that can run something. It can show it in Finder instead.")
        }
        return DispatchQueue.main.sync { NSWorkspace.shared.open(url) }
            ? Tools.Reply(ok: true, text: "Opened \(url.lastPathComponent).") : Tools.Reply(ok: false, text: "It couldn't be opened.")
    }
}
