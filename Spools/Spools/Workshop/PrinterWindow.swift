//
//  PrinterWindow.swift
//  Workshop
//
//  The printer in a window of its own, as the Spools app's Printer page
//  was: the camera, the job, temperatures, fans, health, the AMS and the
//  machine, with Read Now and Stop Now in the toolbar. While it's open,
//  the print dock leaves the Workshop window to it.
//

import SwiftUI

struct PrinterWindow: View {
    static let id = "printer"

    @Environment(PrinterMonitor.self) private var monitor
    @Environment(Workshop.self) private var workshop
    @Environment(Camera.self) private var camera
    @State private var confirmStop = false

    var body: some View {
        PrinterView()
            .frame(minWidth: 820, minHeight: 500)
            .navigationTitle("Printer")
            .navigationSubtitle(monitor.status.map { "Bambu Lab P2S · \($0.stateWords)" } ?? "Bambu Lab P2S")
            .toolbar {
                ToolbarItem(placement: .primaryAction) { LinkStatus() }
                ToolbarItem(placement: .primaryAction) {
                    Button("Read Now", systemImage: "arrow.clockwise") { monitor.link.refresh() }
                        .disabled(!monitor.link.isConnected)
                        .help("Ask the printer for everything again; it also sends it on its own, about once a second")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { confirmStop = true } label: {
                        Label("Stop Now", systemImage: "exclamationmark.octagon.fill")
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .help("Stop the print and turn the heaters off")
                }
            }
            .confirmationDialog("Stop the printer now?", isPresented: $confirmStop) {
                Button("Stop the Print and the Heaters", role: .destructive) { monitor.stopNow() }
            } message: {
                Text("The print is lost and the nozzle and bed are turned off. For a true emergency, use the printer's own screen or its power switch.")
            }
            .onAppear {
                workshop.printerWindowOpen = true
                camera.start()
            }
            .onDisappear {
                workshop.printerWindowOpen = false
                // The Workshop window turns it back on if it still shows a print.
                if !(monitor.status?.hasJob ?? false) && workshop.center != .printer { camera.stop() }
            }
    }
}

/// Whether the app is connected to the printer, and how fresh its news is.
struct LinkStatus: View {
    @Environment(PrinterLink.self) private var link

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            HStack(spacing: 6) {
                Circle()
                    .fill(link.isConnected ? Color.ok : link.state == .connecting ? Color.orange : Color.secondary)
                    .frame(width: 7, height: 7)
                Text(text(now: context.date))
                    .font(.caption)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .frame(width: 180, alignment: .leading)
            .help(link.state == .connected ? "Connected to the printer over the LAN" : {
                if case .failed(let why) = link.state { return why }
                return "Connecting to the printer"
            }())
        }
    }

    private func text(now: Date) -> String {
        switch link.state {
        case .off: return "P2S not connected"
        case .connecting: return "Connecting to the P2S…"
        case .failed: return "P2S unreachable · retrying"
        case .connected:
            guard let updated = link.updatedAt else { return "P2S connected" }
            let seconds = max(0, Int(now.timeIntervalSince(updated)))
            return seconds < 5 ? "P2S live" : "P2S · \(seconds) s since news"
        }
    }
}
