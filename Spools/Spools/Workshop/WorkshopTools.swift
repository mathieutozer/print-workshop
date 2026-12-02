//
//  WorkshopTools.swift
//  Workshop
//
//  The tools the MCP server offers. They drive the same state the window
//  shows, so the person sees what an agent does as it does it. Printing
//  and cancelling only open the app's own confirmation: an agent can ask,
//  the person decides.
//

import AppKit
import Foundation

@MainActor
final class WorkshopTools {
    let workshop: Workshop
    let library: Library
    let monitor: PrinterMonitor

    init(workshop: Workshop, library: Library, monitor: PrinterMonitor) {
        self.workshop = workshop
        self.library = library
        self.monitor = monitor
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static let instructions = """
    Workshop is the person's app for their 3D-printing projects: each project is a folder with a Makefile, \
    its parts as STLs in out/, sliced plates in out/print/, and a Bambu Lab P2S printer with an AMS on the LAN. \
    Use these tools for what code can't do: see a part (snapshot), run make targets and read the log, tweak \
    the design's marked parameters, read the printer, the spools and the job history, and drive the window. \
    Edit the project's files yourself for anything else. print_plate only asks: the person confirms in the \
    app, so tell them what you've asked for, and never ask for a print without their go-ahead. Cancelling or \
    stopping a print isn't something these tools do; it's the person's.
    """

    static let listing: [[String: Any]] = [
        tool("status", "What the app shows now: the chosen project, part and plate, the stage, the inspector tab, make's state, the printer's state, and a print waiting for the person.", [:]),
        tool("list_projects", "The projects: name, folder, parts, plates, make targets and how many parameters.", [:]),
        tool("get_project", "Everything about one project: parts (STL, when built, its plate), sliced plates (time, grams, filament, objects), make targets and their descriptions, print.json, parameters, pictures and files.", ["project": string("Name or folder")], ["project"]),
        tool("add_project", "Adds a project folder (one with a Makefile, parts going to out/) to the app.", ["path": string("The folder; ~ is home")], ["path"]),
        tool("reload", "Reads a project's folder again, after you change its files.", ["project": string("Name or folder")], ["project"]),
        tool("new_project", "Makes a new project: a folder set up by the design kit (design.py from its template, a Makefile that runs the kit) with printing added (print, print-all, studio, print.json), its sizes marked tweak. Adds it, shows it and builds the template part. Then write design.py (write_file) and make design.", [
            "name": string("Its name: shelf bracket becomes the folder shelf-bracket"), "about": string("What it is, in a line, for design.py's first line"),
            "folder": string("The folder to make it in (default ~/code/3D)"),
        ], ["name"]),
        tool("remove_project", "Takes a project off the app's list. Its folder and files stay as they are.", ["project": string("Name or folder")], ["project"]),
        tool("list_files", "The files in a project's folder (not inside out/ or .venv), with sizes and when they changed.", ["project": string("Name or folder"), "path": string("A folder inside it")], ["project"]),
        tool("read_file", "Reads a text file in a project's folder.", ["project": string("Name or folder"), "path": string("Relative to the project's folder")], ["project", "path"]),
        tool("write_file", "Writes a text file in a project's folder, replacing it: design.py, a helper module, print.json, a check. Only inside the project's folder. Reload or make after.", [
            "project": string("Name or folder"), "path": string("Relative to the project's folder"), "content": string("The whole file"),
        ], ["project", "path", "content"]),
        tool("select", "Shows something in the window: a project, its part or sliced plate, the stage (alone, assembly, studio, plate), the inspector tab (part, parameters, printer, recipe, history) and the navigator (projects, spools, printer).", [
            "project": string("Name or folder"), "part": string("Part name"), "plate": string("Sliced plate name"),
            "stage": enumeration(["alone", "assembly", "studio", "plate"]), "inspector": enumeration(["part", "parameters", "printer", "recipe", "history"]),
            "navigator": enumeration(["projects", "spools", "printer"]), "picture": string("A picture's file name, for the studio stage"),
        ]),
        tool("view", "Moves the 3D viewport's camera, as Blender's numpad does: a named view, perspective or orthographic, orbit, zoom, frame.", [
            "angle": enumeration(ViewAngle.allCases.map(\.rawValue)), "orthographic": ["type": "boolean"],
            "orbit_yaw": number("Degrees to turn round"), "orbit_pitch": number("Degrees to tilt"), "zoom": number("Factor: below 1 closer, above 1 farther"),
            "frame": ["type": "boolean", "description": "Fit what's shown in view"],
        ]),
        tool("snapshot", "A picture of the stage as the person sees it: the part in 3D (alone or in assembly), the sliced plate as the slicer drew it, or a studio picture. Choose the project, part, stage and angle first, or pass them here.", [
            "project": string("Name or folder"), "part": string("Part name"), "plate": string("Plate name"),
            "stage": enumeration(["alone", "assembly", "plate", "studio"]), "angle": enumeration(ViewAngle.allCases.map(\.rawValue)),
            "save_to": string("Also save the PNG here"),
        ]),
        tool("make", "Runs make TARGET in the project's folder, the way the Build list does, with PART or PLATE set to the chosen part when the Makefile takes one. Waits for it unless wait is false, and returns the end of its output.", [
            "project": string("Name or folder"), "target": string("The make target"),
            "variables": ["type": "object", "description": "More VAR=value, as strings", "additionalProperties": ["type": "string"]],
            "part": string("The part or plate to pass as PART or PLATE"), "wait": ["type": "boolean"],
            "lines": ["type": "integer", "description": "How many lines of output to return (default 60)"],
        ], ["project", "target"]),
        tool("build_log", "make's output so far, or the last run's.", ["lines": ["type": "integer"]]),
        tool("stop_make", "Stops the make that's running.", [:]),
        tool("get_parameters", "The project's tweakable parameters: the constants marked tweak in its Python, with their files, values, ranges and what they are.", ["project": string("Name or folder")], ["project"]),
        tool("set_parameter", "Changes a parameter's value in its file, as the inspector does, and rebuilds the design (make's first target) unless rebuild is false. Waits for the rebuild unless wait is false.", [
            "project": string("Name or folder"), "name": string("The constant's name"), "value": ["description": "A number, true/false or text"],
            "file": string("Its file, when two files have one by that name"), "rebuild": ["type": "boolean"], "wait": ["type": "boolean"],
        ], ["project", "name", "value"]),
        tool("printer_status", "The printer now: its state, the job, progress, temperatures, fans, speed, faults (HMS codes), and what the AMS reads in each slot.", [:]),
        tool("spools", "The spools: what's recorded in each slot (A1–A4, EXT), what the printer reads there, and the ones on the shelf.", [:]),
        tool("history", "The jobs sent to the printer, newest first, with how they ended.", ["project": string("Only this project's")]),
        tool("use_spool", "Picks the spool a part or plate prints from, as the Part tab's Spool menu does: written into the project's print.json (\"parts\"), then sliced again with that colour and filament (make print PART=…, or make print-PLATE for a plate of several parts); the print goes from that spool's slot. Leave out spool to print it as the recipe says again.", ["project": string("Name or folder"), "part": string("Part or plate name"), "spool": string("A slot (A1…A4, EXT) or a spool's id; leave out for the recipe's")], ["project", "part"]),
        tool("slot_fits", "For a sliced plate, how each slot fits it: has the material and colour, enough left, or why not.", ["project": string("Name or folder"), "plate": string("Plate name")], ["project", "plate"]),
        tool("print_plate", "Asks for a sliced plate to print: opens the app's print popover with the slot chosen, for the person to look over and press Print. Nothing prints until they do. Only after the person has said to print.", [
            "project": string("Name or folder"), "plate": string("Plate name"), "slot": enumeration(SlotID.allCases.map(\.rawValue)),
        ], ["project", "plate"]),
        tool("printer_control", "Changes the printer in ways that can be put back: pause, resume, the light, speed (1 silent – 4 ludicrous). Fans (part, aux, chamber; 0–100), nozzle and bed targets (°C), and loading or unloading filament only while it isn't printing. There's no way to cancel or stop a print here: that's the person's, on the printer or in the app.", [
            "action": enumeration(["pause", "resume", "light_on", "light_off", "speed", "fan", "nozzle_temperature", "bed_temperature", "load", "unload"]),
            "level": ["type": "integer", "description": "Speed 1–4"], "fan": enumeration(["part", "aux", "chamber"]),
            "value": number("Fan percent, or °C"), "slot": enumeration(SlotID.ams.map(\.rawValue)),
        ], ["action"]),
        tool("open", "Opens something of a project's on the person's Mac: blender (its scene), bambu_studio (a plate), finder, printer_window, or one of its files by name.", [
            "project": string("Name or folder"), "what": string("blender, bambu_studio, finder, printer_window, or a file name"), "plate": string("For bambu_studio"),
        ], ["what"]),
    ]

    // MARK: Calls

    func call(_ name: String, arguments a: [String: Any]) async throws -> [String: Any] {
        switch name {
        case "status": return text(status())
        case "list_projects": return text(workshop.projects.map(summary))
        case "get_project": return text(detail(try project(a)))
        case "add_project":
            guard let path = a["path"] as? String else { throw Failure("path is needed") }
            let url = URL(filePath: (path as NSString).expandingTildeInPath).standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.appending(path: "Makefile").path) else { throw Failure("\(path) has no Makefile") }
            workshop.add(folder: url)
            try await Task.sleep(for: .seconds(1))
            return text(workshop.projects.first { $0.url == url }.map(summary) ?? ["added": path])
        case "reload":
            let p = try project(a)
            workshop.reload(p.url)
            try await Task.sleep(for: .milliseconds(600))
            return text(summary(workshop.projects.first { $0.url == p.url } ?? p))
        case "new_project":
            guard let name = a["name"] as? String else { throw Failure("name is needed") }
            let parent = (a["folder"] as? String).map { URL(filePath: ($0 as NSString).expandingTildeInPath) } ?? ProjectMaker.defaultParent
            let p = try await workshop.newProject(name: name, in: parent, about: a["about"] as? String)
            var result = detail(p)
            result["note"] = "Made and building the template part (make \(p.buildTarget ?? "design")). Write design.py, then make design."
            return text(result)
        case "remove_project":
            let p = try project(a)
            workshop.remove(p)
            return text(["removed": p.name, "folder": p.url.path, "note": "Its files are untouched"])
        case "list_files": return text(try listFiles(a))
        case "read_file":
            let file = try inside(try project(a), a["path"] as? String)
            guard let data = try? Data(contentsOf: file) else { throw Failure("No file \(a["path"] as? String ?? "")") }
            guard data.count <= 1 << 20 else { throw Failure("It's over 1 MB") }
            guard let text = String(data: data, encoding: .utf8) else { throw Failure("It isn't text") }
            return ["content": [["type": "text", "text": text]]]
        case "write_file":
            let p = try project(a)
            let file = try inside(p, a["path"] as? String)
            guard let content = a["content"] as? String else { throw Failure("content is needed") }
            guard !file.path.contains("/out/"), !file.path.contains("/.venv/") else { throw Failure("out/ is what make writes; write the sources") }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let existed = FileManager.default.fileExists(atPath: file.path)
            try content.write(to: file, atomically: true, encoding: .utf8)
            workshop.reload(p.url)
            return text(["wrote": relative(file, to: p), "bytes": content.utf8.count, "replaced": existed])
        case "select":
            try select(a)
            return text(status())
        case "view":
            view(a)
            return text(["camera": workshop.viewport.camera.label, "orthographic": workshop.viewport.camera.orthographic,
                         "distance": workshop.viewport.camera.distance])
        case "snapshot": return try await snapshot(a)
        case "make": return try await make(a)
        case "build_log": return text(log(a["lines"] as? Int ?? 80))
        case "stop_make":
            workshop.runner.stop()
            return text(["stopped": true])
        case "get_parameters":
            let p = try project(a)
            return text(p.parameters.map(describe))
        case "set_parameter": return try await setParameter(a)
        case "printer_status": return text(printer())
        case "spools": return text(spools())
        case "history":
            monitor.readLog()
            var jobs = monitor.history
            if a["project"] != nil {
                let p = try project(a)
                let names = Set(p.parts.map(\.name) + p.plates.map(\.name))
                jobs = jobs.filter { names.contains($0.name) || ($0.file?.hasPrefix(p.url.path) ?? false) }
            }
            return text(jobs.map(describe))
        case "use_spool":
            let p = try project(a)
            let name = a["part"] as? String ?? ""
            guard p.part(named: name) != nil || p.plates.contains(where: { $0.name == name }) else { throw Failure("No part or plate \(name) in \(p.name)") }
            guard let command = workshop.sliceCommand(for: name, in: p) else {
                throw Failure("\(p.name) has no print.json, or no make print PART=\(name) or print-\(name), to slice \(name) with its own spool")
            }
            var spool: Spool?
            if let named = a["spool"] as? String, !named.isEmpty {
                spool = SlotID(rawValue: named.uppercased()).flatMap(library.file.spool(in:)) ?? UUID(uuidString: named).flatMap(library.spool)
                guard spool != nil else { throw Failure("No spool in \(named)") }
            }
            workshop.use(spool, for: name, in: p)
            return text(["part": name, "spool": spool?.title ?? "as the recipe",
                         "slicing": "make \(command.target)" + command.variables.map { " \($0.key)=\($0.value)" }.joined(),
                         "note": "build_log shows how the slice goes; slot_fits then says where it prints from"])
        case "slot_fits":
            let (_, plate) = try plate(a)
            return text(SlotFit.all(for: plate, in: library.file).map { fit in
                ["slot": fit.slot.rawValue, "fits": fit.ok, "why": fit.words, "grams_left": fit.gramsLeft.map { Int($0) } as Any,
                 "spool": library.file.spool(in: fit.slot)?.title as Any]
            })
        case "print_plate":
            let (p, plate) = try plate(a)
            workshop.select(plate: plate, in: p)
            workshop.destinationSlot = (a["slot"] as? String).flatMap(SlotID.init(rawValue:)) ?? SlotFit.best(for: plate, in: library.file)
            workshop.choosingDestination = true
            NSApp.activate()
            let refusal = workshop.destinationSlot.flatMap { workshop.sender.refusal(plate, from: $0, library: library, monitor: monitor) }
            return text(["asked": true, "plate": plate.name, "slot": workshop.destinationSlot?.rawValue as Any,
                         "note": refusal.map { "It can't print yet: \($0)" } ?? "The print popover is open: the person presses Print, or Cancel."])
        case "printer_control": return text(try control(a))
        case "open": return text(try open(a))
        default: throw Failure("No tool \(name)")
        }
    }

