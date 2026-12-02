//
//  Project.swift
//  Workshop
//
//  A project is a folder made the designing-objects-in-code way: a Makefile
//  that builds it, its parts as STLs in out/, sliced plates in out/print/,
//  pictures in out/, and maybe a print.json, the recipe slice.py prints it
//  with. Everything here is read from that folder; nothing is kept apart.
//

import Foundation

nonisolated struct Project: Identifiable, Equatable, Sendable {
    var url: URL
    var name: String
    /// The parts, from out/*.stl.
    var parts: [Part] = []
    /// The parts where they go together, from out/assembled/*.stl.
    var assembled: [URL] = []
    /// Sliced plates, from out/print/*.gcode.3mf.
    var plates: [Plate] = []
    /// Pictures the project renders, out/*.png, newest first.
    var pictures: [URL] = []
    /// What make can do here.
    var targets: [MakeTarget] = []
    /// PART or PLATE: the variable its Makefile picks a part or plate by.
    var partVariable: String?
    var recipe: Recipe?
    /// The files to open: design.py, the Makefile, print.json, slice.py…
    var files: [URL] = []
    /// What can be tweaked in its design (Parameters.swift).
    var parameters: [Parameter] = []

    /// The Makefile's first target, what plain make builds: what a tweak rebuilds.
    var buildTarget: String? { targets.first?.name }

    var id: URL { url }
    var out: URL { url.appending(path: "out") }

    /// Whether two URLs are the same folder. URL == isn't enough: a folder's
    /// URL built by appending to a directory standardizes with a trailing
    /// slash, one made from its path without.
    static func samePlace(_ a: URL, _ b: URL) -> Bool { a.standardizedFileURL.path == b.standardizedFileURL.path }

    func part(named name: String) -> Part? { parts.first { $0.name == name } }

    /// The sliced plate that prints that part: its own, or a plate that has it among its objects.
    func plate(for part: Part) -> Plate? {
        plates.first { $0.name == part.name } ?? plates.first { $0.objects.contains(part.name) }
    }

    /// The part a plate is named for, if any.
    func part(for plate: Plate) -> Part? { part(named: plate.name) }
}

nonisolated struct Part: Identifiable, Equatable, Hashable, Sendable {
    var name: String
    var stl: URL
    var modified: Date

    var id: URL { stl }
}

/// One sliced plate: a .gcode.3mf and what its slice_info says.
nonisolated struct Plate: Identifiable, Equatable, Hashable, Sendable {
    var url: URL
    var modified: Date
    /// The object names on it.
    var objects: [String] = []
    /// Seconds, as the slicer predicts.
    var seconds: Double?
    var grams: Double?
    var filaments: [JobFilament] = []
    var pauses = 0
    /// The spool picked for it in print.json's "parts": its slot is the one to print from.
    var spool: UUID?

    var id: URL { url }
    var name: String { url.lastPathComponent.replacingOccurrences(of: ".gcode.3mf", with: "") }

    static func == (a: Plate, b: Plate) -> Bool { a.url == b.url && a.modified == b.modified }
    func hash(into hasher: inout Hasher) { hasher.combine(url); hasher.combine(modified) }

    init(url: URL, modified: Date, sliceInfo xml: String) {
        self.url = url
        self.modified = modified
        filaments = Job.filaments(inSliceInfo: xml)
        objects = Self.attributes("object", "name", in: xml)
        let metadata = Dictionary(zip(Self.attributes("metadata", "key", in: xml), Self.attributes("metadata", "value", in: xml)),
                                  uniquingKeysWith: { a, _ in a })
        seconds = metadata["prediction"].flatMap(Double.init)
        grams = metadata["weight"].flatMap(Double.init)
        pauses = metadata["pause_count"].flatMap(Int.init) ?? 0
    }

    /// That attribute of every <tag …> in the XML, in order.
    static func attributes(_ tag: String, _ name: String, in xml: String) -> [String] {
        xml.components(separatedBy: "<\(tag) ").dropFirst().compactMap { piece in
            let head = piece.prefix { $0 != ">" }
            guard let range = head.range(of: "\(name)=\"") else { return nil }
            return String(head[range.upperBound...].prefix { $0 != "\"" })
        }
    }
}

