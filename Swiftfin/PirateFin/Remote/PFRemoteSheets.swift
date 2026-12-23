//
// PirateFin for iOS. The Remote tab's sheets: choosing a TV, typing into the TV's text box with the phone keyboard,
// the full playback controls, and the private listening panel (who listens, the sync slider, stop).
//

import SwiftUI

// MARK: - Choose a TV

struct PFRemotePicker: View {

    @ObservedObject
    var model: PFRemoteModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Choose a TV")
                .font(.title3.weight(.bold))
                .padding(.horizontal, 20)
                .padding(.top, 24)
            Text("TVs with PirateFin open, signed in to this profile")
                .font(.footnote)
                .foregroundStyle(PFColor.muted)
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 12)

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(model.tvs ?? []) { tv in
                        Button {
                            model.choose(tv)
                            close()
                        } label: {
                            row(tv)
                        }
                        .buttonStyle(PFPressStyle())
                    }

                    if model.tvs?.isEmpty ?? true {
                        Text("No TVs found. Open PirateFin on a TV and sign in to this profile.")
                            .font(.footnote)
                            .foregroundStyle(PFColor.muted)
                            .padding(.vertical, 24)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PFColor.surface)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    private func row(_ tv: PFRemoteTV) -> some View {
        let isSelected = tv.deviceId == model.selectedID
        return HStack(spacing: 14) {
            Image(systemName: "tv")
                .font(.title3)
                .frame(width: 44, height: 44)
                .background(PFColor.raised, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(tv.name)
                    .font(.body.weight(.semibold))
                Text(tv.listeners > 0 ? "\(tv.kindLabel) · \(tv.listeners) listening" : tv.kindLabel)
                    .font(.footnote)
                    .foregroundStyle(PFColor.muted)
            }
            Spacer()
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(PFColor.red)
            }
        }
        .padding(12)
        .background(isSelected ? PFColor.raised : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(isSelected ? PFColor.red.opacity(0.6) : PFColor.divider, lineWidth: 1))
        .contentShape(Rectangle())
    }
}

// MARK: - Typing

/// The TV's text box mirrored on the phone; every change goes to the TV as it is typed.
struct PFRemoteTyping: View {

    @ObservedObject
    var model: PFRemoteModel
    let close: () -> Void

    @State
    private var text = ""
    @FocusState
    private var focused: Bool

    private var label: String {
        if let label = model.input?.label, !label.isEmpty { return label }
        return model.input?.focused == true ? "Text box" : "Keyboard"
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture(perform: close)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Typing on \(model.selected?.name ?? "TV")", systemImage: "keyboard")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PFColor.muted)
                    Spacer()
                    Button("Done", action: close)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PFColor.red)
                }

                Text(label)
                    .font(.caption)
                    .foregroundStyle(PFColor.muted)

                HStack(spacing: 8) {
                    Group {
                        if model.input?.isPassword == true {
                            SecureField("", text: $text)
                        } else {
                            TextField("", text: $text)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    }
                    .focused($focused)
                    .submitLabel(.go)
                    .onSubmit {
                        model.press(.select)
                        close()
                    }
                    .font(.body)
                    .padding(.horizontal, 14)
                    .frame(height: 48)
                    .background(PFColor.raised, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(PFColor.red, lineWidth: 1.5))

                    if !text.isEmpty {
                        Button {
                            text = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(PFColor.muted)
                        }
                        .accessibilityLabel("Clear")
                    }
                }

                if model.input?.focused != true {
                    Text("Move to a text box on the TV and what you type shows up there.")
                        .font(.caption)
                        .foregroundStyle(PFColor.muted)
                } else {
                    Text("Letters show up on the TV as you type.")
                        .font(.caption)
                        .foregroundStyle(PFColor.muted)
                }
            }
            .padding(20)
            .background(PFColor.surface, in: UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18))
        }
        .onAppear {
            text = model.input?.text ?? ""
            focused = true
        }
        .onChange(of: text) {
            if text != model.input?.text { model.type(text) }
        }
        .onChange(of: model.input?.label) {
            // A different text box on the TV: start from what it holds.
            text = model.input?.text ?? ""
        }
    }
}

