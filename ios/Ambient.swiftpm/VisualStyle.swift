import Foundation

enum VisualStyle: String, CaseIterable, Identifiable {
    case drift, pulse, waves, halo

    var id: String { rawValue }

    var name: String {
        switch self {
        case .drift: return "Mgła"
        case .pulse: return "Puls"
        case .waves: return "Fale"
        case .halo: return "Halo"
        }
    }

    /// Genre (from Shazam) decides first; without it, tempo and energy decide.
    static func pick(genres: [String], bpm: Float, energy: Float) -> VisualStyle {
        let g = genres.joined(separator: " ").lowercased()
        func has(_ keys: [String]) -> Bool { keys.contains { g.contains($0) } }

        if !g.isEmpty {
            if has(["electronic", "dance", "house", "techno", "trance", "edm", "drum", "dubstep", "electro"]) { return .waves }
            if has(["rock", "metal", "punk", "alternative", "indie", "grunge"]) { return .halo }
            if has(["hip-hop", "hip hop", "rap", "r&b", "soul", "funk", "pop", "reggaeton", "latin"]) { return .pulse }
            if has(["jazz", "ambient", "classical", "lo-fi", "lofi", "acoustic", "folk", "chill",
                    "new age", "singer", "instrumental", "soundtrack", "blues"]) { return .drift }
        }

        if bpm == 0 || energy < 0.22 { return .drift }
        if bpm >= 118 && energy > 0.42 { return .waves }
        if energy > 0.55 { return .halo }
        return .pulse
    }
}
