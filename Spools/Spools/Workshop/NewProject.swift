//
//  NewProject.swift
//  Workshop
//
//  Making a new project: a folder set up the way the designing-objects-in-
//  code kit's new.sh sets one up (design.py from its template, a Makefile
//  that runs the kit, the kit's Python), and then made printable from
//  Workshop: print, print-all and studio targets that slice with slice.py,
//  and a print.json. The template's sizes are marked tweak, so the
//  Parameters tab has something to change from the start.
//

import AppKit
import Foundation
import SwiftUI

nonisolated enum ProjectMaker {
    static var kit: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/skills/designing-objects-in-code/kit")
    }

    /// Where new projects go unless asked otherwise.
    static var defaultParent: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: "code/3D") }

    /// The Spools folder, where slice.py is. install.sh links the kit's skill
    /// from the print-workshop repo, so Spools/ is found beside it there; an
    /// app built from source falls back to the folder it was built from.
    static var spools: String {
        let repo = kit.resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let beside = repo.appending(path: "Spools")
        if FileManager.default.fileExists(atPath: beside.appending(path: "slice.py").path) { return beside.path }
        return URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// shelf bracket → shelf-bracket.
    static func folderName(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let words = name.lowercased().components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        return words.joined(separator: "-").unicodeScalars.filter { allowed.contains($0) }.map(String.init).joined()
    }

    /// Makes the folder a project and returns it; leaves alone any file it already has.
    static func make(name: String, in parent: URL, about: String?) throws -> URL {
        let slug = folderName(name)
        guard !slug.isEmpty else { throw Failure("Give it a name with a letter or number in it") }
        let folder = parent.appending(path: slug)
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.appending(path: "Makefile").path) {
            throw Failure("\(folder.path) is a project already: add it instead")
        }
        guard fm.fileExists(atPath: kit.appending(path: "new.sh").path) else {
            throw Failure("The design kit isn't at \(kit.path)")
        }
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)

        // The kit's own setup: design.py, the Makefile, checks/, .gitignore, and its Python the first time.
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [kit.appending(path: "new.sh").path, folder.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("The kit's new.sh failed: \(output.suffix(400))") }

        try addPrinting(to: folder)
        try markTemplate(folder.appending(path: "design.py"), about: about)
        return folder
    }

    /// The print targets and print.json, as a sample project has them.
    static func addPrinting(to folder: URL) throws {
        let makefile = folder.appending(path: "Makefile")
        var text = try String(contentsOf: makefile, encoding: .utf8)
        if !MakeTarget.parse(text).contains(where: { $0.name == "print" }) {
            text += """

            # Printing: each part sliced for the P2S with Bambu's own profiles and the
            # settings in print.json, into out/print/PART.gcode.3mf; Workshop prints
            # it from the slot whose spool it asks for. The tools are beside the
            # Spools app.
            SPOOLS ?= \(spools)
            PART ?= tray

            print: design
            \tpython3 $(SPOOLS)/slice.py --settings print.json --out out/print/$(PART).gcode.3mf out/$(PART).stl

            # Every part in out/, each on its own plate.
            print-all: design
            \t@for stl in out/*.stl; do part=$$(basename $$stl .stl); \\
            \t\tpython3 $(SPOOLS)/slice.py --settings print.json --out out/print/$$part.gcode.3mf $$stl || exit 1; done

            # The sliced part in Bambu Studio, to look it over.
            studio:
            \topen -a /Applications/BambuStudio.app out/print/$(PART).gcode.3mf

            .PHONY: print print-all studio

            """
            try text.write(to: makefile, atomically: true, encoding: .utf8)
        }
        let recipe = folder.appending(path: "print.json")
        if !FileManager.default.fileExists(atPath: recipe.path) {
            let json = """
            {
              "process": "0.20mm Standard @BBL P2S",
              "filament": "Generic PLA @BBL P2S",
              "colour": "",
              "settings": {
                "wall_loops": "3",
                "curr_bed_type": "Textured PEI Plate"
              }
            }

            """
            try json.write(to: recipe, atomically: true, encoding: .utf8)
        }
    }

    /// The template's sizes marked tweak, and its first line saying what it is, if it's still the template.
    static func markTemplate(_ design: URL, about: String?) throws {
        guard var text = try? String(contentsOf: design, encoding: .utf8), text.contains("WHAT THIS IS, in a line") else { return }
        let marks = ["WIDTH": "10..250 step 1", "DEPTH": "10..250 step 1", "HEIGHT": "5..200 step 1",
                     "WALL": "0.8..5 step 0.2", "FLOOR": "0.6..5 step 0.2", "CORNER": "0..20 step 0.5"]
        var lines = text.components(separatedBy: "\n")
        for (index, line) in lines.enumerated() {
            guard let name = line.split(separator: " ").first.map(String.init), let range = marks[name],
                  line.contains("#"), !line.contains("tweak") else { continue }
            lines[index] = line + " · tweak \(range)"
        }
        text = lines.joined(separator: "\n")
        if let about, !about.trimmingCharacters(in: .whitespaces).isEmpty {
            text = text.replacingOccurrences(of: "WHAT THIS IS, in a line", with: about.trimmingCharacters(in: .whitespaces))
        }
        try text.write(to: design, atomically: true, encoding: .utf8)
    }
}

extension Workshop {
    /// Makes a project, adds it, shows it, and builds its first part.
    func newProject(name: String, in parent: URL = ProjectMaker.defaultParent, about: String? = nil) async throws -> Project {
        let folder = try await Task.detached { try ProjectMaker.make(name: name, in: parent, about: about) }.value
        await added(folder: folder)
        guard let project = project(at: folder) else {
            throw ProjectMaker.Failure("Made \(folder.path), but couldn't read it back")
        }
        select(project: project.url)
        inspectorTab = .parameters
        if let target = project.buildTarget, !runner.isRunning { make(target) }
        return project
    }
}

/// File › New Project…: a name, a line about it, and where it goes.
struct NewProjectSheet: View {
    @Environment(Workshop.self) private var workshop
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var about = ""
    @State private var parent = ProjectMaker.defaultParent
    @State private var making = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Project").font(.title2.weight(.bold))
            Text("A folder with design.py to write, a Makefile that builds it with the design kit, and printing set up for the P2S.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Name", text: $name, prompt: Text("Shelf bracket"))
                TextField("What it is", text: $about, prompt: Text("A bracket for the hall shelf, in a line"))
                LabeledContent("In") {
                    HStack {
                        Text((parent.path as NSString).abbreviatingWithTildeInPath + "/" + ProjectMaker.folderName(name.isEmpty ? "…" : name))
                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.canCreateDirectories = true
                            panel.directoryURL = parent
                            if panel.runModal() == .OK, let url = panel.url { parent = url }
                        }
                    }
                }
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.warn) }
            HStack {
                if making {
                    ProgressView().controlSize(.small)
                    Text("Setting it up…").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") {
                    making = true
                    problem = nil
                    Task {
                        do {
                            _ = try await workshop.newProject(name: name, in: parent, about: about.isEmpty ? nil : about)
                            dismiss()
                        } catch {
                            problem = error.localizedDescription
                        }
                        making = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(ProjectMaker.folderName(name).isEmpty || making)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}