    // MARK: Finding things

    private func project(_ a: [String: Any]) throws -> Project {
        guard let key = a["project"] as? String else {
            if let p = workshop.project { return p }
            throw Failure("Say which project")
        }
        let path = URL(filePath: (key as NSString).expandingTildeInPath).standardizedFileURL
        if let p = workshop.projects.first(where: { $0.url == path || $0.name.caseInsensitiveCompare(key) == .orderedSame
            || $0.url.lastPathComponent.caseInsensitiveCompare(key) == .orderedSame }) { return p }
        throw Failure("No project \(key); there are \(workshop.projects.map(\.name).joined(separator: ", "))")
    }

    private func plate(_ a: [String: Any]) throws -> (Project, Plate) {
        let p = try project(a)
        guard let name = a["plate"] as? String else { throw Failure("Say which plate") }
        guard let plate = p.plates.first(where: { $0.name == name }) ?? p.part(named: name).flatMap({ p.plate(for: $0) }) else {
            throw Failure("\(p.name) has no sliced plate \(name); it has \(p.plates.map(\.name).joined(separator: ", ")). Slice it with make first.")
        }
        return (p, plate)
    }

    private func select(_ a: [String: Any]) throws {
        if a["project"] != nil {
            let p = try project(a)
            workshop.select(project: p.url)
            if let name = a["part"] as? String {
                guard let part = p.part(named: name) else { throw Failure("\(p.name) has no part \(name)") }
                workshop.select(part: part, in: p)
            }
            if let name = a["plate"] as? String {
                guard let plate = p.plates.first(where: { $0.name == name }) else { throw Failure("\(p.name) has no plate \(name)") }
                workshop.select(plate: plate, in: p)
            }
            if let name = a["picture"] as? String {
                guard let url = p.pictures.first(where: { $0.lastPathComponent == name || $0.deletingPathExtension().lastPathComponent == name }) else {
                    throw Failure("\(p.name) has no picture \(name)")
                }
                workshop.select(picture: url, in: p)
            }
        }
        if let stage = a["stage"] as? String {
            workshop.stage = ["alone": .alone, "assembly": .assembly, "studio": .studio, "plate": .plate][stage] ?? workshop.stage
            workshop.center = .project
        }
        if let tab = a["inspector"] as? String, let found = InspectorTab.allCases.first(where: { $0.rawValue.lowercased() == tab.lowercased() }) {
            workshop.inspectorTab = found
            workshop.showInspector = true
        }
        if let mode = a["navigator"] as? String, let found = NavigatorMode.allCases.first(where: { $0.rawValue.lowercased() == mode.lowercased() }) {
            workshop.navigator = found
        }
    }

