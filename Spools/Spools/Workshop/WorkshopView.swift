//
//  WorkshopView.swift
//  Workshop
//
//  The window, laid out as Xcode is: the navigator on the left, the stage
//  in the middle with the build log and the print under it, the inspector
//  on the right; in the toolbar, Run and Stop, the scheme (project, part,
//  and where it prints), and what's happening.
//

import InspectorKit
import SwiftUI

struct WorkshopView: View {
    @Environment(Workshop.self) private var workshop
    @Environment(PrinterMonitor.self) private var monitor
    @Environment(Camera.self) private var camera
    @Environment(Library.self) private var library
    @Environment(\.openWindow) private var openWindow
    /// Run slices first when it needs to, then opens the destination.
    @State private var printAfterSlice = false

    var body: some View {
        @Bindable var workshop = workshop
        NavigationSplitView {
            NavigatorView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 380)
        } detail: {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    switch workshop.center {
                    case .project: StageView()
                    case .printer: PrinterView()
                    case .spools: SlotsView()
                    }
                    if workshop.showLog {
                        Divider()
                        BuildLog().frame(height: 190)
                    }
                    if printing, workshop.center != .printer, !workshop.printerWindowOpen {
                        Divider()
                        PrintDock()
                    }
                }
                .frame(minWidth: 460, maxWidth: .infinity)
                if workshop.showInspector {
                    Divider()
                    Group {
                        if workshop.center == .spools { InspectorView() } else { WorkshopInspector() }
                    }
                    .frame(width: 320)
                    .transition(.move(edge: .trailing))
                }
            }
        }
        .navigationTitle("")
        .toolbar { toolbar }
        .onChange(of: cameraWanted, initial: true) { _, wanted in wanted ? camera.start() : camera.stop() }
        .onChange(of: workshop.runner.state) { _, state in
            guard printAfterSlice, state != .running else { return }
            printAfterSlice = false
            if state == .succeeded {
                Task {
                    try? await Task.sleep(for: .milliseconds(400))      // the project rereads its plates first
                    workshop.choosingDestination = true
                }
            }
        }
        .onChange(of: printing, initial: true) { _, printing in Workshop.printing = printing }
        .onAppear { workshop.openPrinterWindow = { openWindow(id: PrinterWindow.id) } }
        .sheet(isPresented: $workshop.showingNewProject) { NewProjectSheet() }
        .alert("Workshop", isPresented: Binding(get: { library.problem != nil || workshop.problem != nil },
                                                set: { if !$0 { library.problem = nil; workshop.problem = nil } })) {
            Button("OK") { library.problem = nil; workshop.problem = nil }
        } message: {
            Text(library.problem ?? workshop.problem ?? "")
        }
    }

    private var printing: Bool { monitor.status?.hasJob ?? false }
    private var cameraWanted: Bool { workshop.center == .printer || printing || workshop.printerWindowOpen }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Print", systemImage: "play.fill", action: run)
                .help(runHelp)
                .disabled(workshop.project == nil || workshop.runner.isRunning || workshop.sender.isBusy)
                .keyboardShortcut("r")
            Button("Stop", systemImage: "stop.fill") { workshop.runner.stop() }
                .help("Stop make")
                .disabled(!workshop.runner.isRunning)
                .keyboardShortcut(".")
        }
        ToolbarItem(placement: .principal) {
            SchemeBar()
        }
        ToolbarItem(placement: .principal) {
            ActivityView()
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Build Log", systemImage: "text.alignleft") { withAnimation { workshop.showLog.toggle() } }
                .help("Show or hide the build log")
            Button("Inspector", systemImage: "sidebar.right") { withAnimation { workshop.showInspector.toggle() } }
                .help("Show or hide the inspector")
        }
    }

    private var runHelp: String {
        guard let project = workshop.project else { return "Choose a project" }
        if workshop.plate != nil && !needsSlicing { return "Choose a slot and print \(workshop.plate!.name) (⌘R)" }
        return "Slice \(workshop.subject ?? project.name), then choose where it prints (⌘R)"
    }

    /// The plate is missing, or older than the part it prints.
    private var needsSlicing: Bool {
        guard let plate = workshop.plate else { return true }
        if let part = workshop.part, part.modified > plate.modified { return true }
        return false
    }

    private func run() {
        if !needsSlicing || workshop.plateName != nil && workshop.plate != nil {
            workshop.choosingDestination = true
        } else if let target = workshop.sliceTarget {
            printAfterSlice = true
            workshop.make(target)
        }
    }
}

/// Project › part › destination, as Xcode's scheme and run destination.
private struct SchemeBar: View {
    @Environment(Workshop.self) private var workshop
    @Environment(Library.self) private var library

