import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject private var engine: AmbientEngine

    @AppStorage("style") private var styleChoice = "auto"
    @AppStorage("showClock") private var showClock = true
    @AppStorage("showTrack") private var showTrack = true
    @AppStorage("showCover") private var showCover = true
    @AppStorage("use24h") private var use24h = true
    @AppStorage("sensitivity") private var sensitivity = 1.0
    @AppStorage("recognition") private var recognitionOn = true

    @State private var controlsVisible = true
    @State private var hideWork: DispatchWorkItem?
    @State private var showSettings = false

    private var activeStyle: VisualStyle {
        VisualStyle(rawValue: styleChoice) ?? engine.autoStyle
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let landscape = w > h
            let cover: UIImage? = showCover ? engine.artwork : nil
            let side: CGFloat = landscape ? min(h * 0.6, w * 0.38) : min(w * 0.62, h * 0.4)
            let focus: CGPoint = cover == nil
                ? CGPoint(x: 0.5, y: 0.5)
                : (landscape ? CGPoint(x: (w * 0.07 + side / 2) / w, y: 0.5) : CGPoint(x: 0.5, y: 0.34))

            ZStack {
                VisualizerView(style: activeStyle, focus: focus, focusSize: cover == nil ? 0 : side)

                if landscape {
                    HStack(spacing: w * 0.05) {
                        if let cover {
                            CoverView(image: cover, side: side)
                        }
                        info(alignment: cover == nil ? .center : .leading, landscape: true, w: w, h: h)
                            .frame(maxWidth: .infinity, alignment: cover == nil ? .center : .leading)
                    }
                    .padding(.horizontal, w * 0.07)
                    .frame(width: w, height: h)
                } else {
                    VStack(spacing: 28) {
                        if let cover {
                            Spacer().frame(height: max(0, h * 0.34 - side / 2 - 28))
                            CoverView(image: cover, side: side)
                            info(alignment: .center, landscape: false, w: w, h: h)
                            Spacer(minLength: 0)
                        } else {
                            info(alignment: .center, landscape: false, w: w, h: h)
                        }
                    }
                    .padding(.horizontal, w * 0.08)
                    .frame(width: w, height: h)
                }
            }
            .animation(.easeInOut(duration: 0.9), value: engine.song?.id)
            .animation(.easeInOut(duration: 0.9), value: engine.artwork == nil)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { toggleControls() }
        .overlay(alignment: .topTrailing) { controls }
        .overlay {
            if engine.micState == .denied { DeniedView() }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView().environmentObject(engine)
        }
        .onAppear {
            engine.analyzer.setGain(Float(sensitivity))
            engine.recognitionEnabled = recognitionOn
            scheduleHide()
        }
        .onChange(of: sensitivity) { value in engine.analyzer.setGain(Float(value)) }
        .onChange(of: recognitionOn) { value in engine.recognitionEnabled = value }
    }

    // MARK: clock and track

    @ViewBuilder
    private func info(alignment: HorizontalAlignment, landscape: Bool, w: CGFloat, h: CGFloat) -> some View {
        let clockSize: CGFloat = landscape ? min(h * 0.17, 160) : min(w * 0.2, 150)
        let titleSize: CGFloat = landscape ? min(h * 0.042, 38) : min(w * 0.05, 34)
        let textAlign: TextAlignment = alignment == .center ? .center : .leading

        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            VStack(alignment: alignment, spacing: 10) {
                if showClock {
                    Text(Self.time(timeline.date, h24: use24h))
                        .font(.system(size: clockSize, weight: .ultraLight))
                        .monospacedDigit()
                    Text(Self.day.string(from: timeline.date))
                        .font(.system(size: max(15, clockSize * 0.14), weight: .light))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.bottom, showTrack ? clockSize * 0.18 : 0)
                }
                if showTrack {
                    if let song = engine.song {
                        Text(song.title)
                            .font(.system(size: titleSize, weight: .semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(textAlign)
                        Text(song.artist)
                            .font(.system(size: titleSize * 0.62, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    } else if let status = statusText(silent: engine.analyzer.isSilent) {
                        Text(status)
                            .font(.system(size: max(14, titleSize * 0.5), weight: .regular))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 16, y: 4)
        }
    }

    private func statusText(silent: Bool) -> String? {
        switch engine.micState {
        case .idle: return "Uruchamiam mikrofon…"
        case .denied: return nil
        case .failed(let message): return "Mikrofon niedostępny: \(message)"
        case .running:
            if silent { return "Czekam na muzykę…" }
            return engine.recognition == .listening ? "Słucham…" : nil
        }
    }

    private static let clock24: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()
    private static let clock12: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "h:mm"; return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEEEdMMMM"); return f
    }()

    private static func time(_ date: Date, h24: Bool) -> String {
        (h24 ? clock24 : clock12).string(from: date)
    }

    // MARK: controls

    private var controls: some View {
        HStack(spacing: 12) {
            Menu {
                Picker("Styl", selection: $styleChoice) {
                    Text("Auto · \(engine.autoStyle.name)").tag("auto")
                    ForEach(VisualStyle.allCases) { style in
                        Text(style.name).tag(style.rawValue)
                    }
                }
            } label: {
                roundIcon("paintpalette")
            }
            Button { showSettings = true } label: {
                roundIcon("gearshape")
            }
        }
        .padding(20)
        .opacity(controlsVisible ? 1 : 0)
        .allowsHitTesting(controlsVisible)
        .animation(.easeInOut(duration: 0.4), value: controlsVisible)
    }

    private func roundIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 48, height: 48)
            .background(.ultraThinMaterial, in: Circle())
    }

    private func toggleControls() {
        controlsVisible.toggle()
        if controlsVisible { scheduleHide() }
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { controlsVisible = false }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }
}

struct CoverView: View {
    let image: UIImage
    let side: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.045, style: .continuous)
        Image(uiImage: image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay(shape.stroke(.white.opacity(0.08), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 40, y: 24)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
}

struct DeniedView: View {
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "mic.slash")
                .font(.system(size: 44, weight: .light))
            Text("Ambient potrzebuje mikrofonu")
                .font(.title2.weight(.semibold))
            Text("Bez niego nie usłyszy muzyki, więc wizualizacje nie będą reagować. Włącz mikrofon dla tej aplikacji w Ustawieniach.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.7))
            Button("Otwórz Ustawienia") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.white)
            .foregroundStyle(.black)
        }
        .foregroundStyle(.white)
        .padding(32)
        .frame(maxWidth: 460)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(24)
    }
}
