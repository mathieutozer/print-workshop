//
//  NavigatorView.swift
//  Workshop
//
//  The left column, as Xcode's navigator: projects and their parts, the
//  spool library, or the printer's jobs, switched by the mode bar on top.
//

import AppKit
import InspectorKit
import SwiftUI

struct NavigatorView: View {
    @Environment(Workshop.self) private var workshop

    var body: some View {
        @Bindable var workshop = workshop
        VStack(spacing: 0) {
            InspectorSegmentControl(selection: $workshop.navigator, options: NavigatorMode.allCases) { mode in
                Label(mode.rawValue, systemImage: mode.symbol)
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 11, weight: .medium))
            }
            .frame(height: 26)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            switch workshop.navigator {
            case .projects: ProjectList()
            case .spools: LibraryView()
            case .printer: JobLog()
            }
            Divider()
            TimelineView(.periodic(from: .now, by: 3)) { _ in
                let status = workshop.mcpStatus?() ?? "Off"
                HStack(spacing: 6) {
                    Circle().fill(status.hasPrefix("Listening") ? Color.ok : .secondary).frame(width: 6, height: 6)
                    Text(status.hasPrefix("Listening") ? "MCP for agents · \(MCPServer.endpoint)" : "MCP: \(status)")
                        .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("Agents connect with: claude mcp add --transport http workshop \(MCPServer.endpoint)")
            }
        }
        .onChange(of: workshop.navigator) { _, mode in
            switch mode {
            case .spools: workshop.center = .spools
            case .printer: workshop.center = .printer
            case .projects: if workshop.center != .project { workshop.center = .project }
            }
        }
    }
}

// MARK: Projects

