# Ambient

Two ways to turn an iPad into an aesthetic music display.

| | Web player (`index.html`) | iPad app (`ios/Ambient.swiftpm`) |
|---|---|---|
| Plays music | Itself, via a YouTube embed | No: YouTube Music (or anything) plays, the app listens |
| Reacts to the beat | No (decorative bars) | Yes, live from the microphone |
| Knows the song | Yes, from the playlist | Only with ShazamKit enabled (paid Apple Developer account) |
| Ads | Unless Safari passes your Premium sign-in | None: you use the real YouTube Music app |

Live web player: https://antonrew.github.io/ambient-player/

---

## iPad app: Ambient

YouTube Music plays in the background (Premium), Ambient stays on screen and listens through the microphone:

- **Spectrum, loudness, beats and tempo** computed live (Accelerate FFT).
- **Four styles**: Mgła (soft drifting clouds), Puls (core that swells with bass, a ring on every beat), Fale (glowing lines, each following part of the spectrum), Halo (spectrum ring around the cover or clock). **Auto** picks one from the genre, or from tempo and energy, and crossfades.
- **Colours** come from the album cover when the song is recognised, otherwise from the sound (bassy/dark → amber, bright/airy → violet and blue).
- **Clock, date, title and artist**, controls that fade away, screen never sleeps.
- Settings: style, clock on/off, 24 h, title, cover, sensitivity, recognition on/off, live status (mic, BPM, auto style).

The music must come out of a speaker the iPad can hear (its own speaker or one nearby). With headphones the microphone hears nothing.

### Run it on the iPad itself (no Mac)

1. Install **Swift Playgrounds** from the App Store.
2. Get the `Ambient.swiftpm` folder onto the iPad: on GitHub tap **Code → Download ZIP**, open it in Files (it unzips), then go into `ios/`.
3. Tap `Ambient.swiftpm`, it opens in Swift Playgrounds. Press ▶ and allow the microphone.
4. Start YouTube Music first, then switch to Ambient.

In this mode song recognition is not available (Swift Playgrounds can't enable ShazamKit), so the visuals run on the sound alone.

### Run it from a Mac (Xcode)

1. Open `ios/Ambient.swiftpm` in Xcode (double-click).
2. Select the **Ambient** target → *Signing & Capabilities* → pick your team. Change the bundle ID if Xcode asks.
3. Connect the iPad, enable *Developer Mode* on it if prompted, choose it as the destination, press Run.

With a free Apple ID the app expires after 7 days (run it again from Xcode).

### Song recognition (ShazamKit)

Needs a **paid Apple Developer Program** membership:

1. developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → your app's ID (`com.antonrew.ambient` or what Xcode registered).
2. Tab **App Services** → tick **ShazamKit** → Save.
3. Run again from Xcode.

Without it, Settings → Rozpoznawanie shows "Niedostępne" and everything else keeps working.

### Not tested yet

This code was written without a Mac, so it has not been compiled or run. Expect a round of fixes on first build: paste the Xcode errors back and they get fixed.