    var body: some View {
        @Bindable var workshop = workshop
        HStack(spacing: 6) {
            Image(systemName: "square.grid.3x3.fill").font(.system(size: 10)).foregroundStyle(Color.accentColor)
            Menu {
                ForEach(workshop.projects) { project in
                    Button(project.name) { workshop.select(project: project.url) }
                }
            } label: {
                Text(workshop.project?.name ?? "No project").fontWeight(.semibold)
            }
            .menuStyle(.button).buttonStyle(.plain).fixedSize()
            if let project = workshop.project {
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.tertiary)
                Menu {
                    ForEach(project.parts) { part in
                        Button(part.name) { workshop.select(part: part, in: project) }
                    }
                    if !project.plates.isEmpty {
                        Divider()
                        ForEach(project.plates) { plate in
                            Button("Plate: \(plate.name)") { workshop.select(plate: plate, in: project) }
                        }
                    }
                } label: {
                    Label(workshop.subject ?? "Choose", systemImage: workshop.partName != nil ? "cube" : "square.grid.3x3")
                        .labelStyle(.titleAndIcon)
                }
                .menuStyle(.button).buttonStyle(.plain).fixedSize()
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.tertiary)
                Button { workshop.choosingDestination.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "printer")
                        Text(destinationWords)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                    }
                    .foregroundStyle(workshop.choosingDestination ? Color.accentColor : .primary)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(workshop.choosingDestination ? Color.accentColor.opacity(0.12) : .clear, in: Capsule())
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $workshop.choosingDestination, arrowEdge: .bottom) { DestinationPopover() }
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .frame(height: 28)
    }

    private var destinationWords: String {
        guard let plate = workshop.plate, let slot = SlotFit.best(for: plate, in: library.file),
              let spool = library.file.spool(in: slot) else { return "P2S" }
        return "P2S · \(slot.rawValue) \(spool.colorName) \(spool.material)"
    }
}

/// What's happening: make running, the printer printing, or ready.
private struct ActivityView: View {
    @Environment(Workshop.self) private var workshop
    @Environment(PrinterMonitor.self) private var monitor

    var body: some View {
        let runner = workshop.runner
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 8) {
                indicator
                Text(words(now: context.date)).lineLimit(1).truncationMode(.tail).monospacedDigit()
            }
            .font(.system(size: 12))
            .padding(.horizontal, 12)
            .frame(width: 330, height: 28, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation { workshop.showLog.toggle() } }
            .help(runner.title.isEmpty ? "Click to show the build log" : "make \(runner.title): click to show the log")
        }
    }

    @ViewBuilder
    private var indicator: some View {
        let runner = workshop.runner
        if runner.isRunning {
            ProgressView().controlSize(.small)
        } else if let s = monitor.status, s.hasJob {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: 2.5)
                Circle().trim(from: 0, to: max(0.02, s.percent)).stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 14, height: 14)
        } else if case .failed = runner.state {
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        } else if runner.state == .succeeded {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.ok)
        } else {
            Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1.5).frame(width: 14, height: 14)
        }
    }

    private func words(now: Date) -> String {
        let runner = workshop.runner
        if runner.isRunning {
            let seconds = Int(now.timeIntervalSince(runner.started ?? now))
            return "make \(runner.title) · \(seconds) s"
        }
        if let s = monitor.status, s.hasJob {
            var bits = ["\(s.stateWords) \(s.jobName)"]
            if let layer = s.layer, let total = s.totalLayers, total > 0 { bits.append("layer \(layer) of \(total)") }
            if let minutes = s.minutesLeft { bits.append("\(TimeInterval(minutes * 60).spoken) left") }
            return bits.joined(separator: " · ")
        }
        switch runner.state {
        case .failed(let code): return "make \(runner.title) failed (\(code)) · \(runner.ended?.spoken ?? "")"
        case .stopped: return "Stopped make \(runner.title)"
        case .succeeded:
            let warnings = runner.warnings.count
            return "Built \(runner.title)" + (warnings > 0 ? " · \(warnings) warning\(warnings == 1 ? "" : "s")" : "") + " · \(runner.ended?.spoken ?? "")"
        default: break
        }
        if let plate = workshop.plate {
            let bits = [plate.seconds.map { TimeInterval($0).spoken }, plate.grams.map { "\(Int($0.rounded())) g" }].compactMap { $0 }
            return "Ready to print \(plate.name)" + (bits.isEmpty ? "" : " · " + bits.joined(separator: " · "))
        }
        return monitor.link.isConnected ? "P2S \(monitor.status?.stateWords.lowercased() ?? "connected")" : "P2S not connected"
    }
}
