//
//  LibraryView.swift
//  Spools
//
//  The sidebar: every spool you have, those in the printer and those on
//  the shelf. Drag one onto a slot when you load it, and back here when
//  you take it out.
//

import SwiftUI

struct LibraryView: View {
    @Environment(Library.self) private var library
    @State private var search = ""
    @State private var material: String?
    @State private var dropping = false

    private func shown(_ spool: Spool) -> Bool {
        if let material, Materials.family(spool.material) != material { return false }
        guard !search.isEmpty else { return true }
        return [spool.material, spool.filament, spool.brand, spool.colorName]
            .contains { $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        @Bindable var library = library
        let loaded = library.loaded.filter { shown($0.1) }
        let shelf = library.shelf.filter(shown)
        VStack(spacing: 0) {
            filters
            List(selection: $library.selection) {
                Section {
                    ForEach(loaded, id: \.1.id) { slot, spool in
                        LibraryRow(spool: spool, slot: slot)
                            .tag(Selection.spool(spool.id))
                    }
                } header: {
                    header("In the printer", count: loaded.count)
                }
                Section {
                    ForEach(shelf) { spool in
                        LibraryRow(spool: spool, slot: nil)
                            .tag(Selection.spool(spool.id))
                    }
                    if library.file.spools.isEmpty {
                        Text("No spools yet. Add the ones you have with + Spool.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    }
                } header: {
                    header("On the shelf", count: shelf.count)
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if dropping {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
            .dropDestination(for: String.self) { ids, _ in
                let found = ids.compactMap { UUID(uuidString: $0) }.filter { library.spool($0) != nil }
                found.forEach(library.unload)
                return !found.isEmpty
            } isTargeted: { dropping = $0 }
            Label("Drag a spool onto a slot when you load it, and back here when you take it out.", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                .padding(10)
        }
        .searchable(text: $search, placement: .sidebar, prompt: "Colour, material, brand")
        .toolbar {
            ToolbarItem {
                Button("Add Spool", systemImage: "plus") { library.add() }
                    .help("Add a spool to the library")
            }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                filter("All", nil)
                ForEach(["PLA", "PETG", "TPU", "ASA", "ABS"], id: \.self) { filter($0, $0) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    private func filter(_ title: String, _ value: String?) -> some View {
        let on = material == value
        return Button(title) { material = value }
            .buttonStyle(.plain)
            .font(.caption.weight(.semibold))
            .foregroundStyle(on ? Color.white : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.background), in: Capsule())
            .overlay(Capsule().strokeBorder(.separator, lineWidth: on ? 0 : 1))
    }

    private func header(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text("\(count)").monospacedDigit()
        }
    }
}

struct LibraryRow: View {
    var spool: Spool
    var slot: SlotID?

    var body: some View {
        HStack(spacing: 10) {
            SpoolGraphic(hex: spool.colorHex, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(spool.title).font(.callout.weight(.semibold)).lineLimit(1)
                Text(spool.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let slot {
                Chip(text: slot.rawValue, icon: "printer", tint: .accentColor)
            } else if spool.externalOnly {
                Chip(text: "EXT only", icon: "info.circle", tint: .warn)
            } else if spool.isLow {
                Chip(text: "Low", icon: "battery.25", tint: .warn)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .draggable(spool.id.uuidString) {
            HStack(spacing: 8) {
                SpoolGraphic(hex: spool.colorHex, size: 30)
                Text(spool.title).font(.callout.weight(.semibold))
            }
            .padding(8)
            .background(.background, in: RoundedRectangle(cornerRadius: 9))
        }
        .help(spool.notes.isEmpty ? spool.title : spool.notes)
    }
}
