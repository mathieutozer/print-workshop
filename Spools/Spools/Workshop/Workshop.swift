//
//  Workshop.swift
//  Workshop
//
//  The window's state: the projects, what's selected, how the stage shows
//  it, which inspector tab is up, and the make runner.
//

import Foundation
import Observation

enum NavigatorMode: String, CaseIterable, Identifiable {
    case projects = "Projects", spools = "Spools", printer = "Printer"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .projects: "cube"
        case .spools: "circle.circle"
        case .printer: "printer"
        }
    }
}

/// What the middle of the window shows.
enum Center: String, Hashable {
    case project
    case printer
    case spools
}

enum StageMode: String, CaseIterable, Identifiable {
    case alone = "Alone", assembly = "In Assembly", studio = "Studio", plate = "Plate"
    var id: String { rawValue }
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case part = "Part", parameters = "Parameters", printer = "Printer", recipe = "Recipe", history = "History"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .part: "cube"
        case .parameters: "slider.horizontal.3"
        case .printer: "printer"
        case .recipe: "doc.text"
        case .history: "clock.arrow.circlepath"
        }
    }
}

@Observable
final class Workshop {
    private(set) var projects: [Project] = []
    // What's selected and shown, kept between launches (saveSelection).
    var projectURL: URL? { didSet { saveSelection() } }
    var partName: String? { didSet { saveSelection() } }
    var plateName: String? { didSet { saveSelection() } }
    var pictureURL: URL? { didSet { saveSelection() } }
    var center = Center.project { didSet { saveSelection() } }
    var stage = StageMode.alone { didSet { saveSelection() } }
    var inspectorTab = InspectorTab.part
    var navigator = NavigatorMode.projects { didSet { saveSelection() } }
    /// The navigator's open disclosures: a project's path, or its path and /parts, /plates, /pictures, /files.
    var openInNavigator: Set<String> = [] { didSet { defaults.set(openInNavigator.sorted(), forKey: Self.openKey) } }
    var showInspector = true
    var showLog = false
    /// The Printer window is open: the print dock lives there instead.
    var printerWindowOpen = false
    var problem: String?

    let runner = MakeRunner()
    let viewport = ViewportModel()
    let sender = PrintSender()
    /// The New Project sheet is up.
    var showingNewProject = false
    /// The print destination popover is open.
    var choosingDestination = false
    /// The slot the popover starts on, when an agent asked for one.
    var destinationSlot: SlotID?
    /// Opens the Printer window; the window sets it.
    @ObservationIgnored var openPrinterWindow: (() -> Void)?
    /// How the MCP server is doing; the app sets it.
    @ObservationIgnored var mcpStatus: (() -> String)?

