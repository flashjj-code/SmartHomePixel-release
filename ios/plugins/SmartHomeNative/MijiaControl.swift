import Foundation

@MainActor
final class MijiaControl {
    enum Page { case login, scan, home, expired, cleanup }
    enum Scan { case fetching, ready, saving, saved, waiting, denied, failed }
    enum Load { case idle, loading, loaded, failed }
    enum RowSlot: Equatable {
        case home(String, String), retry, room(String?), device(String)
    }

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
        var refreshingInPlace = false
        var deferIndicator = false
        var networkUnavailable = false
        var keepRetry = false
        var review: MijiaReview?
        var saveFailure: UUID?
        var commandRevision = 0

        var showsRetry: Bool { load == .failed || (load == .loading && keepRetry) }
        var retryDisabled: Bool { networkUnavailable || (inventory == nil && load == .loading) }

        var showRefreshIndicator: Bool {
            load == .loading && !deferIndicator && (inventory != nil || (homesResolved && homes.isEmpty))
        }

        // Browsing an already loaded row conveys no permission to send a command.
        var canBrowseRows: Bool {
            guard page == .home, !networkUnavailable, let home = inventory?.home,
                  home.id == selected?.id, home.owner == selected?.owner else { return false }
            return load == .loaded || (load == .loading && refreshingInPlace)
        }

