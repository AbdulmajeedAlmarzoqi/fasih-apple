import FasihConvert
import SwiftUI

/// The converted file's player, in the Audio File section, as in Voice Memos and Podcasts: the position with the time
/// played and the time left, Skip Back, Play or Pause, Skip Forward, and the speed. On Mac, one compact row; Space plays
/// and pauses and the arrow keys skip while the player has the keyboard focus.
///
/// VoiceOver: the position is an adjustable element whose value is the time played and the length ("1 minute,
/// 20 seconds of 5 minutes"), in steps of 15 seconds; the times shown beside it aren't read again, and nothing is
/// announced as they change. Play starts a media session, so VoiceOver doesn't speak over the audio; the screen's
/// Magic Tap plays and pauses (`ConvertView`). The controls keep their left-to-right order in Arabic, as Apple's playback
/// controls do (UIKit's `playback` content attribute): back on the left, forward on the right, the time running rightward.
struct AudioPreviewView: View {
    let preview: AudioPreview

    var body: some View {
        switch preview.status {
        case .unavailable(let problem):
            UnavailableRow(problem: problem)
        case .empty, .loading:
            HStack(spacing: 10) {
                ProgressView()
                    #if os(macOS)
                    .controlSize(.small)
                    #endif
                Text("Loading…")
                    .foregroundStyle(.fasihSecondary)
            }
            .accessibilityElement(children: .combine)
        case .ready:
            #if os(macOS)
            MacPlayer(preview: preview)
            #else
            PhonePlayer(preview: preview)
            #endif
        }
    }
}

// MARK: - iPhone and iPad

#if !os(macOS)
private struct PhonePlayer: View {
    let preview: AudioPreview
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 64

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                PositionSlider(preview: preview)
                TimesRow(preview: preview)
            }
            .environment(\.layoutDirection, .leftToRight)
            if typeSize.isAccessibilitySize {
                // large text: the speed under the controls, so neither is squeezed
                TransportControls(preview: preview)
                SpeedMenu(preview: preview)
            } else {
                HStack(spacing: 0) {
                    SpeedMenu(preview: preview)
                        .frame(width: side, alignment: .leading)
                    Spacer(minLength: 8)
                    TransportControls(preview: preview)
                    Spacer(minLength: 8)
                    // balances the speed, so the controls stand in the middle
                    Color.clear.frame(width: side, height: 1)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.vertical, 8)
    }
}
#endif

// MARK: - Mac

#if os(macOS)
private struct MacPlayer: View {
    let preview: AudioPreview

    var body: some View {
        HStack(spacing: 12) {
            TransportControls(preview: preview)
            HStack(spacing: 8) {
                Text(PreviewTime.clock(preview.position, total: preview.duration))
                    .accessibilityHidden(true)
                PositionSlider(preview: preview)
                    .controlSize(.small)
                Text(remaining)
                    .accessibilityHidden(true)
            }
            .font(.callout.monospacedDigit())
            .foregroundStyle(.fasihSecondary)
            .environment(\.layoutDirection, .leftToRight)
            SpeedMenu(preview: preview)
        }
        .padding(.vertical, 2)
        // the keyboard: Space plays and pauses, the arrow keys skip, while the player has the focus
        .focusable()
        .onKeyPress(.space) {
            preview.togglePlayback()
            return .handled
        }
        .onKeyPress(.leftArrow) {
            preview.skip(by: -AudioPreview.skipInterval)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            preview.skip(by: AudioPreview.skipInterval)
            return .handled
        }
    }

    private var remaining: String {
        "−" + PreviewTime.clock(PreviewTime.remaining(preview.position, of: preview.duration), total: preview.duration)
    }
}
#endif

// MARK: - the parts

/// Skip Back, Play or Pause, Skip Forward.
private struct TransportControls: View {
    let preview: AudioPreview

