//
//  InspectorView.swift
//  Spools
//
//  The right-hand side: the selected slot or spool, and its record to edit.
//

import SwiftUI

struct InspectorView: View {
    @Environment(Library.self) private var library

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch library.selection {
                case .slot(let slot): SlotInspector(slot: slot)
                case .spool(let id):
                    if let spool = library.spool(id) {
                        header(spool: spool, title: spool.title,
                               subtitle: library.file.slot(of: id).map { "In \($0.rawValue), \($0.place.lowercased())" } ?? "On the shelf")
                        SpoolEditor(id: id)
                        Button("Delete Spool", systemImage: "trash", role: .destructive) { library.delete(id) }
                    }
                case nil:
                    ContentUnavailableView("Nothing selected", systemImage: "circle.dashed",
                                           description: Text("Pick a slot or a spool to see and change its record."))
                }
            }
            .padding(22)
        }
    }
}

@ViewBuilder
private func header(spool: Spool?, title: String, subtitle: String) -> some View {
    HStack(spacing: 14) {
        SpoolGraphic(hex: spool?.colorHex, size: 52)
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title2.weight(.bold)).lineLimit(2)
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
        }
    }
}

private struct SlotInspector: View {
    @Environment(Library.self) private var library
    var slot: SlotID

    var body: some View {
        let spool = library.file.spool(in: slot)
        let tray = library.reading?.trays[slot]
        let status = library.status(slot)
        header(spool: spool, title: slot.rawValue, subtitle: slot.place)
        if status.needsAttention { callout(status: status, spool: spool, tray: tray) }
        if let spool {
            SpoolEditor(id: spool.id)
            Button("Take Out", systemImage: "arrow.uturn.left") { library.unload(spool.id) }
                .help("Back to the shelf: you've taken this spool out of \(slot.rawValue)")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Nothing is recorded in \(slot.rawValue). Drag a spool here from the library, or pick one:")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Menu("Load a Spool") {
                    ForEach(library.shelf) { candidate in
                        Button(candidate.title) { library.load(candidate.id, into: slot) }
                            .disabled(library.refusal(candidate.id, into: slot) != nil)
                    }
                    Divider()
                    Button("New Spool…") {
                        let new = library.add()
                        library.load(new.id, into: slot)
                    }
                }
                .fixedSize()
            }
        }
    }

    private func callout(status: SlotStatus, spool: Spool?, tray: Tray?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(status == .unrecorded ? "The printer has a spool here" : "The printer reads something else")
                .font(.callout.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    ColorDot(hex: tray?.colorHex.nilIfEmpty)
                    Text(tray?.tagged == true ? "Printer (RFID tag)" : "Printer").foregroundStyle(.secondary)
                    Text(tray.map { !$0.present ? "No spool" : $0.known ? "\($0.type)\($0.colorHex.isEmpty ? "" : " · #" + $0.colorHex)" : "Spool, no tag" } ?? "—")
                        .fontWeight(.semibold)
                }
                GridRow {
                    ColorDot(hex: spool?.colorHex)
                    Text("Here").foregroundStyle(.secondary)
                    Text(spool.map { "\($0.material) · #\($0.colorHex)" } ?? "Nothing recorded").fontWeight(.semibold)
                }
            }
            .font(.caption)
            if case .differs(let why) = status { Text(why + ".").font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button("Use Printer's") { library.usePrinters(slot) }
                    .buttonStyle(.borderedProminent)
                    .disabled(tray.map { $0.present && !$0.known } ?? true)
                    .help("Record what the printer reads: the spool on the shelf that matches, or a new one")
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.warn.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// A spool's record.
struct SpoolEditor: View {
    @Environment(Library.self) private var library
    var id: Spool.ID

    private var spool: Binding<Spool> {
        Binding(get: { library.spool(id) ?? { var blank = Spool(); blank.id = id; return blank }() }, set: { library.update($0) })
    }

    var body: some View {
        let spool = spool
        VStack(alignment: .leading, spacing: 14) {
            field("Material") {
                Picker("Material", selection: spool.material) {
                    ForEach(Materials.common + (Materials.common.contains(spool.wrappedValue.material) ? [] : [spool.wrappedValue.material]),
                            id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
            HStack(spacing: 10) {
                field("Filament") { TextField("PLA Basic", text: spool.filament) }
                field("Brand") { TextField("Bambu Lab", text: spool.brand) }
            }
            field("Colour") {
                VStack(alignment: .leading, spacing: 8) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 24, maximum: 30), spacing: 7)], alignment: .leading, spacing: 7) {
                        ForEach(Materials.swatches, id: \.self) { hex in
                            Button { spool.wrappedValue.colorHex = hex } label: {
                                ColorDot(hex: hex, size: 22)
                                    .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: hex == spool.wrappedValue.colorHex ? 2.5 : 0).padding(-3))
                            }
                            .buttonStyle(.plain)
                        }
                        ColorPicker("Other colour", selection: Binding(
                            get: { Color(hex: spool.wrappedValue.colorHex) },
                            set: { if let hex = $0.hex { spool.wrappedValue.colorHex = hex } }), supportsOpacity: false)
                            .labelsHidden()
                    }
                    HStack(spacing: 8) {
                        TextField("Name", text: spool.colorName)
                        TextField("Hex", text: Binding(
                            get: { spool.wrappedValue.colorHex },
                            set: { if let hex = Hex.normalized($0) { spool.wrappedValue.colorHex = hex } }))
                            .font(.body.monospaced())
                            .frame(width: 90)
                    }
                }
            }
            field("Slicer profile") {
                HStack {
                    TextField("Bambu PLA Basic @BBL P2S", text: spool.profile)
                    Menu {
                        ForEach(Profiles.filaments(for: spool.wrappedValue.material), id: \.self) { name in
                            Button(name) { spool.wrappedValue.profile = name }
                        }
                    } label: { Image(systemName: "chevron.up.chevron.down") }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                }
                Text("What make print slices with when a job uses this spool.").font(.caption).foregroundStyle(.tertiary)
            }
            HStack(spacing: 10) {
                field("Nozzle °C") {
                    HStack(spacing: 4) {
                        TextField("Min", value: spool.nozzleMin, format: .number)
                        Text("–")
                        TextField("Max", value: spool.nozzleMax, format: .number)
                    }
                }
                field("Spool g") { TextField("1000", value: spool.weightGrams, format: .number) }
            }
            field("Remaining: \(Int((spool.wrappedValue.remaining * 100).rounded()))%") {
                Slider(value: spool.remaining, in: 0...1)
            }
            Toggle("External holder only (can't feed through the AMS)", isOn: spool.externalOnly)
                .fixedSize(horizontal: false, vertical: true)
            field("Notes") { TextField("Where it's kept, when it was dried…", text: spool.notes, axis: .vertical) }
        }
        .textFieldStyle(.roundedBorder)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Bambu Studio's own filament profiles for the P2S, to pick from.
nonisolated enum Profiles {
    static let all: [String] = {
        #if os(macOS)
        let folder = URL(filePath: "/Applications/BambuStudio.app/Contents/Resources/profiles/BBL/filament")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix("@BBL P2S.json") }.map { String($0.dropLast(5)) }.sorted()
        #else
        return []
        #endif
    }()

    static func filaments(for material: String) -> [String] {
        let family = Materials.family(material)
        let matching = all.filter { $0.uppercased().contains(" \(family)") || $0.uppercased().hasPrefix(family) }
        return matching.isEmpty ? all : matching
    }
}
