//
//  PrinterPane.swift
//  Workshop
//
//  The printer in the inspector: temperatures, fans, faults, and the
//  machine's own actions, over the app's one connection to it. The
//  Printer page (PrinterView) has the same at full size.
//

import InspectorKit
import SwiftUI

struct PrinterPane: View {
    @Environment(PrinterMonitor.self) private var monitor
    @Environment(Library.self) private var library
    @Environment(\.openURL) private var openURL

    var body: some View {
        let s = monitor.status
        PaneHead(title: "Bambu Lab P2S", subtitle: subtitle(s))
        if let notice = monitor.notice {
            Label(notice.text, systemImage: notice.failed ? "exclamationmark.triangle.fill" : "checkmark.circle")
                .font(.caption).foregroundStyle(notice.failed ? Color.warn : Color.ok)
                .padding(.horizontal, 14).padding(.bottom, 8)
        }
        Fold(title: "Temperatures", note: temperatureNote(s)) {
            TemperatureLine(label: "Nozzle", actual: s?.nozzle, target: s?.nozzleTarget, extra: s?.nozzleDiameter.map { "\($0.formatted()) mm" }, limit: 300) {
                monitor.setTemperature(tool: $0)
            }
            TemperatureLine(label: "Bed", actual: s?.bed, target: s?.bedTarget, extra: nil, limit: 110) { monitor.setTemperature(bed: $0) }
            Row(label: "Chamber", value: s?.chamber.map { "\(Int($0)) °C" } ?? "No sensor reported", color: s?.chamber == nil ? .secondary : .primary)
        }
        Fold(title: "Fans", note: s?.partFan.map { "Part cooling \(Int($0.rounded()))%" } ?? "") {
            FanLine(label: "Part cooling", node: "part", value: s?.partFan)
            FanLine(label: "Auxiliary", node: "aux", value: s?.auxFan)
            FanLine(label: "Chamber", node: "chamber", value: s?.chamberFan)
            FanLine(label: "Heatbreak", node: nil, value: s?.heatbreakFan)
        }
        Fold(title: "Health", note: monitor.faults.isEmpty ? "No faults" : "\(monitor.faults.count) notice\(monitor.faults.count == 1 ? "" : "s")",
             noteColor: monitor.faults.isEmpty ? .secondary : .warn) {
            ForEach(monitor.faults) { fault in
                Row(label: "HMS", value: fault.code, color: .warn, mono: true)
                ButtonRow {
                    if let url = fault.wikiURL { InspectorButton("Look It Up on Bambu's Wiki", icon: "arrow.up.forward.square") { openURL(url) } }
                    InspectorButton("Dismiss", icon: "xmark") { monitor.dismissed.insert(fault.id) }
                }
            }
            Row(label: "Wi-Fi", value: s?.wifi.map { "\(Int($0)) dBm" } ?? "—")
            Row(label: "Link", value: monitor.connectionProblem ?? (monitor.link.isConnected ? "Connected over the LAN" : "Connecting…"))
        }
        Fold(title: "Machine", note: s?.hasJob == true ? "Not while it prints" : "") {
            let busy = (s?.hasJob ?? true) || !monitor.link.isConnected
            ButtonRow {
                Menu {
                    ForEach(SlotID.ams) { slot in
                        Button("\(slot.rawValue)\(library.file.spool(in: slot).map { ": \($0.title)" } ?? "")") {
                            monitor.loadFilament(from: slot, temperature: temperature(library.file.spool(in: slot)))
                        }
                    }
                } label: { Label("Load", systemImage: "arrow.down.to.line") }
                .menuStyle(.button).controlSize(.small).fixedSize()
                .disabled(busy)
                InspectorButton("Unload", icon: "arrow.up.to.line") {
                    monitor.unloadFilament(temperature: temperature(library.reading?.feeding.flatMap { library.file.spool(in: $0) }))
                }
                .disabled(busy).opacity(busy ? 0.4 : 1)
                InspectorButton(s?.chamberLight == true ? "Light Off" : "Light On", icon: "lightbulb") { monitor.setLight(s?.chamberLight != true) }
                    .disabled(!monitor.link.isConnected).opacity(monitor.link.isConnected ? 1 : 0.4)
            }
            Text("Home, park and calibration are on the printer's own screen.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func subtitle(_ s: PrinterStatus?) -> String {
        guard let s else { return monitor.connectionProblem ?? "Connecting…" }
        var bits = [s.stateWords]
        if s.hasJob, !s.jobName.isEmpty { bits.append(s.jobName) }
        if let wifi = s.wifi { bits.append("Wi-Fi \(Int(wifi)) dBm") }
        return bits.joined(separator: " · ")
    }

    private func temperatureNote(_ s: PrinterStatus?) -> String {
        guard let s, let nozzle = s.nozzle, let target = s.nozzleTarget else { return "" }
        if target <= 0 { return "Off" }
        return abs(nozzle - target) <= 3 ? "At target" : nozzle < target ? "Heating" : "Cooling"
    }

    private func temperature(_ spool: Spool?) -> Int {
        guard let spool else { return 220 }
        return (spool.nozzleMin + spool.nozzleMax) / 2
    }
}

private struct TemperatureLine: View {
    var label: String
    var actual: Double?
    var target: Double?
    var extra: String?
    var limit: Double
    var set: (Double) -> Void
    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
            Text((actual.map { "\(Int($0.rounded())) °C" } ?? "—") + (target.map { $0 > 0 ? " → \(Int($0)) °C" : ", no target" } ?? "")
                + (extra.map { " · \($0)" } ?? ""))
                .lineLimit(1)
                .font(.system(size: 11)).monospacedDigit()
            Spacer(minLength: 4)
            Button("Set…") { draft = target.map { String(Int($0)) } ?? ""; editing = true }
                .font(.system(size: 11)).buttonStyle(.borderless)
                .popover(isPresented: $editing) {
                    HStack {
                        TextField("°C", text: $draft).frame(width: 70).textFieldStyle(.roundedBorder)
                        Button("Set Target") {
                            if let value = Double(draft), value >= 0, value <= limit { set(value) }
                            editing = false
                        }
                        .keyboardShortcut(.defaultAction)
                        Button("Off") { set(0); editing = false }
                    }
                    .padding(12)
                }
        }
    }
}