    var body: some View {
        HStack(spacing: spacing) {
            Button {
                preview.skip(by: -AudioPreview.skipInterval)
            } label: {
                Label {
                    Text("Skip Back \(Int(AudioPreview.skipInterval)) Seconds")
                } icon: {
                    icon("gobackward.15", font: skipFont)
                }
            }
            .accessibilityIdentifier("previewSkipBack")
            Button {
                preview.togglePlayback()
            } label: {
                Label {
                    Text(preview.isPlaying ? "Pause" : "Play")
                } icon: {
                    icon(preview.isPlaying ? "pause.fill" : "play.fill", font: playFont)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            // VoiceOver stays quiet as the audio starts
            .accessibilityAddTraits(preview.isPlaying ? [] : .startsMediaSession)
            .accessibilityIdentifier("previewPlay")
            Button {
                preview.skip(by: AudioPreview.skipInterval)
            } label: {
                Label {
                    Text("Skip Forward \(Int(AudioPreview.skipInterval)) Seconds")
                } icon: {
                    icon("goforward.15", font: skipFont)
                }
            }
            .accessibilityIdentifier("previewSkipForward")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .environment(\.layoutDirection, .leftToRight)
    }

    /// A control's symbol, at least 44 points square to touch on iPhone and iPad.
    private func icon(_ name: String, font: Font) -> some View {
        Image(systemName: name)
            .font(font)
            #if !os(macOS)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
            #endif
    }

    #if os(macOS)
    private var spacing: CGFloat { 10 }
    private var skipFont: Font { .title3 }
    private var playFont: Font { .title2 }
    #else
    private var spacing: CGFloat { 28 }
    private var skipFont: Font { .title }
    private var playFont: Font { .largeTitle }
    #endif
}

/// The position: dragged, or adjusted by VoiceOver in steps of 15 seconds.
private struct PositionSlider: View {
    let preview: AudioPreview

    var body: some View {
        Slider(value: Binding(get: { preview.position }, set: { value in
            // dragging shows where the finger is and moves playback when it lifts; any other change moves it at once
            if preview.isScrubbing { preview.scrub(to: value) } else { preview.seek(to: value) }
        }), in: 0...max(preview.duration, 0.01)) { editing in
            if editing { preview.beginScrubbing() } else { preview.endScrubbing() }
        }
        .accessibilityLabel(Text("Position"))
        .accessibilityValue(Text(Self.spoken(preview)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: preview.skip(by: AudioPreview.skipInterval)
            case .decrement: preview.skip(by: -AudioPreview.skipInterval)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("previewPosition")
    }

    /// "1 minute, 20 seconds of 5 minutes".
    static func spoken(_ preview: AudioPreview) -> String {
        String(localized: "\(PreviewTime.spoken(preview.position)) of \(PreviewTime.spoken(PreviewTime.total(preview.duration)))")
    }
}

/// The time played and the time left, under the position (iPhone and iPad); VoiceOver reads them in the position's value.
private struct TimesRow: View {
    let preview: AudioPreview

    var body: some View {
        HStack {
            Text(PreviewTime.clock(preview.position, total: preview.duration))
            Spacer()
            Text("−" + PreviewTime.clock(PreviewTime.remaining(preview.position, of: preview.duration), total: preview.duration))
        }
        .font(.footnote.monospacedDigit())
        .foregroundStyle(.fasihSecondary)
        .accessibilityHidden(true)
    }
}

/// The speed, from 0.75× to 2×, the pitch kept.
private struct SpeedMenu: View {
    let preview: AudioPreview

    var body: some View {
        Menu {
            Picker(selection: Binding(get: { preview.rate }, set: { preview.setRate($0) })) {
                ForEach(AudioPreview.rates, id: \.self) { rate in
                    Text(PreviewTime.speed(rate))
                        .accessibilityLabel(Text(Self.spoken(rate)))
                        .tag(rate)
                }
            } label: {
                Text("Playback Speed")
            }
            .pickerStyle(.inline)
        } label: {
            Text(PreviewTime.speed(preview.rate))
                .font(.body.weight(.semibold).monospacedDigit())
                #if !os(macOS)
                .frame(minWidth: 44, minHeight: 44)
                #endif
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .fixedSize()
        #endif
        .accessibilityLabel(Text("Playback Speed"))
        .accessibilityValue(Text(Self.spoken(preview.rate)))
        .accessibilityIdentifier("previewSpeed")
    }

    /// "Normal Speed", "1.5× Speed" (VoiceOver: "1.5 times speed").
    static func spoken(_ rate: Double) -> String {
        rate == 1 ? String(localized: "Normal Speed")
            : String(localized: "\(rate.formatted(.number.precision(.fractionLength(0...2))))× Speed")
    }
}

/// The file can't be played: why, the controls gone.
private struct UnavailableRow: View {
    let problem: AudioPreview.Problem

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("Couldn’t Open Audio File")
                Text(problem == .missing ? "The file is no longer available." : "The file is damaged or can’t be played.")
                    .font(.footnote)
                    .foregroundStyle(.fasihSecondary)
            }
        } icon: {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
        .accessibilityElement(children: .combine)
    }
}
