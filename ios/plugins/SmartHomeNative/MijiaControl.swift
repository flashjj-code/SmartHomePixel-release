import Foundation

@MainActor
final class MijiaControl {
    enum Page { case login, scan, home, expired, cleanup }
    enum Scan { case fetching, ready, saving, saved, waiting, denied, failed }
    enum Load { case idle, loading, loaded, failed }

    struct State {
        var page: Page = .login
        var scan: Scan = .fetching
        var load: Load = .idle
        var homes: [MijiaHome] = []
        var homesResolved = false
        var selected: MijiaHome?
        var inventory: MijiaInventory?
        var qr: URL?
        var cleanupPhoto = false
        var diagnostic: MijiaFailure?
    }

    private let api: MijiaAPI
    private let vault: MijiaVault
    private var credentials: MijiaSession?
    private var cached: [String: MijiaInventory] = [:]
    private var round = UUID()
    private var task: Task<Void, Never>?
    private var ticket: MijiaTicket?
    private var deadline: ContinuousClock.Instant?
    // Only the signed-out or expired presentation can be a scan return target.
    private var scanOrigin = State()
    private var active = true
    private var online = true
    private var attached = false
    private var retryAt = ContinuousClock.now
    private var backoff = 1
    private var needsRecovery = true
    private var renewalAttempted = false

    var changed: ((State) -> Void)?
    private(set) var state = State() {
        didSet { changed?(state) }
    }

    init(api: MijiaAPI, vault: MijiaVault) {
        self.api = api
        self.vault = vault
    }

    private func stop() -> UUID {
        task?.cancel()
        task = nil
        round = UUID()
        return round
    }

    private func current(_ id: UUID) throws {
        guard attached, round == id, !Task.isCancelled else { throw CancellationError() }
    }

    private func report(_ error: Error) {
        state.diagnostic = error as? MijiaFailure ?? .invalid
    }

    func attach() {
        guard !attached else { return }
        attached = true
        if needsRecovery { restore() }
        else if state.page == .home { refresh() }
    }

    func detach() {
        attached = false
        _ = stop()
        ticket = nil
        deadline = nil
        if state.cleanupPhoto { state.cleanupPhoto = false }
        if state.page == .scan {
            restoreScanOrigin()
        }
    }

    func foreground(_ visible: Bool) {
        active = visible
        guard attached else { return }
        if !visible {
            if state.page == .home { _ = stop() }
            return
        }
        if state.page == .scan, state.scan == .waiting, let deadline, deadline <= .now {
            expireWait()
        } else if needsRecovery {
            restore()
        } else if state.page == .home {
            refresh()
        }
    }

    func network(available: Bool, changed: Bool) {
        online = available
        guard attached, changed else { return }
        switch state.page {
        case .scan:
            if state.scan == .waiting || state.scan == .fetching { expireWait(.disconnected) }
        case .home:
            if available && active { refresh() }
            else {
                _ = stop()
                state.load = .failed
                state.diagnostic = .disconnected
            }
        default: break
        }
    }

    func restore() {
        guard attached, active, needsRecovery else { return }
        do {
            credentials = try vault.load()
            needsRecovery = false
            state = State()
            if credentials != nil {
                state.page = .home
                refresh()
            }
        } catch MijiaFailure.locked {
            state.diagnostic = .locked
        } catch {
            state.page = .cleanup
            report(error)
        }
    }

    func scan() {
        guard !needsRecovery else { return }
        guard state.page == .login || state.page == .expired || state.page == .scan else { return }
        if state.page != .scan { scanOrigin = state }
        let id = stop()
        ticket = nil
        deadline = nil
        state = State(page: .scan, scan: .fetching)
        guard online, !needsRecovery else {
            state.scan = .failed
            return
        }
        task = Task {
            do {
                let fresh = try await api.start()
                try current(id)
                ticket = fresh
                state.qr = fresh.qr
                state.scan = .ready
            } catch {
                guard round == id, attached else { return }
                report(error)
                state.scan = .failed
            }
        }
    }

    func back() {
        guard state.page == .scan else { return }
        _ = stop()
        ticket = nil
        deadline = nil
        restoreScanOrigin()
    }

    private func restoreScanOrigin() {
        state = scanOrigin
        scanOrigin = State()
    }

    func savePhoto(_ write: @escaping (URL, @escaping () throws -> Void) async throws -> Void) {
        guard state.page == .scan, state.scan == .ready, let ticket else { return }
        let id = stop()
        state.scan = .saving
        task = Task {
            do {
                try await write(ticket.qr) { try self.current(id) }
                try current(id)
                state.scan = .saved
            } catch {
                guard round == id, attached else { return }
                report(error)
                state.scan = error as? MijiaFailure == .denied ? .denied : .failed
            }
        }
    }

    func photoPermissionChanged() {
        if state.page == .scan, state.scan == .denied, ticket != nil { state.scan = .ready }
    }

