#if os(iOS)
import SwiftUI
import UIKit

@MainActor
final class MijiaScreen: ObservableObject {
    @Published var state: MijiaControl.State
    @Published var qr: UIImage?
    let control: MijiaControl
    var capture: () -> Void = {}
    var diagnostics: () -> Void = {}
    var save: () -> Void = {}
    var scanWithMijia: () -> Void = {}
    var openMijia: () -> Void = {}
    var settings: () -> Void = {}
    #if targetEnvironment(simulator)
    var compactFixture = false
    var rotationFixture = false
    var simulatedBadge: (String, String) -> String? = { _, _ in nil }
    #endif

    init(_ control: MijiaControl) {
        self.control = control
        state = control.state.presented
        control.changed = { [weak self] state in self?.state = state.presented }
    }
}

#if targetEnvironment(simulator)
private struct MijiaCurtainTouchProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> MijiaCurtainTouchView {
        let view = MijiaCurtainTouchView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }

    func updateUIView(_ uiView: MijiaCurtainTouchView, context: Context) {}
}
#endif

private enum Wood {
    static let background = Color(red: 250/255, green: 239/255, blue: 223/255)
    static let surface = Color(red: 247/255, green: 239/255, blue: 224/255)
    static let card = Color(red: 251/255, green: 245/255, blue: 232/255)
    static let sunken = Color(red: 217/255, green: 204/255, blue: 182/255)
    static let ink = Color(red: 58/255, green: 40/255, blue: 27/255)
    static let muted = Color(red: 107/255, green: 82/255, blue: 64/255)
    static let outline = Color(red: 90/255, green: 61/255, blue: 39/255)
    static let line = Color(red: 225/255, green: 209/255, blue: 184/255)
    static let accent = Color(red: 165/255, green: 98/255, blue: 29/255)
    static let onAccent = Color(red: 255/255, green: 248/255, blue: 236/255)
    static let veil = Color(red: 22/255, green: 27/255, blue: 39/255).opacity(0.56)
    static let dialogVeil = Color(red: 8/255, green: 10/255, blue: 16/255).opacity(0.56)
}

private struct WoodButton: ButtonStyle {
    var primary = false
    var stretched = false
    var fullWidth = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(primary ? Wood.onAccent : Wood.ink)
            .padding(.horizontal, 14)
            .frame(minWidth: 44, maxWidth: (stretched || fullWidth) ? .infinity : nil, minHeight: stretched ? 52 : 44)
            .modifier(WoodPlate(fill: primary ? Wood.accent : Wood.surface, radius: 4, step: 0))
            .offset(y: configuration.isPressed ? 1 : 0)
            .contentShape(Rectangle())
            #if targetEnvironment(simulator)
            .onChange(of: configuration.isPressed) { pressed in
                if primary && stretched && pressed { MijiaFixtureTrace.record("primary-pressed") }
            }
            #endif
    }
}

private struct ToolbarButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Wood.ink)
            .frame(width: 44, height: 44)
            .modifier(WoodPlate(step: configuration.isPressed ? 1 : 3))
            .offset(y: configuration.isPressed ? 2 : 0)
            .contentShape(Rectangle())
    }
}

private struct TextButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: configuration.isPressed ? 1 : 0)
            .contentShape(Rectangle())
    }
}

private final class IsolatedShell: UIViewController {
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
}

// The visible background stays mounted. Only the child host crosses the UIKit
// interaction/accessibility boundary, never a common ancestor of the dialog.
@MainActor
private struct Isolated<Content: View>: UIViewControllerRepresentable {
    let blocked: Bool
    let content: Content

    init(blocked: Bool, @ViewBuilder content: () -> Content) {
        self.blocked = blocked
        self.content = content()
    }

    func makeCoordinator() -> UIHostingController<Content> {
        UIHostingController(rootView: content)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let shell = IsolatedShell()
        shell.view.backgroundColor = .clear
        let host = context.coordinator
        shell.addChild(host)
        host.view.backgroundColor = .clear
        host.view.frame = shell.view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        shell.view.addSubview(host.view)
        host.didMove(toParent: shell)
        applyIsolation(shell, host)
        return shell
    }

    func updateUIViewController(_ shell: UIViewController, context: Context) {
        let host = context.coordinator
        host.rootView = content
        applyIsolation(shell, host)
    }

    private func applyIsolation(_ shell: UIViewController, _ host: UIHostingController<Content>) {
        host.view.accessibilityElementsHidden = blocked
        host.view.isUserInteractionEnabled = !blocked
        shell.view.isUserInteractionEnabled = !blocked
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: UIViewController,
                      context: Context) -> CGSize? {
        if let width = proposal.width, let height = proposal.height {
            return CGSize(width: width, height: height)
        }
        // A toast owns only its rounded plate, not a transparent full-screen hit area.
        return context.coordinator.sizeThatFits(in: proposal.replacingUnspecifiedDimensions(
            by: UIView.layoutFittingExpandedSize))
    }
}

#if targetEnvironment(simulator)
// Preserve the controls' own labels and switch values. These two buttons have no value of their own.
private struct FixtureValue: ViewModifier {
    let mode: String
    let value: String

    @ViewBuilder func body(content: Content) -> some View {
        let env = ProcessInfo.processInfo.environment
        if env["SMARTHOME_I1_FIXTURE"] == "1" && env["SMARTHOME_I1_MODE"] == mode {
            content.accessibilityValue(Text(value))
        } else {
            content
        }
    }
}

private enum RotationPart: CaseIterable {
    case viewport, row, highlight, card
}

private struct RotationSample: Equatable, Sendable {
    let wide: Bool
    let frame: CGRect
}

private struct RotationGeometry: ViewModifier {
    let part: RotationPart
    let wide: Bool
    let enabled: Bool
    let report: (RotationPart, RotationSample) -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            let space = part == .row || part == .viewport ? "mijia-page" : "mijia-rotation-canvas"
            let measured = content.onGeometryChange(for: RotationSample.self) {
                RotationSample(wide: wide, frame: $0.frame(in: .named(space)))
            } action: { report(part, $0) }
            if part == .viewport {
                measured.accessibilityIdentifier("mijia-rotation-list")
            } else {
                measured
            }
        } else {
            content
        }
    }
}
#endif

private struct FocusRequest: Equatable {
    enum Target: Equatable { case menu, row(String) }
    let id = UUID()
    let target: Target
}

private struct FocusTarget: ViewModifier {
    let request: FocusRequest?
    let target: FocusRequest.Target
    @AccessibilityFocusState private var focused: Bool

    func body(content: Content) -> some View {
        content.accessibilityFocused($focused)
            .onChange(of: request) { value in
                if value?.target == target { focused = true }
            }
    }
}

struct MijiaView: View {
    @ObservedObject var screen: MijiaScreen
    @State private var overlay: Panel?
    @State private var housePanelEpoch: UUID?
    @State private var room: String?
    @State private var scrollRequest = UUID()
    @State private var blockUntil = ContinuousClock.now
    @State private var cleanupDismissed = false
    @State private var retryingCleanup = false
    @State private var cardHeight: CGFloat = 0
    @State private var backdropDragged = false
    @State private var more = false
    @State private var advanced = false
    @State private var hold: (id: UUID, task: Task<Void, Never>)?
    @State private var movedOff = false
    @State private var focusRequest: FocusRequest?
    @State private var rowFrame: RowFrame?
    #if targetEnvironment(simulator)
    @State private var rotationFrames: [RotationPart: RotationSample] = [:]

    private func rotationGeometry(_ part: RotationPart, wide: Bool, enabled: Bool = true) -> RotationGeometry {
        RotationGeometry(part: part, wide: wide, enabled: screen.rotationFixture && enabled) { part, sample in
            if rotationFrames[part] != sample { rotationFrames[part] = sample }
        }
    }

    private func rotationValue(canvas: CGSize, wide: Bool) -> String {
        // Both coordinate spaces start at the canvas origin, in separate hosting controllers.
        let frames = RotationPart.allCases.compactMap { rotationFrames[$0] }.filter { $0.wide == wide }
        guard frames.count == RotationPart.allCases.count else { return "" }
        return ([CGRect(origin: .zero, size: canvas)] + frames.map(\.frame)).flatMap {
            [$0.minX, $0.minY, $0.width, $0.height].map { String(Double($0)) }
        }.joined(separator: ",")
    }
    #endif
    @AccessibilityFocusState private var focusQuestion: Bool
    @AccessibilityFocusState private var focusGuide: Bool
    @State private var guideHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Panel { case houses, menu, guide, save, logout }
    private var state: MijiaControl.State { screen.state }
    private var commands: MijiaCommands { screen.control.commands }
    private var selectedControls: MijiaCommands.Device? {
        guard let card = state.review,
              let device = commands.devices[card.identity.did] else { return nil }
        return device
    }
    private var cardWidth: CGFloat {
        if let model = state.review?.identity.model, ["lumi.curtain.v1", "zemi.curtain.zm85"].contains(model) { return 300 }
        return 238
    }
    private var sideWidth: CGFloat {
        guard more, let d = selectedControls else { return 0 }
        return d.fields.contains(where: { $0.isAC || [1231,1260,1285].contains($0.line) }) ? 315 : 236
    }
    private var showCleanup: Bool { state.page == .cleanup && !cleanupDismissed }
    private var noHomes: Bool { state.page == .home && state.homesResolved && state.homes.isEmpty }

    var body: some View {
        #if targetEnvironment(simulator)
        if screen.compactFixture {
            // Constrain the actual view inside the simulator's safe area. No alternate UI.
            GeometryReader { bounds in
                let wide = bounds.size.width > bounds.size.height
                let width = min(bounds.size.width,wide ? 568 : 320)
                let height = min(bounds.size.height,wide ? 320 : 548)
                content.frame(width:width,height:height).clipped()
                    .position(x:bounds.size.width/2,y:bounds.size.height/2)
            }
        } else { content }
        #else
        content
        #endif
    }

