#if os(macOS)
import SwiftUI

/// Scale a six-hour schedule to the detail column. A narrow window pages
/// through the hours while keeping the channel names visible.
struct MacGuideLayout {
    static let hours = 6
    let visibleHours: Int
    let firstHour: Int
    let hourWidth: CGFloat
    let channelWidth: CGFloat
    let start: Date
    var end: Date { start + Double(visibleHours) * 3600 }
    var lastPage: Int { Self.hours - visibleHours }

    init(width: CGFloat, date: Date, offset: Int) {
        channelWidth = min(190, max(132, width * 0.2))
        let space = max(0, width - channelWidth)
        visibleHours = min(Self.hours, max(2, Int(space / 138)))
        hourWidth = space / CGFloat(visibleHours)
        firstHour = min(Self.hours - visibleHours, max(0, offset))
        start = date + Double(firstHour) * 3600
    }

    func span(from beginning: Date, to finish: Date) -> Range<CGFloat>? {
        let lower = max(start, beginning), upper = min(end, finish)
        guard upper > lower else { return nil }
        let x = lower.timeIntervalSince(start) / 3600 * hourWidth
        return x..<(upper.timeIntervalSince(start) / 3600 * hourWidth)
    }
}

struct MacGuideTimeline<Footer: View>: View {
    let channels: [Channel]
    let date: Date
    @ViewBuilder let footer: Footer
    @State private var hourOffset = 0

    var body: some View {
        GeometryReader { geometry in
            let hour = Calendar.current.dateInterval(of: .hour, for: date)?.start ?? date
            let layout = MacGuideLayout(width: geometry.size.width, date: hour, offset: hourOffset)
            VStack(spacing: 8) {
                HStack(spacing: 0) {
                    HStack {
                        Text("Channel").fontWeight(.medium)
                        Spacer()
                        if layout.lastPage > 0 {
                            Button("Earlier", systemImage: "chevron.left") { hourOffset = layout.firstHour - 1 }
                                .disabled(layout.firstHour == 0).help("Show the previous hour")
                            Button("Later", systemImage: "chevron.right") { hourOffset = layout.firstHour + 1 }
                                .disabled(layout.firstHour == layout.lastPage).help("Show the next hour")
                        }
                    }
                    .labelStyle(.iconOnly).controlSize(.small).padding(.trailing, 12)
                    .frame(width: layout.channelWidth)
                    ForEach(0..<layout.visibleHours, id: \.self) { index in
                        Text(layout.start + Double(index) * 3600, style: .time)
                            .monospacedDigit()
                            .frame(width: layout.hourWidth, alignment: .leading)
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
                .frame(height: 26)
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(channels) { channel in
                            ScheduleRow(channel: channel, layout: layout)
                        }
                        footer.padding(.vertical)
                    }
                }
            }
            .onChange(of: layout.lastPage) { _, last in hourOffset = min(last, hourOffset) }
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-guide-timeline")
    }

    private struct ScheduleRow: View {
        @Environment(AppStore.self) private var store
        let channel: Channel
        let layout: MacGuideLayout

        var body: some View {
            let name = store.name(channel)
            HStack(spacing: 0) {
                Button { store.play(channel) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: store.playback.channel?.id == channel.id ? "waveform" : "play.circle.fill")
                            .foregroundStyle(.tint)
                        Text(name).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Watch \(name)")
                .accessibilityIdentifier("guide-play-\(channel.id)")
                .padding(.trailing, 10)
                .frame(width: layout.channelWidth)
                .contextMenu { ChannelActions(channel: channel) }
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 8).fill(.quinary)
                        .frame(width: max(0, layout.hourWidth * CGFloat(layout.visibleHours) - 4), height: 64)
                    ForEach(store.programs(for: channel).filter {
                        $0.end > layout.start && $0.start < layout.end && !ListingAvailability.isPlaceholderProgram($0.title)
                    }) { program in
                        if let span = layout.span(from: program.start, to: program.end) {
                            listing(program, width: max(1, span.upperBound - span.lowerBound - 4))
                                .offset(x: span.lowerBound)
                        }
                    }
                    if store.clock >= layout.start, store.clock < layout.end {
                        Rectangle().fill(Color.accentColor.opacity(0.6))
                            .frame(width: 1.5, height: 64)
                            .offset(x: layout.hourWidth * store.clock.timeIntervalSince(layout.start) / 3600)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .frame(width: layout.hourWidth * CGFloat(layout.visibleHours), alignment: .leading)
                .clipped()
            }
            .frame(height: 64)
        }

        private func listing(_ program: GuideProgram, width: CGFloat) -> some View {
            let live = program.isLive(at: store.clock)
            let time = program.start.formatted(date: .omitted, time: .shortened)
            return NavigationLink {
                ProgramDetailView(program: program, channel: channel)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    if width >= 60 {
                        if width >= 88 { Text(time).font(.caption).foregroundStyle(.secondary) }
                        Text(program.title).font(.callout.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                    } else if width >= 20 {
                        Image(systemName: "ellipsis").font(.caption)
                    } else {
                        Color.clear
                    }
                }
                .padding(.horizontal, min(10, width / 6))
                .frame(width: width, height: 64, alignment: .leading)
                .background(live ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.13), in: .rect(cornerRadius: 8))
                .clipShape(.rect(cornerRadius: 8))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(program.title), \(time)")
            .help("\(program.title) · \(time) – \(program.end.formatted(date: .omitted, time: .shortened))")
            .accessibilityIdentifier("guide-program-\(channel.id)-\(program.id)")
            .contextMenu { ProgramActions(program: program, channel: channel) }
        }
    }
}
#endif
