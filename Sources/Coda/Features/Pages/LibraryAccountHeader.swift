import SwiftUI
#if os(iOS)
import CoreMotion
import UIKit
#endif

/// One signed-in platform's account as the library header shows it.
struct LibraryAccountEntry: Identifiable, Equatable {
    let provider: MusicProvider
    let nickname: String
    let avatarURL: String?
    var id: MusicProvider { provider }
}

extension LibraryAccountEntry {
    /// Every signed-in, enabled account, in the user's platform order.
    @MainActor static var enabled: [LibraryAccountEntry] {
        let mode = AggregateMode.shared, account = AccountStore.shared
        return mode.providers.compactMap { provider in
            if provider == account.provider, let profile = account.profile {
                return LibraryAccountEntry(provider: provider, nickname: profile.nickname, avatarURL: profile.avatarUrl.flatMap { $0.isEmpty ? nil : $0 } ?? mode.account(of: provider)?.avatarURL)
            }
            guard let item = mode.account(of: provider) else { return nil }
            return LibraryAccountEntry(provider: provider, nickname: item.nickname, avatarURL: item.avatarURL)
        }
    }
}

/// A shortcut beyond cloud, recents and downloads: a labeled capsule where the
/// header has room, else an item of its "more" menu.
struct LibraryShortcut: Identifiable {
    let title: String
    let icon: String
    let action: () -> Void
    var id: String { icon }
}

/// 161 音乐库顶部（用户 2026-12-18 两图定版）：一排平台账号头像
/// （设置里选了几个音乐平台就出现几个，全选全显、没选不显、一个
/// 都没选整排不显示），头像右下角平台徽标、下方平台名，当前平台
/// 红色描边圈+加粗，未登录灰色默认头像；功能入口（云盘/最近/下载
/// 与更多里的收藏/播客/听歌报告等）排在头像排下方。点头像切换
/// 当前平台，沿用现有账号切换逻辑。
struct LibraryAccountHeader: View {
    typealias Entry = LibraryAccountEntry

    let entries: [Entry]
    let hasCloud: Bool
    let onLogin: () -> Void
    let onCloud: () -> Void
    let onRecents: () -> Void
    let onDownloads: () -> Void
    let extras: [LibraryShortcut]

    @ObservedObject private var aggregate = AggregateMode.shared
    @ObservedObject private var account = AccountStore.shared
    @State private var width: CGFloat = 0
    @State private var fluid = FluidAvatarEngine()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var headerVisible = false
    @State private var fluidAwake = true

    static var height: CGFloat { 100 }

    /// 设置里选中的平台：已启用且已登录或以游客选中的平台，
    /// 按用户平台顺序。酷我等未预置插件不在注册表里，不会出现。
    private var selectedProviders: [MusicProvider] { aggregate.browsingProviders }
    private var currentProvider: MusicProvider? {
        if selectedProviders.contains(account.provider) { return account.provider }
        return selectedProviders.first
    }
    private func entry(for provider: MusicProvider) -> Entry? {
        entries.first { $0.provider == provider }
    }