    private var content: some View {
        GeometryReader { canvas in
            let wide = canvas.size.width > canvas.size.height
            let prompting = commands.prompt != nil
            let overlay = visiblePanel
            let pageBlocked = overlay != nil || showCleanup || state.review != nil || prompting
            let choosing = overlay == .houses && !prompting
            // Register dependencies here too: scroll and focus are consumed inside the other host.
            let _ = (room, scrollRequest, focusRequest, sideWidth, blockUntil, reduceMotion)
            ZStack(alignment: .topLeading) {
                Wood.background.saturation(overlay == .houses || state.review != nil ? 0.1 : 1).ignoresSafeArea()
                Isolated(blocked: pageBlocked) {
                    ZStack(alignment: .topLeading) {
                        ZStack(alignment: .topLeading) {
                            Wood.background
                            page(wide: wide)
                        }
                        .saturation(overlay == .houses || state.review != nil ? 0.1 : 1)
                        if !choosing { switcher(wide: wide) }
                    }
                    .frame(width: canvas.size.width, height: canvas.size.height, alignment: .topLeading)
                    .coordinateSpace(name: "mijia-page")
                    .foregroundStyle(Wood.ink)
                    .ignoresSafeArea()
                }
                .frame(width: canvas.size.width, height: canvas.size.height, alignment: .topLeading)
                if choosing { switcher(wide: wide).zIndex(1) }
                if let overlay, !prompting {
                    panel(overlay, wide: wide, canvas: canvas)
                } else if showCleanup && !prompting {
                    Button {
                        cleanupDismissed = true
                    } label: {
                        Wood.dialogVeil.ignoresSafeArea().contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(MijiaCopy.close)
                        .keyboardShortcut(.cancelAction).disabled(retryingCleanup)
                    dialog(MijiaCopy.logoutFailed, detail: MijiaCopy.logoutHint,
                        secondary: MijiaCopy.diagnostics, primary: MijiaCopy.retry,
                        onSecondary: screen.diagnostics, onPrimary: retryCleanup)
                        .disabled(retryingCleanup)
                        .accessibilityAction(.escape) {
                            if !retryingCleanup { cleanupDismissed = true }
                        }
                }
                if state.cleanupPhoto && overlay == nil && state.review == nil {
                    Isolated(blocked: prompting || showCleanup) {
                        Button {
                            #if targetEnvironment(simulator)
                            MijiaFixtureTrace.record("reminder-hit")
                            #endif
                            screen.control.dismissPhotoReminder()
                        } label: {
                            Text(MijiaCopy.cleanupPhoto).font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .modifier(WoodPlate(soft: .panel))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Wood.ink)
                        .fixedSize()
                        .ignoresSafeArea()
                    }
                    .fixedSize()
                    .frame(maxWidth: .infinity)
                    .padding(.top, wide ? 14 : 62)
                    .zIndex(2)
                    #if targetEnvironment(simulator)
                    .onAppear { MijiaFixtureTrace.record("reminder-appeared") }
                    .onDisappear { MijiaFixtureTrace.record("reminder-disappeared") }
                    #endif
                }
            }
            .overlay {
                if let request = state.review,
                   let device = state.inventory?.devices.first(where: { $0.id == request.identity.did }) {
                    GeometryReader { _ in
                        reviewBackdrop(canvas: canvas, wide: wide)
                        if let rowFrame, rowFrame.id == request.identity.did {
                            reviewPanel(request, device: device, row: rowFrame.rect, canvas: canvas, wide: wide)
                        }
                    }
                    #if targetEnvironment(simulator)
                    .coordinateSpace(name: "mijia-rotation-canvas")
                    #endif
                }
            }
            .overlay {
                if let prompt = commands.prompt, let list = state.inventory,
                   let row = list.devices.first(where: { $0.id == prompt.target.identity.did }) {
                    ZStack { commandDialog(prompt, label: list.displayName(row)) }
                }
            }
            .overlay(alignment: .top) {
                if let text = commands.notice {
                    Text(text).font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .modifier(WoodPlate(soft: .panel)).padding(.top, wide ? 14 : 62)
                        .allowsHitTesting(false)
                }
            }
            .foregroundStyle(Wood.ink)
        }
        .onChange(of: commands.announcementID) { _ in
            if !state.renewingContent, let text = commands.announcement {
                UIAccessibility.post(notification:.announcement, argument:text)
            }
        }
        .onChange(of: commands.notice) { text in
            if let text {
                UIAccessibility.post(notification: .announcement,
                    argument: text == "没读到状态，长按可开启或关闭" ? "没读到状态" : text)
            }
        }
        .onChange(of: commands.prompt?.id) { _ in
            hold?.task.cancel()
            hold = nil
            movedOff = false
            blockUntil = .now + .milliseconds(400)
        }
        .onChange(of: state.selected?.id) { _ in
            room = state.selected?.rooms.first?.id
        }
        .onChange(of: state.inventory?.home.rooms) { _ in
            if let selected = room, !groups.contains(where: { $0.id == selected }) {
                room = groups.first?.id
            }
            if room == nil { room = groups.first?.id }
        }
        .onChange(of: state.rowSlots) { _ in
            if state.page == .home { blockUntil = .now + .milliseconds(400) }
        }
        .onChange(of: state.review) { [previous = state.review] current in
            if previous != current {
                blockUntil = .now + .milliseconds(400)
            }
            if rowFrame?.id != current?.identity.did { rowFrame = nil }
            if current == nil, let previous, !state.renewingContent {
                focusRequest = FocusRequest(target: .row(previous.identity.did))
            }
            if current != nil && previous != current {
                more = false
                advanced = false
                focusQuestion = true
            }
        }
        .onChange(of: state.housePanelEpoch) { _ in
            if overlay == .houses && visiblePanel == nil { overlay = nil }
            if state.renewingContent {
                focusRequest = nil
                UIAccessibility.post(notification:.layoutChanged, argument:nil)
            }
        }
        .onChange(of: state.page) { _ in
            overlay = nil
            cleanupDismissed = false
        }
        .task(id: state.cleanupPhoto) {
            guard state.cleanupPhoto else { return }
            do {
                try await Task.sleep(for: .milliseconds(3500))
                #if targetEnvironment(simulator)
                MijiaFixtureTrace.record("reminder-expired")
                #endif
                screen.control.dismissPhotoReminder()
            } catch { return }
        }
        .statusBarHidden()
    }

    @ViewBuilder private func page(wide: Bool) -> some View {
        switch state.page {
        case .login:
            VStack(alignment: .leading, spacing: 0) {
                Text(MijiaCopy.loginTitle).font(.system(size: 21, weight: .bold))
                    .frame(minHeight: 58, alignment: .leading).padding(.leading, wide ? 5 : 14)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 12) {
                    Button(MijiaCopy.scan) {
                        #if targetEnvironment(simulator)
                        MijiaFixtureTrace.record("scan-hit")
                        #endif
                        screen.control.scan()
                        #if targetEnvironment(simulator)
                        MijiaFixtureTrace.record("scan-return-\(screen.control.state.page)")
                        #endif
                    }
                        .buttonStyle(WoodButton(primary: true, stretched: true))
                    Button(action: screen.capture) {
                        Text(MijiaCopy.skip).font(.system(size: 15, weight: .bold)).foregroundStyle(Wood.muted)
                            .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                    }.buttonStyle(TextButton())
                }.frame(maxWidth: 374).padding(.horizontal, 28)
                    .frame(maxWidth: .infinity).padding(.top, wide ? 38 : 150)
                Spacer(minLength: 0)
            }
        case .scan: scanPage(wide: wide)
        case .home, .expired, .cleanup: home(wide: wide)
        }
    }

