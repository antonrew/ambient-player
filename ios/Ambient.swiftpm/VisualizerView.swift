import QuartzCore
import SwiftUI
import UIKit

/// Full-screen visuals drawn every frame from the latest audio snapshot.
struct VisualizerView: View {
    let style: VisualStyle
    let focus: CGPoint        // unit point the visuals gather around (the cover, or the clock)
    let focusSize: CGFloat    // cover size in points; 0 without a cover

    @EnvironmentObject private var engine: AmbientEngine
    @State private var state = VisualState()
    private static let grain = GrainImage.make()

    var body: some View {
        let analyzer = engine.analyzer
        let artPalette = engine.artworkPalette
        let st = state
        let style = self.style, focus = self.focus, focusSize = self.focusSize

        TimelineView(.animation) { timeline in
            Canvas { ctx, size in
                Renderer.draw(&ctx, size: size,
                              time: timeline.date.timeIntervalSinceReferenceDate,
                              state: st, audio: analyzer.snapshot(), artPalette: artPalette,
                              style: style, focus: focus, focusSize: focusSize)
            }
        }
        .overlay(
            Image(uiImage: Self.grain)
                .resizable(resizingMode: .tile)
                .opacity(0.07)
                .blendMode(.overlay)
                .allowsHitTesting(false)
        )
        .ignoresSafeArea()
    }
}

/// Values that persist between frames (smoothing, rings, crossfades).
final class VisualState {
    struct Ring { var born: Double; var strength: Double }

    var palette = Palette.night
    var current: VisualStyle?
    var previous: VisualStyle?
    var blend: Double = 1
    var lastTime: Double = 0
    var phase: Double = 0
    var level: Double = 0
    var bass: Double = 0
    var bands = [Double](repeating: 0, count: AudioAnalyzer.bandCount)
    var brightness: Double = 0.4
    var energy: Double = 0.3
    var lastBeat: CFTimeInterval = 0
    var rings: [Ring] = []
    var focus = CGPoint(x: 0.5, y: 0.5)
    var focusSize: Double = 0
}

struct RenderFrame {
    let size: CGSize
    let center: CGPoint
    let focusSize: CGFloat
    let t: Double
    let kick: Double  // 1 right on a beat, decaying to 0

    var m: CGFloat { min(size.width, size.height) }
    /// Radius the rings and halo start from: just outside the cover, or around the clock.
    var base: CGFloat { max(m * 0.15, focusSize * 0.6) }
}

enum Renderer {
    static func draw(_ ctx: inout GraphicsContext, size: CGSize, time t: Double, state s: VisualState,
                     audio a: AudioSnapshot, artPalette: Palette?, style: VisualStyle,
                     focus: CGPoint, focusSize: CGFloat) {
        let dt = s.lastTime == 0 ? 1.0 / 60 : max(0, min(0.1, t - s.lastTime))
        s.lastTime = t
        func ease(_ cur: Double, _ target: Double, _ rate: Double) -> Double {
            cur + (target - cur) * min(1, dt * rate)
        }

        // Smooth the audio once more at display rate.
        let silent = a.silentSince != nil
        s.level = ease(s.level, Double(a.level), 10)
        s.bass = ease(s.bass, Double(a.bass), 14)
        for i in 0..<min(s.bands.count, a.bands.count) {
            s.bands[i] = ease(s.bands[i], Double(a.bands[i]), 16)
        }
        if !silent {
            s.brightness = ease(s.brightness, Double(a.brightness), 0.25)
            s.energy = ease(s.energy, Double(a.level), 0.3)
        }
        s.phase += dt * (0.12 + s.level * 0.5)
        s.focus = CGPoint(x: ease(Double(s.focus.x), Double(focus.x), 2),
                          y: ease(Double(s.focus.y), Double(focus.y), 2))
        s.focusSize = ease(s.focusSize, Double(focusSize), 2)

        // Each new beat launches a ring.
        if a.lastBeat > s.lastBeat {
            s.lastBeat = a.lastBeat
            if !silent { s.rings.append(.init(born: t, strength: Double(a.beatStrength))) }
        }
        s.rings.removeAll { t - $0.born > 2.6 }
        let kick = silent ? 0 : exp(-(CACurrentMediaTime() - a.lastBeat) * 5)

        // Colours glide towards the cover's palette, or the sound's.
        let target = artPalette ?? Palette.fromAudio(brightness: s.brightness, energy: s.energy)
        s.palette = s.palette.mixed(target, min(1, dt * 0.9))

        // Crossfade between styles over 2.5 s.
        if s.current != style {
            s.previous = s.current
            s.current = style
            s.blend = s.previous == nil ? 1 : 0
        }
        s.blend = min(1, s.blend + dt / 2.5)

        let p = s.palette
        ctx.fill(Path(CGRect(origin: .zero, size: size)),
                 with: .linearGradient(Gradient(colors: [p.base.color, p.base.mixed(p.secondary, 0.22).color]),
                                       startPoint: .zero,
                                       endPoint: CGPoint(x: size.width, y: size.height)))

        let f = RenderFrame(size: size,
                            center: CGPoint(x: s.focus.x * size.width, y: s.focus.y * size.height),
                            focusSize: CGFloat(s.focusSize), t: t, kick: kick)
        if let prev = s.previous, s.blend < 1 {
            var fading = ctx
            fading.opacity = 1 - s.blend
            render(prev, fading, f, s)
        }
        var main = ctx
        main.opacity = s.blend
        render(style, main, f, s)
    }