    var body: some View {
        VStack(alignment: .center, spacing: 14) {
            if !selectedProviders.isEmpty {
                avatarRow
                if let current = currentProvider,
                   let nickname = entry(for: current)?.nickname,
                   !nickname.isEmpty {
                    Text(nickname)
                        .font(.system(size: 20, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            } else {
                Button(action: onLogin) {
                    Text("登录 Coda")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            functionGrid
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// 166 流体头像：原头像排范围以内自由流动，随手机倾斜像水一样
    /// 改变方向（重力+浮力+碰撞避让+边界约束），不扩大占位。
    /// 页面不可见/后台/减动效时停传感器与动画时钟，防功耗。
    private var avatarRow: some View {
        let count = max(selectedProviders.count, 1)
        // 173 流体范围只限原头像排本身（count×88+间距，居中），
        // 不用整页宽度——iPad 横屏整页约 1100pt 会把头像甩散全屏。
        let rowWidth = CGFloat(count) * 88 + CGFloat(count - 1) * 12
        let available = min(width > 0 ? width : 360, rowWidth)
        let itemWidth = min(88, max(62, (available - CGFloat(count - 1) * 12) / CGFloat(count)))
        let side = min(72, max(52, itemWidth - 14))
        // 175: physics area is tall enough for a real fall to the bottom and
        // free up/down travel (was itemHeight+18: only 18pt of vertical
        // travel, avatars hung mid-air). Labels live in a fixed row below
        // the physics area so moving avatars never press over the text.
        let areaHeight = side + 92
        let running = headerVisible && scenePhase == .active && !reduceMotion && fluidAwake
        let fps = DisplayRefreshPolicy.currentCadence(for: .interactive).preferredFPS
        return VStack(spacing: 6) {
            TimelineView(.animation(minimumInterval: 1.0 / Double(fps), paused: !running)) { context in
                ZStack {
                    ForEach(Array(selectedProviders.enumerated()), id: \.element) { index, provider in
                        avatarItem(provider, side: side, itemWidth: itemWidth)
                            .scaleEffect(x: fluid.squeeze(at: index).width,
                                         y: fluid.squeeze(at: index).height)
                            .offset(fluid.offset(at: index))
                    }
                }
                .frame(width: available, height: areaHeight)
                .onChange(of: context.date) { _ in
                    fluid.step(now: context.date, count: count,
                               area: CGSize(width: available, height: areaHeight),
                               item: CGSize(width: side, height: side))
                }
            }
            HStack(spacing: 12) {
                ForEach(selectedProviders, id: \.self) { provider in
                    Text(provider.name)
                        .font(.system(size: 13, weight: provider == currentProvider ? .bold : .regular))
                        .foregroundStyle(provider == currentProvider ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: itemWidth)
                }
            }
            .frame(width: available)
        }
        .onAppear {
            headerVisible = true
            fluid.step(now: Date(), count: count,
                       area: CGSize(width: available, height: areaHeight),
                       item: CGSize(width: side, height: side))
            fluid.onAwakeChange = { awake in fluidAwake = awake }; fluid.setActive(scenePhase == .active && !reduceMotion)
        }
        .onDisappear {
            headerVisible = false
            fluid.setActive(false)
        }
        .onChange(of: scenePhase) { phase in
            fluid.setActive(headerVisible && phase == .active && !reduceMotion)
        }
        .onChange(of: reduceMotion) { reduced in
            fluid.setActive(headerVisible && scenePhase == .active && !reduced)
            if reduced { fluid.reset() }
        }
    }

    private func avatarItem(_ provider: MusicProvider, side: CGFloat,
                            itemWidth: CGFloat) -> some View {
        let isCurrent = provider == currentProvider
        let accountEntry = entry(for: provider)
        return Button {
            select(provider)
        } label: {
            ZStack(alignment: .bottomTrailing) {
                    Group {
                        if let url = accountEntry?.avatarURL.flatMap(URL.init(string:)) {
                            CachedAsyncImage(url: url) { placeholder(side: side) }
                        } else {
                            placeholder(side: side)
                        }
                    }
                    .frame(width: side, height: side)
                    .clipShape(Circle())
                    .overlay(
                        Circle().strokeBorder(
                            isCurrent ? Color.red : Color.primary.opacity(0.08),
                            lineWidth: isCurrent ? 3 : 1))
                    PlatformMark(provider: provider, size: 18)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(.background))
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                        .offset(x: 4, y: 4)
            }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(provider.name)
        .accessibilityValue(isCurrent ? "当前平台" : "")
    }

    private func placeholder(side: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color.primary.opacity(0.10))
            Image(systemName: "person.fill")
                .font(.system(size: side * 0.42))
                .foregroundStyle(.secondary)
        }
    }

    /// 点头像切换当前平台：已登录账号设为默认上下文并启用；
    /// 未登录（游客选中）点头像走登录。
    private func select(_ provider: MusicProvider) {
        guard provider != currentProvider else { return }
        guard let item = aggregate.account(of: provider) else {
            onLogin()
            return
        }
        Task {
            aggregate.setEnabled(true, provider: provider)
            try? await MusicAccountManager.shared.makeBase(item)
            await aggregate.refresh(force: true)
        }
    }

    /// 166 功能入口压成一排小图标小字（总高约 44pt），点击不变，
    /// 文字完整显示不截断。
    private var functionGrid: some View {
        HStack(alignment: .top, spacing: 2) {
            functionItem(title: String(localized: "云盘"), icon: "icloud",
                         disabled: !hasCloud, action: onCloud)
            functionItem(title: String(localized: "最近"), icon: "clock",
                         action: onRecents)
            functionItem(title: String(localized: "下载"), icon: "arrow.down",
                         action: onDownloads)
            ForEach(extras) { extra in
                functionItem(title: extra.title, icon: extra.icon, action: extra.action)
            }
        }
    }

    private func functionItem(title: String, icon: String,
                              disabled: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .accessibilityLabel(title)
    }
}

/// One round icon-only shortcut.
private struct LibraryShortcutCircle: View {
    let icon: String
    /// Only the menu keeps the glass's own touch response; it opens in place.
    var interactive = false
    var side: CGFloat = 48

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: side * 20 / 48, weight: .semibold))
            .frame(width: side, height: side)
            .libraryGlass(in: Circle(), interactive: interactive)
    }
}

/// One shortcut as an icon and its name in a capsule, for wide headers.
private struct LibraryShortcutCapsule: View {
    static let height: CGFloat = 44
    let title: String
    let icon: String

    var body: some View {
        LibraryShortcutCapsuleLabel(title: title, icon: icon)
            .libraryGlass(in: Capsule())
    }
}

/// The capsule's content at its full size, without the glass.
private struct LibraryShortcutCapsuleLabel: View {
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(height: LibraryShortcutCapsule.height)
    }
}

extension View {
    /// The one surface every button of the library page sits on. On iOS before 26
    /// the glass does not take taps, so the shape does (see AGENTS.md).
    func libraryGlass(in shape: some Shape, interactive: Bool = false) -> some View {
        #if os(macOS)
        compatGlass(in: shape)
            .contentShape(Rectangle())
        #else
        compatGlass(interactive: interactive, in: shape)
            .contentShape(shape)
        #endif
    }
}

/// 168 自由流体头像：无锚点，头像在原范围以内完全自由流动。
/// 重力（倾斜）驱动、互相碰撞挤压变形、碰边回弹；静止且重力
/// 不变时停帧（TimelineView paused），后台/不可见/减动效停传感器。
/// 引擎不发布状态，位置只由 TimelineView 时钟读取，避免整页重绘。
@MainActor
final class FluidAvatarEngine {
    var onAwakeChange: ((Bool) -> Void)?
    private(set) var isSettled = false
    private var positions: [CGPoint] = []
    private var velocities: [CGVector] = []
    private var squeezes: [CGSize] = []
    private var lastStep: Date?
    private var gravity = CGVector(dx: 0, dy: 0)
    private var lastGravity = CGVector(dx: 0, dy: 0)
    private var areaSize = CGSize.zero
    #if os(iOS)
    private let motion = CMMotionManager()
    #endif