    func waitForConfirmation(open: @escaping () async -> Bool) {
        guard state.page == .scan, state.scan == .saved, let ticket else { return }
        let id = stop()
        let end = ContinuousClock.now + .seconds(125)
        deadline = end
        state.scan = .waiting
        task = Task {
            do {
                let opened = await open()
                try current(id)
                guard opened else {
                    state.scan = .saved
                    return
                }
                let reply = try await api.poll(ticket.poll)
                try await foreground(id, until: end)
                let result = try await api.exchange(reply, base: ticket.base)
                try await foreground(id, until: end)
                // A write may partially succeed. Never go back to a former account after exchange.
                scanOrigin = State()
                cached.removeAll()
                try vault.save(result)
                credentials = result
                needsRecovery = false
                renewalAttempted = false
                self.ticket = nil
                self.deadline = nil
                state = State(page: .home, cleanupPhoto: true)
                refresh()
            } catch {
                guard round == id, attached else { return }
                expireWait(error as? MijiaFailure ?? .invalid)
            }
        }
    }

    private func foreground(_ id: UUID, until end: ContinuousClock.Instant) async throws {
        repeat {
            try current(id)
            guard .now < end else { throw MijiaFailure.expired }
            if active { return }
            try await Task.sleep(for: .milliseconds(100))
        } while true
    }

    func expireWait(_ reason: MijiaFailure = .expired) {
        guard state.page == .scan else { return }
        _ = stop()
        ticket = nil
        deadline = nil
        state.qr = nil
        state.scan = .failed
        state.diagnostic = reason
    }

    func dismissPhotoReminder() { state.cleanupPhoto = false }

    func logout(expired: Bool = false) {
        // The same retry button is shown after a failed startup read.
        if needsRecovery {
            restore()
            return
        }
        _ = stop()
        credentials = nil
        scanOrigin = State()
        ticket = nil
        deadline = nil
        cached.removeAll()
        needsRecovery = false
        state = State(page: .cleanup)
        do {
            try vault.logout()
            state.page = expired ? .expired : .login
        } catch {
            report(error)
        }
    }

    func refresh() { load(nil) }

    func select(_ home: MijiaHome) {
        guard state.homes.contains(home), state.selected != home else { return }
        load(home)
    }

    private func load(_ target: MijiaHome?) {
        guard attached, active, state.page == .home, let session = credentials,
              let account = session["userId"] else { return }
        let id = stop()
        if let target {
            do {
                try vault.remember(target.id, for: account)
                display(target)
            } catch {
                report(error)
                state.load = .failed
                return
            }
        }
        guard online, .now >= retryAt else {
            state.load = .failed
            return
        }
        state.load = .loading
        task = Task {
            do {
                let expiry = Int(session["expireTime"] ?? "") ?? 0
                if expiry <= Int(Date().timeIntervalSince1970) {
                    try await renew(session, id: id)
                    return
                }
                let reader = MijiaInventoryReader(api: api, session: session)
                let chosen: MijiaHome
                if let target { chosen = target }
                else {
                    let homes = try await reader.homes()
                    try current(id)
                    let remembered = try vault.house(for: account)
                    let selected = homes.first(where: { $0.id == remembered }) ?? homes.first
                    try vault.remember(selected?.id, for: account)
                    cached = cached.filter { pair in
                        homes.contains(where: { $0.id == pair.key && $0.owner == pair.value.home.owner })
                    }
                    var next = state
                    next.homes = homes
                    next.homesResolved = true
                    next.selected = selected
                    next.inventory = selected.flatMap { cached[$0.id] }
                    state = next
                    guard let selected else {
                        state.load = .loaded
                        return
                    }
                    chosen = selected
                }
                let inventory = try await reader.devices(in: chosen)
                try current(id)
                var updated = inventory
                do { updated = try await reader.readLampStates(inventory) }
                catch MijiaFailure.auth { throw MijiaFailure.auth }
                catch MijiaFailure.revoked { throw MijiaFailure.revoked }
                catch MijiaFailure.limited { throw MijiaFailure.limited }
                catch { try current(id); report(error) }
                try current(id)
                cached[chosen.id] = updated
                state.inventory = updated
                state.load = .loaded
                backoff = 1
                renewalAttempted = false
            } catch MijiaFailure.auth {
                guard round == id, attached else { return }
                do { try await renew(session, id: id) }
                catch { fail(error, id: id) }
            } catch {
                fail(error, id: id)
            }
        }
    }

    private func display(_ target: MijiaHome) {
        var next = state
        next.selected = target
        next.inventory = cached[target.id]
        next.load = .loading
        state = next
    }

    private func renew(_ session: MijiaSession, id: UUID) async throws {
        guard !renewalAttempted else { throw MijiaFailure.auth }
        let updated: MijiaSession
        do { updated = try await api.renew(session) }
        catch MijiaFailure.rejected { throw MijiaFailure.auth }
        try current(id)
        guard let account = session["userId"], updated["userId"] == account else { throw MijiaFailure.auth }
        try vault.save(updated)
        credentials = updated
        renewalAttempted = true
        refresh()
    }

    private func fail(_ error: Error, id: UUID) {
        guard round == id, attached else { return }
        switch error as? MijiaFailure {
        case .revoked:
            logout(expired: true)
            return
        case .auth:
            _ = stop()
            credentials = nil
            cached.removeAll()
            let selected = state.selected
            state = State(page: .expired, homes: selected.map { [$0] } ?? [],
                          selected: selected, inventory: state.inventory, diagnostic: .auth)
            return
        case .limited:
            retryAt = .now + .seconds(backoff)
            backoff = min(backoff * 2, 60)
        default: break
        }
        report(error)
        state.load = .failed
    }
}