    private func scanPage(wide: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: { screen.control.back() }) { Image(systemName: "chevron.left") }
                    .accessibilityLabel(MijiaCopy.back)
                    .buttonStyle(ToolbarButton())
                Text(MijiaCopy.scan).font(.system(size: 21, weight: .bold)).accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .padding(.horizontal, wide ? 5 : 14)
            .padding(.top, wide ? 14 : 12)
            .padding(.bottom, wide ? 0 : 2)
            ScrollView {
                if wide {
                    HStack(alignment: .top, spacing: 40) {
                        loginCode
                        scanActions.frame(maxWidth: 319)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 50).padding(.top, 40)
                } else {
                    VStack(spacing: 20) { loginCode; scanActions }
                        .frame(maxWidth: .infinity).padding(.horizontal, 28).padding(.top, 44)
                }
            }
        }
    }

    private var loginCode: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Wood.onAccent)
            if state.qr != nil, let qr = screen.qr, state.scan != .failed {
                Image(uiImage: qr).interpolation(.none).resizable().scaledToFit().padding(12)
            }
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Wood.outline, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
        }
        .frame(width: 208, height: 208).accessibilityHidden(true)
    }

    @ViewBuilder private var scanActions: some View {
        VStack(spacing: 12) {
            switch state.scan {
            case .fetching, .saving: loading(MijiaCopy.loading)
            case .ready:
                Color.clear.frame(height: 46).accessibilityHidden(true)
                Button(MijiaCopy.savePhoto) { show(.save) }.buttonStyle(WoodButton(primary: true, stretched: true))
                    #if targetEnvironment(simulator)
                    .modifier(FixtureValue(mode: "photo-denied", value: "login-\(MijiaFixtureTrace.loginReturns)"))
                    #endif
            case .saved, .waiting:
                Group {
                    if state.scan == .waiting {
                        loading(MijiaCopy.waiting)
                    } else {
                        Text(MijiaCopy.scanHelp).multilineTextAlignment(.center)
                    }
                }.frame(minHeight: 46)
                Button(MijiaCopy.openMijia) {
                    if state.scan == .waiting { screen.openMijia() }
                    else { screen.scanWithMijia() }
                }
                .buttonStyle(WoodButton(primary: true, stretched: true))
                Button(MijiaCopy.renewCode) { screen.control.scan() }.buttonStyle(WoodButton(stretched: true))
            case .denied:
                Text(MijiaCopy.allowPhoto).frame(minHeight: 46)
                Button(MijiaCopy.settings, action: screen.settings).buttonStyle(WoodButton(primary: true, stretched: true))
            case .failed:
                Text(MijiaCopy.codeFailed).frame(minHeight: 46)
                Button(MijiaCopy.renewCode) { screen.control.scan() }.buttonStyle(WoodButton(primary: true, stretched: true))
            }
        }
        .font(.system(size: 15, weight: .semibold))
    }

    private func home(wide: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            if wide {
                HStack(alignment: .top, spacing: 11) {
                    if groups.isEmpty {
                        Color.clear.frame(width: 96).allowsHitTesting(false)
                    } else {
                        tabs(wide: true).frame(width: 96).padding(.top, 56)
                    }
                    homeContent(wide: true)
                        .padding(.leading, state.review == nil ? 0 : cardWidth + 12 - 96 - 11 + sideWidth)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: state.review != nil)
                }
                .padding(.trailing, sideWidth > 0 ? 0 : 117)
                header(wide: true)
            } else {
                VStack(spacing: 0) {
                    header(wide: false)
                    if state.page == .home || state.page == .expired {
                        tabs(wide: false).padding(.top, 4)
                    }
                    homeContent(wide: false).padding(.horizontal, 12)
                }
            }
        }
    }

    @ViewBuilder private func homeContent(wide: Bool) -> some View {
        if noHomes && !state.showsRetry {
            Button(MijiaCopy.openMijia, action: screen.openMijia)
                .buttonStyle(WoodButton(primary: true, stretched: true))
                .padding(.horizontal, 28)
                .padding(.top, (wide ? 14 : 10) + 150)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if state.inventory == nil && state.load == .loading && !state.showsRetry {
            loading(MijiaCopy.loading).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            deviceList(wide: wide)
        }
    }

    private var expiredBanner: some View {
        HStack(spacing: 8) {
            Text(MijiaCopy.expired).font(.system(size: 15, weight: .semibold))
                #if targetEnvironment(simulator)
                .modifier(FixtureValue(mode: "card-1314",
                    value: "restart-\(MijiaFixtureTrace.restartReads)-\(MijiaFixtureTrace.restartWriteAttempts)"))
                #endif
            Spacer(minLength: 0)
            Button(MijiaCopy.login) { screen.control.scan() }.buttonStyle(WoodButton(primary: true))
        }
        .padding(.leading, 12).padding(.trailing, 6).frame(minHeight: 52)
        .padding(2).modifier(WoodPlate())
    }

    private func header(wide: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if let selected = state.selected, state.homes.count <= 1 {
                Text(selected.name).font(.system(size: 21, weight: .bold)).lineLimit(1)
                    .frame(maxWidth: wide ? 100 : .infinity, minHeight: 44, alignment: .leading)
                    .accessibilityLabel(Text(selected.name))
                    .accessibilityAddTraits(.isHeader)
            } else if noHomes {
                Text(MijiaCopy.emptyHome).font(.system(size: 21, weight: .bold))
                    .frame(minHeight: 44).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if state.showRefreshIndicator {
                    ProgressView().tint(Wood.accent).frame(width: 44, height: 44)
                        .accessibilityLabel(MijiaCopy.refreshing)
                }
                Button(action: { show(.menu) }) { Image(systemName: "ellipsis") }
                    .accessibilityLabel(MijiaCopy.more).buttonStyle(ToolbarButton())
                    .modifier(FocusTarget(request: focusRequest, target: .menu))
            }.padding(.top, wide ? 9 : 0)
        }
        .padding(.leading, wide ? 5 : 14)
        .padding(.trailing, wide ? 5 : 12)
        .padding(.top, houseTitleTop(wide: wide))
        .padding(.bottom, wide ? 0 : 2)
    }

    private func houseTitleTop(wide: Bool) -> CGFloat { wide ? 5 : 12 }

    @ViewBuilder private func switcher(wide: Bool) -> some View {
        if state.page == .home, state.homes.count > 1, let selected = state.selected {
            houseSwitcher(selected.name, wide: wide)
        }
    }

    private func houseSwitcher(_ name: String, wide: Bool) -> some View {
        let open = visiblePanel == .houses
        return Button(action: { show(open ? nil : .houses) }) {
            HStack(spacing: 6) {
                Text(name).font(.system(size: 21, weight: .bold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).fixedSize()
            }
            .frame(minHeight: 44)
            .padding(.leading, 5)
            .padding(.trailing, wide ? 0 : 3)
            .background(open ? Wood.background : Color.clear, in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Include the leading five-point touch inset outside the 100-point landscape title.
        .frame(maxWidth: wide ? 100 + 5 : 238, alignment: .leading)
        .accessibilityLabel("\(name)，\(MijiaCopy.switchHouse)")
        .accessibilitySortPriority(1)
        .padding(.leading, wide ? 0 : 9)
        .padding(.top, houseTitleTop(wide: wide))
    }

    private var groups: [MijiaRoom] {
        guard let inventory = state.inventory else { return [] }
        var rooms = inventory.home.rooms
        if inventory.devices.contains(where: { $0.roomID == nil }) {
            rooms.append(MijiaRoom(id: "", name: MijiaCopy.unassigned, members: []))
        }
        return rooms
    }

    private func tabs(wide: Bool) -> some View {
        GeometryReader { viewport in
            let count = CGFloat(max(groups.count, 1))
            // The tabs have an inset, but the fade must finish at the viewport edge.
            let inset: CGFloat = wide ? 0 : 12
            let share = (viewport.size.width - 2 * inset - (count - 1) * 2) / count
            let minimum = min(128, max(48, share))
            ScrollViewReader { proxy in
                MijiaScroll(vertical: wide) {
                    let layout = wide ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
                    layout {
                        ForEach(groups) { group in
                            let selected = room == group.id
                            Button {
                                guard .now >= blockUntil else { return }
                                room = group.id
                                scrollRequest = UUID()
                            } label: {
                                Text(group.name).font(.system(size: 14, weight: .bold)).lineLimit(1)
                                    .foregroundStyle(selected ? Wood.onAccent : Wood.muted)
                                    .padding(.leading, wide ? 5 : 8).padding(.trailing, 8)
                                    .frame(minWidth: wide ? 96 : minimum, maxWidth: wide ? 96 : 128,
                                           minHeight: 44, alignment: wide ? .leading : .center)
                                    .background(selected ? Wood.accent : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .id(group.id)
                        }
                    }
                    .padding(.horizontal, inset)
                }
                .onChange(of: room) { value in
                    if let value { proxy.scrollTo(value) }
                }
            }
        }
        .frame(height: wide ? nil : 44)
    }

    private func deviceList(wide: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if state.page == .expired {
                        expiredBanner
                    } else if state.showsRetry {
                        let blank = groups.isEmpty
                        HStack(spacing: 0) {
                            if blank { Spacer(minLength: 0) }
                            Button(state.networkUnavailable ? MijiaCopy.networkUnavailable : MijiaCopy.refresh) {
                                screen.control.refresh()
                            }
                                .buttonStyle(WoodButton(fullWidth: true))
                                .frame(width: blank ? 150 : nil)
                                .disabled(state.retryDisabled)
                                .opacity(state.retryDisabled ? 0.45 : 1)
                            if blank { Spacer(minLength: 0) }
                        }
                        .padding(.top, blank ? 140 : 0)
                    }
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(group.name).font(.system(size: 13, weight: .bold)).tracking(1)
                                .foregroundStyle(Wood.muted).lineLimit(1)
                                .frame(height: 17).padding(.horizontal, 4)
                                .accessibilityAddTraits(.isHeader)
                            let devices = state.inventory?.devices.filter { ($0.roomID ?? "") == group.id } ?? []
                            VStack(spacing: 0) {
                                if devices.isEmpty {
                                    Text(MijiaCopy.emptyRoom)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Wood.muted)
                                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                        .padding(.leading, 12)
                                } else {
                                    ForEach(devices) { device in
                                        deviceRow(device, home: state.inventory?.home.id ?? "")
                                            .id(ReviewRow(id: device.id))
                                            .background {
                                                if state.review?.identity.did == device.id {
                                                    Color.clear.allowsHitTesting(false)
                                                        .onGeometryChange(for: CGRect.self) {
                                                            $0.frame(in: .named("mijia-page"))
                                                        } action: { rect in
                                                            guard state.review?.identity.did == device.id else { return }
                                                            rowFrame = RowFrame(id: device.id, rect: rect)
                                                        }
                                                }
                                            }
                                            #if targetEnvironment(simulator)
                                            .modifier(rotationGeometry(.row, wide: wide, enabled: device.id == "rotation-24"))
                                            #endif
                                            .disabled(!state.canBrowseRows)
                                            .allowsHitTesting(state.canBrowseRows)
                                            .overlay(alignment: .top) {
                                                if device.id != devices.first?.id { RowSeparator() }
                                            }
                                    }
                                }
                            }
                            .padding(2).modifier(WoodPlate())
                        }.id(group.id)
                    }
                }
                .padding(.top, wide ? 14 : 10).padding(.bottom, 8)
                .id("list-start")
            }
            #if targetEnvironment(simulator)
            .modifier(rotationGeometry(.viewport, wide: wide))
            #endif
            .task {
                // Rotation rebuilds the list at its start. Bring the open device back into view.
                guard let id = state.review?.identity.did,
                      let device = state.inventory?.devices.first(where: { $0.id == id }) else { return }
                proxy.scrollTo(device.roomID ?? "")
                await Task.yield()
                proxy.scrollTo(ReviewRow(id: id))
            }
            .onChange(of: scrollRequest) { _ in if let room { proxy.scrollTo(room, anchor: .top) } }
            .onChange(of: state.review) { request in
                if let request { proxy.scrollTo(ReviewRow(id: request.identity.did)) }
            }
            .onChange(of: state.selected?.id) { _ in proxy.scrollTo("list-start", anchor: .top) }
            .onChange(of: state.page) { if $0 == .expired { proxy.scrollTo("list-start", anchor: .top) } }
            .onChange(of: state.showsRetry) { retry in
                if let request = state.review { proxy.scrollTo(ReviewRow(id: request.identity.did)) }
                else if retry { proxy.scrollTo("list-start", anchor: .top) }
            }
        }
    }

    @ViewBuilder private func deviceRow(_ device: MijiaDevice, home: String) -> some View {
        #if targetEnvironment(simulator)
        let status = screen.simulatedBadge(home, device.id)
        #else
        let status: String? = nil
        #endif
        if status == nil && state.page == .home, let inventory = state.inventory,
           screen.control.canOpenControls(device), MijiaStatus.fields(for: device).isEmpty {
            let label = inventory.displayName(device)
            let live = commands.devices[device.id]
            let d = live ?? commands.cachedDevice(device)
            let badge = d?.badge
            HStack(spacing: 0) {
                Button {
                    guard .now >= blockUntil, overlay == nil else { return }
                    cardHeight = 0
                    screen.control.beginReview(device.id)
                } label: {
                    Self.deviceRow(d?.present(device) ?? device, status: badge, label: label, detail:d?.rowDetail, dim:d?.heaterDimmed == true)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("mijia-device")
                .accessibilityLabel(Text(label.full + ((badge ?? curtainRowSpeech(d) ?? d?.rowDetail)
                    .map { "，" + ($0 == "—" ? "暂无状态" : $0) } ?? "")))
                #if targetEnvironment(simulator)
                .modifier(FixtureValue(mode: ProcessInfo.processInfo.environment["SMARTHOME_I1_MODE"].flatMap {
                    $0.hasPrefix("split-") ? $0 : nil
                } ?? "unused-split-fixture",
                    value:"list-b-\(MijiaFixtureTrace.listBRequests)-\(MijiaFixtureTrace.listBSplitReads)-\(MijiaFixtureTrace.listBWriteAttempts)"))
                #endif
                .modifier(FocusTarget(request: focusRequest, target: .row(device.id)))
                if let d = live, let p = d.quick, d.visible(p), !d.unknown, !d.offline, !d.denied.contains(p.line),
                   sideWidth == 0 {
                    PropertySwitch(screen:screen, device:d, property:p, label:label.full, blockedUntil:blockUntil)
                        .padding(.trailing, 6)
                }
            }
        } else {
            let readOnly = device.online != false && (!MijiaCatalog.hasControls(device) || !MijiaStatus.fields(for: device).isEmpty)
            let cached = commands.cachedDevice(device)
            let detail = readOnly ? (commands.sensorDetail(device) ?? device.powered.map { $0 ? "已开启" : "已关闭" }) : cached?.rowDetail
            HStack(spacing: 0) {
                Self.deviceRow(cached?.present(device) ?? device, status: status,
                               label: state.inventory?.displayName(device), detail: detail)
                    .modifier(FocusTarget(request: focusRequest, target: .row(device.id)))
                if let cached, let p = cached.quick, cached.visible(p), !cached.offline,
                   !cached.denied.contains(p.line), device.online != false,
                   state.inventory?.canOpenControls(device) == true, sideWidth == 0 {
                    PropertySwitch(screen: screen, device: cached, property: p,
                                   label: state.inventory?.displayName(device).full ?? MijiaCopy.device,
                                   blockedUntil: blockUntil, archived: true)
                        .padding(.trailing, 6)
                }
            }
        }
    }

    private func curtainRowSpeech(_ device: MijiaCommands.Device?) -> String? {
        guard let device, let position = device.position else { return nil }
        guard let endpoint = commands.curtainOpenEndpoint(device) else {
            if let target = device.shownCurtainTarget, target != position, !device.curtainMotorActive {
                return "\(position)%，\(target)%"
            }
            return "\(position)%"
        }
        if let target = device.shownCurtainTarget, target != position,
           let motion = device.curtainRunning, motion == 1 || motion == 2 {
            return "当前 \(position)%，目标 \(target)%，" + (motion == 1 ? "正在打开" : "正在关闭")
        }
        return "\(position)%，\(endpoint)% 为全开"
    }

    private static func deviceName(_ label: MijiaDeviceName) -> some View {
        HStack(spacing: 0) {
            Text(label.base).lineLimit(1)
            if !label.suffix.isEmpty { Text(label.suffix).fixedSize(horizontal: true, vertical: false) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(label.full))
    }

    static func deviceRow(_ device: MijiaDevice, status: String?, label: MijiaDeviceName? = nil, detail:String? = nil, dim:Bool = false) -> some View {
        let offline = device.online == false
        return HStack(spacing: 10) {
            Group {
                if status == MijiaCopy.executing {
                    ActivityRing().frame(width: 14, height: 14)
                } else if let powered = device.powered {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(powered ? Wood.accent : Wood.sunken)
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Wood.outline, lineWidth: 1.5))
                } else {
                    Color.clear
                }
            }.frame(width: 10, height: 10).accessibilityHidden(true)
            Group {
                if let label { deviceName(label) }
                else { Text(device.hasDisplayName ? device.name : MijiaCopy.device) }
            }
                .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                .foregroundStyle(offline ? Wood.muted : Wood.ink)
            Spacer(minLength: 0)
            if status == MijiaCopy.executing {
                Text(MijiaCopy.executing)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Wood.muted)
                    .fixedSize()
            } else if let status {
                statusBadge(status)
            } else if let detail, !offline {
                Text(detail).font(.system(size:13,weight:.semibold))
                    .foregroundStyle(Wood.muted).lineLimit(1).fixedSize()
                    .opacity(dim ? 0.45 : 1)
                    .accessibilityLabel(Text(detail == "—" ? "暂无状态" : detail))
            }
            if offline { statusBadge(MijiaCopy.offline) }
        }
        .frame(minHeight: 52)
        .padding(.leading, 12).padding(.trailing, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("mijia-device")
    }

    private static func statusBadge(_ caption: String, highlighted: Bool = false) -> some View {
        Text(caption).font(.system(size: 12, weight: .bold))
            .foregroundStyle(highlighted ? Wood.onAccent : Wood.muted)
            .padding(.horizontal, 10.5).padding(.vertical, 5.5)
            .background(highlighted ? Wood.accent : Wood.sunken, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4)
                .strokeBorder(Wood.outline.opacity(highlighted ? 1 : 0.45), lineWidth: 1.5))
            .fixedSize().padding(.trailing, 6)
    }

    private func loading(_ label: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().tint(Wood.accent)
            Text(label)
        }.font(.system(size: 14)).frame(maxWidth: .infinity)
    }

    private func dismissReview() {
        guard commands.prompt == nil, .now >= blockUntil else { return }
        screen.control.cancelReview()
    }

    private func reviewBackdrop(canvas: GeometryProxy, wide: Bool) -> some View {
        // Keep the button behind the card. A 553 pt panel leaves only 15 pt on a 568 pt canvas.
        let narrow = wide && canvas.size.width - (cardWidth + sideWidth) < 44
        let bottomGap = max(0, 25 - canvas.safeAreaInsets.bottom)
        let placeAtBottom = narrow && bottomGap > 22
        // Aim halfway into the exposed bottom strip or, if too shallow, the 10 pt top strip.
        let activationY: CGFloat = narrow ? (placeAtBottom ? 44 - bottomGap / 2 : 5) / 44 : 0.5
        return ZStack(alignment: placeAtBottom ? .bottomTrailing : .topTrailing) {
            Wood.veil.ignoresSafeArea().contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if hypot(value.translation.width, value.translation.height) > 10 { backdropDragged = true }
                    }
                    .onEnded { _ in
                        if !backdropDragged { dismissReview() }
                        backdropDragged = false
                    })
                .accessibilityHidden(true)
                .allowsHitTesting(commands.prompt == nil)
            if commands.prompt == nil {
                Button(action: dismissReview) {
                    Color.clear.frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(MijiaCopy.close).keyboardShortcut(.cancelAction)
                .accessibilityActivationPoint(UnitPoint(x: 0.5, y: activationY))
                #if targetEnvironment(simulator)
                .modifier(FixtureValue(mode: "review-rotation", value: rotationValue(canvas: canvas.size, wide: wide)))
                #endif
            }
        }
        // The shifted list can request more width than the viewport.
        .frame(width: canvas.size.width, height: canvas.size.height)
    }

    @ViewBuilder private func reviewPanel(_ request: MijiaReview, device: MijiaDevice,
                                          row: CGRect, canvas: GeometryProxy, wide: Bool) -> some View {
        let topEdge = wide ? CGFloat(10) : max(0, 44 - canvas.safeAreaInsets.top)
        let bottomEdge = canvas.size.height - max(0, (wide ? 25 : 44) - canvas.safeAreaInsets.bottom)
        let above = row.minY - 6 - topEdge
        let below = bottomEdge - row.maxY - 6
        let up = !wide && above > below
        let limit = wide ? min(355, bottomEdge - topEdge) : max(above, below)
        let height = wide && sideWidth > 0 ? limit : min(max(44, limit), cardHeight > 0 ? cardHeight + 4 : max(44, limit))
        let expands = selectedControls.map { d in d.all.contains { d.level($0) > 0 } } ?? false
        let top = wide ? max(topEdge, min(row.midY - 42, bottomEdge - (expands ? limit : height)))
                       : (up ? row.minY - 6 - height : row.maxY + 6)
        let d = commands.devices[device.id]
        Self.deviceRow(d?.present(device) ?? device, status: d?.badge,
                       label: state.inventory?.displayName(device), detail:d?.rowDetail, dim:d?.heaterDimmed == true)
            .frame(width: row.width, height: row.height)
            .background(Wood.accent.opacity(0.1)).background(Wood.surface)
            // Hide the copy before replacing its accessibility representation.
            .accessibilityHidden(true)
            .accessibilityRepresentation { EmptyView() }
            #if targetEnvironment(simulator)
            .modifier(rotationGeometry(.highlight, wide: wide))
            #endif
            .position(x: row.midX, y: row.midY)
            .allowsHitTesting(false)
        HStack(alignment: .top, spacing: 0) {
            MijiaScroll(vertical: true, card: true) {
                reviewContent(device: device, wide:wide)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
            }.frame(width:cardWidth - 4)
            if wide && sideWidth > 0, let d = selectedControls {
                MijiaScroll(vertical: true, card: true) {
                    PropertyFields(screen:screen, device:d, more:$more, advanced:$advanced,
                                   side:true, wide:true, blockedUntil:blockUntil)
                }.frame(width:sideWidth)
                    .overlay(alignment:.leading) { Rectangle().fill(Wood.outline).frame(width:2) }
            }
        }
        .padding(2).frame(width: cardWidth + (wide ? sideWidth : 0), height: height)
        .modifier(WoodPlate(soft: .card))
        .overlay(alignment: .topLeading) {
            HousePointer().fill(Wood.outline).frame(width: 18, height: 9)
                .overlay(alignment: .bottom) {
                    HousePointer().fill(Wood.surface).frame(width: 14, height: 7).offset(y: 2)
                }
                .rotationEffect(.degrees(wide ? 90 : (up ? 180 : 0)))
                .offset(x: wide ? cardWidth - 6 + sideWidth : 150, y: wide ? min(height - 20, max(20, row.midY - top)) - 4.5
                        : (up ? height - 1 : -8))
                .accessibilityHidden(true).allowsHitTesting(false)
        }
        #if targetEnvironment(simulator)
        .modifier(rotationGeometry(.card, wide: wide))
        #endif
        .offset(x: wide ? 0 : 8, y: top)
        .accessibilityAction(.escape) { dismissReview() }
        .onAppear { focusQuestion = true }
        .allowsHitTesting(commands.prompt == nil)
        .accessibilityElement(children: commands.prompt == nil ? .contain : .ignore)
        .accessibilityHidden(commands.prompt != nil)
    }

    @ViewBuilder private func reviewContent(device: MijiaDevice, wide: Bool) -> some View {
        if let list = state.inventory {
            let label = list.displayName(device)
            #if targetEnvironment(simulator)
            let mode = ProcessInfo.processInfo.environment["SMARTHOME_I1_MODE"] ?? ""
            let fixtureRoom = groups.first { $0.id == room }?.name ?? ""
            #endif
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Self.deviceName(label).font(.system(size: 15.5, weight: .bold))
                            .frame(minHeight: 44, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                            #if targetEnvironment(simulator)
                            .modifier(FixtureValue(mode: "card-168",
                                value: "usb-\(MijiaFixtureTrace.usbAttempts)-\(MijiaFixtureTrace.usbOffWrites)"))
                            .modifier(FixtureValue(mode: ProcessInfo.processInfo.environment["SMARTHOME_I1_PAUSE_COLD_INVENTORY"] == "1" ||
                                ProcessInfo.processInfo.environment["SMARTHOME_I1_HOLD_COLD_INVENTORY"] == "1" ||
                                ProcessInfo.processInfo.environment["SMARTHOME_I1_HOLD_FOREGROUND_RELOAD"] == "1"
                                ? "card-1314" : "unused-cold-fixture", value:"cold-\(MijiaFixtureTrace.coldWrites)"))
                            #endif
                            #if targetEnvironment(simulator)
                            .modifier(FixtureValue(mode: "review-rotation", value: fixtureRoom))
                            .modifier(FixtureValue(mode: mode.hasPrefix("gateway-") ? mode : "unused-card-room-fixture",
                                value: "\(fixtureRoom)|\(MijiaFixtureTrace.gatewayMotorWrites)"))
                            .modifier(FixtureValue(mode: "owner-list-b-keys",
                                value: MijiaFixtureTrace.listBParentWrites.joined(separator: ",")))
                            #endif
                            .accessibilityFocused($focusQuestion)
                        Spacer(minLength: 0)
                        if let d = selectedControls, let p = d.header, d.visible(p) {
                            if d.value(p) == nil {
                                Text("—").accessibilityLabel("暂无状态")
                                    .foregroundStyle(Wood.muted)
                            }
                            PropertySwitch(screen:screen,device:d,property:p,label:label.full,blockedUntil:blockUntil)
                        }
                    }
                    .padding(.horizontal, 6).padding(.top, 4).padding(.bottom, 2)
                    if let d = selectedControls {
                        PropertyFields(screen:screen,device:d,more:$more,advanced:$advanced,
                                       side:false,wide:wide,blockedUntil:blockUntil)
                    }
                }
        }
    }

    private var visiblePanel: Panel? {
        if overlay == .houses && (housePanelEpoch != state.housePanelEpoch || state.renewingContent ||
                                   state.page != .home || state.selected == nil) {
            return nil
        }
        return overlay
    }

    private func show(_ value: Panel?) {
        guard .now >= blockUntil, value != .houses || (!state.renewingContent && state.page == .home) else { return }
        let leavingGuide = overlay == .guide && value == nil
        overlay = value
        if value == .houses { housePanelEpoch = state.housePanelEpoch }
        if leavingGuide { focusRequest = FocusRequest(target: .menu) }
        if value == .guide || value == .houses || value == nil { blockUntil = .now + .milliseconds(400) }
    }

    @ViewBuilder private func panel(_ value: Panel, wide: Bool, canvas: GeometryProxy) -> some View {
        Button(action: { show(nil) }) {
            (value == .menu ? Color.clear : (value == .houses ? Wood.veil : Wood.dialogVeil))
                .ignoresSafeArea().contentShape(Rectangle())
        }
            .buttonStyle(.plain)
            .accessibilityLabel(MijiaCopy.close)
        switch value {
        case .houses:
            let top = houseTitleTop(wide: wide) + 44 + 10
            let bottom = max(0, (wide ? 25 : 44) - canvas.safeAreaInsets.bottom)
            let contentHeight = CGFloat(state.homes.count * 48)
            MijiaScroll(vertical: true, houseHeight: contentHeight) {
                VStack(spacing: 0) {
                    ForEach(state.homes) { item in
                        houseRow(item)
                            .overlay(alignment: .top) {
                                if item.id != state.homes.first?.id { RowSeparator() }
                            }
                    }
                }
            }
            .frame(height: min(contentHeight, max(48, canvas.size.height - top - bottom - 4)))
            .accessibilityLabel(MijiaCopy.switchHouse)
            .padding(2).frame(width: 238).modifier(WoodPlate(soft: .card))
            .overlay(alignment: .topLeading) {
                HousePointer().fill(Wood.outline)
                    .frame(width: 18, height: 9)
                    .overlay(alignment: .bottom) {
                        HousePointer().fill(Wood.surface).frame(width: 14, height: 7).offset(y: 2)
                    }
                    .offset(x: 20, y: -8).allowsHitTesting(false).accessibilityHidden(true)
            }
            .padding(.leading, wide ? 0 : 8).padding(.top, top)
            .accessibilityAction(.escape) { show(nil) }
        case .menu:
            VStack(spacing: 0) {
                menuButton(MijiaCopy.capture) { overlay = nil; screen.capture() }
                menuButton(MijiaCopy.refresh) {
                    overlay = nil
                    if state.page == .cleanup { cleanupDismissed = false }
                    else { screen.control.refresh() }
                }
                .disabled(state.networkUnavailable)
                .opacity(state.networkUnavailable ? 0.45 : 1)
                menuButton(MijiaCopy.guide) { show(.guide) }
                menuButton(MijiaCopy.logout) {
                    if state.page == .cleanup { overlay = nil; cleanupDismissed = false }
                    else { overlay = .logout }
                }
            }.padding(8).frame(width: 196).modifier(WoodPlate(soft: .panel))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, wide ? 5 : 12).padding(.top, (wide ? 14 : 12) + 52)
        case .guide:
            VStack(spacing:8) {
                HStack {
                    Text(MijiaCopy.guide).font(.system(size:16,weight:.bold)).accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($focusGuide)
                    Spacer()
                    Button { show(nil) } label: {
                        Text(MijiaCopy.close).font(.system(size:15,weight:.bold))
                            .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("mijia-guide-close")
                }
                MijiaScroll(vertical:true,card:true) {
                    VStack(alignment:.leading,spacing:14) {
                        ForEach(MijiaCopy.guideSections.indices,id:\.self) { i in
                            VStack(alignment:.leading,spacing:4) {
                                Text(MijiaCopy.guideSections[i].0).font(.system(size:15,weight:.bold))
                                    .accessibilityAddTraits(.isHeader)
                                Text(MijiaCopy.guideSections[i].1).font(.system(size:15))
                                    .fixedSize(horizontal:false,vertical:true)
                            }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,12)
                        .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { guideHeight = $0 }
                }.frame(maxHeight:guideHeight > 0 ? guideHeight : .infinity)
                .accessibilityIdentifier("mijia-guide-body")
            }
            .padding(16).frame(maxWidth:420,maxHeight:min(560,guideHeight > 0 ? guideHeight + 84 : 560))
            .modifier(WoodPlate(soft:.panel)).onAppear { focusGuide = true }
            .accessibilityElement(children:.contain).accessibilityAddTraits(.isModal)
            .padding(16).frame(maxWidth:.infinity,maxHeight:.infinity)
            .accessibilityAction(.escape) { show(nil) }
        case .save:
            dialog(MijiaCopy.confirmSave, secondary: MijiaCopy.cancel, primary: MijiaCopy.save,
                onSecondary: {
                    #if targetEnvironment(simulator)
                    MijiaFixtureTrace.record("photo-cancel-hit")
                    #endif
                    overlay = nil
                }, onPrimary: {
                    #if targetEnvironment(simulator)
                    MijiaFixtureTrace.record("photo-save-hit")
                    #endif
                    overlay = nil
                    screen.save()
                })
                #if targetEnvironment(simulator)
                .onAppear { MijiaFixtureTrace.record("photo-dialog-shown") }
                #endif
        case .logout:
            dialog(MijiaCopy.confirmLogout, secondary: MijiaCopy.cancel, primary: MijiaCopy.exit,
                onSecondary: { overlay = nil }, onPrimary: { overlay = nil; screen.control.logout() })
        }
    }

    private func retryCleanup() {
        guard !retryingCleanup else { return }
        retryingCleanup = true
        Task { @MainActor in
            await Task.yield()
            screen.control.logout()
            retryingCleanup = false
        }
    }

    private func houseRow(_ item: MijiaHome) -> some View {
        let selected = item == state.selected
        return Button {
            guard .now >= blockUntil, visiblePanel == .houses else { return }
            show(nil)
            screen.control.select(item)
        } label: {
            HStack(spacing: 10) {
                Text(item.name).font(.system(size: 15, weight: selected ? .bold : .semibold))
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Wood.accent).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12).frame(height: 48)
            .background(selected ? Wood.accent.opacity(0.1) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(item.name))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func menuButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 10).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func dialog(_ title: String, detail: String? = nil, secondary: String? = nil, primary: String,
                        onSecondary: @escaping () -> Void = {}, onPrimary: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 16, weight: .bold)).accessibilityAddTraits(.isHeader)
                if let detail {
                    Text(detail).font(.system(size: 14)).foregroundStyle(Wood.muted)
                }
            }
            HStack(spacing: 6) {
                if let secondary {
                    Button(secondary, action: onSecondary).buttonStyle(WoodButton(fullWidth: true))
                        .frame(maxWidth: .infinity)
                }
                Button(primary, action: onPrimary).buttonStyle(WoodButton(primary: true, fullWidth: true))
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(20).frame(maxWidth: 300).modifier(WoodPlate(soft: .panel))
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 16)
    }
}