private struct ProjectList: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(Workshop.self) private var workshop
    @Environment(Library.self) private var library
    @Environment(PrinterMonitor.self) private var monitor
    /// Which disclosures are open: kept in Workshop, so they last between launches.
    private var open: Set<String> {
        get { workshop.openInNavigator }
        nonmutating set { workshop.openInNavigator = newValue }
    }

    var body: some View {
        List {
            Section {
                ForEach(workshop.projects) { project in
                    projectRows(project)
                }
            } header: {
                HStack {
                    Text("Projects")
                    Spacer()
                    Menu {
                        Button("New Project…") { workshop.showingNewProject = true }
                        Button("Add Existing Folder…", action: addProject)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Make a new project, or add a folder with a Makefile and its parts in out/")
                }
            }
            Section("Printer") {
                row(icon: "printer", title: "Bambu Lab P2S", trailing: monitor.status?.stateWords ?? "Not connected",
                    trailingColor: monitor.status?.hasJob == true ? .accentColor : monitor.link.isConnected ? .ok : .secondary,
                    selected: workshop.center == .printer, depth: 0) { workshop.center = .printer }
                    .contextMenu { Button("Open in Window") { openWindow(id: PrinterWindow.id) } }
                row(icon: "circle.circle", title: "Spools", trailing: "\(library.file.spools.count)",
                    selected: workshop.center == .spools, depth: 0) { workshop.center = .spools }
            }
        }
        .listStyle(.sidebar)
        // A newly chosen project opens to its parts; on launch, what was open stays as it was
        // (the very first time, with nothing saved, the chosen one opens).
        .onChange(of: workshop.projectURL) { _, url in
            if let url { open.insert(url.path); open.insert(url.path + "/parts") }
        }
        .onAppear {
            if open.isEmpty, let url = workshop.projectURL { open = [url.path, url.path + "/parts"] }
        }
    }

    @ViewBuilder
    private func projectRows(_ project: Project) -> some View {
        let key = project.url.path
        let selected = workshop.center == .project && workshop.projectURL == project.url
        disclosure(key, icon: "folder", title: project.name, trailing: "\(project.parts.count) parts",
                   bold: true, selected: selected && workshop.subject == nil, depth: 0) {
            workshop.select(project: project.url)
        }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([project.url]) }
            Button("Reload") { workshop.reload(project.url) }
            Divider()
            Button("Remove from Workshop") { workshop.remove(project) }
        }
        if open.contains(key) {
            if !project.parts.isEmpty {
                disclosure(key + "/parts", icon: "square.stack.3d.up", title: "Parts", trailing: "", depth: 1) {}
                if open.contains(key + "/parts") {
                    ForEach(project.parts) { part in
                        partRow(part, in: project)
                    }
                }
            }
            if !project.plates.isEmpty {
                disclosure(key + "/plates", icon: "shippingbox", title: "Sliced plates", trailing: "\(project.plates.count)", depth: 1) {}
                if open.contains(key + "/plates") {
                    ForEach(project.plates) { plate in
                        row(icon: "square.grid.3x3", title: plate.name,
                            trailing: plate.seconds.map { TimeInterval($0).spoken } ?? "",
                            selected: selected && workshop.plateName == plate.name && workshop.stage == .plate, depth: 2) {
                            workshop.select(plate: plate, in: project)
                        }
                    }
                }
            }
            if !project.pictures.isEmpty {
                disclosure(key + "/pictures", icon: "photo.on.rectangle", title: "Pictures", trailing: "\(project.pictures.count)", depth: 1) {}
                if open.contains(key + "/pictures") {
                    ForEach(project.pictures, id: \.self) { url in
                        row(icon: "photo", title: url.deletingPathExtension().lastPathComponent, trailing: "",
                            selected: selected && workshop.stage == .studio && workshop.pictureURL == url, depth: 2) {
                            workshop.select(picture: url, in: project)
                        }
                    }
                }
            }
            if !project.files.isEmpty {
                disclosure(key + "/files", icon: "doc.text", title: "Files", trailing: "\(project.files.count)", depth: 1) {}
                if open.contains(key + "/files") {
                    ForEach(project.files, id: \.self) { url in
                        row(icon: url.pathExtension == "py" ? "curlybraces" : "doc.text", title: url.lastPathComponent,
                            trailing: "", depth: 2) { NSWorkspace.shared.open(url) }
                    }
                }
            }
        }
    }

    private func partRow(_ part: Part, in project: Project) -> some View {
        let plate = project.plate(for: part)
        let colour = plate?.filaments.first?.colorHex ?? project.recipe?.colour.flatMap(Hex.normalized) ?? "9A9AA0"
        let warnings = workshop.runner.projectURL == project.url
            ? workshop.runner.warnings.filter { $0.contains(part.name) }.count : 0
        let slot = plate.flatMap { SlotFit.best(for: $0, in: library.file) }
        let selected = workshop.center == .project && workshop.projectURL == project.url && workshop.partName == part.name
            && workshop.stage != .plate
        return Button {
            workshop.select(part: part, in: project)
        } label: {
            HStack(spacing: 6) {
                Spacer().frame(width: 22)
                RoundedRectangle(cornerRadius: 3).fill(Color(hex: colour)).frame(width: 12, height: 12)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.15), lineWidth: 0.5))
                Image(systemName: "cube").foregroundStyle(selected ? Color.white : Color.accentColor).frame(width: 14)
                Text(part.name).lineLimit(1)
                Spacer(minLength: 4)
                if warnings > 0 {
                    Text(warnings == 1 ? "1 warning" : "\(warnings) warnings").font(.caption2).foregroundStyle(selected ? .white : .warn)
                } else if let slot {
                    Text(slot.rawValue).font(.caption2.weight(.semibold)).foregroundStyle(selected ? .white : .secondary)
                } else if plate == nil {
                    Text("not sliced").font(.caption2).foregroundStyle(selected ? .white.opacity(0.8) : Color.secondary.opacity(0.7))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(selected ? RoundedRectangle(cornerRadius: 6).fill(Color.accentColor).padding(.horizontal, 6) : nil)
        .foregroundStyle(selected ? .white : .primary)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([part.stl]) }
            if let plate { Button("Open Plate in Bambu Studio") { Opener.bambuStudio(plate.url) } }
        }
    }

    private func disclosure(_ key: String, icon: String, title: String, trailing: String, bold: Bool = false,
                            selected: Bool = false, depth: Int, action: @escaping () -> Void) -> some View {
        let isOpen = open.contains(key)
        return HStack(spacing: 6) {
            Spacer().frame(width: CGFloat(depth) * 12)
            Button {
                if isOpen { open.remove(key) } else { open.insert(key) }
            } label: {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(selected ? Color.white : Color.secondary)
                    .frame(width: 12, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                if !isOpen { open.insert(key) }
                action()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: icon).foregroundStyle(selected ? Color.white : Color.accentColor).frame(width: 16)
                    Text(title).fontWeight(bold ? .semibold : .regular).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(trailing).font(.caption2).foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(selected ? .white : .primary)
        .listRowBackground(selected ? RoundedRectangle(cornerRadius: 6).fill(Color.accentColor).padding(.horizontal, 6) : nil)
    }

    private func row(icon: String, title: String, trailing: String, trailingColor: Color = .secondary,
                     selected: Bool = false, depth: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Spacer().frame(width: CGFloat(depth) * 12 + (depth > 0 ? 18 : 0))
                Image(systemName: icon).foregroundStyle(selected ? Color.white : Color.accentColor).frame(width: 16)
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                Text(trailing).font(.caption2).foregroundStyle(selected ? Color.white.opacity(0.85) : trailingColor)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? .white : .primary)
        .listRowBackground(selected ? RoundedRectangle(cornerRadius: 6).fill(Color.accentColor).padding(.horizontal, 6) : nil)
    }

    private func addProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose a project folder: one with a Makefile, its parts going into out/"
        if panel.runModal() == .OK, let url = panel.url { workshop.add(folder: url) }
    }
}