// MARK: - Playback controls

struct PFRemotePlayback: View {

    @ObservedObject
    var model: PFRemoteModel

    @State
    private var scrubbing: Double?

    var body: some View {
        VStack(spacing: 20) {
            if let item = model.session?.nowPlaying {
                header(item)
                scrubber(item)
                buttons
                if model.session?.isYouTube != true {
                    tracks
                }
                bottom
            } else {
                Spacer()
                Text("Nothing is playing on the TV")
                    .font(.subheadline)
                    .foregroundStyle(PFColor.muted)
                Spacer()
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(PFColor.surface)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    private func header(_ item: PFItem) -> some View {
        HStack(spacing: 14) {
            PFRemoteImage(url: model.api.cardImage(item))
                .frame(width: 96, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.isEpisode ? (item.seriesName ?? item.name) : item.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(
                    item.isEpisode ? [item.episodeNumber, item.name].filter { !$0.isEmpty }.joined(separator: " · ")
                        : item.isYouTube ? (item.seriesName ?? "YouTube")
                        : item.productionYear.map(String.init) ?? ""
                )
                    .font(.footnote)
                    .foregroundStyle(PFColor.muted)
                    .lineLimit(1)
                Text("on \(model.selected?.name ?? "TV")")
                    .font(.caption)
                    .foregroundStyle(PFColor.muted)
            }
            Spacer()
        }
    }

    private func scrubber(_ item: PFItem) -> some View {
        let runTime = Double(max(item.runTimeTicks ?? 1, 1))
        return TimelineView(.periodic(from: .now, by: 1)) { context in
            let live = Double(model.currentPositionTicks(at: context.date))
            let position = scrubbing ?? live
            VStack(spacing: 4) {
                Slider(
                    value: Binding(get: { position }, set: { scrubbing = $0 }),
                    in: 0 ... runTime
                ) { editing in
                    if !editing, let scrubbing {
                        model.playstate("Seek", seekTicks: Int64(scrubbing))
                        // Hold the new spot until the TV reports it.
                        Task {
                            try? await Task.sleep(for: .milliseconds(900))
                            self.scrubbing = nil
                        }
                    }
                }
                .tint(PFColor.red)
                HStack {
                    Text(PFRemoteFormat.clock(Int64(position)))
                    Spacer()
                    Text("-" + PFRemoteFormat.clock(Int64(runTime - position)))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(PFColor.muted)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 14) {
            icon("backward.end.fill", "Previous episode", size: 20) { model.playstate("PreviousTrack") }
                .disabled(model.session?.isYouTube == true)
                .opacity(model.session?.isYouTube == true ? 0.35 : 1)
            icon("gobackward.10", "Back 10 seconds", size: 24) { model.jump(-10) }
            Button {
                model.playstate("PlayPause")
            } label: {
                Image(systemName: model.session?.isPaused == true ? "play.fill" : "pause.fill")
                    .font(.title)
                    .foregroundStyle(Color(white: 0.08))
                    .frame(width: 72, height: 72)
                    .background(.white, in: Circle())
            }
            .buttonStyle(PFPressStyle())
            .accessibilityLabel(model.session?.isPaused == true ? "Play" : "Pause")
            icon("goforward.10", "Forward 10 seconds", size: 24) { model.jump(10) }
            icon("forward.end.fill", "Next episode", size: 20) { model.playstate("NextTrack") }
                .disabled(model.session?.isYouTube == true)
                .opacity(model.session?.isYouTube == true ? 0.35 : 1)
        }
    }

    private var tracks: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Subtitles", selection: Binding(
                    get: { model.session?.subtitleStreamIndex ?? -1 },
                    set: { model.setStream("Subtitle", index: $0) }
                )) {
                    Text("Off").tag(-1)
                    ForEach(model.session?.subtitleStreams ?? [], id: \.index) { stream in
                        Text(stream.displayTitle).tag(stream.index)
                    }
                }
            } label: {
                chip("Subtitles", systemImage: "captions.bubble")
            }

            Menu {
                Picker("Audio", selection: Binding(
                    get: { model.session?.audioStreamIndex ?? -1 },
                    set: { model.setStream("Audio", index: $0) }
                )) {
                    ForEach(model.session?.audioStreams ?? [], id: \.index) { stream in
                        Text(stream.displayTitle).tag(stream.index)
                    }
                }
            } label: {
                chip("Audio", systemImage: "waveform")
            }
            .disabled((model.session?.audioStreams.count ?? 0) < 2)

            Button {
                model.press(.skipIntro)
            } label: {
                chip("Skip Intro", systemImage: "forward.frame")
            }
            .buttonStyle(PFPressStyle())
        }
    }

