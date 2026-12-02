//
//  PrinterView.swift
//  Spools
//
//  The Printer page: the camera, the job, temperatures, fans, faults, the
//  AMS at a glance, the machine's own actions, and the log of jobs, all
//  over the one connection to the printer (PrinterLink).
//

import AVKit
import SwiftUI

struct PrinterView: View {
    @Environment(PrinterMonitor.self) private var monitor

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 18) {
                    CameraPanel()
                    JobPanel()
                    HistoryPanel()
                }
                .frame(minWidth: 380, maxWidth: .infinity)
                VStack(spacing: 18) {
                    TemperaturePanel()
                    FanPanel()
                    HealthPanel()
                    AMSPanel()
                    MachinePanel()
                }
                .frame(width: 380)
            }
            .padding(24)
        }
        .background(Color(white: 0.925))
        .overlay(alignment: .bottom) { NoticeBar() }
        .onAppear { monitor.readLog(); monitor.link.refresh() }
    }
}

// MARK: Pieces

struct Panel<Content: View>: View {
    var title: String
    var icon: String
    var meta: String = ""
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(title, systemImage: icon).font(.headline)
                Spacer()
                Text(meta).font(.caption).foregroundStyle(.secondary)
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 1), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.separator))
    }
}

private struct NoticeBar: View {
    @Environment(PrinterMonitor.self) private var monitor

