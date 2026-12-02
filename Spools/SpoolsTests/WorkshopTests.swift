//
//  WorkshopTests.swift
//  SpoolsTests
//
//  Reading a project folder: its Makefile's targets, print.json, sliced
//  plates, and which slot a plate prints from.
//

import Foundation
import Testing
@testable import Spools

/// A sample project's Makefile, trimmed.
let sampleMakefile = """
KIT ?= ~/.claude/skills/designing-objects-in-code/kit
PY = $(KIT)/.venv/bin/python

# out/: STLs to print, out/assembled/, design.step, look.png; and the viewer.
design: $(PY)
\t$(PY) $(KIT)/run.py design.py

scene.blend:
\t$(MAKE) parts

$(PY):
\tsh $(KIT)/setup.sh

PARTS = left right
PART ?= base_left

print: design
\tpython3 slice.py

# It asks you before it prints, so run it in Terminal.
send:
\tpython3 send.py

.PHONY: design print send
"""

/// A sliced plate.s slice_info, trimmed.
let caseSliceInfo = """
<config><plate>
<metadata key="index" value="1"/>
<metadata key="prediction" value="2860"/>
<metadata key="weight" value="21.06"/>
<metadata key="pause_count" value="1"/>
<object identify_id="8" name="front" skipped="false" />
<object identify_id="12" name="back" skipped="false" />
<filament id="1" type="PLA" color="#D9D6CF" used_g="21.06"/>
</plate></config>
"""

struct WorkshopTests {
    @Test func makefileTargetsSkipVariablesFilesAndSpecials() {
        let targets = MakeTarget.parse(sampleMakefile)
        #expect(targets.map(\.name) == ["design", "print", "send"])
        #expect(targets[0].about == "out/: STLs to print, out/assembled/, design.step, look.png; and the viewer.")
        #expect(targets[1].about.isEmpty)
        #expect(targets[2].needsTerminal)
        #expect(MakeTarget.partVariable(sampleMakefile) == "PART")
        #expect(MakeTarget.partVariable("PLATE ?= case\n") == "PLATE")
        #expect(MakeTarget.partVariable("all: case\n") == nil)
    }

    @Test func plateReadsTimeWeightObjectsAndFilament() {
        let plate = Plate(url: URL(filePath: "/tmp/case.gcode.3mf"), modified: .now, sliceInfo: caseSliceInfo)
        #expect(plate.name == "case")
        #expect(plate.seconds == 2860)
        #expect(plate.grams == 21.06)
        #expect(plate.pauses == 1)
        #expect(plate.objects == ["front", "back"])
        #expect(plate.filaments == [JobFilament(type: "PLA", colorHex: "D9D6CF")])
    }

    @Test func recipeReadsPrintJSON() throws {
        let json = ##"{"process":"0.20mm Standard @BBL P2S","filament":"Generic PLA @BBL P2S","colour":"#1A1A1A","settings":{"wall_loops":"3","enable_support":"0","brim_type":"no_brim"},"objects":{"badge":{"brim_type":"outer_only"}}}"##
        let recipe = try #require(Recipe(data: Data(json.utf8)))
        #expect(recipe.process == "0.20mm Standard @BBL P2S")
        #expect(recipe.colour == "#1A1A1A")
        #expect(recipe.settings.map(\.key) == ["brim_type", "enable_support", "wall_loops"])
        #expect(Recipe.describe("enable_support", "0") == ("Supports", "Off"))
        #expect(Recipe.describe("brim_type", "no_brim") == ("Brim", "None"))
        #expect(recipe.objects["badge"]?.first?.value == "outer_only")
    }

    @Test func slotFitsByMaterialColourAndGrams() {
        var black = Spool()
        black.material = "PLA"; black.colorHex = "161616"; black.remaining = 0.7; black.weightGrams = 1000
        var petg = Spool()
        petg.material = "PETG"; petg.colorHex = "D9C9A8"
        var file = SpoolFile()
        file.spools = [black, petg]
        file.slots = ["A1": black.id, "A3": petg.id]
        var plate = Plate(url: URL(filePath: "/tmp/base_left.gcode.3mf"), modified: .now, sliceInfo: caseSliceInfo)
        plate.filaments = [JobFilament(type: "PLA", colorHex: "1A1A1A")]
        plate.grams = 145
        #expect(SlotFit.of(.a1, spool: black, for: plate).ok)
        #expect(SlotFit.of(.a3, spool: petg, for: plate).verdict == .wrongMaterial)
        #expect(SlotFit.of(.a2, spool: nil, for: plate).verdict == .empty)
        #expect(SlotFit.best(for: plate, in: file) == .a1)
        plate.grams = 690          // 700 g left isn't 1.1 × 690
        #expect(SlotFit.of(.a1, spool: black, for: plate).verdict == .short)
        #expect(SlotFit.best(for: plate, in: file) == nil)
    }