private struct HousePointer: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

private struct RowSeparator: View {
    var body: some View {
        GeometryReader { view in
            Path { line in
                line.move(to: CGPoint(x: 0, y: 0.5))
                line.addLine(to: CGPoint(x: view.size.width, y: 0.5))
            }
            .stroke(Wood.line, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        }
        .frame(height: 1).allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct ActivityRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9)
            Circle().strokeBorder(Wood.sunken, lineWidth: 3)
                .overlay {
                    Circle().inset(by: 1.5).trim(from: 0, to: 0.25)
                        .stroke(Wood.accent, lineWidth: 3)
                        .rotationEffect(.degrees(reduceMotion ? 0 : phase * 400))
                }
        }
    }
}

private struct ReviewRow: Hashable { let id: String }

private struct RowFrame: Equatable {
    let id: String
    let rect: CGRect
}

private struct MijiaScroll<Content: View>: View {
    let vertical: Bool
    var houseHeight: CGFloat? = nil
    var card = false
    @ViewBuilder let content: () -> Content
    @State private var bounds = CGRect.zero
    @Namespace private var coordinateSpace

    var body: some View {
        GeometryReader { viewport in
            let space = coordinateSpace
            let end = vertical ? bounds.minY + (houseHeight ?? bounds.height) : bounds.maxX
            let visible = vertical ? viewport.size.height : viewport.size.width
            ScrollView(vertical ? .vertical : .horizontal, showsIndicators: false) {
                // Measure each scroll's own content, including movement after rotation.
                // Fixed-height house rows have a known extent even on the first layout.
                content()
                    .frame(height: houseHeight)
                    .onGeometryChange(for: CGRect.self) { area in
                        area.frame(in: .named(space))
                    } action: { bounds = $0 }
            }
            .frame(width: viewport.size.width, height: viewport.size.height)
            .coordinateSpace(name: coordinateSpace)
            .overlay(alignment: vertical ? .top : .leading) {
                if !card && houseHeight == nil && (vertical ? bounds.minY : bounds.minX) < -2 {
                    edge(leading: true)
                }
            }
            .overlay(alignment: vertical ? .bottom : .trailing) {
                if end > visible + (houseHeight == nil ? 2 : 0.5) {
                    trailingHint
                        #if targetEnvironment(simulator)
                        .onAppear { if !card { MijiaFixtureTrace.record(houseHeight == nil ? "rooms-hint-shown" : "houses-hint-shown") } }
                        .onDisappear { if !card { MijiaFixtureTrace.record(houseHeight == nil ? "rooms-hint-hidden" : "houses-hint-hidden") } }
                        #endif
                }
            }
        }
    }

