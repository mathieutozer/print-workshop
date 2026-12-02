//
//  Printing.swift
//  Workshop
//
//  Sending a sliced plate to the printer from a slot, as send.py does: the
//  same checks (the slot has the filament, enough of it, the printer is
//  free), the file up over the printer's FTPS, the start over the app's
//  MQTT connection, a line in the log of jobs, and the grams off the spool.
//

import CryptoKit
import Foundation
import Observation

/// How well a slot fits a plate.
nonisolated struct SlotFit: Equatable, Sendable {
    enum Verdict: Equatable, Sendable { case fits, short, wrongMaterial, wrongColour, empty, cantFeed }
    var slot: SlotID
    var verdict: Verdict
    var gramsLeft: Double?

    var ok: Bool { verdict == .fits }

    var words: String {
        switch verdict {
        case .fits: "Has it"
        case .short: "Not enough left"
        case .wrongMaterial: "Other material"
        case .wrongColour: "Other colour"
        case .empty: "Empty"
        case .cantFeed: "Can't feed this"
        }
    }

    static let margin = 1.1

    static func of(_ slot: SlotID, spool: Spool?, for plate: Plate) -> SlotFit {
        guard let spool else { return SlotFit(slot: slot, verdict: .empty) }
        let left = spool.remaining * Double(spool.weightGrams)
        guard let wanted = plate.filaments.first else { return SlotFit(slot: slot, verdict: .fits, gramsLeft: left) }
        if Materials.family(spool.material) != Materials.family(wanted.type) { return SlotFit(slot: slot, verdict: .wrongMaterial, gramsLeft: left) }
        if !wanted.colorHex.isEmpty && !Hex.same(spool.colorHex, wanted.colorHex) { return SlotFit(slot: slot, verdict: .wrongColour, gramsLeft: left) }
        if spool.externalOnly && slot.isAMS { return SlotFit(slot: slot, verdict: .cantFeed, gramsLeft: left) }
        if let grams = plate.grams, left < grams * margin { return SlotFit(slot: slot, verdict: .short, gramsLeft: left) }
        return SlotFit(slot: slot, verdict: .fits, gramsLeft: left)
    }

    /// Every slot for that plate.
    static func all(for plate: Plate, in file: SpoolFile) -> [SlotFit] {
        SlotID.allCases.map { of($0, spool: file.spool(in: $0), for: plate) }
    }

    /// The slot of the spool picked for the plate, if it fits; else the fullest that fits.
    static func best(for plate: Plate, in file: SpoolFile) -> SlotID? {
        let fits = all(for: plate, in: file).filter(\.ok)
        if let picked = plate.spool, let slot = file.slot(of: picked), fits.contains(where: { $0.slot == slot }) { return slot }
        return fits.max { ($0.gramsLeft ?? 0) < ($1.gramsLeft ?? 0) }?.slot
    }
}

@Observable
final class PrintSender {
    enum State: Equatable {
        case idle
        case uploading(String)
        case starting(String)
        case sent(String)
        case failed(String)
    }

    private(set) var state: State = .idle

    var isBusy: Bool {
        switch state {
        case .uploading, .starting: true
        default: false
        }
    }

    func reset() { if !isBusy { state = .idle } }

    /// Why it can't send now, if it can't.
    func refusal(_ plate: Plate, from slot: SlotID, library: Library, monitor: PrinterMonitor) -> String? {
        let fit = SlotFit.of(slot, spool: library.file.spool(in: slot), for: plate)
        if !fit.ok { return "\(slot.rawValue): \(fit.words.lowercased())" }
        if plate.filaments.count > 1 { return "\(plate.name) uses \(plate.filaments.count) filaments; Workshop prints one-filament plates" }
        guard monitor.link.isConnected, let status = monitor.status else { return "Not connected to the printer" }
        if status.hasJob { return "The printer is busy with \(status.jobName.isEmpty ? "a print" : status.jobName)" }
        if status.printError != 0 { return "The printer has an error to clear first, on its screen" }
        if PrinterConfig.load() == nil { return "No printer saved in ~/.kiln/config.yaml" }
        return nil
    }