    static func render(_ style: VisualStyle, _ ctx: GraphicsContext, _ f: RenderFrame, _ s: VisualState) {
        switch style {
        case .drift:
            drift(ctx, f, s, alpha: 1)
        case .pulse:
            drift(ctx, f, s, alpha: 0.55)
            pulse(ctx, f, s)
        case .waves:
            drift(ctx, f, s, alpha: 0.4)
            waves(ctx, f, s)
        case .halo:
            drift(ctx, f, s, alpha: 0.45)
            halo(ctx, f, s)
        }
    }

    /// Mgła: large soft colour clouds wandering slowly, breathing with loudness.
    static func drift(_ ctx: GraphicsContext, _ f: RenderFrame, _ s: VisualState, alpha: Double) {
        var c = ctx
        c.blendMode = .screen
        let p = s.palette
        let colors = [p.primary, p.secondary, p.accent, p.primary.mixed(p.accent, 0.5), p.secondary.mixed(p.primary, 0.5)]
        let w = Double(f.size.width), h = Double(f.size.height), m = Double(f.m)
        for i in 0..<colors.count {
            let k = Double(i)
            let x = w * (0.5 + 0.4 * sin(s.phase * (0.23 + k * 0.06) + k * 1.9))
            let y = h * (0.5 + 0.36 * cos(s.phase * (0.19 + k * 0.05) + k * 2.7))
            let r = m * (0.42 + 0.1 * sin(s.phase * 0.4 + k)) * (1 + s.level * 0.25 + f.kick * 0.05)
            glow(&c, CGPoint(x: x, y: y), CGFloat(r), colors[i], alpha * (0.5 + s.level * 0.3))
        }
    }

    /// Puls: a glowing core that swells with the bass, and a ring on every beat.
    static func pulse(_ ctx: GraphicsContext, _ f: RenderFrame, _ s: VisualState) {
        var c = ctx
        c.blendMode = .plusLighter
        let p = s.palette
        glow(&c, f.center, f.base * CGFloat(1.1 + s.bass * 0.9 + f.kick * 0.35), p.accent, 0.3 + s.bass * 0.35)
        for ring in s.rings {
            let life = (f.t - ring.born) / 2.6
            let r = f.base * CGFloat(1 + life * 2.4)
            let a = pow(1 - life, 2) * (0.25 + ring.strength * 0.5)
            let col = p.primary.mixed(p.accent, life)
            c.stroke(Path(ellipseIn: CGRect(x: f.center.x - r, y: f.center.y - r, width: 2 * r, height: 2 * r)),
                     with: .color(col.color.opacity(a)),
                     lineWidth: CGFloat(1.5 + 5 * (1 - life)))
        }
    }