    func offset(at index: Int) -> CGSize {
        guard positions.indices.contains(index) else { return .zero }
        return CGSize(width: positions[index].x - areaSize.width / 2,
                      height: positions[index].y - areaSize.height / 2)
    }
    func squeeze(at index: Int) -> CGSize {
        squeezes.indices.contains(index) ? squeezes[index] : CGSize(width: 1, height: 1)
    }
    func reset() {
        velocities = velocities.map { _ in .zero }
        squeezes = squeezes.map { _ in CGSize(width: 1, height: 1) }
        lastStep = nil
        setSettled(true)
    }
    private func setSettled(_ settled: Bool) {
        guard isSettled != settled else { return }
        isSettled = settled
        onAwakeChange?(!settled)
    }
    func setActive(_ active: Bool) {
        #if os(iOS)
        if active {
            guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
            motion.deviceMotionUpdateInterval = 1.0 / 60
            motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                guard let self, let g = data?.gravity else { return }
                self.gravity = Self.screenGravity(g)
                // 摇晃跟随：用户加速度给冲量，头像随晃动滚动。
                if let ua = data?.userAcceleration {
                    let a = Self.screenGravity(ua)
                    if hypot(a.dx, a.dy) > 0.08 {
                        for i in self.velocities.indices {
                            self.velocities[i].dx += a.dx * 60
                            self.velocities[i].dy += a.dy * 60
                        }
                        self.setSettled(false)
                    }
                }
                if hypot(self.gravity.dx - self.lastGravity.dx,
                         self.gravity.dy - self.lastGravity.dy) > 0.015 {
                    self.lastGravity = self.gravity
                    self.setSettled(false)
                }
            }
            setSettled(false)
        } else {
            motion.stopDeviceMotionUpdates()
            gravity = .zero; lastStep = nil
            setSettled(true)
        }
        #endif
    }
    #if os(iOS)
    private static func screenGravity(_ g: CMAcceleration) -> CGVector {
        let orientation = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .interfaceOrientation ?? .portrait
        switch orientation {
        case .portraitUpsideDown: return CGVector(dx: -g.x, dy: g.y)
        case .landscapeLeft: return CGVector(dx: -g.y, dy: -g.x)
        case .landscapeRight: return CGVector(dx: g.y, dy: g.x)
        default: return CGVector(dx: g.x, dy: -g.y)
        }
    }
    #endif