    var body: some View {
        if let notice = monitor.notice {
            HStack(spacing: 10) {
                Image(systemName: notice.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(notice.failed ? Color.warn : Color.ok)
                Text(notice.text).font(.callout).lineLimit(3)
                Button("Dismiss", systemImage: "xmark") { monitor.notice = nil }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
            .padding(.bottom, 20)
            .task(id: notice) {
                try? await Task.sleep(for: .seconds(notice.failed ? 12 : 5))
                if monitor.notice == notice { monitor.notice = nil }
            }
        }
    }
}

// MARK: Camera

struct CameraPanel: View {
    @Environment(Camera.self) private var camera
    @Environment(PrinterMonitor.self) private var monitor
    @Environment(Timelapse.self) private var timelapse

    /// The camera's own shape (16:9 on the P2S), so the panel fits it.
    private var aspect: CGFloat {
        guard let size = camera.shown?.size, size.height > 0 else { return 16 / 9 }
        return size.width / size.height
    }

    var body: some View {
        let lightOn = monitor.status?.chamberLight
        ZStack {
            Color(white: 0.1)
            if let shown = camera.shown {
                CrossfadeImage(image: shown, stamp: camera.shownAt, fades: camera.everyMinute)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: camera.problem == nil ? "video" : "video.slash").font(.largeTitle)
                    Text(camera.problem ?? (camera.isOn ? "Connecting to the camera…" : "Camera off"))
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.white.opacity(0.7))
                .padding()
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(aspect, contentMode: .fit)      // the whole picture, none of it cut off
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(alignment: .topLeading) {
            if camera.shown != nil, camera.isOn {
                HStack(spacing: 6) {
                    if camera.everyMinute, let at = camera.shownAt {
                        badge(Label("Every minute · \(at.formatted(date: .omitted, time: .shortened))", systemImage: "timer"))
                    } else {
                        badge(Label("LIVE · chamber camera", systemImage: "circle.fill"))
                    }
                    if let recording = timelapse.recording {
                        badge(Label("REC", systemImage: "record.circle").foregroundStyle(.red))
                            .help("Saving every frame for \(recording.name)'s timelapse: \(recording.frames) so far, in \(recording.folder.path)")
                    }
                }
                .padding(16)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 8) {
                Button(lightOn == true ? "Light Off" : "Light On", systemImage: lightOn == true ? "lightbulb.fill" : "lightbulb") {
                    monitor.setLight(lightOn != true)
                }
                .help(lightOn == true ? "The chamber light is on: turn it off" : "Turn the chamber light on")
                Button("Snapshot", systemImage: "camera") {
                    if let url = camera.saveSnapshot() {
                        monitor.notice = .init(text: "Saved \(url.lastPathComponent) to the Desktop", failed: false)
                    }
                }
                .disabled(camera.frame == nil)
                Button(camera.everyMinute ? "Show Live" : "Every Minute", systemImage: "timer") {
                    camera.everyMinute.toggle()
                }
                .padding(3)
                .background(camera.everyMinute ? .white.opacity(0.28) : .clear, in: Circle())
                .help(camera.everyMinute ? "A new picture once a minute, faded in: show it live again"
                      : "Show a new picture only once a minute, faded in, so it doesn't flicker (the timelapse still gets every frame)")
                Button(camera.isOn ? "Stop Camera" : "Start Camera", systemImage: camera.isOn ? "stop.fill" : "play.fill") {
                    camera.isOn ? camera.stop() : camera.start()
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.white)
            .tint(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.black.opacity(0.6), in: Capsule())
            .padding(16)
        }
    }

    private func badge(_ label: some View) -> some View {
        label
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .imageScale(.small)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// A picture that, when it fades, brings each new one in over the last
/// rather than cutting to it.
struct CrossfadeImage: View {
    var image: NSImage
    var stamp: Date?
    var fades: Bool
    static let fade = 2.5

    @State private var under: NSImage?
    @State private var over: NSImage?
    @State private var opacity = 1.0

    var body: some View {
        ZStack {
            if let under { picture(under) }
            picture(over ?? image).opacity(opacity)
        }
        .onChange(of: stamp) { _, _ in
            guard fades, let last = over else {
                under = nil
                over = image
                opacity = 1
                return
            }
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                under = last
                over = image
                opacity = 0
            }
            withAnimation(.easeInOut(duration: Self.fade)) { opacity = 1 } completion: {
                if over === image { under = nil }
            }
        }
    }

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
    }
}

/// A job's timelapse, playing, in a sheet.
struct TimelapsePlayer: View {
    var movie: Timelapse.Movie
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(movie.name).font(.title3.weight(.semibold))
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([movie.movie]) }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            PlayerView(player: player)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .padding(18)
        .frame(width: 880)
        .onAppear {
            let player = AVPlayer(url: movie.movie)
            self.player = player
            player.play()
        }
        .onDisappear { player?.pause() }
    }

    private var subtitle: String {
        let start = Date(timeIntervalSince1970: movie.started)
        var parts = [start.formatted(date: .abbreviated, time: .shortened)]
        if let ended = movie.ended { parts.append((ended - movie.started).spoken + " of printing") }
        parts.append("\(movie.frames) frames")
        if let result = movie.result { parts.append(result) }
        return parts.joined(separator: " · ")
    }
}

/// AppKit's player, with its controls. Not SwiftUI's VideoPlayer: on
/// macOS 27 its _AVKit_SwiftUI overlay crashes loading its own class.
struct PlayerView: NSViewRepresentable {
    var player: AVPlayer?

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

extension View {
    /// Plays the movie set in the binding, in a sheet.
    func timelapsePlayer(_ movie: Binding<Timelapse.Movie?>) -> some View {
        sheet(item: movie) { TimelapsePlayer(movie: $0) }
    }
}

// MARK: The job

private struct JobPanel: View {
    @Environment(PrinterMonitor.self) private var monitor
    @Environment(Library.self) private var library
    @State private var confirmCancel = false

