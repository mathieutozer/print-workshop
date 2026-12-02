//
//  Model.swift
//  Spools
//
//  The spools you own, and which slot of the printer each is in. Kept as
//  plain JSON (SpoolFile) so send.py and other tools can read it
//  too, not just this app.
//

import Foundation

/// The printer's five places a spool can go: the AMS's four slots and the
/// external holder.
nonisolated enum SlotID: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case a1 = "A1", a2 = "A2", a3 = "A3", a4 = "A4", ext = "EXT"

    var id: String { rawValue }
    var isAMS: Bool { self != .ext }
    static let ams: [SlotID] = [.a1, .a2, .a3, .a4]

    /// Bambu's tray id: 0-3 for unit A, 254 for the external holder.
    var trayID: Int {
        switch self {
        case .a1: 0
        case .a2: 1
        case .a3: 2
        case .a4: 3
        case .ext: 254
        }
    }

    var place: String {
        switch self {
        case .ext: "External spool holder"
        default: "AMS 2 Pro, unit A, slot \(trayID + 1)"
        }
    }
}

nonisolated struct Spool: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    /// The family the printer and slicer go by: PLA, PETG, TPU…
    var material = "PLA"
    /// The product: "PLA Basic", "PETG HF".
    var filament = "PLA Basic"
    var brand = "Bambu Lab"
    var colorName = "White"
    /// RRGGBB, no #.
    var colorHex = "F2F2F2"
    /// The slicer's filament profile for jobs printed from this spool.
    var profile = "Bambu PLA Basic @BBL P2S"
    var weightGrams = 1000
    /// 0…1.
    var remaining = 1.0
    var nozzleMin = 190
    var nozzleMax = 230
    /// Can't feed through the AMS (TPU 95A, cardboard spools…).
    var externalOnly = false
    var notes = ""

    var title: String { "\(filament) · \(colorName)" }

    init() {}

    /// Fields left out of the file take their defaults, so a spool written
    /// by hand needs only what it knows.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Spool()
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        material = try c.decodeIfPresent(String.self, forKey: .material) ?? d.material
        filament = try c.decodeIfPresent(String.self, forKey: .filament) ?? material
        brand = try c.decodeIfPresent(String.self, forKey: .brand) ?? ""
        colorName = try c.decodeIfPresent(String.self, forKey: .colorName) ?? ""
        colorHex = Hex.normalized(try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "") ?? d.colorHex
        profile = try c.decodeIfPresent(String.self, forKey: .profile) ?? ""
        weightGrams = try c.decodeIfPresent(Int.self, forKey: .weightGrams) ?? d.weightGrams
        remaining = min(max(try c.decodeIfPresent(Double.self, forKey: .remaining) ?? d.remaining, 0), 1)
        nozzleMin = try c.decodeIfPresent(Int.self, forKey: .nozzleMin) ?? d.nozzleMin
        nozzleMax = try c.decodeIfPresent(Int.self, forKey: .nozzleMax) ?? d.nozzleMax
        externalOnly = try c.decodeIfPresent(Bool.self, forKey: .externalOnly) ?? false
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
    }
}

nonisolated struct SpoolFile: Codable, Equatable, Sendable {
    var version = 1
    var spools: [Spool] = []
    /// Slot name (A1…A4, EXT) to the id of the spool in it.
    var slots: [String: UUID] = [:]
    /// Folders searched for sliced jobs (*.gcode.3mf).
    var jobFolders: [String] = []

    init(version: Int = 1, spools: [Spool] = [], slots: [String: UUID] = [:], jobFolders: [String] = []) {
        self.version = version
        self.spools = spools
        self.slots = slots
        self.jobFolders = jobFolders
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        spools = try c.decodeIfPresent([Spool].self, forKey: .spools) ?? []
        slots = try c.decodeIfPresent([String: UUID].self, forKey: .slots) ?? [:]
        jobFolders = try c.decodeIfPresent([String].self, forKey: .jobFolders) ?? []
    }

    func spool(in slot: SlotID) -> Spool? {
        guard let id = slots[slot.rawValue] else { return nil }
        return spools.first { $0.id == id }
    }

    func slot(of spool: Spool.ID) -> SlotID? {
        SlotID.allCases.first { slots[$0.rawValue] == spool }
    }
}

nonisolated enum Materials {
    static let common = ["PLA", "PETG", "ABS", "ASA", "TPU", "PA", "PC"]
    /// A starting palette for the colour picker.
    static let swatches = ["D9D6CF", "F3F1EA", "151517", "3A3A3C", "C7372F", "2F6FD6", "2E9E5B", "F2B33D"]

    /// Bambu reports PLA-S, PETG-HF and the like; compare by family.
    static func family(_ type: String) -> String {
        let upper = type.uppercased().trimmingCharacters(in: .whitespaces)
        for separator in ["-", " "] {
            if let first = upper.split(separator: Character(separator)).first, common.contains(String(first)) {
                return String(first)
            }
        }
        return upper
    }
}
