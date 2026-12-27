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
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(primary ? Wood.onAccent : Wood.ink)
            .padding(.horizontal, 12)
            .frame(minWidth: 44, maxWidth: stretched ? .infinity : nil, minHeight: stretched ? 52 : 44)
            .background(primary ? Wood.accent : Wood.surface, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Wood.outline, lineWidth: 2))
            .shadow(color: Wood.ink.opacity(0.45), radius: 0, y: configuration.isPressed ? 1 : 3)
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
                Wood.background.ignoresSafeArea()
                page(wide: wide)
                    .saturation(overlay == .houses ? 0.1 : 1)
                    .allowsHitTesting(overlay == nil && !showCleanup)
                    .accessibilityHidden(overlay != nil || showCleanup)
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
                    Button(MijiaCopy.cleanupPhoto) {
                        #if targetEnvironment(simulator)
                        MijiaFixtureTrace.record("reminder-hit")
                        #endif
                        screen.control.dismissPhotoReminder()
                    }
                        .buttonStyle(WoodButton())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 12)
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
                    .frame(minHeight: 58, alignment: .leading).padding(.leading, 14)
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
                    }.buttonStyle(.plain)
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
                    .buttonStyle(WoodButton())
                Text(MijiaCopy.scan).font(.system(size: 21, weight: .bold)).accessibilityAddTraits(.isHeader)
                Spacer()
            }.padding(.horizontal, 12).padding(.vertical, 8)
            ScrollView {
                if wide {
                    HStack(alignment: .top, spacing: 40) {
                        loginCode
                        scanActions.frame(maxWidth: 320)
                    }.frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.top, 30)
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
        .font(.system(size: 14))
        .padding(8)
    }

    private func home(wide: Bool) -> some View {
        let landscapeList = wide && state.page == .home &&
            !(state.inventory == nil && state.load == .loading) &&
            !noHomes
        return ZStack(alignment: .top) {
            if landscapeList {
                HStack(alignment: .top, spacing: 12) {
                    tabs(wide: true).frame(width: 96).padding(.top, 56)
                    deviceList
                }.padding(.leading, 8).padding(.trailing, 108).padding(.top, 6)
                header(wide: true)
            } else {
                VStack(spacing: 0) {
                    header(wide: wide)
                    homeContent()
                }
            }
        }
    }

    @ViewBuilder private func homeContent() -> some View {
            if state.page == .expired {
                HStack {
                    Text(MijiaCopy.expired)
                    Spacer()
                    Button(MijiaCopy.login) { screen.control.scan() }.buttonStyle(WoodButton(primary: true))
                }.padding(12).background(Wood.card, in: RoundedRectangle(cornerRadius: 6)).padding(12)
            } else if noHomes {
                Button(MijiaCopy.openMijia, action: screen.openMijia)
                    .buttonStyle(WoodButton(primary: true, stretched: true))
                    .frame(maxWidth: 526).padding(.horizontal, 28).padding(.top, 150)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if state.inventory == nil && state.load == .loading {
                loading(MijiaCopy.loading).frame(maxHeight: .infinity)
            } else {
                if !groups.isEmpty { tabs(wide: false) }
                deviceList.padding(.horizontal, 12)
            }
    }

    private func header(wide: Bool) -> some View {
        HStack(spacing: 8) {
            houseTitle(wide: wide)
            Spacer(minLength: 0)
            if state.load == .loading && (state.inventory != nil || noHomes) {
                ProgressView().tint(Wood.accent).frame(width: 44, height: 44)
                    .accessibilityLabel(MijiaCopy.refreshing)
            }
            Button(action: { show(.menu) }) { Image(systemName: "ellipsis") }
                .accessibilityLabel(MijiaCopy.more).buttonStyle(WoodButton())
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    @ViewBuilder private func houseTitle(wide: Bool, open: Bool = false) -> some View {
        if let selected = state.selected {
            if state.homes.count > 1 {
                Button(action: { show(open ? nil : .houses) }) {
                    HStack(spacing: 6) {
                        Text(selected.name).font(.system(size: 21, weight: .bold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                    }.frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: wide ? 100 : 238, alignment: .leading)
                .accessibilityLabel("\(selected.name)，\(MijiaCopy.switchHouse)")
            } else {
                Text(selected.name).font(.system(size: 21, weight: .bold)).lineLimit(1)
                    .frame(minHeight: 44).accessibilityAddTraits(.isHeader)
            }
        } else if noHomes {
            Text(MijiaCopy.emptyHome).font(.system(size: 21, weight: .bold))
                .frame(minHeight: 44).accessibilityAddTraits(.isHeader)
        }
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
        ScrollViewReader { proxy in
            MijiaScroll(vertical: wide) {
                let layout = wide ? AnyLayout(VStackLayout(spacing: 5)) : AnyLayout(HStackLayout(spacing: 6))
                layout {
                    ForEach(groups) { group in
                        Button {
                            guard .now >= blockUntil else { return }
                            room = group.id
                            scrollRequest = UUID()
                        } label: {
                            Text(group.name).lineLimit(1).frame(maxWidth: wide ? .infinity : 128)
                        }.buttonStyle(WoodButton(primary: room == group.id))
                            .accessibilityAddTraits(room == group.id ? .isSelected : [])
                            .id(group.id)
                    }
                }.padding(8)
            }
            .onChange(of: room) { value in
                if let value { proxy.scrollTo(value) }
            }
            .frame(height: wide ? nil : 60)
        }
    }

    private var deviceList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    Color.clear.frame(height: 0).id("list-start")
                    if state.load == .failed {
                        Button(MijiaCopy.refresh) { screen.control.refresh() }.buttonStyle(WoodButton(primary: true))
                    }
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(group.name).font(.system(size: 16, weight: .bold))
                                .accessibilityAddTraits(.isHeader)
                            let devices = state.inventory?.devices.filter { ($0.roomID ?? "") == group.id } ?? []
                            VStack(spacing: 0) {
                                if devices.isEmpty {
                                    Text(MijiaCopy.emptyRoom).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                        .padding(.horizontal, 10)
                                } else {
                                    ForEach(devices) { device in
                                        if device.id != devices.first?.id { Wood.line.frame(height: 1) }
                                        deviceRow(device, home: state.inventory?.home.id ?? "")
                                    }
                                }
                            }
                            .background(Wood.surface, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Wood.outline, lineWidth: 2))
                            .shadow(color: Wood.ink.opacity(0.45), radius: 0, y: 3)
                        }.id(group.id)
                    }
                }.padding(.vertical, 8)
            }
            .onChange(of: scrollRequest) { _ in if let room { proxy.scrollTo(room, anchor: .top) } }
            .onChange(of: state.selected?.id) { _ in proxy.scrollTo("list-start", anchor: .top) }
        }
    }

    private func deviceRow(_ device: MijiaDevice, home: String) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(device.powered == true ? Wood.accent : Wood.sunken)
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Wood.outline, lineWidth: 1.5))
                .frame(width: 10, height: 10).accessibilityHidden(true)
            Text(device.name.isEmpty || device.name == device.model ? MijiaCopy.device : device.name)
                .font(.system(size: 15, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            #if targetEnvironment(simulator)
            if let badge = screen.simulatedBadge(home, device.id) { statusBadge(badge) }
            #endif
            if device.online == false { statusBadge(MijiaCopy.offline) }
        }
        .frame(minHeight: 52)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("mijia-device")
    }

    private func statusBadge(_ caption: String) -> some View {
        Text(caption).font(.system(size: 12, weight: .bold))
            .foregroundStyle(Wood.muted).padding(.horizontal, 9).padding(.vertical, 4)
            .background(Wood.sunken, in: RoundedRectangle(cornerRadius: 4))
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
            VStack(alignment: .leading, spacing: 4) {
                houseTitle(wide: wide, open: true)
                MijiaScroll(vertical: true) {
                    VStack(spacing: 0) {
                        ForEach(state.homes) { item in
                            menuButton(item.name, selected: item == state.selected) {
                                guard .now >= blockUntil else { return }
                                show(nil)
                                screen.control.select(item)
                            }
                        }
                    }
                }.frame(height: min(CGFloat(state.homes.count * 48), max(48, canvas.size.height - 70)))
                    .accessibilityLabel(MijiaCopy.switchHouse)
                    .padding(4).modifier(WoodPanel())
            }.frame(width: 238, alignment: .leading).padding(.leading, 8).padding(.top, 8)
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
            }.padding(6).frame(width: 196).modifier(WoodPanel())
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 12).padding(.top, 60)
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

    private func menuButton(_ label: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.frame(minHeight: 48).padding(.horizontal, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func dialog(_ title: String, detail: String? = nil, secondary: String? = nil, primary: String,
                        onSecondary: @escaping () -> Void = {}, onPrimary: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 18, weight: .bold)).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(.system(size: 14)) }
            HStack {
                Spacer(minLength: 0)
                if let secondary { Button(secondary, action: onSecondary).buttonStyle(WoodButton()) }
                Button(primary, action: onPrimary).buttonStyle(WoodButton(primary: true))
            }
        }.padding(18).frame(maxWidth: 300).modifier(WoodPanel())
            .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 16)
    }
}