    @Test func aFolderIsTheSamePlaceHoweverItsURLWasMade() throws {
        let root = URL.temporaryDirectory.appending(path: "same-place-\(UUID().uuidString)")
        let folder = root.appending(path: "shelf-bracket")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fromPath = URL(filePath: folder.path).standardizedFileURL
        #expect(fromPath != folder.standardizedFileURL)           // the trailing slash new_project tripped on
        #expect(Project.samePlace(fromPath, folder))
        #expect(!Project.samePlace(fromPath, root))
    }

    @Test func readsAProjectFolder() throws {
        let root = URL.temporaryDirectory.appending(path: "workshop-test-\(UUID().uuidString)/shelf-bracket")
        let fm = FileManager.default
        try fm.createDirectory(at: root.appending(path: "out/assembled"), withIntermediateDirectories: true)
        try sampleMakefile.write(to: root.appending(path: "Makefile"), atomically: true, encoding: .utf8)
        try ##"{"colour":"#1A1A1A"}"##.write(to: root.appending(path: "print.json"), atomically: true, encoding: .utf8)
        try "".write(to: root.appending(path: "design.py"), atomically: true, encoding: .utf8)
        for name in ["b_part", "a_part"] {
            try "solid x\nendsolid x\n".write(to: root.appending(path: "out/\(name).stl"), atomically: true, encoding: .utf8)
            try "solid x\nendsolid x\n".write(to: root.appending(path: "out/assembled/\(name).stl"), atomically: true, encoding: .utf8)
        }
        defer { try? fm.removeItem(at: root.deletingLastPathComponent()) }

        let project = ProjectReader.read(root)
        #expect(project.name == "Shelf bracket")
        #expect(project.parts.map(\.name) == ["a_part", "b_part"])
        #expect(project.assembled.count == 2)
        #expect(project.targets.map(\.name) == ["design", "print", "send"])
        #expect(project.partVariable == "PART")
        #expect(project.recipe?.colour == "#1A1A1A")
        #expect(project.files.map(\.lastPathComponent) == ["design.py", "print.json", "Makefile"])
        #expect(ProjectReader.displayName(URL(filePath: "/x/Widget/case")) == "Widget case")
    }
}

struct ParameterTests {
    let source = """
    import helpers
    WALL_T = 2.4      # wall thickness · tweak 1.6..4 step 0.2
    CLR = 0.3         # dovetail slip-fit clearance · tweak 0.1..0.6 step 0.05
    LAYERS = 3        # tweak
    ROUNDED = True    # round the corners · tweak
    NAME = "Widget"   # tweak
    W_OUT = 282.8        # total width
    R1_D = WALL_T + 85   # derived, not a literal
        INDENTED = 1.0   # tweak (not top level)
    """

