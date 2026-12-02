//
//  SpoolsApp.swift
//  Spools
//
//  Created by Mathieu Tozer on 11/6/26.
//

import AppKit
import SwiftUI

@main
struct SpoolsApp: App {
    @State private var library = Library()
    @State private var link = PrinterLink()
    @State private var monitor: PrinterMonitor
    @State private var camera = Camera()
    @State private var timelapse = Timelapse()
    @State private var workshop = Workshop()
    @State private var server: MCPServer?

    init() {
        let link = PrinterLink()
        _link = State(initialValue: link)
        _monitor = State(initialValue: PrinterMonitor(link: link))
    }
    @Environment(\.scenePhase) private var scenePhase

    /// One connection to the printer for the whole app, whichever window opens first:
    /// its reports feed the slots, the job log and the Printer page.
    private func connect() {
        if server == nil {
            let server = MCPServer(tools: WorkshopTools(workshop: workshop, library: library, monitor: monitor))
            server.start()
            self.server = server
            workshop.mcpStatus = { [weak server] in server?.status ?? "Off" }
        }
        link.onReport = { [library, monitor, timelapse] report in
            library.take(report: report)
            monitor.observe(report)
            timelapse.observe(PrinterStatus(report: report))
        }
        camera.onFrame = { [timelapse] jpeg in timelapse.take(jpeg) }
        // Not left running after the app: a stalled one holds the printer's stream.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [camera] _ in
            MainActor.assumeIsolated { camera.stop() }
        }
        link.start()
    }

    var body: some Scene {
        WindowGroup("Workshop") {
            WorkshopView()
                .environment(workshop)
                .environment(library)
                .environment(monitor)
                .environment(camera)
                .environment(timelapse)
                .environment(link)
                .task { connect() }
        }
        .defaultSize(width: 1640, height: 1000)
        .commands {
            CommandGroup(after: .newItem) {
                Button("New Project…") { workshop.showingNewProject = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Add Existing Project…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.message = "Choose a project folder: one with a Makefile, its parts going into out/"
                    if panel.runModal() == .OK, let url = panel.url { workshop.add(folder: url) }
                }
            }
        }

        // The printer on its own, popped out of the print dock: the camera,
        // the job, temperatures, fans, health, the AMS and the machine.
        Window("Printer", id: PrinterWindow.id) {
            PrinterWindow()
                .environment(workshop)
                .environment(library)
                .environment(monitor)
                .environment(camera)
                .environment(timelapse)
                .environment(link)
                .task { connect() }
        }
        .defaultSize(width: 1100, height: 920)
        .keyboardShortcut("p", modifiers: [.command, .shift])
        #if os(macOS)
        .onChange(of: scenePhase) { _, phase in if phase == .background { camera.stop() } }
        #endif
    }
}
