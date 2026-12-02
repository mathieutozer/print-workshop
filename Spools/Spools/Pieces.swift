//
//  Pieces.swift
//  Spools
//
//  The small drawn parts: a spool, a status badge, a dot of colour.
//

import SwiftUI

/// A spool seen from the side: its flange, the filament wound on it in its
/// colour, and the hub. With no colour, an empty slot.
struct SpoolGraphic: View {
    var hex: String?
    var size: CGFloat
    var faded = false

    var body: some View {
        ZStack {
            Circle().fill(Color(white: 0.17))
            Circle()
                .inset(by: size * 0.047)
                .fill(hex.map { Color(hex: $0).opacity(faded ? 0.4 : 1) } ?? Color(white: 0.93))
            Circle()
                .fill(Color(white: 0.96))
                .overlay(Circle().strokeBorder(.black.opacity(0.15)))
                .frame(width: size * 0.33)
            Circle().fill(Color(white: 0.17)).frame(width: size * 0.125)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct ColorDot: View {
    var hex: String?
    var size: CGFloat = 12

    var body: some View {
        Circle()
            .fill(hex.map { Color(hex: $0) } ?? .clear)
            .overlay(Circle().strokeBorder(.black.opacity(hex == nil ? 0.25 : 0.15)))
            .frame(width: size, height: size)
    }
}

struct StatusBadge: View {
    var status: SlotStatus
    var dropping = false

    private var tint: Color {
        if dropping { return .accentColor }
        switch status {
        case .matches: return .ok
        case .differs, .unrecorded: return .warn
        case .setByHand: return .accentColor
        case .empty: return .secondary
        }
    }

    private var icon: String {
        if dropping { return "arrow.down.circle" }
        switch status {
        case .matches: return "checkmark"
        case .differs, .unrecorded: return "exclamationmark.triangle"
        case .setByHand: return "pencil"
        case .empty: return "circle"
        }
    }

    var body: some View {
        Label(dropping ? "Drop to load" : status.title, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.13), in: Capsule())
            .labelStyle(.titleAndIcon)
            .imageScale(.small)
    }
}

struct Chip: View {
    var text: String
    var icon: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).imageScale(.small) }
            Text(text)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(tint.opacity(0.12), in: Capsule())
    }
}

extension Spool {
    var summary: String {
        var parts = [brand].filter { !$0.isEmpty }
        parts.append(weightGrams >= 1000 ? "\(weightGrams / 1000) kg" : "\(weightGrams) g")
        parts.append("\(Int((remaining * 100).rounded()))%")
        return parts.joined(separator: " · ")
    }

    var isLow: Bool { remaining < 0.15 }
}
