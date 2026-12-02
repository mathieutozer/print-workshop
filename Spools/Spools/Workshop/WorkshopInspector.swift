//
//  WorkshopInspector.swift
//  Workshop
//
//  The right column: the chosen part (its geometry, how it prints, what
//  opens it), the printer, the project's recipe (print.json and the
//  Makefile), and the history of what it sent.
//

import AppKit
import InspectorKit
import SwiftUI

struct WorkshopInspector: View {
    @Environment(Workshop.self) private var workshop

    var body: some View {
        @Bindable var workshop = workshop
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(InspectorTab.allCases) { tab in
                    Button { workshop.inspectorTab = tab } label: {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 13))
                            .frame(width: 30, height: 24)
                            .background(workshop.inspectorTab == tab ? Color.primary.opacity(0.08) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(workshop.inspectorTab == tab ? Color.primary : .secondary)
                    .help(tab.rawValue)
                    .accessibilityLabel("\(tab.rawValue) Inspector")
                }
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch workshop.inspectorTab {
                    case .part: PartPane()
                    case .parameters: ParametersPane()
                    case .printer: PrinterPane()
                    case .recipe: RecipePane()
                    case .history: HistoryPane()
                    }
                }
                .padding(.bottom, 16)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

// MARK: Pieces

/// A title and a line under it, at the top of a pane.
struct PaneHead: View {
    var title: String
    var subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title2.weight(.bold)).lineLimit(1)
            Text(subtitle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }
}

/// A group that folds, with a note on the right of its header.
struct Fold<Content: View>: View {
    var title: String
    var note = ""
    var noteColor: Color = .secondary
    @ViewBuilder var content: Content
    @State private var open = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).frame(width: 10)
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(note).font(.caption).foregroundStyle(noteColor).lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 7) { content }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
        }
    }
}

/// A label and its value, the label in a fixed column.
struct Row: View {
    var label: String
    var value: String
    var color: Color = .primary
    var mono = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
            Text(value).font(mono ? .system(size: 11, design: .monospaced) : .system(size: 11)).foregroundStyle(color)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

/// Buttons in a row that wraps.
struct ButtonRow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        FlowLayout(spacing: 6) { content }
    }
}

/// Lays its children out in rows, wrapping when a row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 280
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += line + spacing; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(width, widest), height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

extension Date {
    /// Today 07:52, Yesterday 21:10, 3 Nov.
    var spoken: String {
        if Calendar.current.isDateInToday(self) { return "Today " + formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(self) { return "Yesterday " + formatted(date: .omitted, time: .shortened) }
        return formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }
}

// MARK: Part

private struct PartPane: View {
    @Environment(Workshop.self) private var workshop
    @Environment(Library.self) private var library
    @Environment(PrinterMonitor.self) private var monitor

