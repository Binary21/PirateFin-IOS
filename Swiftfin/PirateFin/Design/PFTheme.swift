//
// PirateFin for iOS. Colours and small shared views, matching PirateFin web and Google TV.
//

import SwiftUI

enum PFColor {

    /// PirateFin red (#E50914).
    static let red = Color(red: 229 / 255, green: 9 / 255, blue: 20 / 255)
    /// Page background (#141414).
    static let background = Color(red: 20 / 255, green: 20 / 255, blue: 20 / 255)
    /// Sheets and panels (#1F1F1F).
    static let surface = Color(red: 31 / 255, green: 31 / 255, blue: 31 / 255)
    /// Buttons and rows on a surface (#2A2A2A).
    static let raised = Color(red: 42 / 255, green: 42 / 255, blue: 42 / 255)
    /// Secondary text (#A3A3A3).
    static let muted = Color(red: 163 / 255, green: 163 / 255, blue: 163 / 255)
    /// Hairlines (#333333).
    static let divider = Color(red: 51 / 255, green: 51 / 255, blue: 51 / 255)
    /// Sign-out and other destructive text (#FF5A5F).
    static let danger = Color(red: 1, green: 90 / 255, blue: 95 / 255)
}

/// A profile picture as a rounded square (PirateFin style), with the first letter while it loads or if there is none.
struct PFAvatar: View {

    let name: String
    let source: ImageSource?
    var size: CGFloat = 32

    var body: some View {
        ImageView(source)
            .pipeline(.Swiftfin.local)
            .image { (image: Image) in
                image.aspectRatio(contentMode: .fill)
            }
            .placeholder { _ in
                initial
            }
            .failure {
                initial
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.14, style: .continuous))
            .accessibilityHidden(true)
    }

    private var initial: some View {
        ZStack {
            PFColor.raised
            Text(String(name.prefix(1)).uppercased())
                .font(.system(size: size * 0.42, weight: .heavy))
                .foregroundStyle(.white)
        }
    }
}