    var body: some View {
        let status = monitor.status
        Panel(title: "Job", icon: "printer", meta: status?.taskID.map { "Task \($0)" } ?? "") {
            if let status {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Chip(text: status.stateWords, icon: status.isHeating ? "flame" : "circle.fill",
                             tint: status.isPaused || status.printError != 0 ? .warn : status.hasJob ? .accentColor : .secondary)
                        Text(status.jobName.isEmpty ? "Nothing printing" : status.jobName).font(.title2.weight(.bold))
                        if status.hasJob, let feeding = library.reading?.feeding, let spool = library.file.spool(in: feeding) {
                            Text("From \(feeding.rawValue), \(spool.title)").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if status.hasJob {
                        HStack {
                            if status.isPaused {
                                Button("Resume", systemImage: "play.fill") { monitor.resume() }
                            } else {
                                Button("Pause", systemImage: "pause.fill") { monitor.pause() }
                            }
                            Button("Cancel", systemImage: "xmark", role: .destructive) { confirmCancel = true }
                        }
                    }
                }
                if status.hasJob || status.state == "FINISH" {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .lastTextBaseline) {
                            Text("\(Int((status.percent * 100).rounded()))%").font(.system(size: 34, weight: .bold))
                            Spacer()
                            if let layer = status.layer, let total = status.totalLayers, total > 0 {
                                Text("Layer \(layer) of \(total)").foregroundStyle(.secondary)
                            }
                        }
                        ProgressView(value: status.percent)
                    }
                    if status.hasJob {
                        HStack {
                            let left = status.minutesLeft.map { TimeInterval($0 * 60) }
                            stat("Time left", left.map(\.spoken) ?? "—")
                            stat("Done at", left.map { Date().addingTimeInterval($0).formatted(date: .omitted, time: .shortened) } ?? "—")
                            stat("Speed", status.speedPercent.map { "\($0)%" } ?? "—")
                        }
                    }
                }
                Divider()
                HStack {
                    Text("Speed").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                    Picker("Speed", selection: Binding(get: { status.speedLevel ?? 2 }, set: { monitor.setSpeed($0) })) {
                        ForEach(1...4, id: \.self) { Text(PrinterStatus.speeds[$0] ?? "").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!status.hasJob)
                }
            } else {
                Text(monitor.connectionProblem ?? "Connecting to the printer…").foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("Cancel \(status?.jobName ?? "the print")?", isPresented: $confirmCancel) {
            Button("Cancel the Print", role: .destructive) { monitor.cancel() }
            Button("Keep Printing", role: .cancel) {}
        } message: {
            Text("It can't be resumed afterwards.")
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Temperatures and fans

private struct TemperaturePanel: View {
    @Environment(PrinterMonitor.self) private var monitor

    var body: some View {
        let s = monitor.status
        Panel(title: "Temperatures", icon: "thermometer.medium") {
            TemperatureRow(label: "Nozzle\(s?.nozzleDiameter.map { " · \($0.formatted()) mm" } ?? "")",
                           actual: s?.nozzle, target: s?.nozzleTarget, limit: 300) { monitor.setTemperature(tool: $0) }
            TemperatureRow(label: "Bed", actual: s?.bed, target: s?.bedTarget, limit: 110) { monitor.setTemperature(bed: $0) }
            HStack {
                Text("Chamber").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(s?.chamber.map { "\(Int($0)) °C" } ?? "No sensor reported").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }
}

private struct TemperatureRow: View {
    var label: String
    var actual: Double?
    var target: Double?
    var limit: Double
    var set: (Double) -> Void
    @State private var editing = false
    @State private var draft = ""

    private var state: (String, Color) {
        guard let actual, let target, target > 0 else { return ("Off", .secondary) }
        if abs(actual - target) <= 3 { return ("At target", .ok) }
        return actual < target ? ("Heating", .orange) : ("Cooling", .blue)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).font(.caption).foregroundStyle(.secondary)
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text(actual.map { "\(Int($0.rounded())) °C" } ?? "—").font(.title2.weight(.bold)).monospacedDigit()
                        Text(target.map { $0 > 0 ? "→ \(Int($0)) °C" : "no target" } ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Chip(text: state.0, tint: state.1)
                Button("Set") {
                    draft = target.map { String(Int($0)) } ?? ""
                    editing = true
                }
                .controlSize(.small)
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
            ProgressView(value: min(max((actual ?? 0) / max(target ?? 0, 1), 0), 1))
                .tint(state.1)
                .opacity(target ?? 0 > 0 ? 1 : 0.3)
        }
    }
}

private struct FanPanel: View {
    @Environment(PrinterMonitor.self) private var monitor

    var body: some View {
        let s = monitor.status
        Panel(title: "Fans", icon: "fanblades", meta: "Drag to set") {
            FanRow(label: "Part cooling", node: "part", value: s?.partFan)
            FanRow(label: "Auxiliary", node: "aux", value: s?.auxFan)
            FanRow(label: "Chamber", node: "chamber", value: s?.chamberFan)
            FanRow(label: "Heatbreak", node: nil, value: s?.heatbreakFan)
        }
    }
}

private struct FanRow: View {
    @Environment(PrinterMonitor.self) private var monitor
    var label: String
    /// Which fan the command sets, or nil when it can't be set (the
    /// heatbreak fan is the printer's own).
    var node: String?
    var value: Double?
    @State private var draft: Double?

    var body: some View {
        HStack(spacing: 10) {
            Text(label).frame(width: 92, alignment: .leading)
            if let node {
                Slider(value: Binding(get: { draft ?? value ?? 0 }, set: { draft = $0 }), in: 0...100) { editing in
                    if !editing, let draft {
                        monitor.setFan(node, percent: Int(draft.rounded()))
                        self.draft = nil
                    }
                }
                .controlSize(.small)
            } else {
                ProgressView(value: (value ?? 0) / 100).tint(.secondary)
            }
            Text("\(Int((draft ?? value ?? 0).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
        }
        .font(.callout)
    }
}

// MARK: Health

private struct HealthPanel: View {
    @Environment(PrinterMonitor.self) private var monitor
    @Environment(\.openURL) private var openURL

    var body: some View {
        let s = monitor.status
        Panel(title: "Health", icon: "waveform.path.ecg") {
            ForEach(monitor.faults) { fault in
                VStack(alignment: .leading, spacing: 6) {
                    Label("HMS \(fault.code)", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout.monospaced().weight(.semibold))
                    HStack(spacing: 14) {
                        if let url = fault.wikiURL { Button("Look It Up on Bambu's Wiki") { openURL(url) }.buttonStyle(.link) }
                        Button("Dismiss") { monitor.dismissed.insert(fault.id) }.buttonStyle(.link)
                    }
                    .font(.caption.weight(.semibold))
                }
                .foregroundStyle(Color(red: 0.42, green: 0.23, blue: 0))
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.warn.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }
            if monitor.faults.isEmpty, s != nil {
                Label("No faults reported", systemImage: "checkmark.circle").foregroundStyle(.ok).font(.callout)
            }
            TimelineView(.periodic(from: .now, by: 5)) { context in
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    fact("wifi", "Wi-Fi", s?.wifi.map { "\(Int($0)) dBm · \(signalWords($0))" } ?? "—")
                    fact("circle.circle", "Nozzle", [s?.nozzleDiameter.map { "\($0.formatted()) mm" }, s?.nozzleType.map(nozzleWords)]
                        .compactMap { $0 }.joined(separator: " · ").nilIfEmpty ?? "—")
                    fact("network", "Link", monitor.connectionProblem
                         ?? (monitor.updatedAt.map { "Connected over LAN · \(ago($0, now: context.date))" } ?? "Connecting…"))
                }
            }
            .font(.callout)
        }
    }

    private func fact(_ icon: String, _ label: String, _ value: String) -> some View {
        GridRow {
            Image(systemName: icon).foregroundStyle(.tertiary)
            Text(label).foregroundStyle(.secondary)
            Text(value).lineLimit(2)
        }
    }

    private func ago(_ date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        return seconds < 5 ? "live" : seconds < 60 ? "\(seconds) s ago" : "\(seconds / 60) min ago"
    }

    private func signalWords(_ dbm: Double) -> String {
        dbm > -60 ? "good" : dbm > -70 ? "fair" : "weak"
    }

    private func nozzleWords(_ code: String) -> String {
        code.hasPrefix("HS") ? "hardened steel (\(code))" : code.hasPrefix("HH") ? "high flow (\(code))" : code
    }
}

// MARK: The AMS at a glance

private struct AMSPanel: View {
    @Environment(Library.self) private var library

    var body: some View {
        Panel(title: "AMS 2 Pro", icon: "shippingbox",
              meta: library.reading.map { r in [r.humidity.map { "Humidity \($0)%" }, r.temperature.map { "\(Int($0.rounded())) °C" }]
                  .compactMap { $0 }.joined(separator: " · ") } ?? "") {
            HStack(spacing: 6) {
                ForEach(SlotID.allCases) { slot in
                    let spool = library.file.spool(in: slot)
                    let feeding = library.reading?.feeding == slot
                    VStack(spacing: 5) {
                        SpoolGraphic(hex: spool?.colorHex ?? (library.reading?.trays[slot]?.present == true ? "BDBDC2" : nil), size: 38)
                        Text(slot.rawValue).font(.caption.weight(.bold))
                        Text(feeding ? "Feeding" : spool?.material ?? "—")
                            .font(.caption2)
                            .foregroundStyle(feeding ? Color.accentColor : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(feeding ? Color.accentColor.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(feeding ? Color.accentColor : .clear, lineWidth: 1.5))
                }
            }
        }
    }
}

// MARK: The machine

private struct MachinePanel: View {
    @Environment(PrinterMonitor.self) private var monitor
    @Environment(Library.self) private var library

    var body: some View {
        let busy = monitor.status?.hasJob ?? true
        Panel(title: "Machine", icon: "wrench.and.screwdriver") {
            HStack(spacing: 10) {
                Menu {
                    ForEach(SlotID.ams) { slot in
                        Button("\(slot.rawValue)\(library.file.spool(in: slot).map { ": \($0.title)" } ?? "")") {
                            monitor.loadFilament(from: slot, temperature: temperature(library.file.spool(in: slot)))
                        }
                    }
                } label: { Label("Load Filament", systemImage: "arrow.down.to.line").frame(maxWidth: .infinity) }
                Button {
                    let feeding = library.reading?.feeding.flatMap { library.file.spool(in: $0) }
                    monitor.unloadFilament(temperature: temperature(feeding))
                } label: { Label("Unload Filament", systemImage: "arrow.up.to.line").frame(maxWidth: .infinity) }
            }
            .controlSize(.large)
            .disabled(busy || !monitor.link.isConnected)
            Text("Not while it prints. Home, park, leveling and calibration are on the printer's own screen: homing presses the nozzle onto the plate, so it's best done looking at it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// The spool's own printing temperature, the middle of its range.
    private func temperature(_ spool: Spool?) -> Int {
        guard let spool else { return 220 }
        return (spool.nozzleMin + spool.nozzleMax) / 2
    }
}

// MARK: The log of jobs

private struct HistoryPanel: View {
    @Environment(PrinterMonitor.self) private var monitor
    @Environment(Timelapse.self) private var timelapse
    @State private var playing: Timelapse.Movie?

    var body: some View {
        Panel(title: "History", icon: "clock.arrow.circlepath", meta: "Jobs sent with make send") {
            if monitor.history.isEmpty {
                Text("None yet. Jobs sent with make send show here, with the slot and spool they printed from.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(monitor.history.prefix(20)) { job in
                        HStack(spacing: 12) {
                            Image(systemName: "cube").foregroundStyle(.tertiary).frame(width: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(job.name).font(.callout.weight(.semibold)).lineLimit(1)
                                Text([job.slot, job.spool, job.grams.map { "\(Int($0)) g" }].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text(job.duration?.spoken ?? "—").frame(width: 90, alignment: .leading)
                            Text(job.when.formatted(.relative(presentation: .named)))
                                .foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                            Chip(text: result(job), tint: tint(job))
                                .frame(width: 90, alignment: .leading)
                            TimelapseButton(movie: timelapse.movie(for: job), playing: $playing)
                                .frame(width: 28)
                        }
                        .font(.callout)
                        .padding(.vertical, 8)
                        Divider()
                    }
                }
            }
            if !timelapse.movies.isEmpty {
                Button("Show Timelapses in Finder", systemImage: "film.stack") {
                    NSWorkspace.shared.activateFileViewerSelecting([timelapse.root])
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            if let problem = timelapse.problem {
                Text(problem).font(.caption).foregroundStyle(Color.warn)
            }
        }
        .timelapsePlayer($playing)
    }

    private func result(_ job: HistoryJob) -> String {
        if let result = job.result { return result.capitalized }
        if let status = monitor.status, status.jobName == job.name, status.hasJob { return "Printing" }
        return "Sent"
    }

    private func tint(_ job: HistoryJob) -> Color {
        switch result(job) {
        case "Finished": .ok
        case "Failed": .warn
        case "Printing": .accentColor
        default: .secondary
        }
    }
}

/// Plays a job's timelapse; while it's being made, says so; while it records, shows that.
struct TimelapseButton: View {
    @Environment(Timelapse.self) private var timelapse
    var movie: Timelapse.Movie?
    @Binding var playing: Timelapse.Movie?

    var body: some View {
        if let movie {
            if timelapse.making.contains(movie.folder) {
                ProgressView().controlSize(.small).help("Making the timelapse…")
            } else if movie.hasMovie {
                Button("Watch Timelapse", systemImage: "play.rectangle.fill") { playing = movie }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help("Watch the timelapse: \(movie.frames) frames")
            } else if timelapse.recording?.folder == movie.folder {
                Image(systemName: "record.circle").foregroundStyle(.red)
                    .help("Recording its timelapse: \(timelapse.recording?.frames ?? 0) frames so far")
            }
        }
    }
}