    var body: some View {
        if let project = workshop.project {
            let part = workshop.part
            let plate = workshop.plate
            PaneHead(title: part?.name ?? workshop.plateName ?? project.name,
                     subtitle: part != nil ? "\(project.name) · \(part!.stl.lastPathComponent)" : project.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
            if let part {
                Fold(title: "Geometry", note: fits ? "Fits the plate" : "Bigger than the plate", noteColor: fits ? .secondary : .warn) {
                    if let size = workshop.viewport.size, workshop.stage == .alone {
                        Row(label: "Size", value: String(format: "%.1f × %.1f × %.1f mm", size.x, size.z, size.y))
                    }
                    Row(label: "Triangles", value: workshop.viewport.triangles.formatted())
                    Row(label: "Built", value: part.modified.spoken)
                }
            }
            Fold(title: "Print", note: plate.map(summary) ?? "Not sliced") {
                if let name = workshop.spoolSubject, workshop.canPickSpool(for: name, in: project) {
                    SpoolPicker(part: name, project: project)
                }
                if let plate {
                    let best = SlotFit.best(for: plate, in: library.file)
                    Row(label: "Plate", value: plate.name + (plate.objects.count > 1 ? " · \(plate.objects.count) parts" : ""))
                    if let filament = plate.filaments.first {
                        Row(label: "Asks for", value: filament.type + (filament.colorHex.isEmpty ? " · any colour" : " · #\(filament.colorHex)"))
                    }
                    if let best, let spool = library.file.spool(in: best) {
                        Row(label: "Slot", value: "\(best.rawValue) · \(spool.title)")
                        let left = spool.remaining * Double(spool.weightGrams)
                        let times = plate.grams.map { $0 > 0 ? Int(left / $0) : 0 } ?? 0
                        Row(label: "On the spool", value: "About \(Int(left)) g" + (times > 0 ? ", enough for \(times) of these" : ""))
                    } else {
                        Row(label: "Slot", value: "No slot has it", color: .warn)
                    }
                    Row(label: "Sliced", value: plate.modified.spoken + (part.map { $0.modified > plate.modified ? " · older than the part" : "" } ?? ""),
                        color: part.map { $0.modified > plate.modified ? Color.warn : .primary } ?? .primary)
                    if let last = monitor.history.first(where: { $0.name == plate.name }) {
                        Row(label: "Last sent", value: "\(last.when.spoken) · \(last.result ?? "sent")",
                            color: last.result == "finished" ? .ok : last.result == "failed" ? .warn : .primary)
                    }
                } else {
                    Text("Slice it to see how long it takes and what it uses.").font(.caption).foregroundStyle(.secondary)
                    if let target = workshop.sliceTarget {
                        InspectorButton("Slice (make \(target))", icon: "play.fill") { workshop.make(target) }
                            .disabled(workshop.runner.isRunning)
                    }
                }
            }
            Fold(title: "Open") {
                ButtonRow {
                    if FileManager.default.fileExists(atPath: project.url.appending(path: "scene.blend").path) {
                        InspectorButton("Blender", icon: "cube") { Opener.blender(project.url.appending(path: "scene.blend")) }
                    } else if let blend = project.out.appending(path: "parts.blend") as URL?, FileManager.default.fileExists(atPath: blend.path) {
                        InspectorButton("Blender", icon: "cube") { Opener.blender(blend) }
                    }
                    if let plate { InspectorButton("Bambu Studio", icon: "printer") { Opener.bambuStudio(plate.url) } }
                    ForEach(project.files.filter { $0.pathExtension == "py" && $0.lastPathComponent != "slice.py" }, id: \.self) { file in
                        InspectorButton(file.lastPathComponent, icon: "curlybraces") { NSWorkspace.shared.open(file) }
                    }
                    InspectorButton("Finder", icon: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([part?.stl ?? project.url])
                    }
                }
            }
        }
    }

    private var fits: Bool {
        guard let size = workshop.viewport.size else { return true }
        return size.x <= 256 && size.z <= 256 && size.y <= 256
    }

    private func summary(_ plate: Plate) -> String {
        [plate.seconds.map { TimeInterval($0).spoken }, plate.grams.map { "\(Int($0.rounded())) g" }].compactMap { $0 }.joined(separator: " · ")
    }
}

/// The spool a part prints from. Picking one writes it into print.json's
/// "parts" and slices the part again; the print goes from its slot.
private struct SpoolPicker: View {
    @Environment(Workshop.self) private var workshop
    @Environment(Library.self) private var library
    var part: String
    var project: Project

