//
//  Colors.swift
//  Spools
//

import SwiftUI

nonisolated enum Hex {
    /// RRGGBB (or RRGGBBAA, the printer's) to 0…1 components; nil if it isn't hex.
    static func rgb(_ hex: String) -> (r: Double, g: Double, b: Double)? {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8, let value = UInt64(text.prefix(6), radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    static func normalized(_ hex: String) -> String? {
        guard let (r, g, b) = rgb(hex) else { return nil }
        return String(format: "%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }

    /// How far apart two colours look, roughly: 0 the same, about 100
    /// for colours anyone would call different.
    static func distance(_ a: String, _ b: String) -> Double? {
        guard let x = rgb(a), let y = rgb(b) else { return nil }
        let dr = (x.r - y.r) * 255, dg = (x.g - y.g) * 255, db = (x.b - y.b) * 255
        let mean = (x.r + y.r) * 255 / 2
        return sqrt((2 + mean / 256) * dr * dr + 4 * dg * dg + (2 + (255 - mean) / 256) * db * db) / 3
    }

    /// Close enough that it's the same spool's colour, read two ways.
    static func same(_ a: String, _ b: String) -> Bool {
        (distance(a, b) ?? .infinity) < 30
    }
}

extension Color {
    init(hex: String) {
        let (r, g, b) = Hex.rgb(hex) ?? (0.8, 0.8, 0.8)
        self.init(red: r, green: g, blue: b)
    }

    var hex: String? {
        #if os(macOS)
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        return String(format: "%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)),
                      Int(round(c.blueComponent * 255)))
        #else
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return String(format: "%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
        #endif
    }
}

extension ShapeStyle where Self == Color {
    static var ok: Color { Color(red: 0.12, green: 0.62, blue: 0.33) }
    static var warn: Color { Color(red: 0.70, green: 0.37, blue: 0.0) }
}
