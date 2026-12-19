import SwiftUI

/// The served-quality badge under the scrubber. Tapping it pops the
/// high-transparency quality bubble card (tiers with size/spec + check,
/// plus a 切换音源 entry into the full 音源优选 page). While AutoMix hands
/// over to the next song, the badge gives way to MeloX's 混音中 status pill.
struct NowPlayingQualityControl: View {
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var autoMix = PlayerService.shared.autoMixStatus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsQualityBubble = false

    /// Scrubber-row finger fallback asks for the bubble through here, since
    /// it cannot reach this view's state.
    static let bubbleRequestNotification = Notification.Name("uaena.qualityBubbleRequest")

    private var currentQuality: AudioQuality? {
        player.servedQuality.flatMap(AudioQuality.init(rawValue:))
    }

    private var title: String {
        // KuGou can resolve a playable stream without reporting its encoding.
        // Keep the control available without presenting the preference as fact.
        if player.audioQualityBadgeState == nil, player.currentTrack != nil {
            return String(localized: "音质")
        }
        switch player.audioQualityBadgeState {
        case .quality(let level):
            return AudioQuality(rawValue: level).map(qualityTitle) ?? String(localized: "音质")
        case .externalSource:
            return currentQuality.map(qualityTitle) ?? String(localized: "音质")
        case nil:
            return ""
        }
    }

    /// The unified name alone: the badge is short, and every platform's
    /// tier reads the same here.
    private func qualityTitle(_ quality: AudioQuality) -> String {
        quality.displayName
    }

    private var badgeQuality: AudioQuality? {
        switch player.audioQualityBadgeState {
        case .quality(let level): return AudioQuality(rawValue: level)
        case .externalSource: return currentQuality
        case nil: return nil
        }
    }

    var body: some View {
        ZStack {
            if autoMix.isActive {
                AutoMixStatusPill(status: autoMix)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            } else if !title.isEmpty {
                // Keep the trigger separate from the scrubber gesture.
                qualityButton
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: autoMix.isActive)
        .onReceive(NotificationCenter.default.publisher(for: Self.bubbleRequestNotification)) { _ in
            if player.currentTrack != nil, !autoMix.isActive { showsQualityBubble = true }
        }
    }

    /// The scrubber row's coordinate space, in which `visibleFrame` is reported.
    static let rowSpace = "nowPlayingScrubberRow"
    /// The overlay slot the badge is centred in at the row's bottom edge.
    static let slotSize = CGSize(width: 148, height: 24)

    /// The drawn capsule's frame in `rowSpace`, so the scrubber row's finger
    /// fallback can match the visible badge exactly.
    var visibleFrame: Binding<CGRect>? = nil

    /// Badge tap (and the scrubber row's finger fallback): pop the quality
    /// bubble card, not the full 音源优选 page.
    @MainActor static func open(player: PlayerService) {
        // The 混音中 status is not a control: the scrubber row's finger
        // fallback, which still holds the badge's last frame, must not open
        // the bubble through it mid-hand-over.
        guard player.currentTrack != nil, !player.isSwitchingAudioQuality,
              !player.autoMixStatus.isActive else { return }
        NotificationCenter.default.post(name: bubbleRequestNotification, object: nil)
    }

    /// 切换音源 entry inside the bubble: the full 音源优选 page, unchanged.
    @MainActor static func openSourcePicker(player: PlayerService) {
        guard let track = player.currentTrack, !player.isSwitchingAudioQuality else { return }
        MeteredDownloadCenter.shared.playbackSourceRequest = DownloadSourceRequest(track: track)
    }

    private var qualityButton: some View {
        Button {
            showsQualityBubble = true
        } label: {
            HStack(spacing: 4) {
                if player.isSwitchingAudioQuality {
                    ProgressView().controlSize(.mini).tint(.white)
                } else if let badgeQuality,
                          [AudioQuality.lossless, .hires, .jyeffect, .sky, .jymaster].contains(badgeQuality) {
                    QualityWaveMark()
                        .stroke(style: StrokeStyle(lineWidth: 0.85, lineCap: .round, lineJoin: .round))
                        .frame(width: 15, height: 11)
                }
                Text(title)
                    .lineLimit(1)
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.white.opacity(0.70))
            .padding(.horizontal, 7)
            .frame(height: 21)
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.75)
            }
            .fixedSize(horizontal: true, vertical: false)
            // Taps count only on the drawn capsule, not the wider slot.
            .contentShape(Capsule())
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.rowSpace)) } action: { frame in
                visibleFrame?.wrappedValue = frame
            }
            .frame(maxWidth: .infinity, minHeight: 24)
        }
        .buttonStyle(.plain)
        .disabled(player.currentTrack == nil || player.isSwitchingAudioQuality)
        .accessibilityLabel("当前音质")
        .accessibilityValue(title)
        .accessibilityHint("弹出音质气泡卡，选择音质或切换音源")
        .popover(isPresented: $showsQualityBubble, arrowEdge: .bottom) {
            QualityBubbleCard {
                showsQualityBubble = false
                // Let the popover finish dismissing before the sheet rises.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    Self.openSourcePicker(player: player)
                }
            }
            .modifier(QualityBubblePresentation())
        }
        .accessibilityIdentifier("nowPlayingAudioQuality")
    }
}


