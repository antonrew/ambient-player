import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var engine: AmbientEngine
    @Environment(\.dismiss) private var dismiss

    @AppStorage("style") private var styleChoice = "auto"
    @AppStorage("showClock") private var showClock = true
    @AppStorage("showTrack") private var showTrack = true
    @AppStorage("showCover") private var showCover = true
    @AppStorage("use24h") private var use24h = true
    @AppStorage("sensitivity") private var sensitivity = 1.0
    @AppStorage("recognition") private var recognitionOn = true

    var body: some View {
        NavigationStack {
            Form {
                Section("Wygląd") {
                    Picker("Styl", selection: $styleChoice) {
                        Text("Automatyczny").tag("auto")
                        ForEach(VisualStyle.allCases) { style in
                            Text(style.name).tag(style.rawValue)
                        }
                    }
                    Toggle("Zegar", isOn: $showClock)
                    Toggle("Format 24-godzinny", isOn: $use24h)
                    Toggle("Tytuł i wykonawca", isOn: $showTrack)
                    Toggle("Okładka albumu", isOn: $showCover)
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Czułość: \(Int((sensitivity * 100).rounded()))%")
                        Slider(value: $sensitivity, in: 0.5...2)
                    }
                } header: {
                    Text("Dźwięk")
                } footer: {
                    Text("Mikrofon musi słyszeć muzykę: graj z głośnika iPada albo głośnika obok. Przy słuchawkach wizualizacje nie zareagują.")
                }

                Section {
                    Toggle("Rozpoznawaj utwory (Shazam)", isOn: $recognitionOn)
                    LabeledContent("Status", value: recognitionStatus)
                } header: {
                    Text("Rozpoznawanie")
                } footer: {
                    if engine.recognition == .unavailable {
                        Text("Shazam nie odpowiada tej aplikacji. Trzeba włączyć usługę ShazamKit dla identyfikatora aplikacji w panelu Apple Developer (płatne konto). Do tego czasu wizualizacje działają na samym dźwięku.")
                    } else {
                        Text("Rozpoznany utwór daje okładkę, kolory z okładki i styl dobrany do gatunku.")
                    }
                }

                Section("Teraz") {
                    LabeledContent("Mikrofon", value: micStatus)
                    LabeledContent("Tempo", value: engine.bpm > 0 ? "\(engine.bpm) BPM" : "—")
                    LabeledContent("Styl automatyczny", value: engine.autoStyle.name)
                    if let song = engine.song {
                        LabeledContent("Utwór", value: song.artist.isEmpty ? song.title : "\(song.artist) – \(song.title)")
                    }
                }
            }
            .navigationTitle("Ustawienia")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gotowe") { dismiss() }
                }
            }
        }
    }

    private var recognitionStatus: String {
        switch engine.recognition {
        case .off: return "Wyłączone"
        case .listening: return engine.song == nil ? "Nasłuchuje" : "Działa"
        case .unavailable: return "Niedostępne"
        }
    }

    private var micStatus: String {
        switch engine.micState {
        case .idle: return "Uruchamianie"
        case .denied: return "Brak zgody"
        case .running: return engine.analyzer.isSilent ? "Cisza" : "Słyszy muzykę"
        case .failed: return "Błąd"
        }
    }
}
