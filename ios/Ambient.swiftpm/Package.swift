// swift-tools-version: 5.9

// Swift Playgrounds app package: opens in Swift Playgrounds (iPad / Mac) and in Xcode.

import PackageDescription
import AppleProductTypes

let package = Package(
    name: "Ambient",
    platforms: [
        .iOS("16.0")
    ],
    products: [
        .iOSApplication(
            name: "Ambient",
            targets: ["AppModule"],
            bundleIdentifier: "com.antonrew.ambient",
            displayVersion: "1.0",
            bundleVersion: "1",
            appIcon: .placeholder(icon: .palette),
            accentColor: .presetColor(.purple),
            supportedDeviceFamilies: [
                .pad,
                .phone
            ],
            supportedInterfaceOrientations: [
                .portrait,
                .landscapeRight,
                .landscapeLeft,
                .portraitUpsideDown(.when(deviceFamilies: [.pad]))
            ],
            capabilities: [
                .microphone(purposeString: "Ambient słucha muzyki grającej w pokoju, żeby wizualizacje reagowały na rytm i rozpoznawały utwór.")
            ]
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: "."
        )
    ]
)
