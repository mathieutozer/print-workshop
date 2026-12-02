//
//  StageView.swift
//  Workshop
//
//  The middle of the window: the chosen part in 3D, alone or where it goes
//  among the others; the pictures the project renders; or the sliced
//  plate as the slicer drew it.
//

import AppKit
import InspectorKit
import SwiftUI

struct StageView: View {
    @Environment(Workshop.self) private var workshop

    var body: some View {
        @Bindable var workshop = workshop
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                InspectorSegmentControl(selection: $workshop.stage, options: StageMode.allCases) { mode in
                    Text(mode.rawValue).font(.system(size: 11, weight: .medium))
                }
                .frame(width: 380, height: 24)
                Spacer(minLength: 8)
                if workshop.stage == .alone || workshop.stage == .assembly {
                    ViewButtons(model: workshop.viewport)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Group {
                if let project = workshop.project {
                    switch workshop.stage {
                    case .alone, .assembly: ModelStage(project: project)
                    case .studio: StudioStage(project: project)
                    case .plate: PlateStage(project: project)
                    }
                } else {
                    ContentUnavailableView("No project", systemImage: "folder",
                                           description: Text("Add a project folder with the + in the navigator."))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
            .padding([.horizontal, .bottom], 12)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Iso, Front, Top, Side, and perspective or orthographic.
private struct ViewButtons: View {
    var model: ViewportModel
    @State private var showKeys = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach([ViewAngle.isometric, .front, .top, .right], id: \.self) { angle in
                let label = angle == .right ? "Side" : angle.title
                let current = model.camera.label == angle.title || (angle == .isometric && model.camera.label == "Iso")
                Button { model.view(angle) } label: {
                    Text(label).font(.system(size: 11, weight: current ? .semibold : .regular))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(current ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help(help(angle))
            }
            Button(model.camera.orthographic ? "Ortho" : "Persp") { model.camera.orthographic.toggle() }
                .font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Perspective or orthographic · 5")
            Button("Keys", systemImage: "keyboard") { showKeys.toggle() }
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                .popover(isPresented: $showKeys, arrowEdge: .bottom) {
                    Text("""
                    Drag to orbit · Shift-drag or middle-drag to pan
                    Scroll or pinch to zoom · double-click or . to frame
                    1 front · 3 right · 7 top (⌥ for the other side)
                    0 or I isometric · 5 perspective/orthographic
                    2 4 6 8 orbit (⌥ to pan) · 9 the other side · + − zoom
                    """)
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(14)
                }
        }
    }

    private func help(_ angle: ViewAngle) -> String {
        switch angle {
        case .isometric: "Isometric · 0"
        case .front: "Front · 1"
        case .top: "Top · 7"
        default: "Right side · 3"
        }
    }
}

// MARK: 3D

private struct ModelStage: View {
    @Environment(Workshop.self) private var workshop
    @Environment(Library.self) private var library
    var project: Project

    var body: some View {
        let items = self.items
        ZStack(alignment: .topLeading) {
            if workshop.stage == .assembly && project.assembled.isEmpty {
                ContentUnavailableView {
                    Label("No assembly", systemImage: "square.stack.3d.up.slash")
                } description: {
                    Text("\(project.name) puts its parts in out/ the way they print. Parts saved where they go together, in out/assembled/, show here.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.93))
            } else if items.isEmpty {
                ContentUnavailableView {
                    Label(project.parts.isEmpty ? "No parts yet" : "Choose a part", systemImage: "cube.transparent")
                } description: {
                    Text(project.parts.isEmpty ? "Build the project to put its parts in out/." : "Pick one in the navigator.")
                } actions: {
                    if project.parts.isEmpty, project.targets.first != nil {
                        Button("Build \(project.targets.first!.name)") { workshop.make(project.targets.first!.name) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.93))
            } else {
                Viewport(items: items, bed: workshop.stage == .alone, model: workshop.viewport)
                HStack(spacing: 6) {
                    if let size = workshop.viewport.size, workshop.stage == .alone {
                        InspectorChip(String(format: "%.1f × %.1f × %.1f mm", size.x, size.z, size.y), icon: nil)
                    }
                    if let shown = colourWords {
                        InspectorChip(shown, icon: nil)
                    }
                }
                .padding(12)
            }
        }
    }

    /// The colour it's drawn in: the spool in the slot it'll print from, or what it asks for.
    private var colour: (hex: String, slot: SlotID?, spool: Spool?) {
        let plate = workshop.part.flatMap { project.plate(for: $0) }
        if let plate, let slot = SlotFit.best(for: plate, in: library.file), let spool = library.file.spool(in: slot) {
            return (spool.colorHex, slot, spool)
        }
        let asked = plate?.filaments.first?.colorHex ?? project.recipe?.colour.flatMap(Hex.normalized)
        return (asked ?? "A8A8AE", nil, nil)
    }

    private var colourWords: String? {
        let colour = self.colour
        if let slot = colour.slot, let spool = colour.spool { return "Shown in \(slot.rawValue)'s \(spool.colorName) \(spool.material)" }
        return nil
    }

    private var items: [ViewportItem] {
        guard let part = workshop.part else { return [] }
        let hex = colour.hex
        switch workshop.stage {
        case .assembly:
            return project.assembled.map { url in
                ViewportItem(url: url, colorHex: hex, ghost: url.deletingPathExtension().lastPathComponent != part.name)
            }
        default:
            return [ViewportItem(url: part.stl, colorHex: hex)]
        }
    }
}

// MARK: Pictures

private struct StudioStage: View {
    @Environment(Workshop.self) private var workshop
    var project: Project

    var body: some View {
        let shown = workshop.pictureURL.flatMap { url in project.pictures.first { $0 == url } } ?? project.pictures.first
        VStack(spacing: 0) {
            ZStack {
                Color(white: 0.12)
                if let shown, let image = NSImage(contentsOf: shown) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).padding(8)
                } else {
                    ContentUnavailableView("No pictures", systemImage: "photo",
                                           description: Text(project.targets.contains { $0.name == "picture" }
                                                             ? "make picture renders one from the scene." : "The project hasn't rendered any."))
                        .foregroundStyle(.white)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let shown {
                    HStack(spacing: 6) {
                        InspectorButton("Open", icon: "photo") { NSWorkspace.shared.open(shown) }
                        if project.targets.contains(where: { $0.name == "picture" }) {
                            InspectorButton("Render Again", icon: "camera") { workshop.make("picture") }
                                .disabled(workshop.runner.isRunning)
                        }
                    }
                    .padding(10)
                }
            }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(project.pictures, id: \.self) { url in
                        Button { workshop.pictureURL = url } label: {
                            VStack(spacing: 3) {
                                Thumbnail(url: url).frame(width: 110, height: 72).clipShape(RoundedRectangle(cornerRadius: 5))
                                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(url == shown ? Color.accentColor : .clear, lineWidth: 2))
                                Text(url.deletingPathExtension().lastPathComponent).font(.caption2).lineLimit(1).frame(width: 110)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
            }
            .frame(height: 112)
            .background(.bar)
        }
    }
}

private struct Thumbnail: View {
    var url: URL
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Color(white: 0.85)
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .task(id: url) {
            image = await Task.detached { () -> NSImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                              kCGImageSourceThumbnailMaxPixelSize: 260] as CFDictionary)
                else { return nil }
                return NSImage(cgImage: cg, size: .zero)
            }.value
        }
    }
}

// MARK: The sliced plate

private struct PlateStage: View {
    @Environment(Workshop.self) private var workshop
    var project: Project
    @State private var picture: NSImage?

    var body: some View {
        ZStack {
            Color(white: 0.11)
            if let plate = workshop.plate {
                if let picture {
                    Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit).padding(30)
                } else {
                    ProgressView().controlSize(.small)
                }
            } else {
                ContentUnavailableView {
                    Label("Not sliced yet", systemImage: "square.grid.3x3")
                } description: {
                    Text("Slicing puts it in out/print/, ready to send.")
                } actions: {
                    if let target = workshop.sliceTarget {
                        Button("Slice It (make \(target))") { workshop.make(target) }.disabled(workshop.runner.isRunning)
                    }
                }
                .foregroundStyle(.white)
            }
        }
        .overlay(alignment: .topLeading) {
            if let plate = workshop.plate {
                HStack(spacing: 6) {
                    InspectorChip(plate.name, icon: nil)
                    if let seconds = plate.seconds { InspectorChip(TimeInterval(seconds).spoken, icon: nil) }
                    if let grams = plate.grams { InspectorChip("\(Int(grams.rounded())) g", icon: nil) }
                    if plate.pauses > 0 { InspectorChip(plate.pauses == 1 ? "1 pause" : "\(plate.pauses) pauses", icon: nil) }
                    if plate.objects.count > 1 { InspectorChip(plate.objects.joined(separator: ", "), icon: nil) }
                }
                .padding(12)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let plate = workshop.plate {
                InspectorButton("Open in Bambu Studio", icon: "printer") { Opener.bambuStudio(plate.url) }
                    .padding(12)
            }
        }
        .task(id: workshop.plate?.id.path ?? "" + String(workshop.plate?.modified.timeIntervalSince1970 ?? 0)) {
            picture = nil
            guard let url = workshop.plate?.url else { return }
            picture = await Task.detached { Zip.data(url, "Metadata/plate_1.png").flatMap(NSImage.init(data:)) }.value
        }
    }
}
