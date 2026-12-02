//
//  Timelapse.swift
//  Spools
//
//  Every frame the chamber camera sends while a job prints, kept as JPEGs,
//  and when the job ends, a movie of them about a minute long; once the
//  movie is made, the frames are deleted to save space:
//
//      ~/Movies/Spools Timelapses/2026-11-07 14.20 bracket_left/
//          frames/000001.jpg …    every frame, as the camera sent it, until the movie
//          timelapse.json         the job's name, when it started and ended
//          bracket_left.mp4            the movie
//
//  A job is known by its name and when send.py started it (prints.jsonl),
//  so the app quitting and opening again mid-print carries on in the same
//  folder; a folder left without its movie gets one when the app next sees
//  the printer free.
//

import Foundation
import Observation

@Observable
final class Timelapse {
    /// A job's folder: its frames, and its movie once it's made.
    nonisolated struct Movie: Codable, Identifiable, Equatable, Sendable {
        var name: String
        /// Unix seconds: send.py's start for the job, or the first frame.
        var started: Double
        var ended: Double?
        var result: String?
        /// How many frames it took: on disk while it records, then as written down.
        var frames: Int = 0
        /// The count written down when the movie was made and the frames deleted.
        var framesKept: Int?
        /// Where it lives; not written in timelapse.json.
        var folder: URL = URL(filePath: "/")

        private enum CodingKeys: String, CodingKey { case name, started, ended, result, framesKept = "frames" }

        var id: URL { folder }
        var movie: URL { folder.appending(path: "\(Self.safe(name)).mp4") }
        var framesFolder: URL { folder.appending(path: "frames") }
        var hasMovie: Bool { FileManager.default.fileExists(atPath: movie.path) }

        /// This job in the log, by its name and when it started.
        func matches(_ job: HistoryJob) -> Bool { job.name == name && abs(job.started - started) < 1 }

        static func safe(_ name: String) -> String {
            let cleaned = name.map { "/:\\".contains($0) ? "-" : $0 }
            let safe = String(cleaned).trimmingCharacters(in: .whitespaces)
            return safe.isEmpty ? "print" : safe
        }
    }

    static var root: URL {
        if let path = ProcessInfo.processInfo.environment["SPOOLS_TIMELAPSES"] { return URL(filePath: path) }
        return FileManager.default.homeDirectoryForCurrentUser.appending(path: "Movies/Spools Timelapses")
    }

    let root: URL
    /// The log of jobs, for when a job started.
    @ObservationIgnored private let history: () -> [HistoryJob]

    /// Newest first.
    private(set) var movies: [Movie] = []
    /// The job being recorded, while one prints.
    private(set) var recording: Movie?
    /// Folders whose movie is being made.
    private(set) var making: Set<URL> = []
    private(set) var problem: String?

    /// About this long, however long the print: every frame of a short
    /// print, every so many of a long one.
    static let movieSeconds = 60.0
    static let movieFPS = 30

    @ObservationIgnored private var capturing = false
    @ObservationIgnored private var tidied = false
    @ObservationIgnored private let disk = DispatchQueue(label: "Timelapse.disk")

    init(root: URL = Timelapse.root, history: @escaping () -> [HistoryJob] = { HistoryJob.read() }) {
        self.root = root
        self.history = history
        read()
    }

