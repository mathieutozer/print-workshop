//
//  Camera.swift
//  Spools
//
//  The printer's chamber camera: it streams RTSPS (port 322, like the X1),
//  so this asks ffmpeg for frames, with the printer's address and access
//  code (PrinterConfig), a couple a second, as JPEGs on a pipe. Every
//  frame goes to onFrame (the timelapse); what the panels show is either
//  every frame or, once a minute, the latest.
//

import Foundation
import Observation
#if os(macOS)
import AppKit
#endif

@Observable
final class Camera {
    #if os(macOS)
    /// The newest frame, whatever the panels show.
    private(set) var frame: NSImage?
    /// What the panels show: every frame live, or one a minute.
    private(set) var shown: NSImage?
    #endif
    private(set) var frameAt: Date?
    private(set) var shownAt: Date?
    /// Show a new picture once a minute instead of a couple a second, so it
    /// can sit in view without flickering. Remembered between launches.
    var everyMinute = UserDefaults.standard.bool(forKey: "CameraEveryMinute") {
        didSet {
            UserDefaults.standard.set(everyMinute, forKey: "CameraEveryMinute")
            #if os(macOS)
            if !everyMinute, let frame { show(frame) }
            #endif
        }
    }
    static let minute: TimeInterval = 60
    /// Each whole JPEG as it comes, for the timelapse.
    @ObservationIgnored var onFrame: ((Data) -> Void)?
    private(set) var problem: String?
    private(set) var isOn = false

    #if os(macOS)
    private var process: Process?
    private var buffer = Data()
    /// When this ffmpeg started, to tell a stream that never sent anything.
    private var startedAt: Date?
    private var watchdog: Timer?
    /// Asked for, until stop(): the watchdog keeps it going.
    private var wanted = false
    #endif
    /// The printer's stream sometimes stops sending without closing, and
    /// ffmpeg waits for ever; or ffmpeg ends. While it's wanted, this long
    /// without a frame, it starts again.
    static let stalled: TimeInterval = 20

    static var ffmpeg: URL? {
        ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].map { URL(filePath: $0) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    func start() {
        #if os(macOS)
        wanted = true
        if watchdog == nil { watch() }
        launch()
        #endif
    }

    #if os(macOS)
    private func launch() {
        guard process == nil else { return }
        guard let ffmpeg = Self.ffmpeg else {
            problem = "The camera needs ffmpeg (brew install ffmpeg)"
            return
        }
        guard let printer = PrinterConfig.load() else {
            problem = "No printer saved: its address and access code go in ~/.kiln/config.yaml"
            return
        }
        problem = nil
        let process = Process()
        process.executableURL = ffmpeg
        process.arguments = ["-hide_banner", "-loglevel", "error", "-tls_verify", "0", "-rtsp_transport", "tcp",
                             "-i", "rtsps://bblp:\(printer.accessCode)@\(printer.host):322/streaming/live/1",
                             "-vf", "fps=2,scale=1280:-2", "-q:v", "6", "-f", "image2pipe", "-vcodec", "mjpeg", "-"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(chunk) } }
        }
        process.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.process === ended else { return }
                    self.process = nil
                    self.isOn = false
                    if ended.terminationReason != .uncaughtSignal || ended.terminationStatus != SIGTERM {
                        self.problem = "The camera stopped. Is LAN Only Liveview on, in the printer's settings?"
                    }
                }
            }
        }
        do {
            try process.run()
            self.process = process
            startedAt = Date()
            isOn = true
        } catch {
            problem = "Couldn't start ffmpeg: \(error.localizedDescription)"
        }
    }
    #endif

    func stop() {
        #if os(macOS)
        wanted = false
        watchdog?.invalidate()
        watchdog = nil
        end()
        #endif
    }

    #if os(macOS)
    private func end() {
        guard let process else { return }
        self.process = nil
        // Closing the pipe first matters: ffmpeg blocked writing to a pipe
        // nobody reads never sees the terminate.
        if let reading = (process.standardOutput as? Pipe)?.fileHandleForReading {
            reading.readabilityHandler = nil
            try? reading.close()
        }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
            if process.isRunning { kill(pid, SIGKILL) }
        }
        isOn = false
        buffer = Data()
    }

    private func watch() {
        watchdog = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.wanted else { return }
                let since = [self.frameAt, self.startedAt].compactMap { $0 }.max() ?? .distantPast
                // Stalled, or ended (and not tried again for as long).
                guard Date().timeIntervalSince(since) > Self.stalled else { return }
                self.end()
                self.startedAt = Date()     // the next try, however it goes, waits its turn
                self.launch()
            }
        }
    }

    /// Cuts whole JPEGs (FFD8 … FFD9) out of what ffmpeg has sent so far,
    /// and shows the last.
    private func take(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        buffer.append(chunk)
        var latest: Data?
        while let start = buffer.range(of: Data([0xFF, 0xD8])),
              let end = buffer.range(of: Data([0xFF, 0xD9]), in: start.upperBound..<buffer.endIndex) {
            latest = buffer.subdata(in: start.lowerBound..<end.upperBound)
            buffer.removeSubrange(buffer.startIndex..<end.upperBound)
        }
        if buffer.count > 8_000_000 { buffer = Data() }
        guard let latest else { return }
        onFrame?(latest)
        guard let image = NSImage(data: latest) else { return }
        frame = image
        frameAt = Date()
        if !everyMinute || shownAt.map({ Date().timeIntervalSince($0) >= Self.minute }) ?? true { show(image) }
    }

    private func show(_ image: NSImage) {
        shown = image
        shownAt = Date()
    }

    /// The frame now, saved as a JPEG to the Desktop.
    func saveSnapshot() -> URL? {
        guard let frame, let tiff = frame.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { return nil }
        let name = "P2S \(Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted))).jpg"
        let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Desktop/\(name)")
        return (try? jpeg.write(to: url)) != nil ? url : nil
    }
    #endif
}