    @ViewBuilder private var trailingHint: some View {
        if houseHeight != nil || card {
            LinearGradient(stops: [
                .init(color: Wood.surface.opacity(0), location: 0),
                .init(color: Wood.surface, location: 0.72),
                .init(color: Wood.surface, location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: 40)
            .overlay(alignment: .bottom) {
                Path { path in
                    path.move(to: CGPoint(x: 3, y: 5.2))
                    path.addLine(to: CGPoint(x: 7, y: 9.2))
                    path.addLine(to: CGPoint(x: 11, y: 5.2))
                }
                .stroke(Wood.ink, style: StrokeStyle(lineWidth: 2, lineCap: .square))
                .frame(width: 14, height: 14).padding(.bottom, 3)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        } else {
            edge(leading: false)
        }
    }

    private func edge(leading: Bool) -> some View {
        let near: UnitPoint = vertical ? (leading ? .top : .bottom) : (leading ? .leading : .trailing)
        let far: UnitPoint = vertical ? (leading ? .bottom : .top) : (leading ? .trailing : .leading)
        let alignment: Alignment = vertical ? (leading ? .top : .bottom) : (leading ? .leading : .trailing)
        let side: Edge.Set = vertical ? (leading ? .top : .bottom) : (leading ? .leading : .trailing)
        let degrees: Double = vertical ? (leading ? 180 : 0) : (leading ? 90 : -90)
        return LinearGradient(stops: [
            .init(color: Wood.background.opacity(0), location: 0),
            .init(color: Wood.background, location: vertical ? 0.72 : 0.62),
            .init(color: Wood.background, location: 1)
        ], startPoint: far, endPoint: near)
        .frame(width: vertical ? nil : 44, height: vertical ? 40 : nil)
        .overlay(alignment: alignment) {
            Path { path in
                path.move(to: CGPoint(x: 3, y: 5.2))
                path.addLine(to: CGPoint(x: 7, y: 9.2))
                path.addLine(to: CGPoint(x: 11, y: 5.2))
            }
            .stroke(Wood.ink, style: StrokeStyle(lineWidth: 2, lineCap: .square))
            .frame(width: 14, height: 14).rotationEffect(.degrees(degrees))
            .padding(side, vertical ? 3 : 4)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// Only the opaque rounded base casts a shadow. Foreground glyphs and the
// inset border never participate in either shadow layer.
private struct WoodPlate: ViewModifier {
    enum SoftShadow { case card, panel }

    var fill = Wood.surface
    var radius: CGFloat = 6
    var step: CGFloat = 3
    var soft: SoftShadow? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        return content
            .background {
                shape.fill(fill)
                    .shadow(color: step > 0 ? Wood.ink.opacity(0.45) : .clear, radius: 0, y: step)
                    .background {
                        if let soft {
                            let card = soft == .card
                            let tint = card ? Color(red: 10/255, green: 8/255, blue: 6/255).opacity(0.5)
                                            : Color(red: 20/255, green: 12/255, blue: 4/255).opacity(0.22)
                            shape.fill(tint)
                                .blur(radius: card ? 15 : 9)
                                .offset(y: card ? 12 : 8)
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .overlay {
                shape.strokeBorder(Wood.outline, lineWidth: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}
#endif
#if os(iOS)
import SwiftUI

private extension MijiaCommands.Device {
    func level(_ p: MijiaProperty) -> Int {
        if p.line == 387 && !presented.contains(where:{ [394,397,400].contains($0.line) }) { return 0 }
        if MijiaCard.front.contains(p.line) { return 0 }
        return MijiaCard.more.contains(p.line) ? 1 : 2
    }
    var all: [MijiaProperty] {
        presented.filter { $0 != header && !$0.isRing && !$0.isTime }
    }
    var badge: String? {
        if slow && pending.flatMap({ field($0.line)?.panelKeyLabel }) == nil { return MijiaCopy.executing }
        if offline { return MijiaCopy.offline }
        if !denied.isEmpty { return "无权限" }
        if observedOn { return "开着" }
        if confirmedOffFailure { return "没成功" }
        return nil
    }
    func present(_ row: MijiaDevice) -> MijiaDevice {
        var displayed = row
        if let power = header { displayed.powered = value(power).map { $0 == 1 } }
        if offline || unknown { displayed.powered = nil }
        return displayed
    }
}

private struct PropertySwitch: View {
    @ObservedObject var screen: MijiaScreen
    let device: MijiaCommands.Device
    let property: MijiaProperty
    let label: String
    let blockedUntil: ContinuousClock.Instant
    var archived = false

    @ViewBuilder var body: some View {
        let commands = screen.control.commands
        let on = device.value(property) == 1
        let target: Double = on ? 0 : 1
        let unknown = device.value(property) == nil
        let canOpen = commands.canChooseUnknownSwitch(device,property,1)
        let canClose = commands.canChooseUnknownSwitch(device,property,0)
        let enabled = !archived && (unknown ? canOpen || canClose : commands.selectable(device,property,target))
        let knob: Alignment = unknown ? .center : on ? .trailing : .leading
        let control = Button {
            guard .now >= blockedUntil else { return }
            commands.tapSwitch(device,property,unknown && !canOpen ? 0 : target)
        } label: {
            RoundedRectangle(cornerRadius:5)
                .fill(on ? Wood.accent : Wood.sunken)
                .overlay(alignment: knob) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(enabled ? Wood.onAccent : Color.clear)
                        .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(Wood.outline, lineWidth: 1) }
                        .frame(width: 16, height: 16).padding(4)
                }
                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Wood.outline, lineWidth: 2) }
                .frame(width:40,height:24)
                .frame(width:44,height:44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(Text(label.hasSuffix("开关") ? label : label + "开关"))
        .accessibilityIdentifier("mijia-switch-\(property.line)")
        .accessibilityValue(Text(device.value(property).map(property.display) ?? "暂无状态"))
        #if targetEnvironment(simulator)
        .modifier(FixtureValue(mode:"owner-unknown-switch",
            value:(ProcessInfo.processInfo.environment["SMARTHOME_I1_UNKNOWN_SCROLL"] == "1"
                ? "pid-\(ProcessInfo.processInfo.processIdentifier):" : "") +
                "\(MijiaFixtureTrace.unknownRefreshes)-\(MijiaFixtureTrace.unknownWrites)"))
        .modifier(FixtureValue(mode:archived ? "card-1314" : "unused-archived-fixture",
                               value:"cold-\(MijiaFixtureTrace.coldWrites)"))
        #endif
        if unknown && enabled {
            control.contextMenu {
                if canOpen { Button("开启") { choose(1) } }
                if canClose { Button("关闭") { choose(0) } }
            }
            .accessibilityActions {
                if canOpen { Button("开启\(label)") { choose(1) } }
                if canClose { Button("关闭\(label)") { choose(0) } }
            }
        } else { control }
    }

    private func choose(_ value: Double) {
        guard .now >= blockedUntil else { return }
        screen.control.commands.chooseUnknownSwitch(device,property,value)
    }
}

private struct PropertyFields: View {
    @ObservedObject var screen: MijiaScreen
    let device: MijiaCommands.Device
    @Binding var more: Bool
    @Binding var advanced: Bool
    let side: Bool
    let wide: Bool
    let blockedUntil: ContinuousClock.Instant

    private func group(_ p: MijiaProperty) -> String? {
        MijiaCard.advanced.first { $0.1.contains(p.line) }?.0
    }
    var body: some View {
        let regular = device.all.filter { device.level($0) == 1 }
        let extra = device.all.filter { device.level($0) == 2 }
        VStack(alignment:.leading,spacing:4) {
            if !side {
                rows(device.all.filter { device.level($0) == 0 })
                if !regular.isEmpty || !extra.isEmpty {
                    Button {
                        more.toggle()
                        advanced = false
                    } label: {
                        HStack { Text("更多"); Spacer(); Image(systemName:more ? "chevron.up" : "chevron.down") }
                            .frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("mijia-more-controls")
                }
            }
            if side || (!wide && more) {
                if side && !extra.isEmpty {
                    HStack {
                        Button("更多") { advanced = false }.buttonStyle(WoodButton(primary:!advanced,fullWidth:true))
                        Button("不常用") { advanced = true }.buttonStyle(WoodButton(primary:advanced,fullWidth:true))
                    }
                }
                if !side || !advanced { rows(regular) }
                if !extra.isEmpty {
                    if !side {
                        Button("不常用") { advanced.toggle() }.buttonStyle(WoodButton(fullWidth:true))
                    }
                    if advanced { rows(extra) }
                }
            }
        }
        .font(.system(size:13.5,weight:.semibold))
        .padding(.horizontal,6).padding(.bottom,4)
    }

    private func rows(_ properties: [MijiaProperty]) -> some View {
        ForEach(properties) { p in
            if let title = group(p), properties.first(where:{ group($0) == title })?.id == p.id,
               !(side && title == "音箱" && Set(properties.compactMap(group)).count == 1) {
                Text(title).font(.system(size:15.5,weight:.bold)).padding(.top,8)
            }
            if let strip = MijiaCard.strips.first(where:{ $0.contains(p.line) }) {
                let members = properties.filter { strip.contains($0.line) }
                if members.first == p {
                    HStack(spacing:4) {
                        ForEach(members) { item in
                            PropertyField(screen:screen,device:device,property:item,blockedUntil:blockedUntil)
                        }
                    }
                }
            } else {
                PropertyField(screen:screen,device:device,property:p,blockedUntil:blockedUntil)
                    .id("\(device.viewID)-\(p.line)")
            }
        }
    }
}

private struct PeriodEditor: View {
    @ObservedObject var screen: MijiaScreen
    let device: MijiaCommands.Device
    let property: MijiaProperty
    let initial: MijiaPeriod
    @State private var start: Date?
    @State private var end: Date?
    private var calendar: Calendar {
        var result = Calendar(identifier:.gregorian)
        result.timeZone = TimeZone(secondsFromGMT:0)!
        return result
    }
    private func date(_ value:Int) -> Date { Date(timeIntervalSince1970:Double(value * 60)) }
    private func minutes(_ date:Date) -> Int { calendar.component(.hour,from:date)*60 + calendar.component(.minute,from:date) }
    var body: some View {
        let from = start ?? date(initial.start)
        let to = end ?? date(initial.end)
        VStack {
            HStack(spacing:2) {
                DatePicker("开始时间",selection:Binding(get:{ from },set:{ start = $0 }),displayedComponents:.hourAndMinute)
                Text("到")
                DatePicker("结束时间",selection:Binding(get:{ to },set:{ end = $0 }),displayedComponents:.hourAndMinute)
            }.labelsHidden().environment(\.timeZone,calendar.timeZone).environment(\.locale,Locale(identifier:"zh_CN"))
            if let value = MijiaPeriod(start:minutes(from),end:minutes(to)) {
                Button("保存") { screen.control.commands.requestValue(device,property,value.packed) }
                    .buttonStyle(WoodButton(fullWidth:true))
                    .disabled(value == initial || !screen.control.commands.selectable(device,property,value.packed))
            }
        }
    }
}

private extension MijiaProperty {
    var panelKeyLabel: String? {
        [394:"左",397:"中",400:"右",655:"左",659:"右",671:"左",674:"右",
         973:"左",976:"中",979:"右"][line]
    }
}

private struct PropertyField: View {
    @ObservedObject var screen: MijiaScreen
    let device: MijiaCommands.Device
    let property: MijiaProperty
    let blockedUntil: ContinuousClock.Instant
    @State private var preview: Double?
    @State private var admittedDrag = false
    #if targetEnvironment(simulator)
    @State private var curtainAttempt: MijiaCurtainTrace.Attempt?
    #endif
    @State private var curtainOpenAt: Int?
    @State private var expanded = false
    private var detail: MijiaProperty? {
        if [455,490,1301].contains(property.line) { return device.presented.first(where: \.isRing) }
        if [465,499,531,1304].contains(property.line) { return device.presented.first(where: \.isTime) }
        return nil
    }
    private var deviceLabel: String {
        guard let list = screen.state.inventory,
              let row = list.devices.first(where:{ $0.id == device.target.identity.did }) else { return MijiaCopy.device }
        return list.displayName(row).full
    }
    private var commands: MijiaCommands { screen.control.commands }
    private var name: String { device.name(property) ?? property.label }

    private func button(_ text: String, value: Double, selected: Bool = false) -> some View {
        let enabled = commands.selectable(device,property,value)
        let emergency = (property.isHeaterPower || MijiaCommands.isCurtainLine(property.line)) && value == 0
        return Button {
            guard emergency || .now >= blockedUntil else { return }
            if property.isSwitch { commands.tapSwitch(device,property,value) }
            else { commands.tapButton(device,property,value) }
        } label: {
            let icon = ["播放":"play.fill","暂停":"pause.fill","上一首":"backward.end.fill",
                        "下一首":"forward.end.fill","上":"arrowtriangle.up.fill","下":"arrowtriangle.down.fill",
                        "左":"arrowtriangle.left.fill","右":"arrowtriangle.right.fill"][text]
            Group {
                if let icon, property.feedback == .media || property.feedback == .remote {
                    Image(systemName:icon).accessibilityLabel(Text(text))
                } else { Text(text) }
            }.font(.system(size:12.5,weight:.semibold))
                .foregroundStyle(selected ? Wood.onAccent : Wood.ink)
                .frame(maxWidth:.infinity,minHeight:44)
                .background(selected ? Wood.accent : Wood.sunken,in:RoundedRectangle(cornerRadius:4))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled)
            .opacity(emergency || enabled || (device.pending != nil && !device.slow &&
                device.pending?.line != property.line && device.pending?.temperature == nil) ? 1 : 0.45)
    }

    var body: some View {
        let p = property
        let current = preview ?? device.value(p)
        if device.denied.contains(p.line) {
            HStack { Text(name); Spacer(); Text("无权限") }.frame(minHeight:44)
        } else if p.isHeaterPower || p.line == 1122 {
            if p.isHeaterPower, let temp = device.field(1152), let target = device.value(temp) {
                Text(temp.display(target)).font(.system(size:23,weight:.bold)).monospacedDigit()
                    .frame(maxWidth:.infinity,minHeight:44).opacity(device.heaterDimmed ? 0.45 : 1)
            }
            Button {
                commands.tapSwitch(device,p,0)
            } label: {
                Text("关闭"+deviceLabel).lineLimit(1).frame(maxWidth:.infinity)
            }.buttonStyle(WoodButton(fullWidth:true))
                .disabled(!commands.selectable(device,p,0))
                .accessibilityLabel(Text("关闭"+deviceLabel))
        } else if p.isPulse {
            button(name,value:p.values?.first.map(Double.init) ?? 0)
                .frame(maxWidth:[1245,1246].contains(p.line) ? 64 : .infinity)
                .frame(maxWidth:.infinity)
        } else if p.isSwitch && p.readable {
            let panelKey = p.panelKeyLabel
            HStack {
                if let panelKey {
                    Text(panelKey).accessibilityLabel(Text(panelKey + "键"))
                        .accessibilityIdentifier("mijia-panel-key-\(p.line)")
                } else if let secondary = detail, let reading = device.value(secondary) {
                    let text = secondary.isRing ? "铃声" + secondary.display(reading) : secondary.display(reading)
                    Button { expanded.toggle() } label: {
                        VStack(alignment:.leading) { Text(name); Text(text).foregroundStyle(Wood.muted) }
                            .frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } else { Text(name) }
                Spacer()
                if panelKey != nil && (device.unknownSwitchWaiting.contains(p.line) ||
                                      (device.slow && device.pending?.line == p.line)) {
                    ActivityRing().frame(width: 12, height: 12)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("正在执行"))
                        .accessibilityIdentifier("mijia-key-wait-\(p.line)")
                }
                if panelKey != nil || current == nil {
                    Text(current.map { $0 == 1 ? "已开启" : "已关闭" } ?? "—")
                        .foregroundStyle(Wood.muted).accessibilityHidden(true)
                }
                PropertySwitch(screen:screen,device:device,property:p,
                               label:panelKey.map { $0 + "键" } ?? name,blockedUntil:blockedUntil)
            }
            .frame(minHeight: panelKey == nil ? nil : 45)
            if expanded, let secondary = detail, let reading = device.value(secondary) {
                if secondary.isRing {
                    PropertyField(screen:screen,device:device,property:secondary,blockedUntil:blockedUntil)
                } else if let period = MijiaPeriod(packed:reading) {
                    PeriodEditor(screen:screen,device:device,property:secondary,initial:period)
                        .id(reading)
                }
            }
        } else if [811,1021,1102,1373].contains(p.line) {
            discrete(p,current)
        } else if p.line == 946 {
            curtainSlider(p)
        } else if p.values != nil {
            let compact = p.movement || [1162,1316,1360].contains(p.line)
            if !compact { Text(name).foregroundStyle(Wood.muted) }
            let columns = compact ? p.choices.count : min(3,p.choices.count)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:4),count:columns),spacing:4) {
                ForEach(MijiaCommands.isCurtainLine(p.line) ? [2, 0, 1] : p.choices,id:\.self) { code in
                    button(p.display(Double(code)),value:Double(code),selected:current == Double(code))
                }
            }.accessibilityElement(children:.contain).accessibilityLabel(Text(name))
        } else {
            numberControl(p,current)
        }
    }

    @ViewBuilder private func discrete(_ p:MijiaProperty, _ current:Double?) -> some View {
        let domain = p.line == 811 ? [10,15,20] : p.line == 1102 ? [0,1] : p.line == 1373 ? [1,2,3,4] : p.choices
        if p.line == 1021 {
            HStack {
                Text(name)
                Spacer()
                step(-1,value:current)
                Text(current.map(p.display) ?? "").monospacedDigit()
                step(1,value:current)
            }.disabled(device.field(1015).flatMap { device.value($0) } != 2 || current == nil)
        } else {
            Text(name)
            HStack(spacing:4) {
                ForEach(domain,id:\.self) { code in
                    button(p.display(Double(code)),value:Double(code),selected:current == Double(code))
                }
            }
        }
    }

    private func curtainSlider(_ p: MijiaProperty) -> some View {
        let openAt = curtainOpenAt
        func oriented(_ position: Int) -> Int { openAt == 0 ? 100-position : position }
        let current = device.position
        let target = preview.map { oriented(Int($0)) } ??
            device.draft.flatMap { $0.line == p.line ? Int($0.value) : nil } ?? device.shownCurtainTarget
        let enabled = commands.selectable(device, p, 0)
        let currentText = current.map { "\($0)%" } ?? "—"
        let targetText = target.map { "\($0)%" } ?? "—"
        let showTarget = openAt != nil || !device.curtainMotorActive || preview != nil
        let numbers = showTarget ? "当前 \(currentText)，目标 \(targetText)" : "当前 \(currentText)"
        let description = current == nil ? "暂无状态" :
            openAt.map { numbers + "，\($0)% 为全开" } ?? numbers
        return VStack(spacing: 2) {
            HStack {
                Text("当前 " + currentText)
                Spacer()
                if showTarget {
                    Text("目标 " + targetText)
                        .foregroundStyle(preview == nil || openAt == nil ? Wood.ink : Wood.accent)
                }
            }.monospacedDigit().accessibilityHidden(true)
            HStack(spacing: 6) {
                if openAt != nil { Text("关").accessibilityHidden(true) }
                if let current {
                    let start = Double(oriented(showTarget ? target ?? current : current))
                    #if targetEnvironment(simulator)
                    let fixtureValue = "\(MijiaFixtureTrace.curtainTargetWrites):\(Int(preview ?? start))"
                    #endif
                    Slider(value: Binding(get: { preview ?? start }, set: {
                        #if targetEnvironment(simulator)
                        if preview == nil {
                            MijiaCurtainTrace.record("preview-first",attempt:curtainAttempt ?? MijiaCurtainTrace.layoutAttempt,
                                                     fields:["preview":Int($0)])
                        }
                        #endif
                        preview = $0
                    }), in: 0...100, step: 1) { editing in
                        if editing {
                            admittedDrag = .now >= blockedUntil
                            #if targetEnvironment(simulator)
                            curtainAttempt = MijiaCurtainTrace.layoutAttempt
                            MijiaCurtainTrace.record(admittedDrag ? "editing-admitted" : "editing-blocked",
                                                     attempt:curtainAttempt)
                            #endif
                            return
                        }
                        let chosen = admittedDrag ? preview : nil
                        #if targetEnvironment(simulator)
                        let attempt = curtainAttempt ?? MijiaCurtainTrace.layoutAttempt
                        let reason = !admittedDrag ? "unadmitted" : (preview == nil ? "no-preview" : nil)
                        MijiaCurtainTrace.record("editing-ended",attempt:attempt,
                                                 fields:preview.map { ["preview":Int($0)] } ?? [:],reason:reason)
                        curtainAttempt = nil
                        #endif
                        admittedDrag = false
                        preview = nil
                        if let chosen {
                            let target = oriented(Int(chosen))
                            #if targetEnvironment(simulator)
                            if MijiaCurtainTrace.enabled {
                                MijiaCurtainTrace.record("commit",attempt:attempt,fields:["target":target])
                                commands.requestValue(device,p,Double(target),curtainAttempt:attempt)
                            } else {
                                commands.requestValue(device,p,Double(target))
                            }
                            #else
                            commands.requestValue(device,p,Double(target))
                            #endif
                        }
                    }
                    .opacity(0.02)
                    .overlay {
                        curtainTrack(current: Double(oriented(current)) / 100,
                                     target: (preview ?? start) / 100, known: openAt != nil, enabled: enabled)
                    }
                    .disabled(!enabled)
                    .accessibilityLabel(Text(deviceLabel + "位置"))
                    .accessibilityValue(Text(description))
                    #if targetEnvironment(simulator)
                    .modifier(FixtureValue(mode: ProcessInfo.processInfo.environment["SMARTHOME_I1_CURTAIN_ENDPOINT"] == nil
                        ? "card-945" : "unused-curtain-count-fixture",
                        value:fixtureValue))
                    .background {
                        if MijiaCurtainTrace.enabled {
                            MijiaCurtainTouchProbe().allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .onChange(of: MijiaFixtureTrace.curtainTargetWrites) { count in
                        MijiaCurtainTrace.record("ax",attempt:MijiaCurtainTrace.lastConsumption,
                                                 fields:["axCount":count,"axThumb":Int(preview ?? start)])
                    }
                    #endif
                    .accessibilityAdjustableAction { adjustment in
                        guard enabled, .now >= blockedUntil else { return }
                        let delta = adjustment == .increment ? 10.0 : -10.0
                        let next = min(100, max(0, start + delta))
                        commands.stage(device, p, Double(oriented(Int(next))))
                    }
                } else {
                    Capsule().fill(Wood.sunken).frame(height: 4)
                        .accessibilityLabel(Text(deviceLabel + "位置，" + description))
                }
                if openAt != nil { Text("开").accessibilityHidden(true) }
            }.font(.system(size: 12)).foregroundStyle(Wood.muted).frame(minHeight: 48)
        }
        .padding(.horizontal, 10)
        .onAppear { curtainOpenAt = commands.curtainOpenEndpoint(device) }
        .onChange(of: device.revision) { _ in cancelCurtainDrag("revision") }
        .onChange(of: device.target.epoch) { _ in cancelCurtainDrag("epoch") }
        .onDisappear { cancelCurtainDrag("disappearance") }
    }

    private func cancelCurtainDrag(_ reason: String) {
        #if targetEnvironment(simulator)
        if admittedDrag || preview != nil {
            MijiaCurtainTrace.record("cancel",attempt:curtainAttempt ?? MijiaCurtainTrace.layoutAttempt,
                                     fields:preview.map { ["preview":Int($0)] } ?? [:],reason:reason)
        }
        curtainAttempt = nil
        #endif
        admittedDrag = false
        preview = nil
    }

    private func curtainTrack(current: Double, target: Double, known: Bool, enabled: Bool) -> some View {
        GeometryReader { proxy in
            let width = max(0, proxy.size.width - 16)
            let origin: CGFloat = 8
            let y = proxy.size.height / 2
            let currentWidth = width * CGFloat(current)
            let currentX = origin + currentWidth
            let targetX = origin + width * CGFloat(target)
            let rail = RoundedRectangle(cornerRadius: 3)
            rail.fill(Wood.sunken).overlay { rail.strokeBorder(Wood.outline, lineWidth: 1) }
                .frame(width: width, height: 8).position(x: origin + width / 2, y: y)
            if known {
                Capsule().fill(Wood.accent).frame(width: currentWidth, height: 6)
                    .position(x: origin + currentWidth / 2, y: y)
            }
            Capsule().fill(known ? Wood.accent.opacity(0.35) : Wood.muted.opacity(0.35))
                .frame(width: abs(targetX - currentX), height: 6)
                .position(x: (currentX + targetX) / 2, y: y)
            Rectangle().fill(Wood.outline).frame(width: 1, height: 13).position(x: currentX, y: y)
            RoundedRectangle(cornerRadius: 2).fill(enabled ? Wood.onAccent : Color.clear)
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(Wood.outline, lineWidth: 1) }
                .frame(width: 14, height: 19).position(x: targetX, y: y)
        }
        .opacity(enabled ? 1 : 0.45)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func numberControl(_ p: MijiaProperty, _ value: Double?) -> some View {
        let big = p.unit == "celsius" || p.isRing
        let enabled = (!p.readable || value != nil) &&
            (commands.selectable(device,p,p.minimum) || commands.selectable(device,p,p.maximum))
        return VStack(spacing:2) {
            if !big {
                HStack {
                    Text(name)
                    Spacer()
                    Text(value.map(p.display) ?? "").monospacedDigit()
                }
            }
            HStack(spacing:4) {
                step(-1,value:value)
                if big {
                    Text(value.map(p.display) ?? "")
                        .font(.system(size:23,weight:.bold)).monospacedDigit().frame(maxWidth:.infinity)
                } else if let value, p.maximum > p.minimum {
                    Slider(value:Binding(get:{ preview ?? value },set:{ next in
                        preview = next
                    }), in:p.minimum...p.maximum,step:p.controlStep) { editing in
                        if editing {
                            admittedDrag = .now >= blockedUntil
                            return
                        }
                        let chosen = admittedDrag ? preview : nil
                        admittedDrag = false
                        preview = nil
                        if let chosen {
                            if p.readable { commands.requestValue(device,p,chosen) }
                            else { preview = chosen }
                        }
                    }.tint(Wood.accent).accessibilityLabel(Text(name))
                    .opacity(enabled ? 1 : 0.01)
                    .overlay {
                        if !enabled {
                            hollowSlider(fraction:(value - p.minimum)/(p.maximum - p.minimum))
                        }
                    }
                    .accessibilityIdentifier("mijia-slider-\(p.line)")
                    #if targetEnvironment(simulator)
                    .modifier(FixtureValue(mode:"owner-disabled-slider",
                        value:"disabled-\(MijiaFixtureTrace.disabledWrites)"))
                    #endif
                    .accessibilityAdjustableAction { direction in
                        let next = p.next(from:value,direction:direction == .increment ? 1 : -1)
                        guard .now >= blockedUntil, p.accepts(next) else { return }
                        if p.readable { commands.stage(device,p,next) } else { preview = next }
                    }
                    .onChange(of: device.target.epoch) { _ in admittedDrag = false; preview = nil }
                    .onDisappear { admittedDrag = false; preview = nil }
                } else { Spacer() }
                step(1,value:value)
            }.frame(minHeight:44)
            if !p.readable, let chosen = preview {
                Button("确定") {
                    guard .now >= blockedUntil else { return }
                    preview = nil
                    commands.requestValue(device,p,chosen)
                }.buttonStyle(WoodButton(fullWidth:true))
            }
        }.disabled(!enabled)
            .opacity(device.draft?.line == p.line || preview != nil || device.slow ||
                     device.pending?.line == p.line || device.pending?.temperature != nil ||
                     (!enabled && device.pending == nil && device.quietUntil[p.line] == nil) ? 0.45 : 1)
    }
    private func hollowSlider(fraction: Double) -> some View {
        GeometryReader { proxy in
            let position = 8 + (proxy.size.width-16) * CGFloat(min(1,max(0,fraction)))
            let y = proxy.size.height/2
            Path { path in
                path.move(to:CGPoint(x:8,y:y)); path.addLine(to:CGPoint(x:max(8,position-7),y:y))
                path.move(to:CGPoint(x:min(proxy.size.width-8,position+7),y:y))
                path.addLine(to:CGPoint(x:proxy.size.width-8,y:y))
            }.stroke(Wood.muted.opacity(0.45),lineWidth:2)
            Circle().strokeBorder(Wood.muted.opacity(0.65),lineWidth:2)
                .frame(width:14,height:14).position(x:position,y:y)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    private func step(_ delta: Double, value: Double?) -> some View {
        let p = property
        let next = value.map { p.next(from:$0,direction:delta) } ?? p.minimum
        return Button {
            guard .now >= blockedUntil else { return }
            if p.readable { commands.stage(device,p,next) } else { preview = next }
        } label: {
            Text(delta < 0 ? "−" : "+").frame(width:44,height:44)
                .background(Wood.sunken,in:RoundedRectangle(cornerRadius:4)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!commands.selectable(device,p,next) || (value == nil && delta < 0))
        .accessibilityLabel(Text((delta < 0 ? "降低" : "升高") + name))
    }
}
#endif
#if os(iOS)
private extension MijiaView {
    @ViewBuilder func commandDialog(_ proof: MijiaPrompt, label: MijiaDeviceName) -> some View {
        let p = proof.property
        let name = commands.devices[proof.target.identity.did]?.name(p) ?? p.label
        let title = p.title(device:label,name:name,value:proof.value)
        Button {
            if .now >= blockUntil { commands.cancelPrompt() }
        } label: {
            Wood.dialogVeil.ignoresSafeArea().contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(MijiaCopy.close).keyboardShortcut(.cancelAction)
        VStack(alignment:.leading,spacing:16) {
            Text(title).font(.system(size:16,weight:.bold)).fixedSize(horizontal:false,vertical:true)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing:6) {
                Button(MijiaCopy.cancel) {
                    if .now >= blockUntil { commands.cancelPrompt() }
                }.buttonStyle(WoodButton(fullWidth:true))
                if proof.risk == .hold {
                    Text(p.confirmationButton(proof.value,hold:true)).font(.system(size:15,weight:.bold)).foregroundStyle(Wood.onAccent)
                        .frame(maxWidth:.infinity,minHeight:44)
                        .modifier(WoodPlate(fill:Wood.accent,radius:4,step:0))
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance:0).onChanged { drag in
                            guard commands.prompt?.id == proof.id, !movedOff,
                                  hold?.id == proof.id || .now >= blockUntil else { return }
                            if hypot(drag.translation.width,drag.translation.height) > 10 {
                                movedOff = true
                                if hold?.id == proof.id { hold?.task.cancel() }
                                commands.cancelHold(proof)
                                return
                            }
                            if hold == nil {
                                commands.beginHold(proof)
                                hold = (proof.id, Task { @MainActor in
                                    do { try await Task.sleep(for:.milliseconds(1200)) } catch { return }
                                    commands.authorize(proof)
                                })
                            }
                        }.onEnded { _ in
                            guard commands.prompt?.id == proof.id else { return }
                            movedOff = false
                            guard hold?.id == proof.id else { return }
                            hold?.task.cancel()
                            hold = nil
                            commands.cancelHold(proof)
                        })
                        .onDisappear {
                            if hold?.id == proof.id { hold?.task.cancel() }
                            commands.cancelHold(proof)
                        }
                        .accessibilityAddTraits(.isButton)
                } else {
                    Button(p.confirmationButton(proof.value,hold:false)) {
                        if .now >= blockUntil { commands.authorize(proof) }
                    }.buttonStyle(WoodButton(primary:true,fullWidth:true))
                }
            }
        }
        .padding(20).frame(maxWidth:300).modifier(WoodPlate(soft:.panel))
        .frame(maxWidth:.infinity,maxHeight:.infinity).padding(.horizontal,16)
        .accessibilityAction(.escape) { commands.cancelPrompt() }
    }
}
#endif
