import SwiftUI
import UIKit

struct RGB: Equatable {
    var r: Double, g: Double, b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    var color: Color { Color(red: r, green: g, blue: b) }

    func mixed(_ o: RGB, _ t: Double) -> RGB {
        RGB(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t)
    }

    static func fromHSV(_ h: Double, _ s: Double, _ v: Double) -> RGB {
        let hh = (h - floor(h)) * 6
        let f = hh - floor(hh)
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        switch Int(hh) % 6 {
        case 0: return RGB(v, t, p)
        case 1: return RGB(q, v, p)
        case 2: return RGB(p, v, t)
        case 3: return RGB(p, q, v)
        case 4: return RGB(t, p, v)
        default: return RGB(v, p, q)
        }
    }

    var hsv: (h: Double, s: Double, v: Double) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h = 0.0
        if d > 1e-6 {
            if mx == r { h = (g - b) / d + (g < b ? 6 : 0) }
            else if mx == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h /= 6
        }
        return (h, mx == 0 ? 0 : d / mx, mx)
    }
}

struct Palette: Equatable {
    var base: RGB        // deep background
    var primary: RGB
    var secondary: RGB
    var accent: RGB

    func mixed(_ o: Palette, _ t: Double) -> Palette {
        Palette(base: base.mixed(o.base, t),
                primary: primary.mixed(o.primary, t),
                secondary: secondary.mixed(o.secondary, t),
                accent: accent.mixed(o.accent, t))
    }

    static let night = Palette(base: RGB(0.035, 0.03, 0.06),
                               primary: .fromHSV(0.75, 0.55, 0.85),
                               secondary: .fromHSV(0.62, 0.6, 0.7),
                               accent: .fromHSV(0.05, 0.6, 1))

    /// Colours from the sound alone: dark, bassy music → amber/red,
    /// bright, airy music → violet and blue (the hue path skips green).
    static func fromAudio(brightness: Double, energy: Double) -> Palette {
        var h = 0.08 - min(1, max(0, brightness)) * 0.53
        if h < 0 { h += 1 }
        let e = min(1, max(0, energy))
        return Palette(base: .fromHSV(h, 0.55, 0.07),
                       primary: .fromHSV(h, 0.5 + e * 0.3, 0.92),
                       secondary: .fromHSV(h - 0.09, 0.6, 0.72),
                       accent: .fromHSV(h + 0.11, 0.45 + e * 0.25, 1))
    }

    /// Colours from album artwork: the dominant hue, a second distinct hue,
    /// and the most vivid pixel as the accent.
    static func from(image: UIImage) -> Palette? {
        guard let cg = image.cgImage else { return nil }
        let side = 24
        var px = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: side, height: side,
                                      bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }

        var bins = [(w: Double, r: Double, g: Double, b: Double)](repeating: (0, 0, 0, 0), count: 12)
        var chroma = 0.0
        var best: (score: Double, c: RGB) = (-1, RGB(1, 1, 1))
        for i in stride(from: 0, to: px.count, by: 4) {
            let c = RGB(Double(px[i]) / 255, Double(px[i + 1]) / 255, Double(px[i + 2]) / 255)
            let (h, s, v) = c.hsv
            if s < 0.15 || v < 0.15 { continue }
            let w = s * v
            chroma += w
            let k = min(11, Int(h * 12))
            bins[k].w += w
            bins[k].r += c.r * w
            bins[k].g += c.g * w
            bins[k].b += c.b * w
            let score = s * s * v
            if score > best.score { best = (score, c) }
        }

        if chroma < 3 {
            // Black-and-white cover: keep it monochrome.
            return Palette(base: RGB(0.04, 0.04, 0.045), primary: RGB(0.78, 0.78, 0.8),
                           secondary: RGB(0.42, 0.42, 0.46), accent: RGB(0.95, 0.95, 0.97))
        }

        let order = bins.indices.sorted { bins[$0].w > bins[$1].w }
        func average(_ k: Int) -> RGB {
            let b = bins[k]
            return RGB(b.r / b.w, b.g / b.w, b.b / b.w)
        }
        let first = order[0]
        let second = order.first { k in
            let d = abs(k - first)
            return bins[k].w > 0 && min(d, 12 - d) >= 2
        }
        let primary = vivid(average(first))
        let ph = primary.hsv
        let secondary = second.map { vivid(average($0)) } ?? .fromHSV(ph.h - 0.08, ph.s, ph.v * 0.85)
        let accent = vivid(best.c, minV: 0.95)
        return Palette(base: .fromHSV(ph.h, min(0.6, ph.s), 0.08),
                       primary: primary, secondary: secondary, accent: accent)
    }

    private static func vivid(_ c: RGB, minV: Double = 0.85) -> RGB {
        let x = c.hsv
        return .fromHSV(x.h, max(0.45, min(0.9, x.s)), max(minV, x.v))
    }
}
