//
// PirateFin for iOS. The Remote tab (mockup "Remote screens", layout A): the TV's name at the top (tap to choose a
// TV) with the D-pad / swipe pad switch, the now-playing strip (tap for full controls), the D-pad or the Roku-style
// swipe pad, Back / Home, mute and volume, the keyboard, and private listening. The phone keyboard opens by itself when
// a text box on the TV has the selector.
//

import Combine
import FactoryKit
import SwiftUI

struct PFRemoteTab: View {

    @Injected(\.currentUserSession)
    private var userSession

    /// Bumped when the app switches server address (home ↔ backup): the remote reconnects on the new one.
    @State
    private var connection = ""

    var body: some View {
        Group {
            if let userSession {
                PFRemoteScreen(userSession: userSession)
                    .id("\(userSession.user.id)-\(connection)")
            } else {
                PFColor.background.ignoresSafeArea()
            }
        }
        .onReceive(Notifications[.didChangeServerConnection].publisher.receive(on: DispatchQueue.main)) { connection = $0.id }
    }
}

struct PFRemoteScreen: View {

    @StateObject
    private var model: PFRemoteModel

    @State
    private var showPicker = false
    @State
    private var showPlayback = false
    @State
    private var showListening = false
    @State
    private var typingByHand = false
    @State
    private var typingHidden = false

    init(userSession: UserSession) {
        _model = StateObject(wrappedValue: PFRemoteModel(userSession: userSession))
    }

    private var showTyping: Bool {
        typingByHand || (model.input?.focused == true && !typingHidden)
    }

