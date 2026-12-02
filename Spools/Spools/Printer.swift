//
//  Printer.swift
//  Spools
//
//  What the printer itself says is in each slot, from its own status
//  report (PrinterLink), and how that compares with what's recorded here.
//

import Foundation

/// One slot as the printer sees it.
nonisolated struct Tray: Equatable, Sendable {
    /// A spool is in it.
    var present: Bool
    /// PLA, PETG-HF…; empty when the printer doesn't know (no Bambu tag, or
    /// not set on its screen).
    var type: String
    /// RRGGBB, or empty.
    var colorHex: String
    /// 0…1, when the printer knows.
    var remaining: Double?
    /// Read from a Bambu spool's RFID tag.
    var tagged: Bool

    var known: Bool { !type.isEmpty }

    init(present: Bool, type: String, colorHex: String, remaining: Double?, tagged: Bool) {
        self.present = present
        self.type = type
        self.colorHex = colorHex
        self.remaining = remaining
        self.tagged = tagged
    }

    /// One of the report's trays. Its remain is -1 when the printer doesn't know.
    init(raw: [String: Any], present: Bool, tagged: Bool) {
        let tag = (Report.string(raw["tag_uid"]) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "0"))
        let remain = Report.double(raw["remain"])
        self.init(present: present, type: Report.string(raw["tray_type"]) ?? "",
                  colorHex: Hex.normalized(Report.string(raw["tray_color"]) ?? "").flatMap { $0 == "000000" ? nil : $0 } ?? "",
                  remaining: remain.flatMap { $0 >= 0 ? $0 / 100 : nil }, tagged: tagged || !tag.isEmpty)
    }
}

nonisolated struct PrinterReading: Equatable, Sendable {
    var trays: [SlotID: Tray] = [:]
    var humidity: Int?
    var unitName = "A"
    /// The AMS's own temperature, °C.
    var temperature: Double?
    var readAt = Date()
    /// The slot feeding the nozzle now, if any.
    var feeding: SlotID?

    /// Reads the AMS and the external holder out of the printer's report
    /// (its "print" object).
    init(report: [String: Any], at date: Date = Date()) {
        readAt = date
        let ams = report["ams"] as? [String: Any] ?? [:]
        let exist = Int(Report.string(ams["tray_exist_bits"]) ?? "", radix: 16)
        let bambu = Int(Report.string(ams["tray_is_bbl_bits"]) ?? "", radix: 16) ?? 0
        feeding = Report.int(ams["tray_now"]).flatMap { now in SlotID.allCases.first { $0.trayID == now } }
        if let unit = (ams["ams"] as? [[String: Any]])?.first {
            unitName = ["A", "B", "C", "D"][min(max(Report.int(unit["id"]) ?? 0, 0), 3)]
            humidity = Report.int(unit["humidity"])
            temperature = Report.double(unit["temp"])
            for raw in unit["tray"] as? [[String: Any]] ?? [] {
                guard let id = Report.int(raw["id"]), let slot = SlotID.ams.first(where: { $0.trayID == id }) else { continue }
                let type = Report.string(raw["tray_type"]) ?? ""
                trays[slot] = Tray(raw: raw, present: exist.map { $0 & (1 << id) != 0 } ?? !type.isEmpty,
                                   tagged: bambu & (1 << id) != 0)
            }
        }
        // The external holder: "vir_slot" on the P2S ("vt_tray" on older
        // firmware). It has no sensor, so a spool there shows only if one
        // was set on the printer's screen.
        let external = (report["vir_slot"] as? [[String: Any]])?.first ?? report["vt_tray"] as? [String: Any]
        if let external {
            let type = Report.string(external["tray_type"]) ?? ""
            trays[.ext] = Tray(raw: external, present: !type.isEmpty, tagged: false)
        }
    }

    init(trays: [SlotID: Tray], humidity: Int? = nil) {
        self.trays = trays
        self.humidity = humidity
    }
}

/// How a slot's record here compares with what the printer reads.
nonisolated enum SlotStatus: Equatable, Sendable {
    /// Both agree.
    case matches
    /// They disagree; the reason says how.
    case differs(String)
    /// The printer can't say what's in it, so the record here is the word.
    case setByHand
    /// The printer has a spool in it that isn't recorded here.
    case unrecorded
    case empty

    var title: String {
        switch self {
        case .matches: "Matches"
        case .differs: "Differs"
        case .setByHand: "Set by hand"
        case .unrecorded: "Not recorded"
        case .empty: "Empty"
        }
    }

    var needsAttention: Bool {
        switch self {
        case .differs, .unrecorded: true
        default: false
        }
    }

    static func of(_ spool: Spool?, tray: Tray?) -> SlotStatus {
        guard let tray else { return spool == nil ? .empty : .setByHand }      // not read, or the external holder
        switch (spool, tray.present, tray.known) {
        case (nil, false, _): return .empty
        case (.some, false, _): return .differs("The printer sees no spool in this slot")
        case (nil, true, _): return .unrecorded
        case (.some, true, false): return .setByHand
        case (.some(let spool), true, true):
            let sameMaterial = Materials.family(spool.material) == Materials.family(tray.type)
            let sameColor = tray.colorHex.isEmpty || Hex.same(spool.colorHex, tray.colorHex)
            switch (sameMaterial, sameColor) {
            case (true, true): return .matches
            case (false, _): return .differs("The printer reads \(tray.type), this has \(spool.material)")
            case (true, false): return .differs("The printer reads another colour")
            }
        }
    }
}

/// Reading the printer's report: its numbers come as numbers or strings.
nonisolated enum Report {
    static func string(_ value: Any?) -> String? {
        switch value {
        case let text as String: text
        case let number as NSNumber: number.stringValue
        default: nil
        }
    }

    static func double(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber: number.doubleValue
        case let text as String: Double(text.prefix { "-+.0123456789".contains($0) })
        default: nil
        }
    }

    static func int(_ value: Any?) -> Int? { double(value).map { Int($0) } }
}

/// The printer's address, serial and access code, from the config `kiln
/// auth` saved (~/.kiln/config.yaml), which this keeps reading so the app
/// works with Kiln uninstalled. The access code is never logged.
nonisolated struct PrinterConfig: Sendable {
    var host: String
    var serial: String
    var accessCode: String

    static func load() -> PrinterConfig? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".kiln/config.yaml")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var active: String?, current: String?, values: [String: [String: String]] = [:]
        for line in text.components(separatedBy: .newlines) {
            let indent = line.prefix { $0 == " " }.count
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let colon = trimmed.firstIndex(of: ":"), !trimmed.hasPrefix("#") else { continue }
            let key = String(trimmed[..<colon])
            let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if indent == 0 { current = nil; if key == "active_printer" { active = value } }
            else if indent == 2, value.isEmpty { current = key }
            else if indent == 4, let current { values[current, default: [:]][key] = value }
        }
        guard let name = active ?? values.keys.first, let printer = values[name],
              let host = printer["host"], let serial = printer["serial"], let code = printer["access_code"] else { return nil }
        return PrinterConfig(host: host.replacingOccurrences(of: "http://", with: "").replacingOccurrences(of: "https://", with: ""),
                             serial: serial, accessCode: code)
    }
}