    private func view(_ a: [String: Any]) {
        let model = workshop.viewport
        if let angle = (a["angle"] as? String).flatMap(ViewAngle.init(rawValue:)) { model.view(angle) }
        if let ortho = a["orthographic"] as? Bool { model.camera.orthographic = ortho }
        let yaw = (a["orbit_yaw"] as? NSNumber)?.doubleValue ?? 0, pitch = (a["orbit_pitch"] as? NSNumber)?.doubleValue ?? 0
        if yaw != 0 || pitch != 0 { model.orbit(yaw: yaw, pitch: pitch) }
        if let zoom = (a["zoom"] as? NSNumber)?.doubleValue, zoom > 0 { model.zoom(zoom) }
        if a["frame"] as? Bool == true { model.frame() }
    }

    // MARK: Files

    /// A path inside the project's folder, refusing anything that leads out of it.
    private func inside(_ p: Project, _ path: String?) throws -> URL {
        guard let path, !path.isEmpty else { throw Failure("path is needed") }
        guard !path.hasPrefix("/"), !path.hasPrefix("~") else { throw Failure("path is relative to the project's folder") }
        let root = p.url.standardizedFileURL.resolvingSymlinksInPath()
        let file = root.appending(path: path).standardizedFileURL
        let resolved = FileManager.default.fileExists(atPath: file.path) ? file.resolvingSymlinksInPath() : file
        guard resolved.path.hasPrefix(root.path + "/") else { throw Failure("\(path) isn't inside \(p.name)'s folder") }
        return resolved
    }