// MARK: The printer's jobs

/// Every job sent, newest first: what the printer mode of the navigator lists.
private struct JobLog: View {
    @Environment(PrinterMonitor.self) private var monitor

    var body: some View {
        List {
            Section("Sent to the printer") {
                if monitor.history.isEmpty {
                    Text("Nothing sent yet").foregroundStyle(.secondary)
                }
                ForEach(monitor.history) { job in
                    JobRow(job: job)
                }
            }
        }
        .listStyle(.sidebar)
        .onAppear { monitor.readLog() }
    }
}

/// One job in a list: how it ended, when, and what it used.
struct JobRow: View {
    @Environment(PrinterMonitor.self) private var monitor
    @Environment(Timelapse.self) private var timelapse
    var job: HistoryJob
    var showName = true
    var selected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                if showName {
                    Text(job.name).fontWeight(.semibold)
                    Text(result).foregroundStyle(color)
                } else {
                    Text(result.capitalized).fontWeight(.semibold)
                }
                Spacer(minLength: 4)
                if let movie = timelapse.movie(for: job), movie.hasMovie {
                    Image(systemName: "film").font(.caption).foregroundStyle(.secondary).help("Has a timelapse")
                }
                Text(when).font(.caption).foregroundStyle(.tertiary)
            }
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2).padding(.leading, 13)
        }
        .padding(.vertical, 3)
    }

    private var printingNow: Bool {
        job.result == nil && monitor.status.map { $0.hasJob && $0.jobName == job.name } == true
            && job.id == monitor.history.first(where: { $0.name == job.name })?.id
    }

    private var result: String { job.result ?? (printingNow ? "printing" : "sent") }

    private var color: Color {
        switch job.result {
        case "finished": .ok
        case "failed": .warn
        default: printingNow ? .accentColor : .secondary
        }
    }

    private var when: String {
        let date = job.when
        if Calendar.current.isDateInToday(date) { return "Today " + date.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday " + date.formatted(date: .omitted, time: .shortened) }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }

    private var detail: String {
        var bits: [String] = []
        if let duration = job.duration { bits.append(duration.spoken) }
        if let grams = job.grams { bits.append("\(Int(grams.rounded())) g") }
        if let slot = job.slot { bits.append("from \(slot)\(job.spool.map { " " + $0 } ?? "")") }
        return bits.joined(separator: " · ")
    }
}

/// Opening things in the apps that open them.
enum Opener {
    static func bambuStudio(_ url: URL) {
        let app = URL(filePath: "/Applications/BambuStudio.app")
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    static func blender(_ url: URL) {
        let app = URL(filePath: "/Applications/Blender.app")
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}