    func send(_ plate: Plate, from slot: SlotID, library: Library, monitor: PrinterMonitor) {
        if let refusal = refusal(plate, from: slot, library: library, monitor: monitor) {
            state = .failed(refusal)
            return
        }
        guard let config = PrinterConfig.load(), let spool = library.file.spool(in: slot) else { return }
        state = .uploading("Uploading \(plate.name)…")
        Task {
            do {
                let (name, md5) = try await Task.detached { try Self.upload(plate.url, to: config) }.value
                state = .starting("Starting \(plate.name) from \(slot.rawValue)…")
                let external = slot == .ext
                monitor.link.send("print", [
                    "command": "project_file", "param": "Metadata/plate_1.gcode",
                    "subtask_name": plate.name, "file": "",
                    "url": "ftp://cache/\(name)",        // the P2S's form: file:/// is refused
                    "md5": md5, "bed_type": "auto", "timelapse": false, "bed_leveling": true,
                    "flow_cali": true, "vibration_cali": false, "layer_inspect": false,
                    "use_ams": !external, "ams_mapping": external ? [] : [slot.trayID],
                    "profile_id": "0", "project_id": "0", "subtask_id": "0", "task_id": "0",
                ])
                // As send.py does: the job goes in the log, and the grams come off the spool,
                // only once the printer says it has started; otherwise both stay as they were.
                state = .starting("Waiting for the printer to take \(plate.name)…")
                if let refused = await Self.started(monitor) {
                    state = .failed(refused)
                    return
                }
                let grams = plate.grams ?? 0
                HistoryJob.append(HistoryJob(name: plate.name, file: plate.url.path, slot: slot.rawValue,
                                             spool: spool.title, grams: (grams * 10).rounded() / 10,
                                             started: Date().timeIntervalSince1970))
                monitor.readLog()
                if grams > 0 {
                    var used = spool
                    used.remaining = max(0, used.remaining - grams / Double(max(1, used.weightGrams)))
                    library.update(used)
                }
                state = .sent("Sent \(plate.name) from \(slot.rawValue). The printer gets ready, then starts.")
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// Waits up to 45 s for the printer to start the job it was sent; nil once it has,
    /// or why not. It asks for the printer's full status every few seconds meanwhile.
    static func started(_ monitor: PrinterMonitor, seconds: Double = 45) async -> String? {
        let end = Date().addingTimeInterval(seconds)
        var asked = Date.distantPast
        while Date() < end {
            if Date().timeIntervalSince(asked) > 4 { monitor.link.refresh(); asked = Date() }
            try? await Task.sleep(for: .milliseconds(500))
            guard let status = monitor.status else { continue }
            if status.printError != 0 {
                return "The printer wouldn't start it (error \(String(format: "%08X", status.printError))): clear it on its screen. The log and the spool are unchanged."
            }
            if status.isPrinting { return nil }
        }
        return "The printer didn't say it started within \(Int(seconds)) s: look at its screen. The log and the spool are unchanged."
    }

    /// Puts the file in the printer's cache folder over FTPS with curl, the access
    /// code in a netrc file only this user can read; returns its name there and its MD5.
    nonisolated static func upload(_ file: URL, to config: PrinterConfig) throws -> (String, String) {
        let data = try Data(contentsOf: file)
        let md5 = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let netrc = FileManager.default.temporaryDirectory.appending(path: "workshop-\(UUID().uuidString).netrc")
        try "machine \(config.host) login bblp password \(config.accessCode)\n".write(to: netrc, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: netrc.path)
        defer { try? FileManager.default.removeItem(at: netrc) }
        let name = file.lastPathComponent
        let put = try curl(["-s", "-S", "-k", "--ssl-reqd", "--netrc-file", netrc.path, "--connect-timeout", "20",
                            "-T", file.path, "ftps://\(config.host):990/cache/\(name)"])
        guard put.status == 0 else { throw Failure("Uploading to the printer failed: \(put.output.trimmingCharacters(in: .whitespacesAndNewlines))") }
        let listing = try curl(["-s", "-k", "--ssl-reqd", "--netrc-file", netrc.path, "ftps://\(config.host):990/cache/"])
        let size = String(data.count)
        guard listing.output.components(separatedBy: .newlines).contains(where: { line in
            let words = line.split(separator: " ").map(String.init)
            return words.last == name && words.contains(size)
        }) else { throw Failure("\(name) isn't on the printer at its full size after the upload") }
        return (name, md5)
    }

    private nonisolated static func curl(_ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/curl")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }
}