    /// The path from the project's folder, both read through symlinks (/tmp is /private/tmp).
    private func relative(_ url: URL, to p: Project) -> String {
        let root = p.url.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
    }

    private func listFiles(_ a: [String: Any]) throws -> [[String: Any]] {
        let p = try project(a)
        let root = try (a["path"] as? String).map { try inside(p, $0) } ?? p.url
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey],
                                                          options: [.skipsHiddenFiles]) else { return [] }
        var files: [[String: Any]] = []
        for case let url as URL in walker {
            let name = url.lastPathComponent
            if ["out", ".venv", "__pycache__", "node_modules"].contains(name) { walker.skipDescendants() }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey])
            if values?.isDirectory == true { continue }
            files.append(["path": relative(url, to: p), "bytes": values?.fileSize ?? 0,
                          "changed": values?.contentModificationDate.map(iso) ?? ""])
            if files.count >= 400 { break }
        }
        return files
    }

    // MARK: Pictures

    private func snapshot(_ a: [String: Any]) async throws -> [String: Any] {
        var selection = a
        selection.removeValue(forKey: "angle")
        try select(selection)
        if a["stage"] == nil && a["plate"] != nil { workshop.stage = .plate }
        workshop.center = .project
        if let angle = (a["angle"] as? String).flatMap(ViewAngle.init(rawValue:)) {
            try await Task.sleep(for: .milliseconds(300))
            workshop.viewport.view(angle)
        }
        try await Task.sleep(for: .milliseconds(700))           // the stage draws the new choice
        var png: Data?
        var caption = ""
        switch workshop.stage {
        case .alone, .assembly:
            guard let image = workshop.viewport.snapshot() else { throw Failure("The viewport isn't showing: is the window open?") }
            png = Self.png(image)
            let size = workshop.viewport.size.map { String(format: "%.1f × %.1f × %.1f mm", $0.x, $0.z, $0.y) } ?? ""
            caption = "\(workshop.partName ?? "") · \(workshop.stage.rawValue) · \(workshop.viewport.camera.label) view · \(size)"
        case .plate:
            guard let plate = workshop.plate else { throw Failure("Nothing sliced to show") }
            png = Zip.data(plate.url, "Metadata/plate_1.png")
            caption = "\(plate.name) as the slicer drew it"
        case .studio:
            guard let url = workshop.pictureURL ?? workshop.project?.pictures.first else { throw Failure("The project has no pictures") }
            png = try? Data(contentsOf: url)
            caption = url.lastPathComponent
        }
        guard let png else { throw Failure("Couldn't make the picture") }
        if let path = a["save_to"] as? String {
            try png.write(to: URL(filePath: (path as NSString).expandingTildeInPath))
            caption += " · saved to \(path)"
        }
        return ["content": [["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"], ["type": "text", "text": caption]]]
    }

    private static func png(_ image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    // MARK: Making

    private func make(_ a: [String: Any]) async throws -> [String: Any] {
        let p = try project(a)
        guard let target = a["target"] as? String, p.targets.contains(where: { $0.name == target }) else {
            throw Failure("\(p.name)'s Makefile has no target \(a["target"] as? String ?? ""); it has \(p.targets.map(\.name).joined(separator: ", "))")
        }
        guard !workshop.runner.isRunning else { throw Failure("make \(workshop.runner.title) is running; wait for it or stop_make") }
        if p.targets.first(where: { $0.name == target })?.needsTerminal == true {
            throw Failure("make \(target) asks in Terminal before it prints; use print_plate instead")
        }
        if workshop.projectURL != p.url { workshop.select(project: p.url) }
        var variables = (a["variables"] as? [String: Any] ?? [:]).mapValues { "\($0)" }
        if let variable = p.partVariable, variables[variable] == nil {
            if let part = a["part"] as? String { variables[variable] = part }
            else if let subject = variable == "PLATE" ? (workshop.plate?.name ?? workshop.subject) : workshop.subject { variables[variable] = subject }
        }
        workshop.showLog = true
        workshop.runner.run(target, in: p, variables: variables)
        guard a["wait"] as? Bool ?? true else { return text(["started": "make \(workshop.runner.title)"]) }
        return text(try await finish(lines: a["lines"] as? Int ?? 60))
    }

    /// Waits for make to end, up to ten minutes, and says how it went.
    private func finish(lines: Int) async throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(600)
        while workshop.runner.isRunning && Date() < deadline { try await Task.sleep(for: .milliseconds(250)) }
        try await Task.sleep(for: .milliseconds(400))      // the project rereads its folder
        var result = log(lines)
        if workshop.runner.isRunning { result["note"] = "Still running after ten minutes; build_log shows more later" }
        return result
    }

    private func log(_ lines: Int) -> [String: Any] {
        let runner = workshop.runner
        let state: String
        switch runner.state {
        case .idle: state = "idle"
        case .running: state = "running"
        case .succeeded: state = "succeeded"
        case .failed(let code): state = "failed (\(code))"
        case .stopped: state = "stopped"
        }
        return ["command": runner.title.isEmpty ? "" : "make \(runner.title)", "project": runner.projectName, "state": state,
                "seconds": runner.started.map { Int((runner.ended ?? Date()).timeIntervalSince($0)) } as Any,
                "warnings": runner.warnings, "output": runner.lines.suffix(max(1, lines)).joined(separator: "\n")]
    }

    private func setParameter(_ a: [String: Any]) async throws -> [String: Any] {
        let p = try project(a)
        guard let name = a["name"] as? String else { throw Failure("name is needed") }
        let file = a["file"] as? String
        let matches = p.parameters.filter { $0.name == name && (file == nil || $0.file.lastPathComponent == file) }
        guard let parameter = matches.first else {
            throw Failure("\(p.name) has no tweakable \(name). Its parameters: \(p.parameters.map(\.name).joined(separator: ", ")). Mark a constant with a comment containing tweak to add one.")
        }
        guard matches.count == 1 else { throw Failure("\(name) is in \(matches.map(\.file.lastPathComponent).joined(separator: " and ")): say which file") }
        let value: Parameter.Value
        switch (parameter.value, a["value"]) {
        case (.flag, let flag as Bool): value = .flag(flag)
        case (.text, let text as String): value = .text(text)
        case (.number, let number as NSNumber), (.integer, let number as NSNumber): value = parameter.with(number.doubleValue)
        case (.number, let text as String), (.integer, let text as String):
            guard let number = Double(text) else { throw Failure("\(name) is a number") }
            value = parameter.with(number)
        default: throw Failure("\(name) takes \(parameter.value.python)-like values")
        }
        let rebuild = a["rebuild"] as? Bool ?? true
        try workshop.set(parameter, to: value, in: p, rebuildAfter: rebuild)
        var result: [String: Any] = ["name": name, "file": parameter.file.lastPathComponent, "was": parameter.value.json, "now": value.json]
        if let range = parameter.range, let wanted = (a["value"] as? NSNumber)?.doubleValue, !range.contains(wanted) {
            result["note"] = "Kept within its range, \(range.lowerBound)…\(range.upperBound)"
        }
        if rebuild, a["wait"] as? Bool ?? true {
            try await Task.sleep(for: .seconds(1.2))           // the rebuild starts after a moment
            result["build"] = try await finish(lines: 30)
        }
        return text(result)
    }

    // MARK: The printer

    private func control(_ a: [String: Any]) throws -> [String: Any] {
        guard monitor.link.isConnected else { throw Failure("Not connected to the printer") }
        let action = a["action"] as? String ?? ""
        let printing = monitor.status?.hasJob ?? false
        let value = (a["value"] as? NSNumber)?.doubleValue
        // A temperature or a fan changed mid-print can spoil it as surely as cancelling it.
        if printing && ["fan", "nozzle_temperature", "bed_temperature"].contains(action) {
            throw Failure("Not while it prints: a fan or a temperature changed mid-print can spoil it. Pause, resume, light and speed are allowed.")
        }
        switch action {
        case "pause": monitor.pause()
        case "resume": monitor.resume()
        case "light_on": monitor.setLight(true)
        case "light_off": monitor.setLight(false)
        case "speed":
            guard let level = a["level"] as? Int, (1...4).contains(level) else { throw Failure("level is 1 to 4") }
            monitor.setSpeed(level)
        case "fan":
            guard let fan = a["fan"] as? String, ["part", "aux", "chamber"].contains(fan), let value, (0...100).contains(value) else {
                throw Failure("fan (part, aux or chamber) and value 0–100 are needed")
            }
            monitor.setFan(fan, percent: Int(value))
        case "nozzle_temperature":
            guard let value, (0...300).contains(value) else { throw Failure("value 0–300 °C is needed") }
            monitor.setTemperature(tool: value)
        case "bed_temperature":
            guard let value, (0...110).contains(value) else { throw Failure("value 0–110 °C is needed") }
            monitor.setTemperature(bed: value)
        case "load", "unload":
            guard !printing else { throw Failure("Not while it prints") }
            if action == "load" {
                guard let slot = (a["slot"] as? String).flatMap(SlotID.init(rawValue:)), slot.isAMS else { throw Failure("slot A1–A4 is needed") }
                let spool = library.file.spool(in: slot)
                monitor.loadFilament(from: slot, temperature: spool.map { ($0.nozzleMin + $0.nozzleMax) / 2 } ?? 220)
            } else {
                let spool = library.reading?.feeding.flatMap { library.file.spool(in: $0) }
                monitor.unloadFilament(temperature: spool.map { ($0.nozzleMin + $0.nozzleMax) / 2 } ?? 220)
            }
        default: throw Failure("No printer action \(action)")
        }
        return ["sent": action, "note": monitor.notice?.text ?? ""]
    }

    private func printer() -> [String: Any] {
        guard let s = monitor.status else { return ["connected": false, "problem": monitor.connectionProblem ?? "Connecting"] }
        var result: [String: Any] = [
            "connected": monitor.link.isConnected, "state": s.state, "words": s.stateWords, "job": s.jobName,
            "percent": Int((s.percent * 100).rounded()), "layer": s.layer as Any, "layers": s.totalLayers as Any,
            "minutes_left": s.minutesLeft as Any, "nozzle": s.nozzle as Any, "nozzle_target": s.nozzleTarget as Any,
            "bed": s.bed as Any, "bed_target": s.bedTarget as Any, "chamber": s.chamber as Any,
            "fans": ["part": s.partFan as Any, "aux": s.auxFan as Any, "chamber": s.chamberFan as Any, "heatbreak": s.heatbreakFan as Any],
            "speed": s.speedLevel.flatMap { PrinterStatus.speeds[$0] } as Any, "light": s.chamberLight as Any,
            "faults": monitor.faults.map(\.code), "nozzle_diameter": s.nozzleDiameter as Any, "wifi_dbm": s.wifi as Any,
        ]
        if let reading = library.reading {
            result["feeding"] = reading.feeding?.rawValue as Any
            result["ams_humidity"] = reading.humidity as Any
        }
        return result
    }

    private func spools() -> [String: Any] {
        var slots: [[String: Any]] = []
        for slot in SlotID.allCases {
            let tray = library.reading?.trays[slot]
            slots.append(["slot": slot.rawValue, "recorded": library.file.spool(in: slot).map(describe) as Any,
                          "printer_reads": tray.map { ["present": $0.present, "type": $0.type, "colour": $0.colorHex, "tagged": $0.tagged] } as Any,
                          "status": "\(library.status(slot))"])
        }
        return ["slots": slots, "shelf": library.shelf.map(describe), "file": library.url.path]
    }

    private func open(_ a: [String: Any]) throws -> [String: Any] {
        let what = a["what"] as? String ?? ""
        if what == "printer_window" { workshop.openPrinterWindow?(); return ["opened": what] }
        let p = try project(a)
        switch what {
        case "blender":
            let scene = p.url.appending(path: "scene.blend"), parts = p.out.appending(path: "parts.blend")
            guard let file = [scene, parts].first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { throw Failure("\(p.name) has no Blender scene") }
            Opener.blender(file)
        case "bambu_studio":
            let (_, plate) = try plate(["project": p.url.path, "plate": a["plate"] as? String ?? workshop.plate?.name ?? ""])
            Opener.bambuStudio(plate.url)
        case "finder": NSWorkspace.shared.activateFileViewerSelecting([p.url])
        default:
            let file = p.url.appending(path: what)
            guard FileManager.default.fileExists(atPath: file.path) else { throw Failure("\(p.name) has no \(what)") }
            NSWorkspace.shared.open(file)
        }
        return ["opened": what, "project": p.name]
    }

    // MARK: Describing

    private func status() -> [String: Any] {
        [
            "project": workshop.project?.name as Any, "part": workshop.partName as Any, "plate": workshop.plate?.name as Any,
            "stage": workshop.stage.rawValue, "center": "\(workshop.center)", "inspector": workshop.inspectorTab.rawValue,
            "make": log(5), "printer": printer(), "print_popover_open": workshop.choosingDestination,
            "sending": "\(workshop.sender.state)", "mcp": MCPServer.endpoint,
        ]
    }

    private func summary(_ p: Project) -> [String: Any] {
        ["name": p.name, "folder": p.url.path, "parts": p.parts.map(\.name), "plates": p.plates.map(\.name),
         "targets": p.targets.map(\.name), "part_variable": p.partVariable as Any, "parameters": p.parameters.filter(\.marked).count]
    }

    private func detail(_ p: Project) -> [String: Any] {
        var result = summary(p)
        result["parts"] = p.parts.map { part in
            ["name": part.name, "stl": part.stl.path, "built": iso(part.modified), "plate": p.plate(for: part)?.name as Any,
             "plate_older_than_part": p.plate(for: part).map { $0.modified < part.modified } as Any]
        }
        result["plates"] = p.plates.map { plate in
            ["name": plate.name, "file": plate.url.path, "sliced": iso(plate.modified), "seconds": plate.seconds as Any, "grams": plate.grams as Any,
             "objects": plate.objects, "pauses": plate.pauses, "filaments": plate.filaments.map { ["type": $0.type, "colour": $0.colorHex] },
             "best_slot": SlotFit.best(for: plate, in: library.file)?.rawValue as Any]
        }
        result["targets"] = p.targets.map { ["name": $0.name, "about": $0.about, "asks_in_terminal": $0.needsTerminal] }
        result["build_target"] = p.buildTarget as Any
        if let recipe = p.recipe {
            result["print_json"] = ["process": recipe.process as Any, "filament": recipe.filament as Any, "colour": recipe.colour as Any,
                                    "settings": Dictionary(recipe.settings.map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })]
        }
        result["parameters"] = p.parameters.map(describe)
        result["pictures"] = p.pictures.map(\.lastPathComponent)
        result["files"] = p.files.map(\.lastPathComponent)
        return result
    }

    private func describe(_ parameter: Parameter) -> [String: Any] {
        ["name": parameter.name, "file": parameter.file.lastPathComponent, "line": parameter.line + 1, "value": parameter.value.json,
         "about": parameter.about, "tweak": parameter.marked,
         "range": parameter.range.map { [$0.lowerBound, $0.upperBound] } as Any, "step": parameter.step as Any,
         "changed_from": workshop.originals[parameter.id]?.json as Any]
    }

    private func describe(_ spool: Spool) -> [String: Any] {
        ["id": spool.id.uuidString, "title": spool.title, "material": spool.material, "colour": spool.colorHex,
         "grams_left": Int(spool.remaining * Double(spool.weightGrams))]
    }

    private func describe(_ job: HistoryJob) -> [String: Any] {
        ["name": job.name, "file": job.file as Any, "slot": job.slot as Any, "spool": job.spool as Any, "grams": job.grams as Any,
         "started": iso(job.when), "ended": job.ended.map { iso(Date(timeIntervalSince1970: $0)) } as Any, "result": job.result as Any]
    }

    private func iso(_ date: Date) -> String { date.ISO8601Format() }

    private func text(_ object: Any) -> [String: Any] {
        let data = (try? JSONSerialization.data(withJSONObject: Self.clean(object), options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
        return ["content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]]]
    }

    /// Optionals that are nil become null, so JSONSerialization takes them.
    private static func clean(_ value: Any) -> Any {
        if let dictionary = value as? [String: Any] { return dictionary.mapValues(clean) }
        if let array = value as? [Any] { return array.map(clean) }
        if let number = value as? Double, number.isFinite, number != number.rounded() {
            return NSDecimalNumber(string: String(format: "%.6g", number))    // 0.35, not 0.35000000000000003
        }
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .optional { return mirror.children.first.map { clean($0.value) } ?? NSNull() }
        return value
    }

    // MARK: Schema helpers

    private static func tool(_ name: String, _ description: String, _ properties: [String: Any], _ required: [String] = []) -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { schema["required"] = required }
        return ["name": name, "description": description, "inputSchema": schema]
    }

    private static func string(_ description: String) -> [String: Any] { ["type": "string", "description": description] }
    private static func number(_ description: String) -> [String: Any] { ["type": "number", "description": description] }
    private static func enumeration(_ values: [String]) -> [String: Any] { ["type": "string", "enum": values] }
}
