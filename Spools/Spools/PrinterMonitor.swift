//
//  PrinterMonitor.swift
//  Spools
//
//  The Printer page's state and commands, over the one connection to the
//  printer (PrinterLink): its status from the report, its commands as the
//  printer's own MQTT messages, and the log of jobs.
//

import Foundation
import Observation

@Observable
final class PrinterMonitor {
    let link: PrinterLink
    private(set) var history: [HistoryJob] = []
    /// What the last command did, good or bad.
    var notice: Notice?
    /// Faults the person has dismissed, so they stop showing.
    var dismissed: Set<String> = []
    @ObservationIgnored private var lastState = ""
    @ObservationIgnored private var lastJob = ""

    struct Notice: Equatable {
        var text: String
        var failed: Bool
    }

    init(link: PrinterLink) {
        self.link = link
        history = HistoryJob.read()
    }

    var status: PrinterStatus? { link.report.isEmpty ? nil : PrinterStatus(report: link.report) }
    var updatedAt: Date? { link.updatedAt }

    var connectionProblem: String? {
        if case .failed(let why) = link.state { return why }
        return nil
    }

    var faults: [Fault] { (status?.faults ?? []).filter { !dismissed.contains($0.id) } }

    func readLog() { history = HistoryJob.read() }

    /// Called on each report: notes in the log when a job it started ends.
    func observe(_ report: [String: Any]) {
        let now = PrinterStatus(report: report)
        defer { lastState = now.state; lastJob = now.jobName }
        guard lastState != now.state, ["FINISH", "FAILED"].contains(now.state), !lastState.isEmpty else { return }
        readLog()
        guard var job = history.first(where: { $0.name == now.jobName && $0.result == nil }) else { return }
        job.ended = Date().timeIntervalSince1970
        job.result = now.state == "FINISH" ? "finished" : "failed"
        HistoryJob.append(job)
        readLog()
    }

    // MARK: Commands

    private func command(_ section: String, _ body: [String: Any], done: String) {
        guard link.isConnected else {
            notice = Notice(text: "Not connected to the printer", failed: true)
            return
        }
        link.send(section, body)
        notice = Notice(text: done, failed: false)
    }

    private func gcode(_ lines: [String], done: String) {
        command("print", ["command": "gcode_line", "param": lines.joined(separator: "\n") + "\n"], done: done)
    }

    func pause() { command("print", ["command": "pause"], done: "Asked the printer to pause") }
    func resume() { command("print", ["command": "resume"], done: "Asked the printer to resume") }
    func cancel() { command("print", ["command": "stop"], done: "Asked the printer to stop the print") }

    func setSpeed(_ level: Int) {
        command("print", ["command": "print_speed", "param": String(level)],
                done: "Speed: \(PrinterStatus.speeds[level] ?? String(level))")
    }

    func setLight(_ on: Bool) {
        command("system", ["command": "ledctrl", "led_node": "chamber_light", "led_mode": on ? "on" : "off",
                           "led_on_time": 500, "led_off_time": 500, "loop_times": 0, "interval_time": 0],
                done: on ? "Light on" : "Light off")
    }

    /// part, aux or chamber, 0…100.
    func setFan(_ node: String, percent: Int) {
        let index = ["part": 1, "aux": 2, "chamber": 3][node] ?? 1
        gcode(["M106 P\(index) S\(Int((Double(percent) / 100 * 255).rounded()))"], done: "\(node.capitalized) fan at \(percent)%")
    }

    func setTemperature(tool: Double? = nil, bed: Double? = nil) {
        var lines: [String] = []
        if let tool { lines.append("M104 S\(Int(tool))") }
        if let bed { lines.append("M140 S\(Int(bed))") }
        gcode(lines, done: "Target set")
    }

    /// Bambu has no emergency stop over the network: this stops the print
    /// and turns the heaters off. The printer's screen stops it at once.
    func stopNow() {
        guard link.isConnected else {
            notice = Notice(text: "Not connected to the printer: stop it on its screen", failed: true)
            return
        }
        link.send("print", ["command": "stop"])
        link.send("print", ["command": "gcode_line", "param": "M104 S0\nM140 S0\n"])
        notice = Notice(text: "Stopped the print and turned the heaters off", failed: false)
    }

    /// Loads the spool in that slot into the nozzle, heating it for the spool's material.
    func loadFilament(from slot: SlotID, temperature: Int) {
        command("print", ["command": "ams_change_filament", "target": slot.trayID,
                          "curr_temp": temperature, "tar_temp": temperature], done: "Loading from \(slot.rawValue)")
    }

    func unloadFilament(temperature: Int) {
        command("print", ["command": "ams_change_filament", "target": 255,
                          "curr_temp": temperature, "tar_temp": temperature], done: "Unloading the filament")
    }
}