    private var bottom: some View {
        Button(role: .destructive) {
            model.playstate("Stop")
        } label: {
            Label("Stop on TV", systemImage: "stop.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PFColor.danger)
                .frame(maxWidth: .infinity, minHeight: 48)
                .overlay(Capsule().stroke(PFColor.divider, lineWidth: 1))
        }
        .buttonStyle(PFPressStyle())
    }

    private func icon(_ systemImage: String, _ label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 52, height: 52)
                .background(PFColor.raised, in: Circle())
        }
        .buttonStyle(PFPressStyle())
        .accessibilityLabel(label)
    }

    private func chip(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.footnote.weight(.semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(PFColor.raised, in: Capsule())
            .foregroundStyle(.white)
    }
}

// MARK: - Private listening

struct PFRemoteListening: View {

    @ObservedObject
    var model: PFRemoteModel
    let close: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            ScrollView {
                content
            }
            .scrollBounceBehavior(.basedOnSize)

            Button {
                model.stopListening()
                close()
            } label: {
                Text("Stop listening")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(PFColor.raised, in: Capsule())
            }
            .buttonStyle(PFPressStyle())
            .disabled(model.listener == nil)
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PFColor.surface)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    private var content: some View {
        VStack(spacing: 18) {
            Image(systemName: "headphones")
                .font(.system(size: 30))
                .frame(width: 72, height: 72)
                .background(PFColor.red, in: Circle())
                .padding(.top, 8)

            VStack(spacing: 4) {
                Text("Private listening")
                    .font(.title3.weight(.bold))
                if let listener = model.listener {
                    PFListenerStatus(listener: listener, tvName: model.selected?.name ?? "the TV")
                } else {
                    Text("Not listening")
                        .font(.footnote)
                        .foregroundStyle(PFColor.muted)
                }
            }

            listenersCard

            if let listener = model.listener {
                PFNudgeControl(listener: listener)
                PFListenTestSettings(listener: listener)
            }
        }
    }

    private var listenersCard: some View {
        let names = model.listeners?.names ?? []
        return HStack(spacing: 12) {
            Image(systemName: "speaker.slash.fill")
                .foregroundStyle(PFColor.muted)
            VStack(alignment: .leading, spacing: 2) {
                Text("The TV is muted while anyone listens")
                    .font(.footnote.weight(.semibold))
                Text(names.isEmpty ? "Listening: just you" : "Listening: " + names.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(PFColor.muted)
                    .lineLimit(2)
            }
            Spacer()
        }
        .padding(14)
        .background(PFColor.raised, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct PFListenerStatus: View {

    @ObservedObject
    var listener: PFPrivateListener
    let tvName: String

    var body: some View {
        Group {
            switch listener.state {
            case .starting:
                Text("Connecting to \(tvName)…")
            case .playing:
                Text("Sound from \(tvName) is playing on this phone")
            case let .waiting(reason):
                Text(reason)
            }
        }
        .font(.footnote)
        .foregroundStyle(PFColor.muted)
        .multilineTextAlignment(.center)
    }
}

/// Test settings, to find where glitches come from one difference at a time: the player, the stream, the timing.
private struct PFListenTestSettings: View {

    @ObservedObject
    var listener: PFPrivateListener

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Test settings")
                .font(.footnote.weight(.semibold))

            row("Player", selection: $listener.playerChoice, PFListenSettings.Player.allCases)
            row("Stream", selection: $listener.streamChoice, PFListenSettings.Stream.allCases)
            row("Timing", selection: $listener.timingChoice, PFListenSettings.Timing.allCases)

            Text(note)
                .font(.caption2)
                .foregroundStyle(PFColor.muted)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                listener.resyncNow()
            } label: {
                Label("Re-sync now", systemImage: "arrow.triangle.2.circlepath")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(PFColor.surface, in: Capsule())
            }
            .buttonStyle(PFPressStyle())
        }
        .padding(14)
        .background(PFColor.raised, in: RoundedRectangle(cornerRadius: 12))
    }

    private var note: String {
        var lines: [String] = []
        switch listener.streamChoice {
        case .converted:
            lines.append("Converted: the server makes stereo AAC for the phone.")
        case .original:
            lines.append("Original: the whole file, picture included, is downloaded and the picture thrown away (more Wi-Fi).")
            if listener.playerChoice == .avPlayer {
                lines.append("AVPlayer can't open MKV files and always plays the file's default audio track: use mpv for those.")
            }
        }
        switch listener.timingChoice {
        case .tv:
            lines.append("Follow TV: keeps adjusting speed and restarting to stay with the TV.")
        case .phone:
            lines.append("Phone: lines up once, then runs on its own with no fixes. Changes start it again.")
        }
        return lines.joined(separator: " ")
    }

    private func row<Choice: Identifiable & Hashable>(
        _ title: String,
        selection: Binding<Choice>,
        _ choices: [Choice]
    ) -> some View where Choice: PFListenChoice {
        HStack(spacing: 10) {
            Text(title)
                .font(.caption)
                .foregroundStyle(PFColor.muted)
                .frame(width: 52, alignment: .leading)
            Picker(title, selection: selection) {
                ForEach(choices) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.segmented)
        }
    }
}

