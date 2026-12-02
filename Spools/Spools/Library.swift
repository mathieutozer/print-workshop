//
//  Library.swift
//  Spools
//
//  The app's state: the spool file, the printer's last reading, the jobs,
//  and what's selected.
//

import Foundation
import Observation

nonisolated enum Selection: Hashable, Sendable {
    case slot(SlotID)
    case spool(Spool.ID)
}

@Observable
final class Library {
    private(set) var file = SpoolFile()
    private(set) var reading: PrinterReading?
    private(set) var jobs: [Job] = []
    var selection: Selection?
    var problem: String?

    let url: URL

    /// ~/.kiln/spools.json, beside the printer's config, where send.py and
    /// other tools can find it too (SPOOLS_FILE in the environment for another).
    static var defaultURL: URL {
        if let path = ProcessInfo.processInfo.environment["SPOOLS_FILE"] { return URL(filePath: path) }
        #if os(macOS)
        return FileManager.default.homeDirectoryForCurrentUser.appending(path: ".kiln/spools.json")
        #else
        return URL.documentsDirectory.appending(path: "spools.json")
        #endif
    }

    static let defaultJobFolders: [String] = []

    init(url: URL = Library.defaultURL) {
        self.url = url
        load()
        watch()
    }

    // MARK: The file

    func load() {
        guard let data = try? Data(contentsOf: url) else {
            file = SpoolFile(jobFolders: Self.defaultJobFolders)
            return
        }
        do {
            file = try JSONDecoder().decode(SpoolFile.self, from: data)
        } catch {
            problem = "Couldn't read \(url.path): \(error.localizedDescription)"
        }
    }

