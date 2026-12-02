//
//  TimelapseTests.swift
//  SpoolsTests
//
//  Recording a job's frames, carrying on after the app opens again, and
//  making its movie.
//

import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Spools

@MainActor
struct TimelapseTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "timelapse-\(UUID().uuidString)")
    let job = HistoryJob(name: "bracket_left", started: 1_794_059_249.5)

    func status(_ state: String, _ name: String = "bracket_left") -> PrinterStatus {
        var status = PrinterStatus()
        status.state = state
        status.jobName = name
        return status
    }

    /// A small grey JPEG, as the camera sends.
    func jpeg() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 36, bitsPerSample: 8, samplesPerPixel: 3,
                                   hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .jpeg, properties: [:])!
    }

    @Test func recordsOnlyWhileItRuns() async throws {
        let timelapse = Timelapse(root: root, history: { [job] in [job] })
        timelapse.observe(status("PREPARE"))
        timelapse.take(jpeg())
        #expect(timelapse.recording == nil)              // heating and levelling: nothing yet
        timelapse.observe(status("RUNNING"))
        timelapse.take(jpeg()); timelapse.take(jpeg())
        timelapse.observe(status("PAUSE"))
        timelapse.take(jpeg())                           // paused: not kept
        let recording = try #require(timelapse.recording)
        #expect(recording.frames == 2)
        #expect(recording.matches(job))
        #expect(recording.folder.lastPathComponent.hasSuffix(" bracket_left"))
        try await Task.sleep(for: .milliseconds(200))
        #expect(try FileManager.default.contentsOfDirectory(atPath: recording.framesFolder.path).sorted() == ["000001.jpg", "000002.jpg"])
        try? FileManager.default.removeItem(at: root)
    }

    @Test func carriesOnAfterTheAppOpensAgain() async throws {
        let first = Timelapse(root: root, history: { [job] in [job] })
        first.observe(status("RUNNING"))
        first.take(jpeg())
        try await Task.sleep(for: .milliseconds(200))
        let again = Timelapse(root: root, history: { [job] in [job] })
        again.observe(status("RUNNING"))
        again.take(jpeg())
        #expect(again.recording?.folder == first.recording?.folder)
        #expect(again.recording?.frames == 2)
        try? FileManager.default.removeItem(at: root)
    }

    @Test func makesTheMovieWhenItEnds() async throws {
        guard Camera.ffmpeg != nil else { return }
        let timelapse = Timelapse(root: root, history: { [job] in [job] })
        timelapse.observe(status("RUNNING"))
        for _ in 0..<12 { timelapse.take(jpeg()) }
        timelapse.observe(status("FINISH"))
        #expect(timelapse.recording == nil)
        for _ in 0..<100 where timelapse.movies.first?.hasMovie != true || !timelapse.making.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        let movie = try #require(timelapse.movies.first)
        #expect(movie.hasMovie, "\(timelapse.problem ?? "")")
        #expect(movie.result == "finished")
        #expect(movie.ended != nil)
        #expect(timelapse.movie(for: job) == movie)
        #expect(!FileManager.default.fileExists(atPath: movie.framesFolder.path))   // deleted once the movie's made
        #expect(movie.frames == 12)                                                  // but still counted
        try? FileManager.default.removeItem(at: root)
    }

    /// The player sheet, on a window, with a real movie: SwiftUI's
    /// VideoPlayer crashed here on macOS 27.
    @Test func thePlayerShowsAMovie() async throws {
        guard Camera.ffmpeg != nil else { return }
        let timelapse = Timelapse(root: root, history: { [job] in [job] })
        timelapse.observe(status("RUNNING"))
        for _ in 0..<6 { timelapse.take(jpeg()) }
        timelapse.observe(status("FINISH"))
        for _ in 0..<100 where timelapse.movies.first?.hasMovie != true || !timelapse.making.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        let movie = try #require(timelapse.movies.first)
        // As the History panel shows it: in a sheet on a window.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: Color.clear.frame(width: 1000, height: 700).timelapsePlayer(.constant(movie)))
        window.orderFront(nil)
        for _ in 0..<30 where window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(100)) }
        let sheet = try #require(window.attachedSheet)
        sheet.contentView?.layoutSubtreeIfNeeded()
        sheet.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        window.endSheet(sheet)
        window.close()
        try? FileManager.default.removeItem(at: root)
    }
}
