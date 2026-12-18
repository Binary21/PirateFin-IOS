//
// PirateFin for iOS. Stands in for the TV remote until the remote phase is built.
//

import SwiftUI

struct PFRemotePlaceholderView: View {

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "appletvremote.gen4.fill")
                .font(.system(size: 54))
                .foregroundStyle(PFColor.red)
            Text("TV Remote")
                .font(.title2.weight(.bold))
            Text("Control PirateFin on your TV from here. Coming in the next update.")
                .font(.subheadline)
                .foregroundStyle(PFColor.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PFColor.background)
        .foregroundStyle(.white)
        .navigationTitle("Remote")
    }
}