private struct FanLine: View {
    @Environment(PrinterMonitor.self) private var monitor
    var label: String
    var node: String?
    var value: Double?
    @State private var draft: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int((draft ?? value ?? 0).rounded()))%").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
            }
            if let node {
                Slider(value: Binding(get: { draft ?? value ?? 0 }, set: { draft = $0 }), in: 0...100) { editing in
                    if !editing, let draft {
                        monitor.setFan(node, percent: Int(draft.rounded()))
                        self.draft = nil
                    }
                }
                .controlSize(.mini)
                .disabled(!monitor.link.isConnected)
            } else {
                ProgressView(value: (value ?? 0) / 100).tint(.secondary).controlSize(.mini)
            }
        }
    }
}

// MARK: Choosing where to print

/// The scheme's destination, opened: the printer, its five slots with what each holds against
/// what the plate asks for, and Print from the slot chosen.
struct DestinationPopover: View {
    @Environment(Workshop.self) private var workshop
    @Environment(Library.self) private var library
    @Environment(PrinterMonitor.self) private var monitor
    @State private var chosen: SlotID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Print \(workshop.plate?.name ?? workshop.subject ?? "it") on").font(.headline)
            HStack {
                Image(systemName: "printer")
                Text("Bambu Lab P2S · \(monitor.status?.stateWords.lowercased() ?? "not connected")")
                Spacer()
                Circle().fill(monitor.link.isConnected ? Color.ok : .secondary).frame(width: 7, height: 7)
            }
            .font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            if let plate = workshop.plate {
                let fits = SlotFit.all(for: plate, in: library.file)
                let slot = chosen ?? SlotFit.best(for: plate, in: library.file) ?? .a1
                HStack {
                    Text("AMS 2 Pro").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if let reading = library.reading {
                        Text([reading.humidity.map { "Humidity \($0)%" }, reading.temperature.map { "\(Int($0.rounded())) °C" }]
                            .compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.tertiary)
                    }
                }
                HStack(spacing: 6) {
                    ForEach(fits, id: \.slot) { fit in
                        SlotCell(fit: fit, spool: library.file.spool(in: fit.slot), chosen: fit.slot == slot) { chosen = fit.slot }
                    }
                }
                details(plate, slot: slot)
                let refusal = workshop.sender.refusal(plate, from: slot, library: library, monitor: monitor)
                sendState
                if let refusal, workshop.sender.state == .idle, SlotFit.of(slot, spool: library.file.spool(in: slot), for: plate).ok {
                    Label(refusal, systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    InspectorButton("Open Spools", icon: "circle.circle") {
                        workshop.choosingDestination = false
                        workshop.navigator = .spools
                    }
                    Spacer()
                    Button("Cancel") { workshop.choosingDestination = false }.keyboardShortcut(.cancelAction)
                    Button("Print from \(slot.rawValue)") { workshop.sender.send(plate, from: slot, library: library, monitor: monitor) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(refusal != nil || workshop.sender.isBusy)
                        .help(refusal ?? "Upload it and start it from \(slot.rawValue)")
                }
            } else {
                Text("\(workshop.subject ?? "This part") isn't sliced yet. Slicing it puts it in out/print/, and then it can print.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel") { workshop.choosingDestination = false }.keyboardShortcut(.cancelAction)
                    if let target = workshop.sliceTarget {
                        Button("Slice It First") { workshop.choosingDestination = false; workshop.make(target) }
                            .keyboardShortcut(.defaultAction)
                            .disabled(workshop.runner.isRunning)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 460)
        .onAppear { workshop.sender.reset(); chosen = workshop.destinationSlot; workshop.destinationSlot = nil }
    }

    @ViewBuilder
    private func details(_ plate: Plate, slot: SlotID) -> some View {
        let spool = library.file.spool(in: slot)
        let tray = library.reading?.trays[slot]
        let fit = SlotFit.of(slot, spool: spool, for: plate)
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Row(label: slot.rawValue, value: spool?.title ?? "Nothing recorded")
            if let tray {
                let matches = spool.map { tray.known && Materials.family($0.material) == Materials.family(tray.type) && (tray.colorHex.isEmpty || Hex.same($0.colorHex, tray.colorHex)) } ?? false
                Row(label: "Printer reads", value: tray.present ? (tray.known ? "\(tray.type)\(tray.colorHex.isEmpty ? "" : " · #\(tray.colorHex)")\(matches ? " · matches" : "")" : "A spool, no tag") : "Empty",
                    color: matches ? .ok : .secondary)
            }
            Row(label: "Left", value: [fit.gramsLeft.map { "About \(Int($0)) g" }, plate.grams.map { "this needs \(Int($0.rounded())) g" }]
                .compactMap { $0 }.joined(separator: " · "), color: fit.verdict == .short ? .warn : .primary)
            Row(label: "Asks for", value: plate.filaments.first.map { $0.type + ($0.colorHex.isEmpty ? " · any colour" : " · #\($0.colorHex)") } ?? "—")
            if !fit.ok {
                Label("\(slot.rawValue): \(fit.words.lowercased()). Pick another slot, or load the right spool and record it in Spools.",
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    @ViewBuilder
    private var sendState: some View {
        switch workshop.sender.state {
        case .idle: EmptyView()
        case .uploading(let text), .starting(let text):
            HStack { ProgressView().controlSize(.small); Text(text).font(.callout) }
        case .sent(let text):
            Label(text, systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.ok)
        case .failed(let text):
            Label(text, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.warn).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SlotCell: View {
    var fit: SlotFit
    var spool: Spool?
    var chosen: Bool
    var choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 4) {
                SpoolGraphic(hex: spool?.colorHex, size: 36)
                Text(fit.slot.rawValue).font(.caption.weight(.bold)).foregroundStyle(chosen ? Color.accentColor : .primary)
                Text(spool?.material ?? "Empty").font(.caption2).foregroundStyle(.secondary)
                Circle().fill(fit.ok ? Color.ok : spool == nil ? .clear : Color.secondary.opacity(0.6)).frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(chosen ? Color.accentColor.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(chosen ? Color.accentColor : .clear, lineWidth: 1.5))
            .opacity(fit.ok || chosen ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(fit.words)
    }
}

// MARK: While it prints

/// Along the bottom while the printer has a job: the camera, how far along, and its controls.
struct PrintDock: View {
    @Environment(PrinterMonitor.self) private var monitor
    @Environment(Library.self) private var library
    @Environment(\.openWindow) private var openWindow
    @State private var confirmCancel = false

    var body: some View {
        if let s = monitor.status {
            HStack(alignment: .top, spacing: 16) {
                CameraPanel().frame(width: 300)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        // Opening the window is kept well away from Cancel, at the other end of the row.
                        InspectorButton("Open in Window", icon: "arrow.up.forward.square") { openWindow(id: PrinterWindow.id) }
                            .help("Open the printer in its own window (⇧⌘P)")
                        Label(s.stateWords + (feedingWords.map { " · from \($0)" } ?? ""), systemImage: "circle.fill")
                            .font(.caption).foregroundStyle(s.isPaused ? Color.warn : .accentColor).imageScale(.small)
                        Spacer()
                        if s.isPaused {
                            InspectorButton("Resume", icon: "play.fill") { monitor.resume() }
                        } else {
                            InspectorButton("Pause", icon: "pause.fill") { monitor.pause() }
                        }
                        Spacer().frame(width: 28)
                        InspectorButton("Cancel", icon: "xmark", role: .destructive) { confirmCancel = true }
                            .help("Asks before it cancels: a cancelled print can't be resumed")
                    }
                    Text(s.jobName.isEmpty ? "Printing" : s.jobName).font(.title2.weight(.bold))
                    HStack(alignment: .lastTextBaseline) {
                        Text("\(Int((s.percent * 100).rounded()))%").font(.system(size: 30, weight: .bold))
                        Spacer()
                        if let layer = s.layer, let total = s.totalLayers, total > 0 {
                            Text("Layer \(layer) of \(total)").foregroundStyle(.secondary)
                        }
                    }
                    ProgressView(value: s.percent).tint(.accentColor)
                    HStack {
                        let left = s.minutesLeft.map { TimeInterval($0 * 60) }
                        stat("Time left", left.map(\.spoken) ?? "—")
                        stat("Done at", left.map { Date().addingTimeInterval($0).formatted(date: .omitted, time: .shortened) } ?? "—")
                        stat("Filament", monitor.history.first(where: { $0.name == s.jobName }).flatMap { $0.grams.map { "\(Int($0)) g" } } ?? "—")
                    }
                    HStack {
                        Text("Speed").font(.caption).foregroundStyle(.secondary)
                        Picker("Speed", selection: Binding(get: { s.speedLevel ?? 2 }, set: { monitor.setSpeed($0) })) {
                            ForEach(1...4, id: \.self) { Text(PrinterStatus.speeds[$0] ?? "").tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().controlSize(.small)
                    }
                }
            }
            .padding(14)
            .frame(height: 220)
            .background(.bar)
            .confirmationDialog("Cancel \(s.jobName.isEmpty ? "the print" : s.jobName)?", isPresented: $confirmCancel) {
                Button("Cancel the Print", role: .destructive) { monitor.cancel() }
                Button("Keep Printing", role: .cancel) {}
            } message: {
                Text("It can't be resumed afterwards.")
            }
        }
    }

    private var feedingWords: String? {
        guard let slot = library.reading?.feeding else { return nil }
        return slot.rawValue + (library.file.spool(in: slot).map { " " + $0.title } ?? "")
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: The build log

struct BuildLog: View {
    @Environment(Workshop.self) private var workshop

    var body: some View {
        let runner = workshop.runner
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(runner.title.isEmpty ? "Build log" : "make \(runner.title)").font(.caption.weight(.semibold))
                Text(runner.projectName).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if runner.isRunning { ProgressView().controlSize(.mini) }
                Button("Clear", systemImage: "trash") { runner.clear() }.labelStyle(.iconOnly).buttonStyle(.borderless).disabled(runner.isRunning)
                Button("Hide", systemImage: "xmark") { workshop.showLog = false }.labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(runner.lines.enumerated()), id: \.offset) { index, line in
                            Text(line.isEmpty ? " " : line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(color(line))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: runner.lines.count) { _, count in proxy.scrollTo(count - 1, anchor: .bottom) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func color(_ line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("error") || lower.hasPrefix("make: ***") { return .red }
        if lower.contains("warning") { return .warn }
        if line.hasPrefix("$ ") { return .secondary }
        return .primary
    }
}