    /// What's on disk now, if it's there and reads: someone else (another
    /// app, an agent, a script) may have written it since.
    private func onDisk() -> Result<SpoolFile, Error>? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return Result { try JSONDecoder().decode(SpoolFile.self, from: data) }
    }

    /// Takes up what's on disk if it changed; a file caught half-written
    /// is left until it reads.
    func reloadFromDisk() {
        guard case .success(let latest)? = onDisk(), latest != file else { return }
        file = latest
        if case .spool(let id) = selection, spool(id) == nil { selection = nil }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(file).write(to: url, options: .atomic)
        } catch {
            problem = "Couldn't save \(url.path): \(error.localizedDescription)"
        }
    }

    /// Every change starts from what's on disk, so one made here doesn't
    /// undo one made there; and if the file there doesn't read, it isn't
    /// written over.
    private func change(_ body: (inout SpoolFile) -> Void) {
        switch onDisk() {
        case .failure(let error)?:
            problem = "\(url.lastPathComponent) doesn't read as spools right now, so nothing was changed (\(error.localizedDescription)). Fix the file, or move it aside."
            return
        case .success(let latest)?:
            file = latest
        case nil:
            break
        }
        body(&file)
        save()
    }

    #if os(macOS)
    private var watcher: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    #endif

    /// Watches the file's folder (a save replaces the file, so the folder is
    /// what changes) and reloads a moment after anything is written there.
    private func watch() {
        #if os(macOS)
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete],
                                                               queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pending?.cancel()
                let reload = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.reloadFromDisk() } }
                self.pending = reload
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: reload)
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
        #endif
    }

    // MARK: Spools

    var shelf: [Spool] { file.spools.filter { file.slot(of: $0.id) == nil } }
    var loaded: [(SlotID, Spool)] { SlotID.allCases.compactMap { slot in file.spool(in: slot).map { (slot, $0) } } }

    func spool(_ id: Spool.ID) -> Spool? { file.spools.first { $0.id == id } }

    @discardableResult
    func add(_ spool: Spool = Spool()) -> Spool {
        change { $0.spools.append(spool) }
        selection = .spool(spool.id)
        return spool
    }

    func update(_ spool: Spool) {
        change { file in
            if let index = file.spools.firstIndex(where: { $0.id == spool.id }) { file.spools[index] = spool }
        }
    }

    func delete(_ id: Spool.ID) {
        change { file in
            file.spools.removeAll { $0.id == id }
            file.slots = file.slots.filter { $0.value != id }
        }
        if selection == .spool(id) { selection = nil }
    }

    /// Why that spool can't go in that slot, if it can't.
    func refusal(_ id: Spool.ID, into slot: SlotID) -> String? {
        guard let spool = spool(id) else { return "That spool isn't in the library" }
        if spool.externalOnly && slot.isAMS { return "\(spool.title) can't feed through the AMS: use the external holder" }
        return nil
    }

    /// Records that spool as loaded in that slot: out of wherever it was,
    /// and whatever was in the slot back on the shelf.
    @discardableResult
    func load(_ id: Spool.ID, into slot: SlotID) -> Bool {
        if let refusal = refusal(id, into: slot) {
            problem = refusal
            return false
        }
        change { file in
            file.slots = file.slots.filter { $0.value != id }
            file.slots[slot.rawValue] = id
        }
        selection = .slot(slot)
        return true
    }

    func unload(_ id: Spool.ID) {
        change { file in file.slots = file.slots.filter { $0.value != id } }
    }

    // MARK: The printer

    func status(_ slot: SlotID) -> SlotStatus {
        SlotStatus.of(file.spool(in: slot), tray: reading?.trays[slot])
    }

    var attention: [(SlotID, SlotStatus)] {
        SlotID.allCases.map { ($0, status($0)) }.filter { $0.1.needsAttention }
    }

    /// The printer's latest report (PrinterLink calls this on each): its AMS
    /// and external holder, and a tagged spool's remaining kept.
    func take(report: [String: Any]) {
        let latest = PrinterReading(report: report)
        if latest.trays != reading?.trays || latest.feeding != reading?.feeding || latest.humidity != reading?.humidity
            || reading == nil || Date().timeIntervalSince(reading?.readAt ?? .distantPast) > 30 {
            reading = latest
            keepTaggedRemaining(latest)
        }
    }

    /// A Bambu spool's tag lets the printer track what's left: that goes in
    /// its record, so the library still knows when it's back on the shelf.
    func keepTaggedRemaining(_ reading: PrinterReading) {
        let updates = SlotID.ams.compactMap { slot -> (Spool.ID, Double)? in
            guard let tray = reading.trays[slot], tray.tagged, let remaining = tray.remaining,
                  let spool = file.spool(in: slot), abs(spool.remaining - remaining) > 0.005,
                  SlotStatus.of(spool, tray: tray) == .matches else { return nil }
            return (spool.id, remaining)
        }
        guard !updates.isEmpty else { return }
        change { file in
            for (id, remaining) in updates {
                if let index = file.spools.firstIndex(where: { $0.id == id }) { file.spools[index].remaining = remaining }
            }
        }
    }

    /// Makes the record agree with the printer: the spool on the shelf that
    /// it reads, or a new one made from what it reads.
    func usePrinters(_ slot: SlotID) {
        guard let tray = reading?.trays[slot] else { return }
        if !tray.present {
            if let id = file.spool(in: slot)?.id { unload(id) }
            return
        }
        guard tray.known else { return }
        let onShelf = shelf.first {
            Materials.family($0.material) == Materials.family(tray.type)
                && (tray.colorHex.isEmpty || Hex.same($0.colorHex, tray.colorHex))
        }
        if let onShelf {
            load(onShelf.id, into: slot)
        } else {
            var spool = Spool()
            spool.material = Materials.family(tray.type)
            spool.filament = tray.type
            spool.brand = tray.tagged ? "Bambu Lab" : ""
            spool.colorName = "As the printer reads it"
            spool.colorHex = tray.colorHex.isEmpty ? spool.colorHex : tray.colorHex
            spool.profile = ""
            spool.remaining = tray.remaining ?? 1
            add(spool)
            load(spool.id, into: slot)
        }
    }

    func usePrintersForAll() {
        for (slot, _) in attention { usePrinters(slot) }
    }

    // MARK: Jobs

    var jobFolders: [String] {
        get { file.jobFolders }
        set { change { $0.jobFolders = newValue } }
    }

    func scanJobs() async {
        #if os(macOS)
        jobs = await JobScanner.scan(file.jobFolders)
        #endif
    }
}