    var body: some View {
        ZStack {
            PFColor.background.ignoresSafeArea()

            if model.tvs == nil {
                ProgressView()
            } else if model.tvs?.isEmpty == true {
                PFRemoteEmpty()
            } else {
                remote
            }

            if showTyping, model.selected != nil {
                PFRemoteTyping(model: model) {
                    typingByHand = false
                    typingHidden = true
                }
                .transition(.move(edge: .bottom))
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.2), value: showTyping)
        .onAppear { model.appeared() }
        .onDisappear { model.disappeared() }
        .onChange(of: model.input?.focused) {
            // A new text box on the TV opens the keyboard again.
            if model.input?.focused != true { typingHidden = false }
        }
        .sheet(isPresented: $showPicker) {
            PFRemotePicker(model: model) { showPicker = false }
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showPlayback) {
            PFRemotePlayback(model: model)
                .presentationDetents([.height(500)])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showListening) {
            PFRemoteListening(model: model) { showListening = false }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private var remote: some View {
        VStack(spacing: 16) {
            header

            if model.session?.nowPlaying != nil {
                PFNowPlayingStrip(model: model) { showPlayback = true }
            } else {
                Text(model.selected == nil ? "Choose a TV to control" : "Nothing playing · the TV is on PirateFin")
                    .font(.footnote)
                    .foregroundStyle(PFColor.muted)
                    .frame(maxWidth: .infinity, minHeight: 62)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(PFColor.divider))
            }

            Group {
                if model.swipePad {
                    PFSwipePad { model.press($0) }
                } else {
                    PFDPad { model.press($0) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .disabled(model.selected == nil)
            .opacity(model.selected == nil ? 0.4 : 1)

            controls
                .disabled(model.selected == nil)
                .opacity(model.selected == nil ? 0.4 : 1)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }

    private var header: some View {
        HStack {
            Color.clear.frame(width: 44, height: 44)
            Spacer()
            Button {
                showPicker = true
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(model.connected && model.selected != nil ? Color.green : PFColor.muted)
                        .frame(width: 8, height: 8)
                    Image(systemName: "tv")
                        .font(.subheadline)
                    Text(model.selected?.name ?? "Choose a TV")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PFColor.muted)
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .background(PFColor.surface, in: Capsule())
                .overlay(Capsule().stroke(Color(white: 0.27), lineWidth: 1))
            }
            .buttonStyle(.plain)
            Spacer()
            Button {
                model.swipePad.toggle()
            } label: {
                Image(systemName: model.swipePad ? "circle.circle" : "hand.draw")
                    .font(.body)
                    .frame(width: 44, height: 44)
                    .background(PFColor.raised, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.swipePad ? "Use the D-pad" : "Use the swipe pad")
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                pill("Back", systemImage: "arrow.uturn.backward") { model.press(.back) }
                pill("Home", systemImage: "house") { model.press(.home) }
            }

            HStack(spacing: 12) {
                round(systemImage: "speaker.slash.fill", label: "Mute") { model.press(.toggleMute) }

                HStack {
                    Button { model.press(.volumeDown) } label: {
                        Image(systemName: "minus").font(.title3.weight(.medium)).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Volume down")
                    Spacer()
                    Text("VOL")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PFColor.muted)
                    Spacer()
                    Button { model.press(.volumeUp) } label: {
                        Image(systemName: "plus").font(.title3.weight(.medium)).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Volume up")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 6)
                .frame(height: 52)
                .background(PFColor.raised, in: Capsule())

                round(systemImage: "keyboard", label: "Keyboard") { typingByHand = true }
            }

            Button {
                if !model.isListening { model.startListening() }
                showListening = true
            } label: {
                Label(model.isListening ? "Listening on this phone" : "Private listening", systemImage: "headphones")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(model.isListening ? PFColor.red : Color.clear, in: Capsule())
                    .overlay(Capsule().stroke(model.isListening ? Color.clear : Color(white: 0.27), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    private func pill(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(PFColor.raised, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func round(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body)
                .frame(width: 52, height: 52)
                .background(PFColor.raised, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Now playing strip

struct PFNowPlayingStrip: View {

    @ObservedObject
    var model: PFRemoteModel
    let open: () -> Void

    var body: some View {
        if let item = model.session?.nowPlaying {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let position = model.currentPositionTicks(at: context.date)
                Button(action: open) {
                    HStack(spacing: 12) {
                        PFRemoteImage(url: model.api.cardImage(item))
                            .frame(width: 72, height: 42)
                            .clipShape(RoundedRectangle(cornerRadius: 6))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.isEpisode ? (item.seriesName ?? item.name) : item.name)
                                .font(.subheadline.weight(.bold))
                                .lineLimit(1)
                            Text(PFRemoteFormat.subtitle(item, position: position))
                                .font(.footnote)
                                .foregroundStyle(Color(white: 0.7))
                                .lineLimit(1)
                            PFProgressBar(fraction: PFRemoteFormat.fraction(item, position: position))
                                .padding(.top, 4)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Button {
                            model.playstate("PlayPause")
                        } label: {
                            Image(systemName: model.session?.isPaused == true ? "play.fill" : "pause.fill")
                                .font(.callout)
                                .foregroundStyle(Color(white: 0.08))
                                .frame(width: 40, height: 40)
                                .background(.white, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(model.session?.isPaused == true ? "Play" : "Pause")
                    }
                    .padding(10)
                    .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct PFProgressBar: View {

    let fraction: Double
    var height: CGFloat = 3

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(white: 0.27))
                Capsule().fill(PFColor.red).frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: height)
    }
}

enum PFRemoteFormat {

    static func subtitle(_ item: PFItem, position: Int64) -> String {
        var parts: [String] = []
        if item.isEpisode {
            if !item.episodeNumber.isEmpty { parts.append(item.episodeNumber) }
            parts.append(item.name)
        } else if item.isYouTube {
            parts.append(item.seriesName ?? "YouTube")
        } else if let year = item.productionYear {
            parts.append(String(year))
        }
        if let runTime = item.runTimeTicks, runTime > position {
            parts.append("\(clock(runTime - position)) left")
        }
        return parts.joined(separator: " · ")
    }

    static func fraction(_ item: PFItem, position: Int64) -> Double {
        guard let runTime = item.runTimeTicks, runTime > 0 else { return 0 }
        return Double(position) / Double(runTime)
    }

    /// 18:20 or 1:05:09.
    static func clock(_ ticks: Int64) -> String {
        let total = max(0, Int(ticks / 10_000_000))
        let hours = total / 3600
        let minutes = total % 3600 / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}

// MARK: - D-pad

/// Arrows round a red OK; holding an arrow repeats it.
struct PFDPad: View {

    let press: (PFRemoteKey) -> Void

    var body: some View {
        GeometryReader { proxy in
            let size = min(min(proxy.size.width, proxy.size.height), 264)
            ZStack {
                Circle()
                    .fill(Color(white: 0.15))
                    .overlay(Circle().stroke(Color(white: 0.23), lineWidth: 1))

                VStack {
                    arrow(.up, "chevron.up")
                    Spacer()
                    arrow(.down, "chevron.down")
                }
                .padding(.vertical, 8)

                HStack {
                    arrow(.left, "chevron.left")
                    Spacer()
                    arrow(.right, "chevron.right")
                }
                .padding(.horizontal, 8)

                PFRepeatButton(repeats: false, action: { press(.select) }) { pressed in
                    Text("OK")
                        .font(.title2.weight(.heavy))
                        .frame(width: size * 0.38, height: size * 0.38)
                        .background(pressed ? PFColor.red.opacity(0.7) : PFColor.red, in: Circle())
                }
                .accessibilityLabel("OK")
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func arrow(_ key: PFRemoteKey, _ systemImage: String) -> some View {
        PFRepeatButton(action: { press(key) }) { pressed in
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(pressed ? PFColor.red : .white)
                .frame(width: 64, height: 64)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(key.rawValue)
    }
}

/// Fires on touch down; while held (after 0.4 s) fires again every 0.12 s.
struct PFRepeatButton<Content: View>: View {

    var repeats = true
    let action: () -> Void
    @ViewBuilder
    let label: (Bool) -> Content

    @State
    private var pressed = false
    @State
    private var repeater: Task<Void, Never>?

    var body: some View {
        label(pressed)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !pressed else { return }
                        pressed = true
                        action()
                        guard repeats else { return }
                        repeater = Task {
                            try? await Task.sleep(for: .milliseconds(400))
                            while !Task.isCancelled {
                                action()
                                try? await Task.sleep(for: .milliseconds(120))
                            }
                        }
                    }
                    .onEnded { _ in
                        pressed = false
                        repeater?.cancel()
                        repeater = nil
                    }
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

// MARK: - Swipe pad

/// Roku-style: swipe to move one step (keep swiping for more), swipe and hold to keep moving, tap for OK.
struct PFSwipePad: View {

    let press: (PFRemoteKey) -> Void

    @State
    private var anchor: CGSize?
    @State
    private var moved = false
    @State
    private var lastKey: PFRemoteKey?
    @State
    private var holdTask: Task<Void, Never>?
    @State
    private var trail: CGPoint?

    private let step: CGFloat = 44

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20)
                .fill(Color(white: 0.11))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color(white: 0.2), lineWidth: 1))
                .overlay(dots)

            VStack {
                hint("chevron.up")
                Spacer()
                hint("chevron.down")
            }
            .padding(.vertical, 10)
            HStack {
                hint("chevron.left")
                Spacer()
                hint("chevron.right")
            }
            .padding(.horizontal, 10)

            if let trail {
                Circle()
                    .fill(PFColor.red.opacity(0.85))
                    .frame(width: 26, height: 26)
                    .position(trail)
                    .allowsHitTesting(false)
            }

            VStack {
                Spacer()
                Text("Swipe to move · swipe and hold to keep moving\nTap anywhere for OK")
                    .font(.footnote)
                    .foregroundStyle(PFColor.muted)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 40)
            }
            .allowsHitTesting(false)
        }
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    trail = value.location
                    let start = anchor ?? .zero
                    if anchor == nil { anchor = .zero }
                    let dx = value.translation.width - start.width
                    let dy = value.translation.height - start.height
                    guard max(abs(dx), abs(dy)) > step else { return }
                    let key: PFRemoteKey = abs(dx) > abs(dy) ? (dx > 0 ? .right : .left) : (dy > 0 ? .down : .up)
                    moved = true
                    anchor = value.translation
                    lastKey = key
                    press(key)
                    hold(key)
                }
                .onEnded { value in
                    holdTask?.cancel()
                    if !moved, max(abs(value.translation.width), abs(value.translation.height)) < 12 {
                        press(.select)
                    }
                    anchor = nil
                    moved = false
                    lastKey = nil
                    withAnimation(.easeOut(duration: 0.2)) { trail = nil }
                }
        )
        .accessibilityElement()
        .accessibilityLabel("Swipe pad")
        .accessibilityAction(named: "OK") { press(.select) }
        .accessibilityAction(named: "Up") { press(.up) }
        .accessibilityAction(named: "Down") { press(.down) }
        .accessibilityAction(named: "Left") { press(.left) }
        .accessibilityAction(named: "Right") { press(.right) }
    }

    /// The finger stays put after a swipe: keep moving that way until it lifts or swipes again.
    private func hold(_ key: PFRemoteKey) {
        holdTask?.cancel()
        holdTask = Task {
            try? await Task.sleep(for: .milliseconds(450))
            while !Task.isCancelled {
                press(key)
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    private func hint(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(Color(white: 0.33))
            .allowsHitTesting(false)
    }

    private var dots: some View {
        Canvas { context, size in
            var y: CGFloat = 22
            while y < size.height - 10 {
                var x: CGFloat = 22
                while x < size.width - 10 {
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 3, height: 3)), with: .color(Color(white: 0.2)))
                    x += 26
                }
                y += 26
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - No TV

struct PFRemoteEmpty: View {

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "tv")
                .font(.system(size: 40))
                .foregroundStyle(PFColor.muted)
                .frame(width: 96, height: 96)
                .background(Color(white: 0.14), in: Circle())
            Text("No TV found")
                .font(.title2.weight(.bold))
            Text("Open PirateFin on your Google TV or Samsung TV and sign in to this profile. It shows up here as soon as it's open.")
                .font(.subheadline)
                .foregroundStyle(PFColor.muted)
                .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking for TVs…")
                    .font(.footnote)
                    .foregroundStyle(PFColor.muted)
            }
        }
        .padding(.horizontal, 32)
    }
}