    private func file() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "params-\(UUID().uuidString).py")
        try source.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func readsMarkedLiteralsWithRanges() throws {
        let url = try file()
        defer { try? FileManager.default.removeItem(at: url) }
        let all = ParameterReader.readFile(url)
        #expect(all.map(\.name) == ["WALL_T", "CLR", "LAYERS", "ROUNDED", "NAME", "W_OUT"])
        let wall = try #require(all.first)
        #expect(wall.marked && wall.range == 1.6...4 && wall.step == 0.2)
        #expect(wall.about == "wall thickness")
        #expect(wall.value == .number(2.4, decimals: 1))
        #expect(all[2].value == .integer(3) && all[2].marked && all[2].range == nil)
        #expect(all[3].value == .flag(true))
        #expect(all[4].value == .text("Widget"))
        #expect(!all[5].marked)
    }

    @Test func roundsToTheStepAndKeepsTheRange() {
        let clr = Parameter(file: URL(filePath: "/x.py"), name: "CLR", line: 0, value: .number(0.3, decimals: 1),
                            about: "", marked: true, range: 0.1...0.6, step: 0.05)
        #expect(clr.with(0.35).python == "0.35")
        #expect(clr.with(0.3).python == "0.3")
        #expect(clr.with(0.33).python == "0.35")
        #expect(clr.with(2).python == "0.6")
    }

    @Test func theFieldStepsByAHundredthUnlessTold() {
        func number(_ value: Double, _ decimals: Int, step: Double? = nil) -> Parameter {
            Parameter(file: URL(filePath: "/x.py"), name: "X", line: 0, value: .number(value, decimals: decimals),
                      about: "", marked: false, range: nil, step: step)
        }
        #expect(number(110, 1).fieldStep == 1)                  // TEARDROP_OFFSET_X = 110.0
        #expect(number(-220, 1).fieldStep == 1)
        #expect(number(2.4, 1).fieldStep == 0.1)                // not finer than the file writes it
        #expect(number(0, 1).fieldStep == 0.1)
        #expect(number(0.3, 1, step: 0.05).fieldStep == 0.05)   // the comment's step wins
        #expect(number(0.3, 1, step: 0.05).fieldDecimals == 2)
        #expect(number(110, 1).fieldDecimals == 1)
        let count = Parameter(file: URL(filePath: "/x.py"), name: "N", line: 0, value: .integer(6),
                              about: "", marked: false, range: nil, step: nil)
        #expect(count.fieldStep == 1 && count.fieldDecimals == 0)
    }

    @Test func writesTheNumberAndKeepsTheComment() throws {
        let url = try file()
        defer { try? FileManager.default.removeItem(at: url) }
        let clr = try #require(ParameterReader.readFile(url).first { $0.name == "CLR" })
        try ParameterReader.write(clr, clr.with(0.35))
        let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
        #expect(lines[2] == "CLR = 0.35        # dovetail slip-fit clearance · tweak 0.1..0.6 step 0.05")
        let flag = try #require(ParameterReader.readFile(url).first { $0.name == "ROUNDED" })
        try ParameterReader.write(flag, .flag(false))
        #expect(try String(contentsOf: url, encoding: .utf8).contains("ROUNDED = False   # round the corners · tweak"))
        #expect(ParameterReader.readFile(url).first { $0.name == "CLR" }?.value == .number(0.35, decimals: 2))
    }
}

/// The navigator and what's selected, kept between launches.
@MainActor
struct WorkshopKeepsTests {
    @Test func selectionAndOpenFoldersComeBack() throws {
        let suite = "WorkshopKeepsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = Workshop(defaults: defaults)
        first.projectURL = URL(filePath: "/tmp/shelf-bracket")
        first.partName = "bracket_left"
        first.center = .printer
        first.stage = .assembly
        first.navigator = .printer
        first.openInNavigator = ["/tmp/shelf-bracket", "/tmp/shelf-bracket/plates"]

        let again = Workshop(defaults: defaults)
        #expect(again.projectURL == URL(filePath: "/tmp/shelf-bracket"))
        #expect(again.partName == "bracket_left")
        #expect(again.center == .printer)
        #expect(again.stage == .assembly)
        #expect(again.navigator == .printer)
        #expect(again.openInNavigator == ["/tmp/shelf-bracket", "/tmp/shelf-bracket/plates"])
    }

    @Test func nothingSavedStartsAsBefore() throws {
        let suite = "WorkshopKeepsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let workshop = Workshop(defaults: defaults)
        #expect(workshop.center == .project)
        #expect(workshop.navigator == .projects)
        #expect(workshop.openInNavigator.isEmpty)
    }
}

/// A part printing from a spool of its own: print.json's "parts".
struct PartSpoolTests {
    private func red() -> Spool {
        var spool = Spool()
        spool.material = "PLA"; spool.colorHex = "D43A2F"; spool.colorName = "Red"; spool.profile = "Generic PLA @BBL P2S"
        return spool
    }