/// 高透毛玻璃音质气泡卡：与播放页「歌词来源/-0.2 还原 +0.2/睡眠定时/
/// 下载」同款深色毛玻璃（IMG_6256 定版）——大圆角、白字、图标行、
/// 内缩发丝分隔线。各档带约大小与当前勾选，点选切换当前歌曲；
/// 底部「切换音源」进音源优选整页（功能保留）。
private struct QualityBubbleCard: View {
    let onSwitchSource: () -> Void
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var settings = SettingsManager.shared
    @Environment(\.dismiss) private var dismiss
    /// 177 信号路径：实测码率（文件大小/时长），测不到就不显示，不编造。
    @State private var measuredBitrate: Int?

    private var activeLevel: PlaybackQualityLevel {
        settings.usesCellularQuality ? settings.cellularPlaybackQuality
                                     : settings.wifiPlaybackQuality
    }

    /// 按时长与各档典型码率估算大小（参考录屏：标准约 3.6 MB /
    /// 高品质约 8.9 MB / Hi-Res 约 45.8 MB 的标法）。
    private func sizeText(_ level: PlaybackQualityLevel) -> String {
        let kbps: Double? = switch level {
        case .standard: 128
        case .higher: 192
        case .exhigh: 320
        case .lossless: 800
        case .hires: 1600
        case .master: 2800
        case .highest: nil
        }
        guard let kbps, let duration = player.currentTrack?.duration, duration > 0 else {
            return level.detail
        }
        let mb = kbps * duration / 8 / 1000
        return mb >= 100 ? String(format: "约 %.0f MB", mb)
                         : String(format: "约 %.1f MB", mb)
    }


    // MARK: - 177 信号路径（借鉴 LastWave 思路、自写；数据全来自现有播放状态）

    private var servedQuality: AudioQuality? {
        if let served = player.servedQuality.flatMap(AudioQuality.init(rawValue:)) { return served }
        if case .quality(let level)? = player.audioQualityBadgeState { return AudioQuality(rawValue: level) }
        return nil
    }

    private var signalSourceName: String? {
        if player.playsDownloadedCopy { return String(localized: "已下载的文件") }
        if player.playsCachedCopy { return String(localized: "已缓存的文件") }
        if let external = player.externalSource, !external.isEmpty { return external }
        return player.currentTrack?.provider.name
    }

    /// 实际音质低于当前偏好档 = 已降级（如实标注，不冒充偏好档）。
    private var isDegraded: Bool {
        guard !settings.alwaysHighestAudioQuality, let served = player.servedQuality else { return false }
        return !AudioCache.serves(served, settings.preferredPlaybackQuality.rawValue)
    }

