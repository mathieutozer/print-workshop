//
//  ParametersPane.swift
//  Workshop
//
//  The design's tweakable parameters in the inspector: a slider for each
//  with a range, a field for the rest, and the design built again a moment
//  after one changes, so the part in the viewport follows.
//

import AppKit
import InspectorKit
import SwiftUI

struct ParametersPane: View {
    @Environment(Workshop.self) private var workshop

    var body: some View {
        @Bindable var workshop = workshop
        if let project = workshop.project {
            let marked = project.parameters.filter(\.marked)
            let changed = project.parameters.filter { workshop.originals[$0.id] != nil }.count
            PaneHead(title: "Parameters", subtitle: marked.isEmpty
                     ? "\(project.name) has none marked to tweak yet"
                     : "\(project.name) · \(marked.count) to tweak" + (changed > 0 ? " · \(changed) changed" : ""))
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Rebuild when one changes", isOn: $workshop.rebuildOnChange)
                    .font(.system(size: 11)).toggleStyle(.checkbox)
                HStack(spacing: 6) {
                    if workshop.runner.isRunning, workshop.runner.projectURL == project.url {
                        ProgressView().controlSize(.mini)
                        Text("make \(workshop.runner.title)…").font(.caption).foregroundStyle(.secondary)
                    } else if let target = project.buildTarget {
                        InspectorButton("Rebuild (make \(target))", icon: "hammer") { workshop.make(target) }
                            .disabled(workshop.runner.isRunning)
                    }
                    Spacer()
                    if changed > 0 {
                        InspectorButton("Put Back", icon: "arrow.uturn.backward") {
                            do { try workshop.revertParameters(in: project) } catch { workshop.problem = error.localizedDescription }
                        }
                        .help("Every parameter changed in this session back as it was")
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            if marked.isEmpty {
                Text("Mark a constant in the design's Python to tweak it here: a comment with tweak, and a range for a slider:\n\nWALL_T = 2.4  # wall thickness · tweak 1.6..4 step 0.2")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.bottom, 10)
            }
            let files = Dictionary(grouping: project.parameters, by: \.file)
            ForEach(files.keys.sorted { $0.lastPathComponent < $1.lastPathComponent }, id: \.self) { file in
                Fold(title: marked.isEmpty ? "Constants in \(file.lastPathComponent)" : file.lastPathComponent,
                     note: "\(files[file]!.count)") {
                    ForEach(files[file]!) { parameter in
                        ParameterRow(parameter: parameter, project: project)
                    }
                    InspectorButton("Open \(file.lastPathComponent)", icon: "curlybraces") { NSWorkspace.shared.open(file) }
                }
            }
        }
    }
}

private struct ParameterRow: View {
    @Environment(Workshop.self) private var workshop
    var parameter: Parameter
    var project: Project
    @State private var draft: Double?
    @State private var text = ""
    @FocusState private var editing: Bool

    var body: some View {
        let changed = workshop.originals[parameter.id] != nil
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(parameter.title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                if changed {
                    Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                        .help("Changed from \(workshop.originals[parameter.id]!.python)")
                }
                Spacer(minLength: 4)
                field
            }
            if let range = parameter.range, let number = parameter.value.number {
                Slider(value: Binding(get: { draft ?? number }, set: { draft = $0 }), in: range) { sliding in
                    if !sliding, let draft { commit(parameter.with(draft)); self.draft = nil }
                }
                .controlSize(.mini)
            }
            Text(parameter.name).font(.system(size: 9, design: .monospaced)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
        .help("\(parameter.name) in \(parameter.file.lastPathComponent), line \(parameter.line + 1)")
    }

    @ViewBuilder
    private var field: some View {
        switch parameter.value {
        case .flag(let on):
            Toggle("", isOn: Binding(get: { on }, set: { commit(.flag($0)) })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        case .number, .integer:
            // Drag the ↔ to scrub (⇧ faster, ⌥ slower), ↑/↓ or the stepper to step, or type.
            let number = parameter.value.number ?? 0
            DragStepperField(icon: "arrow.left.and.right",
                             value: Binding(get: { draft ?? number }, set: { commit(parameter.with($0)) }),
                             range: parameter.range ?? -1_000_000...1_000_000,
                             step: parameter.fieldStep, decimals: parameter.fieldDecimals, showStepper: true)
                .frame(width: 118)
                .help("Drag ↔ to change it (⇧ faster, ⌥ finer), or use ↑ ↓ and the arrows, or type a number")
        default:
            TextField("", text: $text)
                .font(.system(size: 11, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .frame(width: parameter.value.number == nil ? 140 : 70)
                .focused($editing)
                .onSubmit { commitText() }
                .onChange(of: editing) { _, focused in if !focused { commitText() } }
                .onAppear { text = shown }
                .onChange(of: parameter.value) { _, _ in if !editing { text = shown } }
                .onChange(of: draft) { _, draft in if let draft { text = parameter.with(draft).python } }
        }
    }

    private var shown: String {
        if case .text(let value) = parameter.value { return value }
        return parameter.value.python
    }

    private func commitText() {
        guard text != shown else { return }
        switch parameter.value {
        case .text: commit(.text(text))
        default:
            if let number = Double(text.replacingOccurrences(of: ",", with: ".")) { commit(parameter.with(number)) } else { text = shown }
        }
    }

    private func commit(_ value: Parameter.Value) {
        do { try workshop.set(parameter, to: value, in: project) } catch { workshop.problem = error.localizedDescription }
    }
}

extension Parameter {
    /// The step the arrows and a drag take: what the comment says, else about a hundredth of the
    /// value (a whole number for 110, a tenth for 2.4), and never finer than the file writes it.
    var fieldStep: Double {
        if let step = step { return step }
        if case .integer = value { return 1 }
        let finest = pow(10, -Double(fieldDecimals))
        guard let value = value.number, value != 0 else { return finest }
        return max(finest, pow(10, (log10(abs(value))).rounded(.down) - 2))
    }

    /// Decimal places shown: as the file writes the number, or as fine as its step.
    var fieldDecimals: Int {
        switch value {
        case .integer: return 0
        case .number(_, let decimals):
            let fromStep = step.map { Self.decimals(of: String($0)) } ?? 0
            return min(4, max(1, decimals, fromStep))
        default: return 0
        }
    }
}