    @Test func pickingASpoolWritesItAndKeepsTheRest() throws {
        let folder = URL.temporaryDirectory.appending(path: "part-spool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let json = ##"{"colour":"#FFFFFF","settings":{"enable_support":"1"},"parts":{"button":{"settings":{"wall_loops":"4"}}}}"##
        try json.write(to: folder.appending(path: "print.json"), atomically: true, encoding: .utf8)
        let spool = red()

        try Recipe.use(spool, for: "button", in: folder)
        var recipe = try #require(Recipe(data: Data(contentsOf: folder.appending(path: "print.json"))))
        #expect(recipe.colour == "#FFFFFF")
        #expect(recipe.settings.map(\.key) == ["enable_support"])
        #expect(recipe.parts["button"] == Recipe.PartSpool(spool: spool.id, colour: "#D43A2F", filament: "Generic PLA @BBL P2S"))
        #expect(recipe.colour(for: "button") == "#D43A2F" && recipe.colour(for: "mount") == "#FFFFFF")
        let raw = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "print.json"))) as? [String: Any])
        #expect(((raw["parts"] as? [String: Any])?["button"] as? [String: Any])?["settings"] != nil)   // its own settings stay

        try Recipe.use(nil, for: "button", in: folder)
        let back = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "print.json"))) as? [String: Any])
        #expect(back["parts"] == nil)
        recipe = try #require(Recipe(data: Data(contentsOf: folder.appending(path: "print.json"))))
        #expect(recipe.parts.isEmpty && recipe.colour(for: "button") == "#FFFFFF")
    }

    @Test func noPrintJSONStartsOne() throws {
        let folder = URL.temporaryDirectory.appending(path: "part-spool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var petg = Spool()
        petg.material = "PETG"; petg.colorHex = "D6C29A"; petg.profile = ""
        try Recipe.use(petg, for: "lid", in: folder)
        let recipe = try #require(Recipe(data: Data(contentsOf: folder.appending(path: "print.json"))))
        #expect(recipe.parts["lid"]?.filament == "Generic PETG @BBL P2S")
    }

    @Test func thePickedSpoolsSlotPrintsEvenWhenAnotherHasMore() {
        var fuller = red(); fuller.remaining = 1
        var picked = red(); picked.remaining = 0.5
        var file = SpoolFile()
        file.spools = [fuller, picked]
        file.slots = ["A1": fuller.id, "A3": picked.id]
        var plate = Plate(url: URL(filePath: "/tmp/button.gcode.3mf"), modified: .now, sliceInfo: caseSliceInfo)
        plate.filaments = [JobFilament(type: "PLA", colorHex: "D43A2F")]
        plate.grams = 3
        #expect(SlotFit.best(for: plate, in: file) == .a1)
        plate.spool = picked.id
        #expect(SlotFit.best(for: plate, in: file) == .a3)
        plate.grams = 900                                     // the picked one hasn't enough: the other, the same colour, has
        #expect(SlotFit.best(for: plate, in: file) == .a1)
    }

    @Test func sliceTakesThePartsOwn() throws {
        let script = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "slice.py")
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = ["python3", "-I", "-c", """
            import importlib.util, json
            spec = importlib.util.spec_from_file_location("slice", "\(script.path)"); s = importlib.util.module_from_spec(spec); spec.loader.exec_module(s)
            r = {"colour": "#FFFFFF", "settings": {"enable_support": "1"}, "parts": {"button": {"colour": "#D43A2F", "spool": "x", "settings": {"wall_loops": "4"}}}}
            r["parts"]["test"] = {"colour": "#FFFFFF"}
            print(json.dumps([s.for_part(r, ["out/button.stl"]), s.for_part(r, ["out/mount.stl"]), s.for_part(r, ["a.stl", "out/button.stl"]),
                              s.for_part(r, ["a.stl", "b.stl"], "out/print/test.gcode.3mf"), s.for_part(r, ["out/button.stl"], "out/print/button.gcode.3mf")], sort_keys=True))
            """]
        let out = Pipe()
        process.standardOutput = out
        try process.run()
        process.waitUntilExit()
        let found = try #require(JSONSerialization.jsonObject(with: out.fileHandleForReading.readDataToEndOfFile()) as? [[String: Any]])
        #expect(found[0]["colour"] as? String == "#D43A2F")
        #expect(found[0]["settings"] as? [String: String] == ["enable_support": "1", "wall_loops": "4"])
        #expect(found[0]["spool"] == nil)
        #expect(found[1]["colour"] as? String == "#FFFFFF")
        #expect(found[2]["colour"] as? String == "#FFFFFF")
        #expect(found[3]["parts"] != nil && found[3]["colour"] as? String == "#FFFFFF")   // a plate of several, by its name
        #expect(found[4]["colour"] as? String == "#D43A2F")
    }

    @Test @MainActor func aPlateOfSeveralSlicesByItsOwnTarget() {
        var project = Project(url: URL(filePath: "/tmp/pen-holder"), name: "Pen holder")
        project.recipe = Recipe(data: Data("{}".utf8))
        project.partVariable = "PART"
        project.targets = ["design", "print", "print-test"].map { MakeTarget(name: $0, about: "") }
        project.parts = [Part(name: "cup_left", stl: URL(filePath: "/tmp/pen-holder/out/cup_left.stl"), modified: .now)]
        let workshop = Workshop(defaults: UserDefaults(suiteName: "PartSpoolTests-\(UUID().uuidString)")!)
        #expect(workshop.sliceCommand(for: "test", in: project)?.target == "print-test")
        #expect(workshop.sliceCommand(for: "cup_left", in: project)?.variables == ["PART": "cup_left"])
        #expect(workshop.sliceCommand(for: "row2", in: project) == nil)
        project.recipe = nil
        #expect(workshop.sliceCommand(for: "test", in: project) == nil)
    }
}