    /// Every job's folder, from the disk.
    func read() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        // Named again from the root, so they compare equal to the ones begin makes.
        movies = folders.compactMap { Self.load(root.appending(path: $0.lastPathComponent)) }.sorted { $0.started > $1.started }
    }

    func movie(for job: HistoryJob) -> Movie? { movies.first { $0.matches(job) } }

    private static func load(_ folder: URL) -> Movie? {
        guard let data = try? Data(contentsOf: folder.appending(path: "timelapse.json")),
              var movie = try? JSONDecoder().decode(Movie.self, from: data) else { return nil }
        movie.folder = folder
        let onDisk = (try? FileManager.default.contentsOfDirectory(atPath: movie.framesFolder.path))?
            .filter { $0.hasSuffix(".jpg") }.count ?? 0
        movie.frames = onDisk > 0 ? onDisk : movie.framesKept ?? 0
        return movie
    }

    private static func save(_ movie: Movie) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(movie) else { return }
        try? data.write(to: movie.folder.appending(path: "timelapse.json"), options: .atomic)
    }

    // MARK: Following the printer

    /// Called on each report: starts a job's folder when it prints, and
    /// makes its movie when it ends.
    func observe(_ status: PrinterStatus) {
        guard !status.state.isEmpty else { return }
        // Only while it lays down plastic: not heating and levelling first, nor paused.
        capturing = status.state == "RUNNING"
        let name = status.jobName.isEmpty ? "print" : status.jobName
        if status.hasJob {
            if let recording {
                if recording.name == name { return }
                finish(recording, result: nil)
            }
            // By the time it runs, the log has the job's start (send.py writes it as the printer takes it).
            if capturing { begin(name: name, started: history().first { $0.name == name && $0.result == nil }?.started) }
        } else if let recording {
            finish(recording, result: ["FINISH": "finished", "FAILED": "failed"][status.state])
        }
        // Once, on the first report: movies the app quit before making
        // (a folder never ended is the job printing now, unless nothing is).
        if !tidied {
            tidied = true
            for movie in movies where !movie.hasMovie && movie.frames > 0 && (movie.ended != nil || !status.hasJob) { make(movie) }
        }
    }

    private func begin(name: String, started: Double?) {
        read()
        // The app opened again mid-print: carry on in its folder.
        if let known = movies.first(where: { movie in
            movie.name == name && movie.ended == nil && (started.map { abs(movie.started - $0) < 1 } ?? true)
        }) {
            recording = known
            return
        }
        let start = started ?? Date().timeIntervalSince1970
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm"
        let stamp = format.string(from: Date(timeIntervalSince1970: start))
        var movie = Movie(name: name, started: start)
        movie.folder = root.appending(path: "\(stamp) \(Movie.safe(name))")
        do {
            try FileManager.default.createDirectory(at: movie.framesFolder, withIntermediateDirectories: true)
        } catch {
            problem = "Couldn't make the timelapse folder: \(error.localizedDescription)"
            return
        }
        Self.save(movie)
        recording = movie
        movies.insert(movie, at: 0)
    }

    private func finish(_ movie: Movie, result: String?) {
        var movie = movie
        movie.ended = Date().timeIntervalSince1970
        movie.result = result
        Self.save(movie)
        recording = nil
        capturing = false
        if let index = movies.firstIndex(where: { $0.folder == movie.folder }) { movies[index] = movie }
        // After the last frame's write.
        disk.async { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.make(movie) } } }
    }

    // MARK: Frames

    /// A whole JPEG from the camera: kept, numbered, while a job prints.
    func take(_ jpeg: Data) {
        guard capturing, var movie = recording else { return }
        movie.frames += 1
        recording = movie
        let url = movie.framesFolder.appending(path: String(format: "%06d.jpg", movie.frames))
        disk.async { try? jpeg.write(to: url) }
    }

    // MARK: The movie

    /// Makes the movie from the frames, with ffmpeg; it's about a minute,
    /// holding on the last frame.
    func make(_ movie: Movie) {
        guard let ffmpeg = Camera.ffmpeg, !making.contains(movie.folder) else { return }
        let frames = (try? FileManager.default.contentsOfDirectory(atPath: movie.framesFolder.path))?
            .filter { $0.hasSuffix(".jpg") }.count ?? 0
        guard frames > 0 else { return }
        making.insert(movie.folder)
        let step = max(1, Int((Double(frames) / (Self.movieSeconds * Double(Self.movieFPS))).rounded(.up)))
        let process = Process()
        process.executableURL = ffmpeg
        let partial = movie.folder.appending(path: ".making.mp4")
        process.arguments = ["-hide_banner", "-loglevel", "error", "-y",
                             "-framerate", String(Self.movieFPS * step), "-i", movie.framesFolder.appending(path: "%06d.jpg").path,
                             "-vf", "fps=\(Self.movieFPS),tpad=stop_mode=clone:stop_duration=2",
                             "-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p",
                             "-movflags", "+faststart", partial.path]
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        process.terminationHandler = { [weak self] ended in
            let why = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.making.remove(movie.folder)
                    if ended.terminationStatus == 0 {
                        try? FileManager.default.removeItem(at: movie.movie)
                        do {
                            try FileManager.default.moveItem(at: partial, to: movie.movie)
                            // The movie's made: the frames go, to save space (~470 MB an hour).
                            var kept = Self.load(movie.folder) ?? movie
                            kept.framesKept = frames
                            Self.save(kept)
                            try? FileManager.default.removeItem(at: movie.framesFolder)
                            self.problem = nil
                        } catch {
                            self.problem = "Couldn't save the timelapse of \(movie.name): \(error.localizedDescription)"
                        }
                    } else {
                        try? FileManager.default.removeItem(at: partial)
                        self.problem = "Couldn't make the timelapse of \(movie.name): \(why.trimmingCharacters(in: .whitespacesAndNewlines))"
                    }
                    self.read()
                }
            }
        }
        do {
            try process.run()
        } catch {
            making.remove(movie.folder)
            problem = "Couldn't start ffmpeg: \(error.localizedDescription)"
        }
    }
}