private struct MijiaScrollBounds: PreferenceKey {
    static var defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

private struct MijiaScroll<Content: View>: View {
    let vertical: Bool
    @ViewBuilder let content: () -> Content
    @State private var bounds = CGRect.zero
    @Namespace private var coordinateSpace

    var body: some View {
        GeometryReader { viewport in
            ScrollView(vertical ? .vertical : .horizontal, showsIndicators: false) {
                content().background {
                    GeometryReader { area in
                        Color.clear.preference(key: MijiaScrollBounds.self,
                            value: area.frame(in: .named(coordinateSpace)))
                    }
                }
            }
            .coordinateSpace(name: coordinateSpace)
            .onPreferenceChange(MijiaScrollBounds.self) { bounds = $0 }
            .overlay(alignment: vertical ? .top : .leading) {
                if (vertical ? bounds.minY : bounds.minX) < -2 { edge(leading: true) }
            }
            .overlay(alignment: vertical ? .bottom : .trailing) {
                if vertical ? (bounds.maxY > viewport.size.height + 2) : (bounds.maxX > viewport.size.width + 2) {
                    edge(leading: false)
                }
            }
        }
    }

    private func edge(leading: Bool) -> some View {
        let near: UnitPoint = vertical ? (leading ? .top : .bottom) : (leading ? .leading : .trailing)
        let far: UnitPoint = vertical ? (leading ? .bottom : .top) : (leading ? .trailing : .leading)
        let arrow = vertical ? (leading ? "chevron.up" : "chevron.down") : (leading ? "chevron.left" : "chevron.right")
        return Image(systemName: arrow).font(.system(size: 11, weight: .bold))
            .frame(width: vertical ? nil : 24, height: vertical ? 24 : nil)
            .frame(maxWidth: vertical ? .infinity : nil, maxHeight: vertical ? nil : .infinity)
            .background(LinearGradient(colors: [Wood.background, Wood.background.opacity(0)], startPoint: near, endPoint: far))
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct WoodPanel: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Wood.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Wood.outline, lineWidth: 2))
            .shadow(color: Wood.ink.opacity(0.45), radius: 0, y: 3)
            .shadow(color: .black.opacity(0.22), radius: 8, y: 8)
    }
}
#endif