/// A Makefile target, and the comment above it.
nonisolated struct MakeTarget: Identifiable, Equatable, Hashable, Sendable {
    var name: String
    var about: String
    var id: String { name }

    /// Targets that need a person at a terminal (send.py asks before it prints), so the app prints its own way.
    var needsTerminal: Bool { name == "send" }

    /// Reads the targets out of a Makefile: lines that start with a name and a colon, not
    /// variables, files or special targets, each with the comment lines just above it.
    static func parse(_ makefile: String) -> [MakeTarget] {
        var found: [MakeTarget] = [], comment: [String] = []
        for line in makefile.components(separatedBy: .newlines) {
            if line.hasPrefix("#") {
                comment.append(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))
                continue
            }
            defer { if !line.hasPrefix("\t") { comment = [] } }
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix("\t"), !line.hasPrefix(" ") else { continue }
            let name = String(line[..<colon])
            let after = line[line.index(after: colon)...]
            guard !name.isEmpty, !after.hasPrefix("="), !name.hasPrefix("."), !name.contains("$"),
                  !name.contains("/"), !name.contains("."), !name.contains(" "),
                  !found.contains(where: { $0.name == name }) else { continue }
            found.append(MakeTarget(name: name, about: comment.joined(separator: " ")))
        }
        return found
    }

    /// PART ?= or PLATE ?=: the variable a Makefile picks a part by.
    static func partVariable(_ makefile: String) -> String? {
        for name in ["PART", "PLATE"] where makefile.range(of: "^\(name) *\\?=", options: .regularExpression) != nil
            || makefile.components(separatedBy: .newlines).contains(where: { $0.hasPrefix("\(name) ?=") }) {
            return name
        }
        return nil
    }
}

/// print.json: what slice.py prints a project's parts with.
nonisolated struct Recipe: Equatable, Sendable {
    var process: String?
    var filament: String?
    var colour: String?
    /// The slicer settings it changes, by Bambu's own names.
    var settings: [(key: String, value: String)] = []
    /// Per-object changes, by object name.
    var objects: [String: [(key: String, value: String)]] = [:]
    /// A part's own spool, by part name: slice.py prints that part alone with it.
    var parts: [String: PartSpool] = [:]

    nonisolated struct PartSpool: Equatable, Sendable {
        var spool: UUID?
        var colour: String?
        var filament: String?
    }

    static func == (a: Recipe, b: Recipe) -> Bool {
        a.process == b.process && a.filament == b.filament && a.colour == b.colour && a.parts == b.parts
            && a.settings.map(\.key) == b.settings.map(\.key) && a.settings.map(\.value) == b.settings.map(\.value)
    }

    init?(data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        process = json["process"] as? String
        filament = json["filament"] as? String
        colour = json["colour"] as? String ?? json["color"] as? String
        func pairs(_ any: Any?) -> [(key: String, value: String)] {
            ((any as? [String: Any]) ?? [:]).map { ($0.key, Self.text($0.value)) }.sorted { $0.key < $1.key }
        }
        settings = pairs(json["settings"])
        for (name, value) in (json["objects"] as? [String: Any]) ?? [:] { objects[name] = pairs(value) }
        for (name, value) in (json["parts"] as? [String: [String: Any]]) ?? [:] {
            parts[name] = PartSpool(spool: (value["spool"] as? String).flatMap(UUID.init(uuidString:)),
                                    colour: value["colour"] as? String, filament: value["filament"] as? String)
        }
    }

    /// The colour a part prints in: its own spool's, or the recipe's.
    func colour(for part: String) -> String? { parts[part]?.colour ?? colour }

    /// Writes the spool a part prints from into the project's print.json
    /// (made if there isn't one), or with nil takes the part's own back out
    /// so it prints as the recipe says. The rest of the file is kept.
    static func use(_ spool: Spool?, for part: String, in project: URL) throws {
        let url = project.appending(path: "print.json")
        var json: [String: Any] = [:]
        if let data = try? Data(contentsOf: url) {
            guard let read = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
            }
            json = read
        }
        var parts = json["parts"] as? [String: Any] ?? [:]
        if let spool {
            var own = parts[part] as? [String: Any] ?? [:]     // keeps any settings of its own
            own["spool"] = spool.id.uuidString
            own["colour"] = "#" + spool.colorHex.uppercased()
            own["filament"] = spool.profile.isEmpty ? "Generic \(Materials.family(spool.material)) @BBL P2S" : spool.profile
            parts[part] = own
        } else {
            parts[part] = nil
        }
        json["parts"] = parts.isEmpty ? nil : parts
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try (data + Data("\n".utf8)).write(to: url, options: .atomic)
    }

    static func text(_ value: Any) -> String {
        if let string = value as? String { return string }
        if let array = value as? [Any] { return array.map(text).joined(separator: ", ") }
        return "\(value)"
    }

    /// The settings people care about, in words, by Bambu's key.
    static let words: [String: String] = [
        "wall_loops": "Walls", "sparse_infill_density": "Infill", "sparse_infill_pattern": "Infill pattern",
        "brim_type": "Brim", "brim_width": "Brim width", "enable_support": "Supports", "curr_bed_type": "Plate",
        "layer_height": "Layer height", "top_shell_layers": "Top layers", "bottom_shell_layers": "Bottom layers",
        "print_speed": "Speed",
    ]

    static func describe(_ key: String, _ value: String) -> (label: String, value: String) {
        let label = words[key] ?? key.replacingOccurrences(of: "_", with: " ").capitalized
        switch (key, value) {
        case ("enable_support", "0"): return (label, "Off")
        case ("enable_support", "1"): return (label, "On")
        case ("brim_type", "no_brim"): return (label, "None")
        case ("brim_type", "outer_only"): return (label, "Outside")
        case ("curr_bed_type", let plate): return (label, plate.replacingOccurrences(of: " Plate", with: ""))
        default: return (label, value)
        }
    }
}