    private var signalWarning: String? {
        guard let served = servedQuality else { return nil }
        return AudioQualityOption(quality: served, title: "")
            .checked(bitrate: measuredBitrate.map(Double.init)).warning
    }

    @ViewBuilder
    private var signalPathHeader: some View {
        if player.currentTrack != nil {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 12, weight: .semibold))
                    Text("信号路径")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 8)
                    if isDegraded {
                        Text("已降级")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                }
                Text(signalPathLine)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(2)
                if let signalWarning {
                    Text(signalWarning)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.red.opacity(0.9))
                        .lineLimit(2)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .task(id: signalPathKey) { await measureBitrate() }
        }
    }

    private var signalPathLine: String {
        var parts: [String] = []
        if let signalSourceName { parts.append(signalSourceName) }
        if let servedQuality {
            parts.append(AudioQualityOption.unifiedTitle(quality: servedQuality))
        } else if let title = player.externalQualityTitle, !title.isEmpty {
            parts.append(title)
        } else {
            parts.append(String(localized: "音质未知"))
        }
        if let measuredBitrate { parts.append(PlaybackBitrate.title(measuredBitrate)) }
        return parts.joined(separator: " · ")
    }

    private var signalPathKey: String {
        [player.currentTrack.map { "\($0.id)" } ?? "", player.servedQuality ?? "",
         player.externalSource ?? "", player.isSwitchingAudioQuality ? "switching" : ""]
            .joined(separator: "|")
    }

    private func measureBitrate() async {
        measuredBitrate = nil
        guard !player.isSwitchingAudioQuality, let url = player.currentAudioURL else { return }
        let duration = player.duration > 0 ? player.duration : (player.currentTrack?.duration ?? 0)
        let measured = await PlaybackBitrate.average(of: url, duration: duration)
        guard !Task.isCancelled else { return }
        measuredBitrate = measured
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            signalPathHeader
            separator
            ForEach(Array(PlaybackQualityLevel.allCases.enumerated()), id: \.element.id) { index, level in
                if index > 0 { separator }
                Button {
                    dismiss()
                    Task { await player.switchAudioQuality(to: level.quality,
                                                            alwaysHighest: level == .highest) }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "waveform")
                            .font(.system(size: 17, weight: .regular))
                            .frame(width: 24)
                        Text(level.title)
                            .font(.system(size: 17))
                        Spacer(minLength: 12)
                        Text(sizeText(level))
                            .font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.68))
                        if level == activeLevel {
                            Image(systemName: "checkmark")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .frame(height: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(player.isSwitchingAudioQuality)
            }
            separator
            Button(action: onSwitchSource) {
                HStack(spacing: 14) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 17, weight: .regular))
                        .frame(width: 24)
                    Text("切换音源")
                        .font(.system(size: 17))
                    Spacer(minLength: 12)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .frame(height: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 8)
        .frame(width: 292)
        // 167：与「切换音源」弹窗同一套高透毛玻璃。iOS 16.4+ 由
        // QualityBubblePresentation 的 presentationBackground 承接整块
        // 气泡底（系统 popover 灰底被替换，不再叠灰）；卡片自身不再
        // 叠一层材质，避免双层变灰。低版本/macOS 回退卡片自带同参数底。
        .modifier(QualityBubbleCardBackground())
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(.white.opacity(GlassSurfaceStyle.bubbleEdgeOpacity), lineWidth: 0.75)
        }
        .environment(\.colorScheme, .dark)
    }

    private var separator: some View {
        Rectangle()
            .fill(.white.opacity(0.14))
            .frame(height: 0.5)
            .padding(.horizontal, 20)
    }
}

