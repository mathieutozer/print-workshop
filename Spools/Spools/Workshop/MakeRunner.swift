//
//  MakeRunner.swift
//  Workshop
//
//  Runs one make target at a time in a project's folder, its output kept
//  for the log, the way Xcode runs a build: the toolbar shows how it's
//  going, the log shows what it said.
//

import Foundation
import Observation

@Observable
final class MakeRunner {
    enum State: Equatable {
        case idle
        case running
        case succeeded
        case failed(Int32)
        case stopped
    }

    private(set) var state: State = .idle
    /// What's running or last ran: "print PART=base_left".
    private(set) var title = ""
    private(set) var projectName = ""
    private(set) var projectURL: URL?
    private(set) var started: Date?
    private(set) var ended: Date?
    /// The output, line by line.
    private(set) var lines: [String] = []
    /// Lines that look like trouble.
    var warnings: [String] { lines.filter { $0.localizedCaseInsensitiveContains("warning") } }
    /// Called when a run ends, with whether it worked.
    @ObservationIgnored var onFinish: ((URL, Bool) -> Void)?

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var partial = ""

    var isRunning: Bool { state == .running }

    /// make TARGET [VAR=value] in that folder.
    func run(_ target: String, in project: Project, variables: [String: String] = [:]) {
        guard !isRunning else { return }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/make")
        let assignments = variables.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        process.arguments = [target] + assignments
        process.currentDirectoryURL = project.url
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
        environment["PYTHONUNBUFFERED"] = "1"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        title = ([target] + assignments).joined(separator: " ")
        projectName = project.name
        projectURL = project.url
        lines = ["$ make \(title)"]
        partial = ""
        started = Date()
        ended = nil
        state = .running

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let text = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(text) } }
        }
        process.terminationHandler = { [weak self] finished in
            pipe.fileHandleForReading.readabilityHandler = nil
            let rest = pipe.fileHandleForReading.readDataToEndOfFile()
            let status = finished.terminationStatus, reason = finished.terminationReason
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.take(String(decoding: rest, as: UTF8.self))
                    if !self.partial.isEmpty { self.lines.append(self.partial); self.partial = "" }
                    self.ended = Date()
                    if self.state == .stopped {
                        self.lines.append("Stopped")
                    } else {
                        self.state = status == 0 && reason == .exit ? .succeeded : .failed(status)
                        self.lines.append(status == 0 ? "Done" : "make stopped with error \(status)")
                    }
                    self.process = nil
                    if let url = self.projectURL { self.onFinish?(url, status == 0) }
                }
            }
        }
        do {
            try process.run()
            self.process = process
        } catch {
            lines.append("Couldn't run make: \(error.localizedDescription)")
            state = .failed(-1)
            ended = Date()
        }
    }

    func stop() {
        guard let process, isRunning else { return }
        state = .stopped
        process.interrupt()
        let pid = process.processIdentifier
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if process.isRunning { kill(pid, SIGKILL) } }
    }

    func clear() { if !isRunning { lines = []; state = .idle; title = "" } }

    private func take(_ text: String) {
        let joined = partial + text
        var pieces = joined.components(separatedBy: "\n")
        partial = pieces.removeLast()
        // A progress bar redraws itself with carriage returns: keep its last state.
        lines.append(contentsOf: pieces.map { $0.components(separatedBy: "\r").last ?? $0 })
        if lines.count > 4000 { lines.removeFirst(lines.count - 4000) }
    }
}
