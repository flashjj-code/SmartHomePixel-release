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
    var simulatedBadge: (String, String) -> String? = { _, _ in nil }
    #endif

    init(_ control: MijiaControl) {
        self.control = control
        state = control.state
        control.changed = { [weak self] state in self?.state = state }
    }
}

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

struct MijiaView: View {
    @ObservedObject var screen: MijiaScreen
    @State private var overlay: Panel?
    @State private var room: String?
    @State private var scrollRequest = UUID()
    @State private var blockUntil = ContinuousClock.now
    @State private var cleanupDismissed = false
    @State private var retryingCleanup = false

    private enum Panel { case houses, menu, save, logout }
    private var state: MijiaControl.State { screen.state }
    private var showCleanup: Bool { state.page == .cleanup && !cleanupDismissed }
    private var noHomes: Bool { state.page == .home && state.homesResolved && state.homes.isEmpty }

    var body: some View {
        GeometryReader { canvas in
            let wide = canvas.size.width > canvas.size.height
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    Wood.background.ignoresSafeArea()
                    page(wide: wide)
                }
                .saturation(overlay == .houses ? 0.1 : 1)
                .allowsHitTesting(overlay == nil && !showCleanup)
                .accessibilityHidden(overlay != nil || showCleanup)
                if state.page == .home, state.homes.count > 1, let selected = state.selected {
                    houseSwitcher(selected.name, wide: wide)
                }
                if let overlay {
                    panel(overlay, wide: wide, canvas: canvas)
                } else if showCleanup {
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
                if state.cleanupPhoto && overlay == nil {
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
                    .frame(maxWidth: .infinity)
                    .padding(.top, wide ? 14 : 62)
                    .zIndex(2)
                    #if targetEnvironment(simulator)
                    .onAppear { MijiaFixtureTrace.record("reminder-appeared") }
                    .onDisappear { MijiaFixtureTrace.record("reminder-disappeared") }
                    #endif
                }
            }
            .foregroundStyle(Wood.ink)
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
        .onChange(of: state.load) { value in
            if value == .loaded { blockUntil = .now + .milliseconds(400) }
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
                }
                .padding(.trailing, 117)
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
        if noHomes && state.load != .failed {
            Button(MijiaCopy.openMijia, action: screen.openMijia)
                .buttonStyle(WoodButton(primary: true, stretched: true))
                .padding(.horizontal, 28)
                .padding(.top, (wide ? 14 : 10) + 150)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if state.inventory == nil && state.load == .loading {
            loading(MijiaCopy.loading).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            deviceList(wide: wide)
        }
    }

    private var expiredBanner: some View {
        HStack(spacing: 8) {
            Text(MijiaCopy.expired).font(.system(size: 15, weight: .semibold))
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
                if state.load == .loading && (state.inventory != nil || noHomes) {
                    ProgressView().tint(Wood.accent).frame(width: 44, height: 44)
                        .accessibilityLabel(MijiaCopy.refreshing)
                }
                Button(action: { show(.menu) }) { Image(systemName: "ellipsis") }
                    .accessibilityLabel(MijiaCopy.more).buttonStyle(ToolbarButton())
            }.padding(.top, wide ? 9 : 0)
        }
        .padding(.leading, wide ? 5 : 14)
        .padding(.trailing, wide ? 5 : 12)
        .padding(.top, houseTitleTop(wide: wide))
        .padding(.bottom, wide ? 0 : 2)
    }

    private func houseTitleTop(wide: Bool) -> CGFloat { wide ? 5 : 12 }

