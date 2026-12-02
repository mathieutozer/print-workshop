//
//  SlotsView.swift
//  Spools
//
//  The middle: the AMS's four slots and the external holder, each showing
//  what's recorded here against what the printer reads, and the jobs
//  waiting to print.
//

import SwiftUI

struct SlotsView: View {
    @Environment(Library.self) private var library

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !library.attention.isEmpty { banner }
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                    UnitPanel(title: "AMS 2 Pro · Unit \(library.reading?.unitName ?? "A")", icon: "shippingbox",
                              meta: humidity, slots: 4) {
                        ForEach(SlotID.ams) { SlotCard(slot: $0) }
                    }
                    UnitPanel(title: "External", icon: "smallcircle.filled.circle", meta: "Spool holder", slots: 1) {
                        SlotCard(slot: .ext)
                    }
                    }
                    .padding(.bottom, 4)
                }
                .scrollIndicators(.automatic)
                JobsView()
            }
            .padding(24)
        }
        .background(Color(white: 0.925))
    }

    private var humidity: String {
        guard let reading = library.reading else { return "Not read yet" }
        guard let humidity = reading.humidity else { return "Humidity unknown" }
        return "Humidity \(humidity)%" + (reading.temperature.map { " · \(Int($0.rounded())) °C" } ?? "")
    }

    private var banner: some View {
        let attention = library.attention
        let unknown = attention.filter { $0.1 == .unrecorded && library.reading?.trays[$0.0]?.known != true }.map(\.0.rawValue)
        var sentences: [String] = []
        if !unknown.isEmpty {
            sentences.append("\(unknown.joined(separator: ", ")) \(unknown.count == 1 ? "has a spool" : "have spools") the printer can't identify: drag \(unknown.count == 1 ? "it" : "each") there from the library.")
        }
        for (slot, status) in attention where !unknown.contains(slot.rawValue) {
            switch status {
            case .differs(let why): sentences.append("\(slot.rawValue) differs: \(why.prefix(1).lowercased() + why.dropFirst()).")
            case .unrecorded: sentences.append("\(slot.rawValue) has a spool in the printer that isn't recorded here.")
            default: break
            }
        }
        let text = sentences.joined(separator: " ")
        return HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.warn)
            Text(text + " Jobs could print with the wrong filament.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            Button("Use Printer's for All") { library.usePrintersForAll() }
                .disabled(!attention.contains { library.reading?.trays[$0.0]?.known == true || library.reading?.trays[$0.0]?.present == false })
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.warn.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.warn.opacity(0.35)))
    }
}

/// A unit's panel is a fixed width, so the window's columns don't keep
/// re-measuring it.
func unitWidth(slots: Int) -> CGFloat {
    CGFloat(slots) * SlotCard.width + CGFloat(slots - 1) * 12 + 32
}

struct UnitPanel<Content: View>: View {
    var title: String
    var icon: String
    var meta: String
    var slots: Int
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: icon).font(.headline)
                Spacer(minLength: 16)
                Text(meta).font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 12) { content }
        }
        .padding(16)
        .background(Color(white: 0.97), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.separator))
        .frame(width: unitWidth(slots: slots))
    }
}

struct SlotCard: View {
    @Environment(Library.self) private var library
    var slot: SlotID
    @State private var targeted = false
    static let width: CGFloat = 200

    var body: some View {
        let spool = library.file.spool(in: slot)
        let tray = library.reading?.trays[slot]
        let status = library.status(slot)
        let selected = library.selection == .slot(slot)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(slot.rawValue).font(.headline)
                Spacer()
                StatusBadge(status: status, dropping: targeted)
            }
            SpoolGraphic(hex: spool?.colorHex ?? (tray?.present == true ? tray?.colorHex.nilIfEmpty ?? "BDBDC2" : nil), size: 128)
                .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 2) {
                Text(spool.map { "\($0.filament)" } ?? (tray?.present == true ? "Not recorded" : "Nothing loaded"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(spool == nil ? .tertiary : .primary)
                Text(spool.map { [$0.brand, $0.colorName].filter { !$0.isEmpty }.joined(separator: " · ") }
                     ?? "Drag a spool here from the library")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            remaining(spool: spool, tray: tray)
            Divider()
            VStack(alignment: .leading, spacing: 7) {
                compareRow("Printer", hex: tray?.present == true ? tray?.colorHex.nilIfEmpty : nil,
                           text: printerText(tray), muted: tray?.known != true)
                compareRow("Here", hex: spool?.colorHex, text: spool?.material ?? "Empty", muted: spool == nil,
                           warn: { if case .differs = status { true } else { false } }())
            }
        }
        .padding(16)
        .frame(width: Self.width)
        .background(targeted ? Color.accentColor.opacity(0.07) : Color(white: 1), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(selected || targeted ? Color.accentColor : Color.black.opacity(0.1), lineWidth: selected || targeted ? 2 : 1))
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .modifier(DragSpool(spool: spool))
        .simultaneousGesture(TapGesture().onEnded { library.selection = .slot(slot) })
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.compactMap(UUID.init(uuidString:)).first else { return false }
            return library.load(id, into: slot)
        } isTargeted: { targeted = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(slot.rawValue), \(spool?.title ?? "empty"), \(status.title)")
    }

    private func printerText(_ tray: Tray?) -> String {
        guard let tray else { return slot.isAMS ? "Not read yet" : "Can't read it" }
        if !tray.present { return "Empty" }
        return tray.known ? tray.type : "Spool, no tag"
    }

    @ViewBuilder
    private func remaining(spool: Spool?, tray: Tray?) -> some View {
        let value = tray?.remaining ?? spool?.remaining
        VStack(spacing: 6) {
            HStack {
                Text("Remaining")
                Spacer()
                Text(value.map { "\(tray?.remaining == nil ? "~" : "")\(Int(($0 * 100).rounded()))%" } ?? "—").monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            ProgressView(value: value ?? 0)
                .progressViewStyle(.linear)
                .tint(.secondary)
                .opacity(value == nil ? 0.35 : 1)
        }
    }

    private func compareRow(_ who: String, hex: String?, text: String, muted: Bool, warn: Bool = false) -> some View {
        HStack(spacing: 8) {
            ColorDot(hex: hex)
            Text(who).foregroundStyle(.tertiary).frame(width: 44, alignment: .leading)
            Text(text)
                .fontWeight(.medium)
                .foregroundStyle(warn ? AnyShapeStyle(.warn) : muted ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .lineLimit(1)
        }
        .font(.caption)
    }
}

/// A loaded spool can be dragged out of its slot: onto another slot, or
/// back onto the library.
private struct DragSpool: ViewModifier {
    var spool: Spool?

    func body(content: Content) -> some View {
        if let spool {
            content.draggable(spool.id.uuidString) {
                HStack(spacing: 8) {
                    SpoolGraphic(hex: spool.colorHex, size: 30)
                    Text(spool.title).font(.callout.weight(.semibold))
                }
                .padding(8)
                .background(.background, in: RoundedRectangle(cornerRadius: 9))
            }
        } else {
            content
        }
    }
}

extension String {
    nonisolated var nilIfEmpty: String? { isEmpty ? nil : self }
}
