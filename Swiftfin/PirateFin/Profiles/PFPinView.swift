//
// PirateFin for iOS. The profile PIN screen: picture, four boxes and a large keypad (mockup "PIN screen").
// The server checks the PIN and locks the profile for 5 minutes after 5 wrong tries.
//

import JellyfinAPI
import SwiftUI

enum PFPinResult {
    case valid
    case wrong
    case lockedOut
    case failed
}

/// What the PIN screen asks for and how it checks the answer.
struct PFPinRequest: Identifiable {

    let id = UUID()
    let name: String
    let imageSource: ImageSource?
    let title: String
    let subtitle: String
    let check: (String) async -> PFPinResult
    let onUnlocked: () -> Void
}

extension PFPinRequest {

    /// Checks `pin` as the PIN of `userID`, using a client signed in as that profile.
    static func verify(client: JellyfinClient?, userID: String, pin: String) async -> PFPinResult {
        guard let client else { return .failed }
        do {
            let result = try await client.send(PirateFinPaths.verifyPin(userID: userID, pin: pin)).value
            if result.lockedOut { return .lockedOut }
            return result.valid ? .valid : .wrong
        } catch {
            return .failed
        }
    }
}

struct PFPinView: View {

    let request: PFPinRequest
    let onCancel: () -> Void

    @State
    private var digits: String = ""
    @State
    private var message: String?
    @State
    private var checking = false

    private let keys: [String] = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "", "0", "delete"]

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Button("Cancel", action: onCancel)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(minHeight: 44)
                Spacer()
            }

            PFAvatar(name: request.name, source: request.imageSource, size: 84)
                .padding(.top, 12)

            Text(request.title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)

            Text(request.subtitle)
                .font(.system(size: 15))
                .foregroundStyle(PFColor.muted)

            HStack(spacing: 14) {
                ForEach(0 ..< 4, id: \.self) { index in
                    box(index)
                }
            }
            .padding(.top, 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(digits.count) of 4 digits entered")

            Text(message ?? "5 tries, then locked for 5 minutes")
                .font(.system(size: 14))
                .foregroundStyle(message == nil ? PFColor.muted : PFColor.danger)
                .multilineTextAlignment(.center)

            Spacer(minLength: 8)

            LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(84), spacing: 22), count: 3),
                spacing: 14
            ) {
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    keyButton(key)
                }
            }

            Text("Forgot the PIN? An admin can remove it.")
                .font(.system(size: 14))
                .foregroundStyle(PFColor.muted)
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 28)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PFColor.background.ignoresSafeArea())
        .disabled(checking)
    }

    private func box(_ index: Int) -> some View {
        let filled = index < digits.count
        let active = index == digits.count
        return RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(active ? Color.white : Color(white: 0.27), lineWidth: 2)
            .frame(width: 52, height: 60)
            .overlay {
                Circle()
                    .fill(filled ? Color.white : Color.clear)
                    .frame(width: 14, height: 14)
            }
    }

    @ViewBuilder
    private func keyButton(_ key: String) -> some View {
        if key.isEmpty {
            Color.clear
                .frame(height: 66)
        } else if key == "delete" {
            Button {
                if !digits.isEmpty { digits.removeLast() }
            } label: {
                Image(systemName: "delete.left")
                    .font(.system(size: 24, weight: .medium))
                    .frame(width: 84, height: 66)
                    .foregroundStyle(.white)
            }
            .accessibilityLabel("Delete")
        } else {
            Button {
                press(key)
            } label: {
                Text(key)
                    .font(.system(size: 28, weight: .medium))
                    .frame(width: 84, height: 66)
                    .foregroundStyle(.white)
                    .background(PFColor.raised, in: Capsule())
            }
        }
    }

    private func press(_ key: String) {
        guard digits.count < 4 else { return }
        message = nil
        digits.append(key)
        guard digits.count == 4 else { return }

        let pin = digits
        checking = true
        Task { @MainActor in
            let result = await request.check(pin)
            checking = false
            switch result {
            case .valid:
                request.onUnlocked()
            case .wrong:
                digits = ""
                message = "Wrong PIN. Try again."
            case .lockedOut:
                digits = ""
                message = "Too many wrong tries. Try again in 5 minutes."
            case .failed:
                digits = ""
                message = "Couldn't check the PIN. Check the connection and try again."
            }
        }
    }
}
