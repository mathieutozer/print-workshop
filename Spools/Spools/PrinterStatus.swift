//
//  PrinterStatus.swift
//  Spools
//
//  The printer's state as the Printer page shows it, read out of its report
//  (PrinterLink), and the log of jobs send.py started (~/.kiln/prints.jsonl).
//

import Foundation

nonisolated struct Fault: Equatable, Identifiable, Sendable {
    /// 0300-400C-0002-0001, as the printer's screen and Bambu's wiki write it.
    var code: String

    var id: String { code }

    var wikiURL: URL? {
        URL(string: "https://wiki.bambulab.com/en/hms/error-code?code=\(code.replacingOccurrences(of: "-", with: "_"))")
    }

    init(code: String) { self.code = code }

    /// One of the report's hms entries: its attr and code, as 16 hex digits.
    init?(hms: [String: Any]) {
        guard let attr = Report.int(hms["attr"]), let code = Report.int(hms["code"]) else { return nil }
        let digits = String(format: "%08X%08X", attr, code)
        self.code = stride(from: 0, to: 16, by: 4).map { i in
            String(digits[digits.index(digits.startIndex, offsetBy: i)..<digits.index(digits.startIndex, offsetBy: i + 4)])
        }.joined(separator: "-")
    }
}

nonisolated struct PrinterStatus: Equatable, Sendable {
    /// IDLE, PREPARE, RUNNING, PAUSE, FINISH, FAILED.
    var state = ""
    var nozzle: Double?
    var nozzleTarget: Double?
    var bed: Double?
    var bedTarget: Double?
    var chamber: Double?
    /// 0…100, from the printer's 0–15 levels.
    var partFan: Double?
    var auxFan: Double?
    var chamberFan: Double?
    var heatbreakFan: Double?
    var wifi: Double?
    var nozzleDiameter: Double?
    var nozzleType: String?
    /// 1 silent, 2 standard, 3 sport, 4 ludicrous.
    var speedLevel: Int?
    var speedPercent: Int?
    var percent: Double = 0
    var minutesLeft: Int?
    var layer: Int?
    var totalLayers: Int?
    var jobName = ""
    var taskID: String?
    var printError = 0
    var faults: [Fault] = []
    var chamberLight: Bool?

    init() {}

    init(report r: [String: Any]) {
        state = Report.string(r["gcode_state"])?.uppercased() ?? ""
        nozzle = Report.double(r["nozzle_temper"])
        nozzleTarget = Report.double(r["nozzle_target_temper"])
        bed = Report.double(r["bed_temper"])
        bedTarget = Report.double(r["bed_target_temper"])
        chamber = Report.double(r["chamber_temper"]).flatMap { $0 > 0 ? $0 : nil }
        func fan(_ key: String) -> Double? { Report.double(r[key]).map { min($0 / 15 * 100, 100) } }
        partFan = fan("cooling_fan_speed")
        auxFan = fan("big_fan1_speed")
        chamberFan = fan("big_fan2_speed")
        heatbreakFan = fan("heatbreak_fan_speed")
        wifi = Report.double(r["wifi_signal"])
        nozzleDiameter = Report.double(r["nozzle_diameter"])
        nozzleType = Report.string(r["nozzle_type"])
        speedLevel = Report.int(r["spd_lvl"])
        speedPercent = Report.int(r["spd_mag"])
        percent = min(max(Report.double(r["mc_percent"]) ?? 0, 0), 100) / 100
        minutesLeft = Report.int(r["mc_remaining_time"])
        layer = Report.int(r["layer_num"])
        totalLayers = Report.int(r["total_layer_num"])
        jobName = (Report.string(r["subtask_name"]) ?? "").replacingOccurrences(of: ".gcode.3mf", with: "")
            .replacingOccurrences(of: ".3mf", with: "")
        taskID = Report.string(r["task_id"]).flatMap { $0 == "0" ? nil : $0 }
        printError = Report.int(r["print_error"]) ?? 0
        faults = (r["hms"] as? [[String: Any]] ?? []).compactMap(Fault.init(hms:))
        if printError != 0 {
            faults.insert(Fault(code: String(format: "%08X", printError).enumerated()
                .map { $0.offset == 4 ? "-\($0.element)" : String($0.element) }.joined()), at: 0)
        }
        chamberLight = (r["lights_report"] as? [[String: Any]])?
            .first { Report.string($0["node"]) == "chamber_light" }
            .map { Report.string($0["mode"]) == "on" }
    }

    var isPrinting: Bool { ["RUNNING", "PREPARE", "SLICING"].contains(state) }
    var isPaused: Bool { state == "PAUSE" }
    var hasJob: Bool { isPrinting || isPaused }

    var isHeating: Bool {
        guard let nozzle, let nozzleTarget, nozzleTarget > 0 else { return false }
        return nozzle < nozzleTarget - 3
    }

    var stateWords: String {
        switch state {
        case "RUNNING": isHeating ? "Printing · heating" : "Printing"
        case "PREPARE": "Getting ready"
        case "PAUSE": "Paused"
        case "FINISH": "Finished"
        case "FAILED": printError != 0 ? "Stopped with an error" : "Stopped"
        case "IDLE": "Idle"
        case "": "Not connected"
        case let other: other.capitalized
        }
    }

    static let speeds = [1: "Silent", 2: "Standard", 3: "Sport", 4: "Ludicrous"]
}

/// One job send.py started, from its log; how it ended, when the app saw.
nonisolated struct HistoryJob: Codable, Identifiable, Equatable, Sendable {
    var name: String
    var file: String?
    var slot: String?
    var spool: String?
    var grams: Double?
    var started: Double
    var ended: Double?
    /// finished, failed, or nil while it runs (or the app wasn't watching).
    var result: String?

    var id: String { "\(name)-\(started)" }
    var duration: TimeInterval? { ended.map { $0 - started } }
    var when: Date { Date(timeIntervalSince1970: started) }

    /// ~/.kiln/prints.jsonl: one JSON object a line, send.py writes a line
    /// when a job starts, and the app one when it sees it end.
    static var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".kiln/prints.jsonl")
    }

    /// The log, newest first, a job's later lines (its end) over its first.
    static func read(_ url: URL = logURL) -> [HistoryJob] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var jobs: [String: HistoryJob] = [:]
        for line in text.split(separator: "\n") {
            guard let job = try? JSONDecoder().decode(HistoryJob.self, from: Data(line.utf8)) else { continue }
            if var known = jobs[job.id] {
                known.ended = job.ended ?? known.ended
                known.result = job.result ?? known.result
                jobs[job.id] = known
            } else {
                jobs[job.id] = job
            }
        }
        return jobs.values.sorted { $0.started > $1.started }
    }

    static func append(_ job: HistoryJob, to url: URL = logURL) {
        guard var line = try? JSONEncoder().encode(job) else { return }
        line.append(0x0A)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line)
            try? handle.close()
        } else {
            try? line.write(to: url)
        }
    }
}

extension TimeInterval {
    /// 3 h 23 min, 47 min, 30 s.
    var spoken: String {
        let total = Int(self.rounded())
        if total >= 3600 { return "\(total / 3600) h \(total % 3600 / 60) min" }
        if total >= 60 { return "\(total / 60) min" }
        return "\(total) s"
    }
}
