//
//  Jobs.swift
//  Spools
//
//  Sliced jobs (*.gcode.3mf) waiting to print, what filament each asks
//  for, and which slot would give it that.
//

import Foundation

nonisolated struct JobFilament: Equatable, Sendable {
    var type: String
    var colorHex: String
}

nonisolated struct Job: Identifiable, Equatable, Sendable {
    var url: URL
    var filaments: [JobFilament]
    var modified: Date

    var id: URL { url }
    var name: String { url.lastPathComponent.replacingOccurrences(of: ".gcode.3mf", with: "") }

    /// The filaments a plate uses, from its Metadata/slice_info.config.
    static func filaments(inSliceInfo xml: String) -> [JobFilament] {
        let tags = xml.components(separatedBy: "<filament ").dropFirst()
        return tags.compactMap { tag in
            func attribute(_ name: String) -> String? {
                guard let range = tag.range(of: "\(name)=\"") else { return nil }
                return String(tag[range.upperBound...].prefix { $0 != "\"" })
            }
            guard let type = attribute("type") else { return nil }
            return JobFilament(type: type, colorHex: Hex.normalized(attribute("color") ?? "") ?? "")
        }
    }

    /// The slots holding a spool of that material and colour.
    static func slots(for filament: JobFilament, in file: SpoolFile) -> [SlotID] {
        SlotID.allCases.filter { slot in
            guard let spool = file.spool(in: slot) else { return false }
            return Materials.family(spool.material) == Materials.family(filament.type)
                && (filament.colorHex.isEmpty || Hex.same(spool.colorHex, filament.colorHex))
        }
    }
}

#if os(macOS)
nonisolated enum JobScanner {
    static func scan(_ folders: [String]) async -> [Job] {
        await Task.detached {
            var jobs: [Job] = []
            for folder in folders {
                let root = URL(filePath: (folder as NSString).expandingTildeInPath)
                guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                 options: [.skipsHiddenFiles]) else { continue }
                for case let url as URL in files.allObjects where url.lastPathComponent.hasSuffix(".gcode.3mf") {
                    guard let xml = unzip(url, "Metadata/slice_info.config") else { continue }
                    let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    jobs.append(Job(url: url, filaments: Job.filaments(inSliceInfo: xml), modified: modified))
                }
            }
            return jobs.sorted { $0.modified > $1.modified }
        }.value
    }

    private static func unzip(_ archive: URL, _ member: String) -> String? {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/unzip")
        process.arguments = ["-p", archive.path, member]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}
#endif
