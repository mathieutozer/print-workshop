//
//  SpoolsTests.swift
//  SpoolsTests
//

import Foundation
import Testing
@testable import Spools

/// The P2S's own report on Nov 6, printing base_left from A1 (black
/// Generic PLA, set on its screen), spools without tags in A2 and A3, A4
/// empty; trimmed to what the app reads.
let realReport = #"""
{"gcode_state":"RUNNING","nozzle_temper":220.0,"nozzle_target_temper":220.0,"bed_temper":55.0,"bed_target_temper":55.0,"cooling_fan_speed":"0","big_fan1_speed":"5","big_fan2_speed":"5","heatbreak_fan_speed":"14","wifi_signal":"-54dBm","nozzle_diameter":"0.4","nozzle_type":"HS01","spd_lvl":2,"spd_mag":100,"mc_percent":7,"mc_remaining_time":194,"layer_num":1,"total_layer_num":250,"subtask_name":"base_left","task_id":"6616","print_error":0,"hms":[{"attr":83887616,"code":131184,"ts_boot":33803,"ts_unix":"20261106195239"}],"lights_report":[{"mode":"on","node":"chamber_light"},{"mode":"flashing","node":"work_light"}],"vir_slot":[{"bed_temp":"0","bed_temp_type":"0","cali_idx":-1,"cols":["00000000"],"ctype":2,"drying_temp":"0","drying_time":"0","id":"255","nozzle_temp_max":"0","nozzle_temp_min":"0","remain":0,"tag_uid":"0000000000000000","total_len":330000,"tray_color":"00000000","tray_diameter":"1.75","tray_id_name":"","tray_info_idx":"","tray_sub_brands":"","tray_type":"","tray_uuid":"00000000000000000000000000000000","tray_weight":"0","xcam_info":"000000000000000000000000"}],"ams":{"tray_exist_bits":"7","tray_is_bbl_bits":"1","tray_now":"0","ams":[{"id":"0","humidity":"2","temp":"30.0","tray":[{"id":"0","tray_type":"PLA","tray_color":"161616FF","remain":-1,"tag_uid":"0000000000000000"},{"id":"1"},{"id":"2"},{"id":"3"}]}]}}
"""#

func report(_ json: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]) ?? [:]
}

func spool(_ material: String, _ hex: String, externalOnly: Bool = false) -> Spool {
    var spool = Spool()
    spool.material = material
    spool.filament = material
    spool.colorHex = hex
    spool.externalOnly = externalOnly
    return spool
}

struct ReadingTests {
    @Test func readsTheRealPrinter() {
        let reading = PrinterReading(report: report(realReport))
        #expect(reading.humidity == 2)
        #expect(reading.temperature == 30)
        #expect(reading.feeding == .a1)
        #expect(reading.trays[.a1] == Tray(present: true, type: "PLA", colorHex: "161616", remaining: nil, tagged: true))
        #expect(reading.trays[.a2]?.present == true && reading.trays[.a2]?.known == false)
        #expect(reading.trays[.a4]?.present == false)
        #expect(reading.trays[.ext]?.present == false)        // nothing set for the holder
    }

    @Test func readsATaggedSpoolAndTheHolder() {
        let json = #"{"ams":{"tray_exist_bits":"2","tray_is_bbl_bits":"2","tray_now":"254","ams":[{"id":"0","humidity":"20","tray":[{"id":"1","tray_type":"PETG-HF","tray_color":"151517FF","remain":60,"tag_uid":"A1B2C3D4E5F60708"}]}]},"vir_slot":[{"id":"254","tray_type":"TPU","tray_color":"202022FF","remain":-1}]}"#
        let reading = PrinterReading(report: report(json))
        let tray = reading.trays[.a2]
        #expect(tray?.present == true && tray?.tagged == true && tray?.type == "PETG-HF")
        #expect(tray?.colorHex == "151517" && tray?.remaining == 0.6)
        #expect(reading.trays[.ext] == Tray(present: true, type: "TPU", colorHex: "202022", remaining: nil, tagged: false))
        #expect(reading.feeding == .ext)
    }

    @Test func mergesPartialReports() {
        let merged = PrinterLink.merge(["a": 1, "ams": ["humidity": "2", "tray_now": "0"]], ["ams": ["tray_now": "1"], "b": 2])
        #expect((merged["ams"] as? [String: String]) == ["humidity": "2", "tray_now": "1"])
        #expect(merged["a"] as? Int == 1 && merged["b"] as? Int == 2)
    }

    @Test func mqttPacketsRoundTrip() {
        let body = Data(repeating: 7, count: 300)          // a two-byte length
        let packet = MQTT.packet(0x30, body)
        let read = MQTT.packet(in: packet + Data([0xC0]))
        #expect(read?.0 == 0x30 && read?.1 == body && read?.2 == packet.count)
        #expect(MQTT.packet(in: packet.prefix(100)) == nil)
    }
}

struct StatusTests {
    let black = spool("PLA", "151517")
    let tagged = Tray(present: true, type: "PETG-HF", colorHex: "151517", remaining: 0.6, tagged: true)
    let untagged = Tray(present: true, type: "", colorHex: "", remaining: nil, tagged: false)
    let none = Tray(present: false, type: "", colorHex: "", remaining: nil, tagged: false)

    @Test func emptyBothWays() { #expect(SlotStatus.of(nil, tray: none) == .empty) }
    @Test func notReadYet() {
        #expect(SlotStatus.of(nil, tray: nil) == .empty)
        #expect(SlotStatus.of(black, tray: nil) == .setByHand)
    }
    @Test func untaggedSpoolIsTakenAsRecorded() { #expect(SlotStatus.of(black, tray: untagged) == .setByHand) }
    @Test func spoolNotRecorded() { #expect(SlotStatus.of(nil, tray: untagged) == .unrecorded) }
    @Test func recordedButGone() {
        guard case .differs = SlotStatus.of(black, tray: none) else { Issue.record("should differ"); return }
    }
    @Test func materialFamiliesMatch() { #expect(SlotStatus.of(spool("PETG", "141416"), tray: tagged) == .matches) }
    @Test func otherMaterialDiffers() {
        #expect(SlotStatus.of(black, tray: tagged) == .differs("The printer reads PETG-HF, this has PLA"))
    }
    @Test func otherColourDiffers() {
        #expect(SlotStatus.of(spool("PETG", "2F6FD6"), tray: tagged) == .differs("The printer reads another colour"))
    }
}

struct MatchingTests {
    @Test func families() {
        #expect(Materials.family("PETG-HF") == "PETG")
        #expect(Materials.family("PLA Basic") == "PLA")
        #expect(Materials.family("pla-s") == "PLA")
        #expect(Materials.family("PVA") == "PVA")
    }

    @Test func colours() {
        #expect(Hex.normalized("#d9d6cf") == "D9D6CF")
        #expect(Hex.normalized("151517FF") == "151517")
        #expect(Hex.normalized("nope") == nil)
        #expect(Hex.same("D9D6CF", "DAD7D0"))
        #expect(!Hex.same("151517", "2F6FD6"))
    }

    @Test func slicedJobsAskForAFilament() {
        let xml = """
        <config><plate><metadata key="index" value="1"/>
        <filament id="1" tray_info_idx="GFA00" type="PLA" color="#D9D6CF" used_m="6.98" used_g="21.15"/>
        </plate></config>
        """
        #expect(Job.filaments(inSliceInfo: xml) == [JobFilament(type: "PLA", colorHex: "D9D6CF")])
    }

    @Test func aJobGoesToTheSlotWithItsFilament() {
        let platinum = spool("PLA", "D9D6CF"), petg = spool("PETG", "D9D6CF")
        let file = SpoolFile(spools: [platinum, petg], slots: ["A1": petg.id, "A3": platinum.id])
        #expect(Job.slots(for: JobFilament(type: "PLA", colorHex: "D8D5CE"), in: file) == [.a3])
        #expect(Job.slots(for: JobFilament(type: "PLA", colorHex: "2F6FD6"), in: file).isEmpty)
        #expect(Job.slots(for: JobFilament(type: "PETG", colorHex: ""), in: file) == [.a1])
    }
}

@MainActor
struct LibraryTests {
    let url = URL.temporaryDirectory.appending(path: "spools-\(UUID().uuidString).json")

    @Test func loadingMovesASpoolAndSaves() throws {
        let library = Library(url: url)
        let red = library.add(spool("PLA", "C7372F"))
        let blue = library.add(spool("PETG", "2F6FD6"))
        #expect(library.load(red.id, into: .a1))
        #expect(library.load(blue.id, into: .a1))       // red goes back to the shelf
        #expect(library.load(blue.id, into: .a2))       // and blue moves on
        #expect(library.file.slots == ["A2": blue.id])
        #expect(library.shelf.map(\.id) == [red.id])
        let saved = try JSONDecoder().decode(SpoolFile.self, from: Data(contentsOf: url))
        #expect(saved == library.file)
        #expect(Library(url: url).file == library.file)
    }

    @Test func externalOnlySpoolsStayOutOfTheAMS() {
        let library = Library(url: url)
        let tpu = library.add(spool("TPU", "202022", externalOnly: true))
        #expect(!library.load(tpu.id, into: .a2))
        #expect(library.problem != nil)
        #expect(library.load(tpu.id, into: .ext))
    }

    @Test func deletingASpoolEmptiesItsSlot() {
        let library = Library(url: url)
        let red = library.add(spool("PLA", "C7372F"))
        library.load(red.id, into: .a4)
        library.delete(red.id)
        #expect(library.file.slots.isEmpty && library.file.spools.isEmpty)
    }

    /// What another app or an agent does: rewrites the whole file.
    func writeBehindItsBack(_ body: (inout SpoolFile) -> Void) throws {
        var file = try JSONDecoder().decode(SpoolFile.self, from: Data(contentsOf: url))
        body(&file)
        try JSONEncoder().encode(file).write(to: url, options: .atomic)
    }

    /// What the folder watcher calls when the file changes. (The watcher
    /// itself is checked in the app: its events don't arrive in the test host.)
    @Test func picksUpAnotherWritersChanges() throws {
        let library = Library(url: url)
        library.add(spool("PLA", "C7372F"))
        let jade = spool("PLA", "3FA37A")
        try writeBehindItsBack { $0.spools.append(jade); $0.slots["A3"] = jade.id }
        library.reloadFromDisk()
        #expect(library.file.spool(in: .a3) == jade)
    }

    @Test func aChangeHereKeepsTheirs() throws {
        let library = Library(url: url)
        let red = library.add(spool("PLA", "C7372F"))
        let jade = spool("PLA", "3FA37A")
        try writeBehindItsBack { $0.spools.append(jade) }
        library.load(red.id, into: .a1)             // before the watcher has noticed
        #expect(library.file.spools.map(\.id) == [red.id, jade.id])
        #expect(Library(url: url).file.spools.count == 2)
    }

    @Test func aHalfWrittenFileIsntWrittenOver() throws {
        let library = Library(url: url)
        let red = library.add(spool("PLA", "C7372F"))
        try Data("{\"spools\": [".utf8).write(to: url)
        library.reloadFromDisk()
        #expect(library.file.spools.count == 1)      // still shows what it had
        library.load(red.id, into: .a1)
        #expect(library.problem != nil)
        #expect(try String(contentsOf: url, encoding: .utf8) == "{\"spools\": [")
    }

    @Test func aSpoolWrittenByHandNeedsOnlyWhatItKnows() throws {
        let json = ##"{"spools": [{"id": "29c9d90e-37bb-4b96-b381-db3b6b963310", "material": "PETG", "colorHex": "#2f6fd6"}], "slots": {"A2": "29C9D90E-37BB-4B96-B381-DB3B6B963310"}}"##
        let file = try JSONDecoder().decode(SpoolFile.self, from: Data(json.utf8))
        let spool = try #require(file.spool(in: .a2))
        #expect(spool.material == "PETG" && spool.filament == "PETG" && spool.colorHex == "2F6FD6")
        #expect(spool.remaining == 1 && spool.weightGrams == 1000 && !spool.externalOnly)
    }

    @Test func aTaggedSpoolsRemainingIsKept() {
        let library = Library(url: url)
        let black = library.add(spool("PETG", "151517"))
        let plain = library.add(spool("PLA", "D9D6CF"))
        library.load(black.id, into: .a2)
        library.load(plain.id, into: .a1)
        let tagged = Tray(present: true, type: "PETG-HF", colorHex: "151517", remaining: 0.6, tagged: true)
        let untagged = Tray(present: true, type: "", colorHex: "", remaining: nil, tagged: false)
        library.keepTaggedRemaining(PrinterReading(trays: [.a1: untagged, .a2: tagged]))
        #expect(library.spool(black.id)?.remaining == 0.6)
        #expect(library.spool(plain.id)?.remaining == 1)
        #expect(Library(url: url).spool(black.id)?.remaining == 0.6)
    }

    @Test func newFileLooksForTheCasesJobs() {
        #expect(Library(url: url).jobFolders == Library.defaultJobFolders)
    }
}

struct PrinterStatusTests {
    @Test func readsTheRealStatus() {
        let status = PrinterStatus(report: report(realReport))
        #expect(status.state == "RUNNING" && status.isPrinting && !status.isHeating)
        #expect(status.stateWords == "Printing")
        #expect(status.nozzle == 220 && status.bedTarget == 55)
        #expect(status.heatbreakFan.map { Int($0.rounded()) } == 93)       // 14 of the printer's 15 levels
        #expect(status.wifi == -54 && status.nozzleDiameter == 0.4 && status.nozzleType == "HS01")
        #expect(status.speedLevel == 2 && status.percent == 0.07 && status.minutesLeft == 194)
        #expect(status.layer == 1 && status.totalLayers == 250 && status.jobName == "base_left")
        #expect(status.chamberLight == true)
        #expect(status.faults.map(\.code) == ["0500-0600-0002-0070"])
        #expect(status.faults.first?.wikiURL?.absoluteString.hasSuffix("code=0500_0600_0002_0070") == true)
    }

    @Test func aPrintErrorIsAFault() {
        let status = PrinterStatus(report: report(#"{"gcode_state":"FAILED","print_error":50348044}"#))
        #expect(status.faults.map(\.code) == ["0300-400C"])
        #expect(status.stateWords == "Stopped with an error")
    }

    @Test func historyFromTheLog() throws {
        let url = URL.temporaryDirectory.appending(path: "prints-\(UUID().uuidString).jsonl")
        HistoryJob.append(HistoryJob(name: "case", slot: "A1", spool: "PLA Basic · Platinum", grams: 21, started: 1000), to: url)
        HistoryJob.append(HistoryJob(name: "stand", slot: "A1", grams: 30, started: 5000), to: url)
        HistoryJob.append(HistoryJob(name: "case", started: 1000, ended: 3820, result: "finished"), to: url)
        let jobs = HistoryJob.read(url)
        #expect(jobs.map(\.name) == ["stand", "case"])
        #expect(jobs[1].duration == 2820 && jobs[1].result == "finished" && jobs[1].slot == "A1")
        #expect(jobs[1].duration?.spoken == "47 min")
    }
}