    /// Fale: glowing lines, each listening to a slice of the spectrum (bass at the bottom).
    static func waves(_ ctx: GraphicsContext, _ f: RenderFrame, _ s: VisualState) {
        var c = ctx
        c.blendMode = .plusLighter
        let p = s.palette
        let w = f.size.width, h = f.size.height
        let lines = 7, n = s.bands.count
        for i in 0..<lines {
            let k = Double(i)
            let li = k / Double(lines - 1)
            let b0 = Int((1 - li) * Double(n - 4))
            var e = 0.0
            for j in b0..<min(n, b0 + 4) { e += s.bands[j] }
            e /= 4
            let yBase = h * CGFloat(0.28 + li * 0.44)
            let amp = h * CGFloat(0.02 + e * 0.11 + f.kick * 0.015)
            var path = Path()
            let steps = 90
            for x in 0...steps {
                let u = Double(x) / Double(steps)
                let envelope = sin(u * .pi)
                let wave = sin(u * (5 + k) + s.phase * (1.4 + k * 0.25) + k) * 0.7
                         + sin(u * (11 + k * 2) - s.phase * 2.1) * 0.3
                let pt = CGPoint(x: w * CGFloat(u), y: yBase + amp * CGFloat(envelope * wave))
                if x == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            let col = p.primary.mixed(p.accent, li)
            c.stroke(path, with: .color(col.color.opacity(0.1 + e * 0.15)),
                     style: StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round))
            c.stroke(path, with: .color(col.color.opacity(0.55 + e * 0.4)),
                     style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
    }

    /// Halo: a slowly turning ring of spectrum bars around the cover or the clock.
    static func halo(_ ctx: GraphicsContext, _ f: RenderFrame, _ s: VisualState) {
        var c = ctx
        c.blendMode = .plusLighter
        let p = s.palette
        let n = s.bands.count, count = n * 2
        let r0 = f.base * CGFloat(1 + f.kick * 0.04)
        glow(&c, f.center, r0 * CGFloat(1.25 + s.bass * 0.4), p.secondary, 0.22 + s.bass * 0.25)
        let rotation = s.phase * 0.08 - .pi / 2
        let lineWidth = max(2, f.m * 0.006)
        for i in 0..<count {
            let bi = i < n ? i : count - 1 - i   // mirrored, so the ring is symmetric
            let v = s.bands[bi]
            let angle = Double(i) / Double(count) * 2 * .pi + rotation
            let dir = CGPoint(x: cos(angle), y: sin(angle))
            let len = f.m * CGFloat(0.015 + v * 0.17)
            let a = CGPoint(x: f.center.x + dir.x * r0, y: f.center.y + dir.y * r0)
            let b = CGPoint(x: a.x + dir.x * len, y: a.y + dir.y * len)
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            let col = p.primary.mixed(p.accent, Double(bi) / Double(n))
            c.stroke(path, with: .color(col.color.opacity(0.45 + v * 0.5)),
                     style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        }
    }

    static func glow(_ c: inout GraphicsContext, _ center: CGPoint, _ r: CGFloat, _ col: RGB, _ a: Double) {
        guard r > 1, a > 0.005 else { return }
        let g = Gradient(stops: [
            .init(color: col.color.opacity(a), location: 0),
            .init(color: col.color.opacity(a * 0.4), location: 0.45),
            .init(color: col.color.opacity(0), location: 1)
        ])
        c.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
               with: .radialGradient(g, center: center, startRadius: 0, endRadius: r))
    }
}

/// A small tile of random noise laid over everything for a film-grain feel.
enum GrainImage {
    static func make(side: Int = 160) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { ctx in
            for y in 0..<side {
                for x in 0..<side {
                    UIColor(white: CGFloat.random(in: 0...1), alpha: 1).setFill()
                    ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }
}