/// 气泡卡在 iPhone 上也保持 popover 形态（16.4+），高透毛玻璃底；
/// 低版本回退系统 popover/sheet 形态，内容不变。
/// 167：原 presentationBackground(.clear) 在真机上没有清掉系统
/// popover 的浅灰底，卡片材质叠在灰底上成了灰色近不透明（IMG_6571），
/// 与「切换音源」弹窗（IMG_6570 高透）不一致。改把同一套
/// GlassSurfaceStyle 气泡参数（ultraThinMaterial 0.45 + 黑面 0.16）
/// 直接作为 presentationBackground，整块替换系统底（含箭头），
/// 透底程度与切换音源弹窗一致，白字保持清晰。
private struct QualityBubblePresentation: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 16.4, *) {
            content
                .presentationCompactAdaptation(.popover)
                .presentationBackground {
                    ZStack {
                        Rectangle().fill(.ultraThinMaterial)
                            .opacity(GlassSurfaceStyle.bubbleMaterialOpacity)
                        Rectangle().fill(Color.black.opacity(GlassSurfaceStyle.bubbleFaceOpacity))
                    }
                    .ignoresSafeArea()
                }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// 卡片自带底：仅低版本 iOS / macOS 回退时使用，参数与
/// presentationBackground 同一真源；iOS 16.4+ 不叠加。
private struct QualityBubbleCardBackground: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 16.4, *) {
            content
        } else {
            content.background { bubbleBackground }
        }
        #else
        content.background { bubbleBackground }
        #endif
    }

    private var bubbleBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(.ultraThinMaterial).opacity(GlassSurfaceStyle.bubbleMaterialOpacity)
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.black.opacity(GlassSurfaceStyle.bubbleFaceOpacity))
        }
    }
}

/// Three flowing strokes identify lossless/high-resolution audio without a
/// disclosure arrow. The mark remains crisp at the compact badge size.
private struct QualityWaveMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let width = rect.width * 0.72
        for wave in 0..<3 {
            let offset = CGFloat(wave) * rect.width * 0.14
            for step in 0...32 {
                let t = CGFloat(step) / 32
                let point = CGPoint(
                    x: rect.minX + offset + width * t,
                    y: rect.midY - sin(t * .pi * 2) * rect.height * 0.38
                )
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
        return path
    }
}

/// MeloX's AutoMix status: a waveform that keeps pulsing, 混音中, a short
/// progress bar and the percentage, in the quality badge's place.
private struct AutoMixStatusPill: View {
    @ObservedObject var status: AutoMixTransitionStatus

    private var percent: Int { status.percent ?? 0 }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "waveform")
                .font(.system(size: 9, weight: .semibold))
                .modifier(AutoMixWaveformPulse())
            Text("混音中")
                .lineLimit(1)
            AutoMixProgressBar(fraction: Double(percent) / 100)
                .frame(width: 30, height: 3)
            Text(verbatim: "\(percent)%")
                .monospacedDigit()
                .lineLimit(1)
                .frame(minWidth: 24, alignment: .trailing)
        }
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(.white.opacity(0.86))
        .padding(.horizontal, 8)
        .frame(height: 21)
        .background(Capsule().fill(.white.opacity(0.16)))
        .overlay { Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.75) }
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: .infinity, minHeight: 24)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("自动混音中")
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier("nowPlayingAutoMixStatus")
    }

    private var accessibilityValue: String {
        if let title = status.incomingTitle, !title.isEmpty {
            return String(localized: "正在过渡到\(title)，\(percent)%")
        }
        return "\(percent)%"
    }
}

/// A thin track the same on every OS; the system linear `ProgressView`
/// draws differently on macOS and iPadOS 16.
private struct AutoMixProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(.white.opacity(0.9))
                    .frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .animation(.linear(duration: 0.12), value: fraction)
    }
}

/// The waveform's iterative variable-colour pulse (MeloX); on iPadOS 16,
/// which has no symbol effects, a gentle opacity breath stands in.
private struct AutoMixWaveformPulse: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, macOS 14.0, *) {
            content
                .symbolEffect(.variableColor.iterative, options: .repeating.speed(1.2), isActive: !reduceMotion)
        } else {
            content
                .opacity(reduceMotion ? 1 : (dimmed ? 0.35 : 1))
                .onAppear {
                    guard !reduceMotion else { return }
                    withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { dimmed = true }
                }
        }
    }
}