    // Keep a single button in the same position while the dimmed page becomes inert.
    private func houseSwitcher(_ name: String, wide: Bool) -> some View {
        let open = overlay == .houses
        let interactive = (overlay == nil || open) && !showCleanup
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
        .allowsHitTesting(interactive)
        .accessibilityHidden(!interactive)
        .padding(.leading, wide ? 0 : 9)
        .padding(.top, houseTitleTop(wide: wide))
        .zIndex(open ? 1 : 0)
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
                    } else if state.load == .failed {
                        let blank = groups.isEmpty
                        HStack(spacing: 0) {
                            if blank { Spacer(minLength: 0) }
                            Button(MijiaCopy.refresh) { screen.control.refresh() }
                                .buttonStyle(WoodButton(fullWidth: true))
                                .frame(width: blank ? 150 : nil)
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
                                            .disabled(state.page == .expired)
                                            .allowsHitTesting(state.page != .expired)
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
            .onChange(of: scrollRequest) { _ in if let room { proxy.scrollTo(room, anchor: .top) } }
            .onChange(of: state.selected?.id) { _ in proxy.scrollTo("list-start", anchor: .top) }
            .onChange(of: state.page) { if $0 == .expired { proxy.scrollTo("list-start", anchor: .top) } }
            .onChange(of: state.load) { if $0 == .failed { proxy.scrollTo("list-start", anchor: .top) } }
        }
    }

    private func deviceRow(_ device: MijiaDevice, home: String) -> some View {
        #if targetEnvironment(simulator)
        let status = screen.simulatedBadge(home, device.id)
        #else
        let status: String? = nil
        #endif
        return Self.deviceRow(device, status: status)
    }

    static func deviceRow(_ device: MijiaDevice, status: String?) -> some View {
        let offline = device.online == false
        return HStack(spacing: 10) {
            Group {
                if status == MijiaCopy.executing {
                    ActivityRing().frame(width: 14, height: 14)
                } else if status != MijiaCopy.unknown, let powered = device.powered {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(powered ? Wood.accent : Wood.sunken)
                        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Wood.outline, lineWidth: 1.5))
                } else {
                    Color.clear
                }
            }.frame(width: 10, height: 10).accessibilityHidden(true)
            Text(device.name.isEmpty || device.name == device.model ? MijiaCopy.device : device.name)
                .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                .foregroundStyle(offline ? Wood.muted : Wood.ink)
            Spacer(minLength: 0)
            if status == MijiaCopy.executing {
                Text(MijiaCopy.executing)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Wood.muted)
                    .fixedSize()
            } else if status == MijiaCopy.unknown {
                statusBadge(MijiaCopy.unknown, highlighted: true)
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

    private func show(_ value: Panel?) {
        guard .now >= blockUntil else { return }
        overlay = value
        if value == .houses || value == nil { blockUntil = .now + .milliseconds(400) }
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
                menuButton(MijiaCopy.logout) {
                    if state.page == .cleanup { overlay = nil; cleanupDismissed = false }
                    else { overlay = .logout }
                }
            }.padding(8).frame(width: 196).modifier(WoodPlate(soft: .panel))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, wide ? 5 : 12).padding(.top, (wide ? 14 : 12) + 52)
        case .save:
            dialog(MijiaCopy.confirmSave, secondary: MijiaCopy.cancel, primary: MijiaCopy.save,
                onSecondary: { overlay = nil }, onPrimary: { overlay = nil; screen.save() })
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
            guard .now >= blockUntil else { return }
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

private struct MijiaScroll<Content: View>: View {
    let vertical: Bool
    var houseHeight: CGFloat? = nil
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
                if houseHeight == nil && (vertical ? bounds.minY : bounds.minX) < -2 {
                    edge(leading: true)
                }
            }
            .overlay(alignment: vertical ? .bottom : .trailing) {
                if end > visible + (houseHeight == nil ? 2 : 0.5) {
                    trailingHint
                        #if targetEnvironment(simulator)
                        .onAppear { MijiaFixtureTrace.record(houseHeight == nil ? "rooms-hint-shown" : "houses-hint-shown") }
                        .onDisappear { MijiaFixtureTrace.record(houseHeight == nil ? "rooms-hint-hidden" : "houses-hint-hidden") }
                        #endif
                }
            }
        }
    }

    @ViewBuilder private var trailingHint: some View {
        if houseHeight != nil {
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