    var body: some View {
        let recipe = project.recipe
        HStack(spacing: 8) {
            Text("Spool").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
            Picker("Spool", selection: Binding(
                get: { recipe?.parts[part]?.spool },
                set: { id in workshop.use(id.flatMap(library.spool), for: part, in: project) }
            )) {
                Label { Text("As the recipe") } icon: { Self.swatch(recipe?.colour) }.tag(UUID?.none)
                if let own = recipe?.parts[part]?.spool, library.spool(own) == nil {
                    Text("A spool no longer in Spools").tag(Optional(own))
                }
                Section("In the printer") {
                    ForEach(library.loaded, id: \.1.id) { slot, spool in
                        Label { Text("\(slot.rawValue) · \(spool.title)") } icon: { Self.swatch(spool.colorHex) }.tag(Optional(spool.id))
                    }
                }
                Section("On the shelf") {
                    ForEach(library.shelf) { spool in
                        Label { Text(spool.title) } icon: { Self.swatch(spool.colorHex) }.tag(Optional(spool.id))
                    }
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .help("Prints \(part) from this spool: print.json is changed and \(part) is sliced again")
        }
        if let own = recipe?.parts[part]?.spool, let spool = library.spool(own), library.file.slot(of: own) == nil {
            Text("\(spool.title) isn't in the printer: load it into a slot to print from it.")
                .font(.caption).foregroundStyle(Color.warn).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A round swatch of the colour, as an image so menus keep its colour.
    static func swatch(_ hex: String?) -> Image {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            if let hex {
                NSColor(Color(hex: hex)).setFill()
                circle.fill()
            }
            NSColor.secondaryLabelColor.setStroke()
            circle.lineWidth = 0.5
            circle.stroke()
            return true
        }
        return Image(nsImage: image)
    }
}

// MARK: Recipe

private struct RecipePane: View {
    @Environment(Workshop.self) private var workshop
    @Environment(Library.self) private var library

    var body: some View {
        if let project = workshop.project {
            PaneHead(title: project.name, subtitle: project.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") + " · how its parts print")
            if let recipe = project.recipe {
                Fold(title: "Filament", note: "print.json") {
                    if let process = recipe.process { Row(label: "Process", value: process) }
                    if let filament = recipe.filament { Row(label: "Filament", value: filament) }
                    if let colour = recipe.colour {
                        HStack(spacing: 8) {
                            Text("Colour").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
                            RoundedRectangle(cornerRadius: 3).fill(Color(hex: colour)).frame(width: 12, height: 12)
                            Text(colour.uppercased()).font(.system(size: 11, design: .monospaced))
                        }
                    }
                    ForEach(recipe.parts.keys.sorted(), id: \.self) { name in
                        let own = recipe.parts[name]!
                        HStack(spacing: 8) {
                            Text(name).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
                            if let colour = own.colour {
                                RoundedRectangle(cornerRadius: 3).fill(Color(hex: colour)).frame(width: 12, height: 12)
                            }
                            Text(own.spool.flatMap(library.spool)?.title ?? own.colour?.uppercased() ?? "Its own")
                                .font(.system(size: 11))
                            Spacer(minLength: 0)
                        }
                        .help("\(name) prints from its own spool: pick it in the Part tab")
                    }
                }
                Fold(title: "Settings", note: recipe.settings.isEmpty ? "Bambu's own" : "\(recipe.settings.count) changed from the profile") {
                    ForEach(recipe.settings, id: \.key) { setting in
                        let words = Recipe.describe(setting.key, setting.value)
                        Row(label: words.label, value: words.value)
                    }
                    ForEach(recipe.objects.keys.sorted(), id: \.self) { name in
                        Row(label: name, value: recipe.objects[name]!.map { Recipe.describe($0.key, $0.value) }
                            .map { "\($0.label) \($0.value)" }.joined(separator: " · "), color: .secondary)
                    }
                    ButtonRow {
                        InspectorButton("Edit print.json", icon: "curlybraces") { NSWorkspace.shared.open(project.url.appending(path: "print.json")) }
                    }
                }
            } else {
                Fold(title: "Recipe", note: "no print.json") {
                    Text(project.files.contains { $0.lastPathComponent == "slice.py" }
                         ? "This project's print settings are in slice.py." : "This project has no print.json for slice.py.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let slice = project.files.first(where: { $0.lastPathComponent == "slice.py" }) {
                        InspectorButton("Open slice.py", icon: "curlybraces") { NSWorkspace.shared.open(slice) }
                    }
                }
            }
            Fold(title: "Build", note: "Makefile") {
                ForEach(project.targets) { target in
                    TargetRow(target: target, project: project)
                }
                let lastRun = workshop.runner.projectURL == project.url ? workshop.runner : nil
                if let lastRun, let ended = lastRun.ended {
                    Divider().padding(.vertical, 2)
                    Row(label: "Last build", value: "\(ended.spoken) · make \(lastRun.title)",
                        color: lastRun.state == .succeeded ? .primary : .warn)
                    ForEach(Array(lastRun.warnings.prefix(4).enumerated()), id: \.offset) { _, warning in
                        Row(label: "Warning", value: warning.trimmingCharacters(in: .whitespaces), color: .warn)
                    }
                }
            }
            Fold(title: "Files", note: "\(project.files.count)") {
                ButtonRow {
                    ForEach(project.files, id: \.self) { file in
                        InspectorButton(file.lastPathComponent, icon: file.pathExtension == "py" || file.pathExtension == "json" ? "curlybraces" : "doc.text") {
                            NSWorkspace.shared.open(file)
                        }
                    }
                    InspectorButton("out/", icon: "folder") { NSWorkspace.shared.open(project.out) }
                    InspectorButton("Finder", icon: "arrow.up.forward.square") { NSWorkspace.shared.activateFileViewerSelecting([project.url]) }
                }
            }
        }
    }
}

private struct TargetRow: View {
    @Environment(Workshop.self) private var workshop
    var target: MakeTarget
    var project: Project
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(target.name).font(.system(size: 11, weight: .medium, design: .monospaced)).frame(width: 82, alignment: .leading)
            Text(target.about.isEmpty ? " " : target.about).font(.system(size: 11)).foregroundStyle(.secondary)
                .lineLimit(hovering ? 6 : 1).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if target.needsTerminal {
                Image(systemName: "terminal").font(.system(size: 10)).foregroundStyle(.tertiary)
                    .help("This one asks in Terminal before it prints: use Print in the toolbar instead")
            } else {
                Button { workshop.make(target.name) } label: {
                    Image(systemName: "play.fill").font(.system(size: 9))
                }
                .buttonStyle(.borderless)
                .disabled(workshop.runner.isRunning)
                .help("make \(target.name)" + (project.partVariable.map { " \($0)=\(workshop.subject ?? "…")" } ?? ""))
            }
        }
        .onHover { hovering = $0 }
    }
}

// MARK: History

private struct HistoryPane: View {
    @Environment(Workshop.self) private var workshop
    @Environment(PrinterMonitor.self) private var monitor
    @Environment(Timelapse.self) private var timelapse
    @State private var chosen: HistoryJob.ID?
    @State private var playing: Timelapse.Movie?

    var body: some View {
        content.timelapsePlayer($playing)
    }

    @ViewBuilder private var content: some View {
        if let project = workshop.project {
            let names = Set(project.parts.map(\.name) + project.plates.map(\.name))
            let jobs = monitor.history.filter { names.contains($0.name) || ($0.file?.hasPrefix(project.url.path) ?? false) }
            let grams = jobs.compactMap(\.grams).reduce(0, +)
            PaneHead(title: "History", subtitle: "\(project.name) · \(jobs.count) \(jobs.count == 1 ? "job" : "jobs") · \(Int(grams.rounded())) g of filament")
            if jobs.isEmpty {
                Text("Nothing from this project has been sent to the printer yet.")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14)
            }
            let current = workshop.subject
            let mine = jobs.filter { $0.name == current }
            let others = jobs.filter { $0.name != current }
            if !mine.isEmpty {
                Fold(title: current ?? "", note: mine.count == 1 ? "1 job" : "\(mine.count) jobs") { list(mine, names: false) }
            }
            if !others.isEmpty {
                Fold(title: mine.isEmpty ? "Jobs" : "Other parts", note: others.count == 1 ? "1 job" : "\(others.count) jobs") { list(others, names: true) }
            }
            if let job = jobs.first(where: { $0.id == chosen }) ?? mine.first {
                Fold(title: "This job", note: "\(job.name) · \(job.when.spoken.lowercased())") {
                    if let file = job.file { Row(label: "File", value: URL(filePath: file).lastPathComponent, mono: true) }
                    if let slot = job.slot { Row(label: "Spool", value: "\(slot) · \(job.spool ?? "")") }
                    if let grams = job.grams { Row(label: "Used", value: "\(Int(grams.rounded())) g") }
                    let ran = job.ended.map { "\(job.when.formatted(date: .omitted, time: .shortened)) → \(Date(timeIntervalSince1970: $0).formatted(date: .omitted, time: .shortened))" }
                    let now = job.result == nil && monitor.status.map { $0.hasJob && $0.jobName == job.name } == true
                        && job.id == jobs.first(where: { $0.name == job.name })?.id
                    Row(label: "Ran", value: now ? "Printing now, since \(job.when.formatted(date: .omitted, time: .shortened))"
                        : [ran, job.result].compactMap { $0 }.joined(separator: " · ").ifEmpty("Sent; the app didn't see it end"),
                        color: job.result == "finished" ? .ok : job.result == "failed" ? .warn : now ? .accentColor : .primary)
                    if let file = job.file, let plate = project.plates.first(where: { $0.url.path == file }) {
                        Row(label: "Sliced since", value: plate.modified.timeIntervalSince1970 > job.started ? "Yes, sliced again after" : "No, the same file",
                            color: plate.modified.timeIntervalSince1970 > job.started ? .warn : .ok)
                    }
                    if let movie = timelapse.movie(for: job) {
                        Row(label: "Timelapse", value: timelapse.making.contains(movie.folder) ? "Making it…"
                            : movie.hasMovie ? "\(movie.frames) frames" : timelapse.recording?.folder == movie.folder ? "Recording" : "Not made")
                    }
                    ButtonRow {
                        if let movie = timelapse.movie(for: job), movie.hasMovie, !timelapse.making.contains(movie.folder) {
                            InspectorButton("Watch Timelapse", icon: "play.rectangle") { playing = movie }
                        }
                        if let file = job.file, let plate = project.plates.first(where: { $0.url.path == file }) {
                            InspectorButton("Print Again", icon: "arrow.clockwise") {
                                workshop.select(plate: plate, in: project)
                                workshop.choosingDestination = true
                            }
                        }
                        if let file = job.file, FileManager.default.fileExists(atPath: file) {
                            InspectorButton("Show in Finder", icon: "folder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: file)]) }
                            InspectorButton("Open in Studio", icon: "printer") { Opener.bambuStudio(URL(filePath: file)) }
                        }
                    }
                }
            }
        }
    }

    private func list(_ jobs: [HistoryJob], names: Bool) -> some View {
        VStack(spacing: 2) {
            ForEach(jobs) { job in
                Button { chosen = job.id } label: {
                    JobRow(job: job, showName: names)
                        .padding(.horizontal, 8)
                        .background(chosen == job.id ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, -8)
    }
}

extension String {
    func ifEmpty(_ other: String) -> String { isEmpty ? other : self }
}