        // Mirror the fixed-height list, independent of property values and cloud order across rooms.
        var rowSlots: [RowSlot] {
            guard page == .home, let inventory else { return [] }
            let home = inventory.home
            var slots: [RowSlot] = [.home(home.owner, home.id)]
            if showsRetry { slots.append(.retry) }
            let rows = Dictionary(grouping: inventory.devices, by: \.roomID)
            var rooms = home.rooms.map { Optional($0.id) }
            if rows[nil] != nil { rooms.append(nil) }
            for room in rooms {
                slots.append(.room(room))
                for device in rows[room] ?? [] { slots.append(.device(device.id)) }
            }
            return slots
        }
    }

    private let api: MijiaAPI
    private let vault: MijiaVault
    private var credentials: MijiaSession?
    private var cached: [String: MijiaInventory] = [:]
    private var round = UUID()
    private var task: Task<Void, Never>?
    private var indicatorTask: Task<Void, Never>?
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

    weak var operations: MijiaReviewOperations?
    private(set) lazy var commands = MijiaCommands(owner: self, api: api, vault: vault)
    private var commandEpoch = UUID()
    private var held: MijiaConfirmation?
    private var pendingDenial: (key: MijiaIdentity, generation: String)?
    var changed: ((State) -> Void)?
    private(set) var state = State() {
        didSet {
            if state.page != .home || oldValue.selected?.id != state.selected?.id { pendingDenial = nil }
            changed?(state)
        }
    }

    init(api: MijiaAPI, vault: MijiaVault) {
        self.api = api
        self.vault = vault
        if api is MijiaPropertyTransport { operations = commands }
    }

    func commandChanged() { state.commandRevision &+= 1 }

    private func invalidateCommands() {
        commandEpoch = UUID()
        commands.suspend()
    }

    // Called again immediately before a write is encoded and before any result is applied.
    func commandContext(_ did: String) -> (MijiaCommandTarget, MijiaSession)? {
        guard attached, active, online, !needsRecovery, state.page == .home, state.canBrowseRows,
              let session = credentials, let account = session["userId"],
              let expiry = Int(session["expireTime"] ?? ""), expiry > Int(Date().timeIntervalSince1970),
              let selected = state.selected, let raw = cached[selected.id], raw.home.owner == selected.owner,
              let row = raw.devices.first(where: { $0.id == did }), row.online == true,
              !row.controlRestricted, let spec = row.specType, row.specVersion != nil,
              let shown = state.inventory?.devices.first(where: { $0.id == did }),
              shown.confirmed, shown.specType == spec, shown.hasDisplayName,
              let key = raw.identity(row, account: account), key != held?.identity,
              state.inventory?.identity(shown, account: account) == key else { return nil }
        guard raw.parentReady(for: row) else { return nil }
        do {
            guard try vault.isCurrentSession(session),
                  let record = try vault.confirmations.read()[key], let grant = record.grant,
                  record.sourceRoom == row.roomID, record.localRoom == shown.roomID else { return nil }
            return (MijiaCommandTarget(identity: key, spec: spec, room: shown.roomID, source: row.roomID,
                                       grant: grant, epoch: commandEpoch), session)
        } catch { return nil }
    }

    func commandFailure(_ failure: MijiaFailure) {
        guard let session = credentials, attached, state.page == .home else { return }
        if failure == .auth {
            invalidateCommands()
            let id = stop()
            state.load = .loading
            state.refreshingInPlace = false
            task = Task {
                do { try current(id); try await renew(session, id: id) }
                catch { fail(error, id: id) }
            }
        } else if failure == .limited {
            retryAt = .now + .seconds(backoff)
            backoff = min(backoff * 2, 60)
        }
    }

    var commandBackoff: Bool { ContinuousClock.now < retryAt }

    private func stop(keepingCard: Bool = false) -> UUID {
        if !keepingCard {
            held = nil
            if state.review != nil { state.review = nil }
            if state.saveFailure != nil { state.saveFailure = nil }
        }
        indicatorTask?.cancel()
        indicatorTask = nil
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
        else if state.page == .home { load(nil, automatic: true) }
    }

    func detach() {
        invalidateCommands()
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
        let transition = active != visible
        active = visible
        guard attached else { return }
        if let denial = pendingDenial {
            if vault.confirmations.pendingGeneration != denial.generation {
                pendingDenial = nil
            } else if transition && state.page == .home && credentials?["userId"] == denial.key.account &&
                        state.selected?.id == denial.key.home && state.selected?.owner == denial.key.owner {
                do {
                    try vault.requireActiveAccount(denial.key.account)
                    try vault.confirmations.retryInvalidation(denial.generation)
                } catch { report(error) }
                if vault.confirmations.pendingGeneration == nil { pendingDenial = nil }
            }
            if visible && pendingDenial != nil { return }
        }
        if !visible {
            invalidateCommands()
            if state.page == .home { _ = stop(keepingCard: true) }
            return
        }
        if state.page == .scan, state.scan == .waiting, let deadline, deadline <= .now {
            expireWait()
        } else if needsRecovery {
            restore()
        } else if state.page == .home {
            load(nil, automatic: true)
        }
    }

    func network(available: Bool, changed: Bool) {
        online = available
        guard attached, changed else { return }
        switch state.page {
        case .scan:
            if state.scan == .waiting || state.scan == .fetching { expireWait(.disconnected) }
        case .home:
            invalidateCommands()
            state.networkUnavailable = !available
            if available && active { load(nil, automatic: true, revalidate: true) }
            else {
                _ = stop(keepingCard: true)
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
        invalidateCommands()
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

    // A successful review only records the local identity. Command admission also
    // needs current capabilities, risk checks and the physical channel lock.
    private func activeRow(_ id: String) -> (MijiaIdentity, MijiaDevice)? {
        guard attached, active, online, !needsRecovery, state.canBrowseRows, state.load == .loaded,
              let session = credentials, let account = session["userId"],
              let expiry = Int(session["expireTime"] ?? ""), expiry > Int(Date().timeIntervalSince1970),
              let selected = state.selected, let inventory = cached[selected.id],
              inventory.home.owner == selected.owner,
              let row = inventory.devices.first(where: { $0.id == id }),
              let key = inventory.identity(row, account: account) else { return nil }
        return (key, row)
    }

    func beginReview(_ id: String) {
        guard state.review == nil, let (key, row) = activeRow(id), row.online != false,
              let list = state.inventory, list.canIdentify(row),
              let current = list.devices.first(where: { $0.id == id }) else { return }
        let page: MijiaReview.Page
        if current.confirmed {
            guard confirmedIdentity(for: id) == key else { return }
            page = .controls
        } else {
            page = list.clashes(current, in: current.roomID) ? .conflict : .first
        }
        state.review = MijiaReview(identity: key, round: round, page: page)
        if page == .controls { commands.open(id) }
    }

    func canRevise(_ request: MijiaReview) -> Bool {
        attached && active && state.review == request && request.page == .controls && state.page == .home &&
            (operations?.phase(for: request.identity) ?? .idle) == .idle
    }

    // Persist removal BEFORE showing an actionable "不是". There is deliberately no
    // durable undo token: a process killed while editing has to verify again.
    @discardableResult
    func revise(_ request: MijiaReview) -> Bool {
        let key = request.identity
        guard canRevise(request), credentials?["userId"] == key.account,
              state.selected?.id == key.home, let list = cached[key.home],
              let row = list.devices.first(where: { $0.id == key.did }),
              list.identity(row, account: key.account) == key else { return false }
        operations?.discardDraft(for: key)
        do {
            try vault.requireActiveAccount(key.account)
            var entries = try vault.confirmations.readForRevision()
            guard let saved = entries.removeValue(forKey: key) else {
                // Both the session and the persisted ledger were read successfully.
                state.inventory = list.applying(entries, account: key.account)
                state.saveFailure = nil
                state.review = nil
                if request.round == round && online {
                    state.diagnostic = nil
                    state.load = .loaded
                }
                pendingDenial = nil
                return false
            }
            try vault.confirmations.replace(entries)
            commands.remove(key)
            pendingDenial = nil
            state.saveFailure = nil
            held = saved
            state.review = MijiaReview(identity: key, round: round, page: .revise)
            return true
        } catch {
            try? vault.confirmations.invalidate()
            pendingDenial = vault.confirmations.pendingGeneration.map { (key, $0) }
            state.saveFailure = UUID()
            state.load = .failed
            report(error)
            return false
        }
    }

    private func restoreHeld() throws {
        guard let saved = held else { return }
        let key = saved.identity
        guard credentials?["userId"] == key.account, state.selected?.id == key.home,
              let raw = cached[key.home], let row = raw.devices.first(where: { $0.id == key.did }),
              raw.identity(row, account: key.account) == key else { throw MijiaFailure.identity }
        try vault.requireActiveAccount(key.account)
        var entries = try vault.confirmations.read()
        entries[key] = saved
        try vault.confirmations.replace(entries)
        held = nil
        state.inventory = raw.applying(entries, account: key.account)
    }

    func cancelReview() {
        if let key = state.review?.identity { commands.close(key) }
        do { try restoreHeld() }
        catch {
            held = nil
            if let home = state.selected { state.inventory = cached[home.id] }
            state.load = .failed
            report(error)
        }
        state.review = nil
        state.saveFailure = nil
        commands.synchronize()
    }

    func canConfirm(_ request: MijiaReview, roomID: String?) -> Bool {
        guard state.review == request, request.round == round,
              request.page == .first || request.page == .revise,
              let (key, raw) = activeRow(request.identity.did), key == request.identity,
              let list = state.inventory, raw.online != false,
              let row = list.devices.first(where: { $0.id == key.did }),
              row.confirmed == (request.page == .revise) else { return false }
        if let roomID {
            let rooms = list.home.rooms
            guard let room = rooms.first(where: { $0.id == roomID }),
                  !room.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return rooms.filter { $0.name == room.name }.count == 1
        }
        return row.roomID == nil
    }

    @discardableResult
    func confirm(_ request: MijiaReview, roomID: String?) -> Bool {
        guard canConfirm(request, roomID: roomID), let (key, raw) = activeRow(request.identity.did),
              let list = cached[key.home], let visible = state.inventory,
              let row = visible.devices.first(where: { $0.id == key.did }) else { return false }
        do {
            if (request.page == .first || row.roomID != roomID) && visible.clashes(row, in: roomID) {
                try restoreHeld()
                state.review = MijiaReview(identity: key, round: round, page: .conflict)
                return false
            }
            try vault.requireActiveAccount(key.account)
            var entries = try vault.confirmations.read()
            entries[key] = MijiaConfirmation(identity: key, sourceRoom: raw.roomID, localRoom: roomID,
                                              grant: held?.grant ?? UUID())
            try vault.confirmations.replace(entries)
            held = nil
            state.saveFailure = nil
            state.inventory = list.applying(entries, account: key.account)
            state.review = MijiaReview(identity: key, round: round, page: .controls)
            commands.synchronize()
            return true
        } catch {
            report(error)
            state.saveFailure = UUID()
            return false
        }
    }

    func clearSaveFailure(_ id: UUID) {
        if state.saveFailure == id { state.saveFailure = nil }
    }

    func confirmedIdentity(for id: String) -> MijiaIdentity? {
        guard let (key, row) = activeRow(id), row.online != false, held?.identity != key,
              state.inventory?.devices.contains(where: { $0.id == id && $0.confirmed }) == true else { return nil }
        do {
            try vault.requireActiveAccount(key.account)
            return try vault.confirmations.read()[key]?.identity
        } catch { return nil }
    }

    // Name/identity check only. A positive result does not bypass the per-command
    // capability, safety and concurrency checks of the command transport.
    func reviewedFeature(_ key: MijiaFeatureNames.Key, names: MijiaFeatureNames,
                         identity: MijiaIdentity, spec: String) -> String? {
        guard let label = names[key], confirmedIdentity(for: identity.did) == identity,
              let (_, row) = activeRow(identity.did), row.specVersion != nil, row.specType == spec,
              (operations?.phase(for: identity) ?? .idle) == .idle else { return nil }
        return label
    }

    @discardableResult
    func reject(_ request: MijiaReview) -> Bool {
        guard state.review == request else { return false }
        if request.page == .first { cancelReview(); return true }
        guard request.page == .revise, held?.identity == request.identity else { return false }
        // The durable record is already gone. Neither a write nor a network call
        // is needed here, even if both stores became unavailable after opening.
        let did = request.identity.did
        held = nil
        state.review = nil
        state.saveFailure = nil
        if let i = state.inventory?.devices.firstIndex(where: { $0.id == did }) {
            state.inventory?.devices[i].confirmed = false
        }
        return true
    }

    private func project(_ list: MijiaInventory, entries: MijiaConfirmationStore.Entries,
                         account: String) -> MijiaInventory {
        var presentation = entries
        if let held { presentation[held.identity] = held }
        return list.applying(presentation, account: account)
    }

    private func refreshCard(_ list: MijiaInventory?, account: String) {
        guard let card = state.review else { return }
        guard let list, let row = list.devices.first(where: { $0.id == card.identity.did }),
              list.identity(row, account: account) == card.identity else {
            held = nil
            state.review = nil
            return
        }
        var page = card.page
        if page == .first || page == .conflict || (page == .controls && !row.confirmed) {
            page = row.confirmed ? .controls : (list.clashes(row, in: row.roomID) ? .conflict : .first)
        }
        state.review = MijiaReview(identity: card.identity, round: round, page: page)
    }

    func refresh() {
        if state.inventory == nil && state.load == .loading { return }
        load(nil)
    }

    func select(_ home: MijiaHome) {
        guard state.homes.contains(home), state.selected != home else { return }
        load(home)
    }

    private func load(_ target: MijiaHome?, automatic: Bool = false, revalidate: Bool = false) {
        guard attached, active, state.page == .home, let session = credentials,
              let account = session["userId"] else { return }
        if target != nil || revalidate { invalidateCommands() }
        let id = stop(keepingCard: target == nil)
        if let target {
            do {
                try vault.remember(target.id, for: account)
                try display(target, account: account)
            } catch {
                report(error)
                state.load = .failed
                return
            }
        }
        guard online, .now >= retryAt else {
            state.networkUnavailable = !online
            state.load = .failed
            return
        }
        var loading = state
        loading.networkUnavailable = false
        loading.keepRetry = target == nil && revalidate && state.showsRetry
        loading.diagnostic = nil
        loading.refreshingInPlace = target == nil && !revalidate && state.canBrowseRows
        loading.deferIndicator = automatic && (state.inventory != nil || (state.homesResolved && state.homes.isEmpty))
        loading.load = .loading
        state = loading
        if loading.deferIndicator {
            indicatorTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                guard let self, self.round == id, self.state.load == .loading else { return }
                self.state.deferIndicator = false
            }
        }
        task = Task {
            do {
                try current(id)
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
                    let confirmations = try vault.confirmations.reconcile(account: account, homes: homes)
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
                    if selected?.id != state.selected?.id || selected?.owner != state.selected?.owner {
                        invalidateCommands()
                        next.refreshingInPlace = false
                    }
                    next.inventory = selected.flatMap { cached[$0.id] }.map { project($0, entries: confirmations, account: account) }
                    if selected?.id != state.selected?.id || selected?.owner != state.selected?.owner {
                        next.review = nil
                        held = nil
                    }
                    state = next
                    guard let selected else {
                        backoff = 1
                        renewalAttempted = false
                        state.load = .loaded
                        return
                    }
                    chosen = selected
                }
                let inventory = try await reader.devices(in: chosen)
                try current(id)
                _ = try vault.confirmations.reconcile(account: account, homes: state.homes,
                                                                       inventory: inventory)
                // Admission must see a changed route or newly restricted parent
                // before the optional lamp read can suspend this refresh.
                cached[chosen.id] = inventory
                var updated = inventory
                do { updated = try await reader.readLampStates(inventory) }
                catch MijiaFailure.auth { throw MijiaFailure.auth }
                catch MijiaFailure.revoked { throw MijiaFailure.revoked }
                catch MijiaFailure.limited { throw MijiaFailure.limited }
                catch { try current(id); report(error) }
                try current(id)
                // The user can revoke during a suspended property read. Never publish its old binding snapshot.
                let latest = try vault.confirmations.read()
                cached[chosen.id] = updated
                state.inventory = project(updated, entries: latest, account: account)
                refreshCard(state.inventory, account: account)
                state.load = .loaded
                backoff = 1
                renewalAttempted = false
                commands.synchronize()
            } catch MijiaFailure.auth {
                guard round == id, attached else { return }
                do { try await renew(session, id: id) }
                catch { fail(error, id: id) }
            } catch {
                fail(error, id: id)
            }
        }
    }

    private func display(_ target: MijiaHome, account: String) throws {
        var next = state
        next.refreshingInPlace = false
        next.deferIndicator = false
        next.keepRetry = false
        next.selected = target
        next.inventory = try cached[target.id]?.applying(vault.confirmations.read(), account: account)
        next.load = .loading
        state = next
    }

    private func renew(_ session: MijiaSession, id: UUID) async throws {
        invalidateCommands()
        guard !renewalAttempted else { throw MijiaFailure.auth }
        state.refreshingInPlace = false
        let updated: MijiaSession
        do { updated = try await api.renew(session) }
        catch MijiaFailure.rejected { throw MijiaFailure.auth }
        try current(id)
        guard let account = session["userId"], updated["userId"] == account else { throw MijiaFailure.auth }
        try vault.save(updated)
        credentials = updated
        renewalAttempted = true
        load(nil, automatic: true, revalidate: true)
    }

    private func fail(_ error: Error, id: UUID) {
        guard round == id, attached else { return }
        invalidateCommands()
        switch error as? MijiaFailure {
        case .revoked:
            logout(expired: true)
            return
        case .auth:
            _ = stop()
            credentials = nil
            vault.confirmations.forget()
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