    func step(now: Date, count: Int, area: CGSize, item: CGSize) {
        guard count > 0, area.width > 0, area.height > 0 else { return }
        // 区域尺寸显著变化（旋转/宽度迟到）按比例缩放位置，不跳变不甩出。
        if areaSize.width > 0, areaSize.height > 0,
           abs(area.width - areaSize.width) > 1 || abs(area.height - areaSize.height) > 1,
           positions.count == count {
            let sx = area.width / areaSize.width, sy = area.height / areaSize.height
            positions = positions.map { CGPoint(x: $0.x * sx, y: $0.y * sy) }
            setSettled(false)
        }
        areaSize = area
        if positions.count != count {
            // 初始散布在范围内（非固定排位），随后完全自由流动。
            positions = (0..<count).map { i in
                let fx = count == 1 ? 0.5 : 0.14 + 0.72 * CGFloat(i) / CGFloat(count - 1)
                let fy: CGFloat = i % 2 == 0 ? 0.22 : 0.40
                return CGPoint(x: area.width * fx, y: area.height * fy)
            }
            velocities = Array(repeating: .zero, count: count)
            squeezes = Array(repeating: CGSize(width: 1, height: 1), count: count)
            lastStep = now
            setSettled(false)
            return
        }
        if isSettled { lastStep = now; return }
        let dt = min(max(now.timeIntervalSince(lastStep ?? now), 0), 1.0 / 30)
        lastStep = now
        guard dt > 0 else { return }
        // 173 重力掉落（用户定版）：无浮力，头像受重力往下掉落堆叠，
        // 倾斜随重力方向滚动，摇晃由 userAcceleration 冲量跟随。
        for i in 0..<count {
            var v = velocities[i]
            // Baseline gravity even before first motion sample / held flat:
            // avatars must fall to the bottom, never hang mid-air.
            let g = hypot(gravity.dx, gravity.dy) < 0.05 ? CGVector(dx: 0, dy: 1) : gravity
            v.dx += g.dx * 1500 * dt
            v.dy += g.dy * 1500 * dt
            let damp = pow(0.55, dt) // light drag: free, bouncy, still settles
            v.dx *= damp; v.dy *= damp
            let speed = hypot(v.dx, v.dy)
            if speed > 620 { v.dx *= 620 / speed; v.dy *= 620 / speed }
            velocities[i] = v
            positions[i].x += v.dx * dt
            positions[i].y += v.dy * dt
            squeezes[i] = CGSize(width: 1 + (squeezes[i].width - 1) * 0.82,
                                 height: 1 + (squeezes[i].height - 1) * 0.82)
        }
        // 碰撞：推开不重叠 + 挤压变形（沿法向压扁、切向鼓起）
        let radius = item.width / 2 + 3
        if count > 1 {
            for i in 0..<(count - 1) {
                for j in (i + 1)..<count {
                    var dx = positions[j].x - positions[i].x
                    var dy = positions[j].y - positions[i].y
                    var dist = hypot(dx, dy)
                    let minDist = radius * 2
                    if dist < 0.01 { dx = 0.01; dy = 0; dist = 0.01 }
                    if dist < minDist {
                        let overlap = minDist - dist
                        let nx = dx / dist, ny = dy / dist
                        positions[i].x -= nx * overlap / 2
                        positions[i].y -= ny * overlap / 2
                        positions[j].x += nx * overlap / 2
                        positions[j].y += ny * overlap / 2
                        let rel = (velocities[j].dx - velocities[i].dx) * nx
                            + (velocities[j].dy - velocities[i].dy) * ny
                        if rel < 0 {
                            let impulse = -rel * 0.72
                            velocities[i].dx -= impulse * nx; velocities[i].dy -= impulse * ny
                            velocities[j].dx += impulse * nx; velocities[j].dy += impulse * ny
                            let squash = min(0.16, -rel / 900)
                            for k in [i, j] {
                                squeezes[k] = CGSize(
                                    width: 1 - squash * abs(nx) + squash * 0.6 * abs(ny),
                                    height: 1 - squash * abs(ny) + squash * 0.6 * abs(nx))
                            }
                        }
                    }
                }
            }
        }
        // 边界回弹 + 挤压
        let halfW = item.width / 2, halfH = item.height / 2
        for i in 0..<count {
            if positions[i].x < halfW {
                positions[i].x = halfW
                if velocities[i].dx < 0 {
                    squeezes[i].width = 1 - min(0.14, -velocities[i].dx / 1400)
                    velocities[i].dx = -velocities[i].dx * 0.62
                }
            }
            if positions[i].x > area.width - halfW {
                positions[i].x = area.width - halfW
                if velocities[i].dx > 0 {
                    squeezes[i].width = 1 - min(0.14, velocities[i].dx / 1400)
                    velocities[i].dx = -velocities[i].dx * 0.62
                }
            }
            if positions[i].y < halfH {
                positions[i].y = halfH
                if velocities[i].dy < 0 {
                    squeezes[i].height = 1 - min(0.14, -velocities[i].dy / 1400)
                    velocities[i].dy = -velocities[i].dy * 0.62
                }
            }
            if positions[i].y > area.height - halfH {
                positions[i].y = area.height - halfH
                if velocities[i].dy > 0 {
                    squeezes[i].height = 1 - min(0.14, velocities[i].dy / 1400)
                    velocities[i].dy = -velocities[i].dy * 0.62
                }
            }
        }
        // 静止判定：速度全低且重力稳定 -> 停帧，倾斜变化再唤醒
        let maxSpeed = velocities.map { hypot($0.dx, $0.dy) }.max() ?? 0
        if maxSpeed < 4 { setSettled(true) }
    }
}
