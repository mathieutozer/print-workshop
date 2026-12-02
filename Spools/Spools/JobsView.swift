//
//  JobsView.swift
//  Spools
//
//  Sliced jobs, the filament each asks for, and the slot that has it.
//

import SwiftUI

struct JobsView: View {
    @Environment(Library.self) private var library

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Where jobs will print").font(.headline)
                Spacer()
                Text("Each sliced job asks for a material and colour; the slot that has it prints it")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 0)
                Button("Rescan", systemImage: "arrow.clockwise") { Task { await library.scanJobs() } }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Look for sliced jobs again in \(library.jobFolders.joined(separator: ", "))")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                row {
                    Text("JOB")
                } asks: {
                    Text("ASKS FOR")
                } slot: {
                    Text("SLOT")
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.vertical, 8)
                if library.jobs.isEmpty {
                    Divider()
                    Text("No sliced jobs (*.gcode.3mf) in \(library.jobFolders.joined(separator: ", "))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 10)
                }
                ForEach(library.jobs) { job in
                    Divider()
                    row {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(job.name).font(.callout.weight(.semibold)).lineLimit(1)
                            Text(job.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                    } asks: {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(job.filaments.enumerated()), id: \.offset) { _, filament in
                                HStack(spacing: 8) {
                                    ColorDot(hex: filament.colorHex.nilIfEmpty)
                                    Text("\(filament.type) · \(filament.colorHex.isEmpty ? "any colour" : "#" + filament.colorHex)")
                                        .font(.callout)
                                        .lineLimit(1)
                                }
                            }
                        }
                    } slot: {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(job.filaments.enumerated()), id: \.offset) { _, filament in
                                let slots = Job.slots(for: filament, in: library.file)
                                if slots.isEmpty {
                                    Chip(text: "No slot has it", icon: "exclamationmark.triangle", tint: .warn)
                                        .help("No slot has \(filament.type) in this colour")
                                } else {
                                    Chip(text: slots.map(\.rawValue).joined(separator: " or "), icon: "arrow.right", tint: .primary)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 9)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
        }
        .background(Color(white: 1), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
    }

    /// A row of the table: the job takes what room there is, the other two
    /// columns their own width.
    private func row<Job: View, Asks: View, Slot: View>(@ViewBuilder _ job: () -> Job, @ViewBuilder asks: () -> Asks,
                                                        @ViewBuilder slot: () -> Slot) -> some View {
        HStack(alignment: .center, spacing: 20) {
            job().frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            asks().frame(width: 170, alignment: .leading)
            slot().frame(width: 120, alignment: .leading)
        }
    }
}