protocol PFListenChoice {
    var title: String { get }
}

extension PFListenSettings.Player: PFListenChoice {}
extension PFListenSettings.Stream: PFListenChoice {}
extension PFListenSettings.Timing: PFListenChoice {}

/// Moves the phone's sound earlier or later, up to half a second either way.
private struct PFNudgeControl: View {

    @ObservedObject
    var listener: PFPrivateListener

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Sync · \(listener.output)")
                    .font(.footnote.weight(.semibold))
                Spacer()
                Text(label)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(PFColor.muted)
                Button("Reset") { listener.nudgeMs = 0 }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PFColor.red)
                    .disabled(listener.nudgeMs == 0)
                    .padding(.leading, 8)
            }

            HStack(spacing: 10) {
                step(-10, "minus")
                Slider(value: $listener.nudgeMs, in: -500 ... 500, step: 10)
                    .tint(PFColor.red)
                step(10, "plus")
            }

            HStack {
                Text("Sound earlier")
                Spacer()
                Text("Sound later")
            }
            .font(.caption2)
            .foregroundStyle(PFColor.muted)

            if !listener.diagnostics.isEmpty {
                Text(listener.diagnostics)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(PFColor.muted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 2)
            }
        }
        .padding(14)
        .background(PFColor.raised, in: RoundedRectangle(cornerRadius: 12))
    }

    private var label: String {
        let value = Int(listener.nudgeMs)
        return value == 0 ? "In sync" : String(format: "%+d ms", value)
    }

    private func step(_ amount: Double, _ systemImage: String) -> some View {
        Button {
            listener.nudgeMs = min(500, max(-500, listener.nudgeMs + amount))
        } label: {
            Image(systemName: systemImage)
                .font(.footnote.weight(.bold))
                .frame(width: 32, height: 32)
                .background(PFColor.surface, in: Circle())
        }
        .buttonStyle(PFPressStyle())
    }
}

/// Remote sheet buttons: dim and shrink a little while pressed, so a press shows (the sheet's own glow shows anywhere).
struct PFPressStyle: ButtonStyle {

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