// MARK: Reading a project folder

nonisolated enum ProjectReader {
    static func read(_ url: URL) -> Project {
        let fm = FileManager.default
        var project = Project(url: url, name: displayName(url))
        func files(_ folder: URL, _ suffix: String) -> [(URL, Date)] {
            let urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                    options: [.skipsHiddenFiles])) ?? []
            return urls.filter { $0.lastPathComponent.hasSuffix(suffix) }.map {
                ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            }
        }
        project.parts = files(project.out, ".stl").map { Part(name: $0.0.deletingPathExtension().lastPathComponent, stl: $0.0, modified: $0.1) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        project.assembled = files(project.out.appending(path: "assembled"), ".stl").map(\.0).sorted { $0.path < $1.path }
        project.plates = files(project.out.appending(path: "print"), ".gcode.3mf").compactMap { url, modified in
            guard let xml = Zip.text(url, "Metadata/slice_info.config") else { return nil }
            return Plate(url: url, modified: modified, sliceInfo: xml)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        project.pictures = files(project.out, ".png").sorted { $0.1 > $1.1 }.map(\.0)
        if let makefile = try? String(contentsOf: url.appending(path: "Makefile"), encoding: .utf8) {
            project.targets = MakeTarget.parse(makefile)
            project.partVariable = MakeTarget.partVariable(makefile)
        }
        if let data = try? Data(contentsOf: url.appending(path: "print.json")) { project.recipe = Recipe(data: data) }
        for index in project.plates.indices { project.plates[index].spool = project.recipe?.parts[project.plates[index].name]?.spool }
        let wanted = ["design.py", "case.py", "stand.py", "print.json", "slice.py", "Makefile", "README.md"]
        project.files = wanted.map { url.appending(path: $0) }.filter { fm.fileExists(atPath: $0.path) }
        project.parameters = ParameterReader.read(project: url)
        return project
    }

    /// shelf-bracket → Shelf bracket; case in Widget → Widget case.
    static func displayName(_ url: URL) -> String {
        var name = url.lastPathComponent
        if ["case", "app", "model"].contains(name.lowercased()) { name = url.deletingLastPathComponent().lastPathComponent + " " + name }
        name = name.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}

/// Reading a member out of a zip (a 3mf is one) with the system's unzip.
nonisolated enum Zip {
    static func data(_ archive: URL, _ member: String) -> Data? {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/unzip")
        process.arguments = ["-p", archive.path, member]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 && !data.isEmpty ? data : nil
    }

    static func text(_ archive: URL, _ member: String) -> String? {
        data(archive, member).map { String(decoding: $0, as: UTF8.self) }
    }
}
