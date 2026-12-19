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
        // 176: restore the original full header width as the fluid area
        // (173 narrowed it to the avatar row itself and the user found the
        // range too small). Cap only very wide iPad layouts so avatars do
        // not scatter across a 1100pt screen.
        let available = min(width > 0 ? width : 360, 760)
        let itemWidth = min(92, max(66, (available - CGFloat(count - 1) * 12) / CGFloat(count)))
        let side = min(72, max(52, itemWidth - 16))
        // Avatar + platform name move as one unit (user: the name must not
        // stay fixed while the avatar drifts away from it).
        let itemHeight = side + 24
        let areaHeight = itemHeight + 108
        let item = CGSize(width: itemWidth, height: itemHeight)
        let running = headerVisible && scenePhase == .active && !reduceMotion && fluidAwake
        let fps = DisplayRefreshPolicy.currentCadence(for: .interactive).preferredFPS
        return TimelineView(.animation(minimumInterval: 1.0 / Double(fps), paused: !running)) { context in
            ZStack {
                ForEach(Array(selectedProviders.enumerated()), id: \.element) { index, provider in
                    avatarItem(provider, side: side, itemWidth: itemWidth, itemHeight: itemHeight)
                        // offset() advances physics for this frame before
                        // reading positions (stepping in onChange lagged a
                        // frame and juddered); advance is date-idempotent.
                        .offset(fluid.offset(at: index, date: context.date, count: count,
                                             area: CGSize(width: available, height: areaHeight),
                                             item: item))
                        .scaleEffect(x: fluid.squeeze(at: index).width,
                                     y: fluid.squeeze(at: index).height)
                }
            }
            .frame(width: available, height: areaHeight)
        }
        .onAppear {
            headerVisible = true
            fluid.advance(to: Date(), count: count,
                          area: CGSize(width: available, height: areaHeight),
                          item: item)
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
                            itemWidth: CGFloat, itemHeight: CGFloat) -> some View {
        let isCurrent = provider == currentProvider
        let accountEntry = entry(for: provider)
        return Button {
            select(provider)
        } label: {
            VStack(spacing: 4) {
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
            Text(provider.name)
                .font(.system(size: 13, weight: isCurrent ? .bold : .regular))
                .foregroundStyle(isCurrent ? Color.primary : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: itemWidth)
            }
            .frame(width: itemWidth, height: itemHeight)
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
    private var previousPositions: [CGPoint] = []
    private var velocities: [CGVector] = []
    private var accumulator: TimeInterval = 0
    private var lastAdvance: Date?
    private var smoothedGravity = CGVector(dx: 0, dy: 0)
    private var squeezes: [CGSize] = []
    private var lastStep: Date?
    private var gravity = CGVector(dx: 0, dy: 0)
    private var lastGravity = CGVector(dx: 0, dy: 0)
    private var areaSize = CGSize.zero
    #if os(iOS)
    private let motion = CMMotionManager()
    #endif

    func offset(at index: Int, date: Date, count: Int, area: CGSize, item: CGSize) -> CGSize {
        advance(to: date, count: count, area: area, item: item)
        return offset(at: index)
    }
    func offset(at index: Int) -> CGSize {
        guard positions.indices.contains(index) else { return .zero }
        // Render interpolation between fixed physics steps: motion stays
        // smooth at any display rate instead of stepping at physics rate.
        let alpha = min(max(accumulator / Self.fixedStep, 0), 1)
        let prev = previousPositions.indices.contains(index) ? previousPositions[index] : positions[index]
        let x = prev.x + (positions[index].x - prev.x) * alpha
        let y = prev.y + (positions[index].y - prev.y) * alpha
        return CGSize(width: x - areaSize.width / 2,
                      height: y - areaSize.height / 2)
    }
    private static let fixedStep: TimeInterval = 1.0 / 240
    func squeeze(at index: Int) -> CGSize {
        squeezes.indices.contains(index) ? squeezes[index] : CGSize(width: 1, height: 1)
    }
    func reset() {
        velocities = velocities.map { _ in .zero }
        squeezes = squeezes.map { _ in CGSize(width: 1, height: 1) }
        lastStep = nil
        accumulator = 0
        previousPositions = positions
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
                // Low-pass the gravity vector: raw 60Hz samples step the
                // force direction every callback and read as judder.
                let raw = Self.screenGravity(g)
                if hypot(self.smoothedGravity.dx, self.smoothedGravity.dy) < 0.01 {
                    self.smoothedGravity = raw
                } else {
                    self.smoothedGravity.dx += (raw.dx - self.smoothedGravity.dx) * 0.22
                    self.smoothedGravity.dy += (raw.dy - self.smoothedGravity.dy) * 0.22
                }
                self.gravity = self.smoothedGravity
                // 摇晃跟随：用户加速度给冲量，头像随晃动滚动。
                if let ua = data?.userAcceleration {
                    let a = Self.screenGravity(ua)
                    let mag = hypot(a.dx, a.dy)
                    if mag > 0.08 {
                        let scale = min(mag, 1.2) / mag * 34
                        for i in self.velocities.indices {
                            self.velocities[i].dx += a.dx * scale
                            self.velocities[i].dy += a.dy * scale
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

    /// Fixed-timestep physics (240Hz substeps, 3 items: negligible CPU)
    /// decoupled from render rate, with interpolation in offset(at:).
    /// Variable-dt integration at display rate juddered whenever a frame
    /// landed early/late. Returns true; idempotent for a repeated date.
    @discardableResult
    func advance(to now: Date, count: Int, area: CGSize, item: CGSize) -> Bool {
        guard count > 0, area.width > 0, area.height > 0 else { return true }
        if areaSize.width > 0, areaSize.height > 0,
           abs(area.width - areaSize.width) > 1 || abs(area.height - areaSize.height) > 1,
           positions.count == count {
            let sx = area.width / areaSize.width, sy = area.height / areaSize.height
            positions = positions.map { CGPoint(x: $0.x * sx, y: $0.y * sy) }
            previousPositions = positions
            setSettled(false)
        }
        areaSize = area
        if positions.count != count {
            positions = (0..<count).map { i in
                let fx = count == 1 ? 0.5 : 0.14 + 0.72 * CGFloat(i) / CGFloat(count - 1)
                let fy: CGFloat = i % 2 == 0 ? 0.20 : 0.38
                return CGPoint(x: area.width * fx, y: area.height * fy)
            }
            previousPositions = positions
            velocities = Array(repeating: .zero, count: count)
            squeezes = Array(repeating: CGSize(width: 1, height: 1), count: count)
            lastAdvance = now
            accumulator = 0
            setSettled(false)
            return true
        }
        guard !isSettled else { lastAdvance = now; accumulator = 0; previousPositions = positions; return true }
        let elapsed = min(max(now.timeIntervalSince(lastAdvance ?? now), 0), 0.1)
        lastAdvance = now
        accumulator += elapsed
        var steps = 0
        while accumulator >= Self.fixedStep && steps < 32 {
            previousPositions = positions
            integrate(dt: Self.fixedStep, count: count, area: area, item: item)
            accumulator -= Self.fixedStep
            steps += 1
            if isSettled { accumulator = 0; previousPositions = positions; break }
        }
        if steps == 32 { accumulator = 0 }
        return true
    }

    private func integrate(dt: TimeInterval, count: Int, area: CGSize, item: CGSize) {
        // 重力掉落：无浮力，头像受重力往下掉落堆叠，倾斜随重力滚动。
        for i in 0..<count {
            var v = velocities[i]
            let g = hypot(gravity.dx, gravity.dy) < 0.05 ? CGVector(dx: 0, dy: 1) : gravity
            v.dx += g.dx * 1500 * dt
            v.dy += g.dy * 1500 * dt
            let damp = CGFloat(pow(0.55, Double(dt)))
            v.dx *= damp; v.dy *= damp
            let speed = hypot(v.dx, v.dy)
            if speed > 620 { v.dx *= 620 / speed; v.dy *= 620 / speed }
            velocities[i] = v
            positions[i].x += v.dx * dt
            positions[i].y += v.dy * dt
            let decay = CGFloat(pow(0.001, Double(dt))) // frame-rate independent squeeze decay
            squeezes[i] = CGSize(width: 1 + (squeezes[i].width - 1) * decay,
                                 height: 1 + (squeezes[i].height - 1) * decay)
        }
        // 碰撞：按整体（头像+名字）宽度推开，名字互不压住
        let radius = item.width / 2 + 2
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
        // 静止判定：慢且已落到重力方向的边上才停帧，避免在空中
        // 速度过零点误判静止、头像悬在中间。
        let maxSpeed = velocities.map { hypot($0.dx, $0.dy) }.max() ?? 0
        if maxSpeed < 5 {
            let g = hypot(gravity.dx, gravity.dy) < 0.05 ? CGVector(dx: 0, dy: 1) : gravity
            let resting = positions.allSatisfy { pos in
                (g.dy > 0.3 && pos.y >= area.height - halfH - 2)
                    || (g.dy < -0.3 && pos.y <= halfH + 2)
                    || (g.dx > 0.3 && pos.x >= area.width - halfW - 2)
                    || (g.dx < -0.3 && pos.x <= halfW + 2)
                    || hypot(g.dx, g.dy) < 0.3
            }
            // Stacked on another avatar counts as resting too.
            let stacked = count > 1 && positions.indices.allSatisfy { i in
                positions[i].y >= area.height - halfH - 2
                    || positions.indices.contains { j in
                        j != i && positions[j].y > positions[i].y
                            && hypot(positions[j].x - positions[i].x,
                                     positions[j].y - positions[i].y) < radius * 2 + 2
                    }
            }
            if resting || stacked { setSettled(true) }
        }
    }
}