    /// ~/.kiln/workshop.json: {"projects": ["~/code/3D/shelf-bracket", …]}
    static var listURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".kiln/workshop.json")
    }

    static let starters: [String] = []

    @ObservationIgnored private let defaults: UserDefaults
    static let selectionKey = "WorkshopSelection"
    static let openKey = "WorkshopNavigatorOpen"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        restoreSelection()
        runner.onFinish = { [weak self] url, _ in
            guard let self else { return }
            self.reload(url)
            if let waiting = self.sliceWhenFree, let project = self.projects.first(where: { $0.url == waiting.project }) {
                self.sliceWhenFree = nil
                self.slice(waiting.name, in: project)
            } else if self.rebuildWhenFree, let project = self.projects.first(where: { $0.url == url }) {
                self.rebuildWhenFree = false
                self.scheduleRebuild(project)
            }
        }
        Task { await reloadAll() }
    }

    var project: Project? { projects.first { $0.url == projectURL } }
    var part: Part? { partName.flatMap { project?.part(named: $0) } }

    /// The plate the stage and the print button are about: the chosen plate, or the chosen part's.
    var plate: Plate? {
        guard let project else { return nil }
        if let plateName, let plate = project.plates.first(where: { $0.name == plateName }) { return plate }
        return part.flatMap { project.plate(for: $0) }
    }

    /// What the scheme says is being worked on: the part, or the plate.
    var subject: String? { partName ?? plateName }

    // MARK: The list of projects

    var folders: [String] {
        guard let data = try? Data(contentsOf: Self.listURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["projects"] as? [String] else { return Self.starters }
        return list
    }

    private func saveFolders(_ list: [String]) {
        let data = try? JSONSerialization.data(withJSONObject: ["projects": list], options: [.prettyPrinted, .sortedKeys])
        try? FileManager.default.createDirectory(at: Self.listURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data?.write(to: Self.listURL, options: .atomic)
    }

    func add(folder url: URL) {
        Task {
            await added(folder: url)
            if let project = project(at: url) { select(project: project.url) }
        }
    }

    /// The project in that folder, however its URL was made.
    func project(at url: URL) -> Project? { projects.first { Project.samePlace($0.url, url) } }

    /// Puts the folder in the list and reads every project again; done when it's read.
    func added(folder url: URL) async {
        let path = (url.path as NSString).abbreviatingWithTildeInPath
        var list = folders
        if !list.contains(path) { list.append(path); saveFolders(list) }
        await reloadAll()
    }

    func remove(_ project: Project) {
        saveFolders(folders.filter { URL(filePath: ($0 as NSString).expandingTildeInPath).standardizedFileURL != project.url.standardizedFileURL })
        if projectURL == project.url { projectURL = nil; partName = nil; plateName = nil }
        Task { await reloadAll() }
    }

    func reloadAll() async {
        let urls = folders.map { URL(filePath: ($0 as NSString).expandingTildeInPath).standardizedFileURL }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        projects = await Task.detached { urls.map(ProjectReader.read) }.value
        if project == nil, let first = projects.first { select(project: first.url) }
        // What was chosen last time may have gone since.
        if let partName, project?.part(named: partName) == nil { self.partName = nil }
        if let plateName, project?.plates.contains(where: { $0.name == plateName }) != true { self.plateName = nil }
        if let pictureURL, project?.pictures.contains(pictureURL) != true { self.pictureURL = nil }
        if partName == nil, plateName == nil, let first = project?.parts.first { partName = first.name }
    }

    // MARK: Kept between launches

    private func saveSelection() {
        guard restored else { return }
        var saved: [String: String] = ["center": center.rawValue, "stage": stage.rawValue, "navigator": navigator.rawValue]
        saved["project"] = projectURL?.path
        saved["part"] = partName
        saved["plate"] = plateName
        saved["picture"] = pictureURL?.path
        defaults.set(saved, forKey: Self.selectionKey)
    }

    @ObservationIgnored private var restored = false

    private func restoreSelection() {
        defer { restored = true }
        openInNavigator = Set(defaults.stringArray(forKey: Self.openKey) ?? [])
        guard let saved = defaults.dictionary(forKey: Self.selectionKey) as? [String: String] else { return }
        projectURL = saved["project"].map { URL(filePath: $0).standardizedFileURL }
        partName = saved["part"]
        plateName = saved["plate"]
        pictureURL = saved["picture"].map { URL(filePath: $0) }
        center = saved["center"].flatMap(Center.init(rawValue:)) ?? .project
        stage = saved["stage"].flatMap(StageMode.init(rawValue:)) ?? .alone
        navigator = saved["navigator"].flatMap(NavigatorMode.init(rawValue:)) ?? .projects
    }

    func reload(_ url: URL) {
        Task {
            let fresh = await Task.detached { ProjectReader.read(url) }.value
            if let index = projects.firstIndex(where: { $0.url == url }) { projects[index] = fresh }
        }
    }

    // MARK: Selection

    func select(project url: URL) {
        center = .project
        guard projectURL != url else { return }
        projectURL = url
        partName = project?.parts.first?.name
        plateName = nil
        pictureURL = nil
    }

    func select(part: Part, in project: Project) {
        center = .project
        projectURL = project.url
        partName = part.name
        plateName = nil
        if stage == .studio { stage = .alone }
        if inspectorTab == .printer && !Self.printing { inspectorTab = .part }
    }

    func select(plate: Plate, in project: Project) {
        center = .project
        projectURL = project.url
        plateName = plate.name
        partName = project.part(for: plate)?.name
        stage = .plate
    }

    func select(picture: URL, in project: Project) {
        center = .project
        projectURL = project.url
        pictureURL = picture
        stage = .studio
    }

    /// Set by the app from the printer's state: the inspector leaves the Printer tab alone while it prints.
    nonisolated(unsafe) static var printing = false

    // MARK: Parameters

    /// Rebuild the design a moment after a parameter changes.
    var rebuildOnChange = true
    /// What each changed parameter was when this session first changed it, to put back.
    private(set) var originals: [String: Parameter.Value] = [:]
    @ObservationIgnored private var rebuild: Task<Void, Never>?
    @ObservationIgnored private var rebuildWhenFree = false

    /// Writes a parameter's new value into its file, then rebuilds the project unless told not to.
    func set(_ parameter: Parameter, to value: Parameter.Value, in project: Project, rebuildAfter: Bool? = nil) throws {
        guard value != parameter.value else { return }
        try ParameterReader.write(parameter, value)
        if originals[parameter.id] == nil { originals[parameter.id] = parameter.value }
        if originals[parameter.id] == value { originals[parameter.id] = nil }
        if let index = projects.firstIndex(where: { $0.url == project.url }),
           let p = projects[index].parameters.firstIndex(where: { $0.id == parameter.id }) {
            projects[index].parameters[p].value = value
        }
        if rebuildAfter ?? rebuildOnChange { scheduleRebuild(project) }
    }

    /// Puts every parameter changed this session back as it was.
    func revertParameters(in project: Project) throws {
        for parameter in project.parameters {
            if let original = originals[parameter.id] { try set(parameter, to: original, in: project, rebuildAfter: false) }
        }
        scheduleRebuild(project)
    }

    func scheduleRebuild(_ project: Project) {
        rebuild?.cancel()
        rebuild = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled, let self, let target = project.buildTarget else { return }
            if self.runner.isRunning {
                self.rebuildWhenFree = true
                return
            }
            self.runner.run(target, in: project)
        }
    }

    // MARK: A part's or a plate's spool

    /// How to slice the part or plate called `name` again, with print.json:
    /// make print-NAME when the Makefile has it (a plate of several parts),
    /// else make print PART=NAME for a part.
    func sliceCommand(for name: String, in project: Project) -> (target: String, variables: [String: String])? {
        guard project.recipe != nil else { return nil }
        if project.targets.contains(where: { $0.name == "print-\(name)" }) { return ("print-\(name)", [:]) }
        if let variable = project.partVariable, project.part(named: name) != nil,
           project.targets.contains(where: { $0.name == "print" }) {
            return ("print", [variable: name])
        }
        return nil
    }

    /// A part or plate can have its own spool when the app can slice it again with one.
    func canPickSpool(for name: String, in project: Project) -> Bool { sliceCommand(for: name, in: project) != nil }

    /// What the Part tab picks a spool for: the plate shown, or the part when it has none yet.
    var spoolSubject: String? { plate?.name ?? part?.name }

    @ObservationIgnored private var sliceWhenFree: (name: String, project: URL)?

    /// Prints the part or plate from that spool, or with nil as the recipe
    /// says: written into print.json's "parts", then sliced again with it.
    func use(_ spool: Spool?, for name: String, in project: Project) {
        do {
            try Recipe.use(spool, for: name, in: project.url)
        } catch {
            problem = "Couldn't write print.json: \(error.localizedDescription)"
            return
        }
        reload(project.url)
        slice(name, in: project)
    }

    /// Slices the part or plate again, now or as soon as what's running ends.
    func slice(_ name: String, in project: Project) {
        guard let command = sliceCommand(for: name, in: project) else { return }
        if runner.isRunning {
            sliceWhenFree = (name, project.url)
            return
        }
        showLog = true
        runner.run(command.target, in: project, variables: command.variables)
    }

    // MARK: Making

    /// make TARGET for the project, with its PART or PLATE set to what's chosen when the Makefile takes one.
    func make(_ target: String) {
        guard let project else { return }
        var variables: [String: String] = [:]
        if let name = project.partVariable, let subject = subjectFor(variable: name, in: project) { variables[name] = subject }
        showLog = true
        runner.run(target, in: project, variables: variables)
    }

    /// PART: the chosen part. PLATE: the chosen plate, or the plate the chosen part is on.
    private func subjectFor(variable: String, in project: Project) -> String? {
        if variable == "PLATE" { return plateName ?? part.flatMap { project.plate(for: $0)?.name } }
        return partName ?? plateName
    }

    /// The target that slices: print (with PART or PLATE), the Run button's.
    var sliceTarget: String? {
        guard let project else { return nil }
        if let plateName, project.targets.contains(where: { $0.name == "print-\(plateName)" }) { return "print-\(plateName)" }
        return project.targets.contains(where: { $0.name == "print" }) ? "print" : project.targets.first?.name
    }
}
