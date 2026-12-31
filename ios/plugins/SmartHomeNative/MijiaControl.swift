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
        var commandRevision = 0
        var renewingContent = false
        var housePanelEpoch = UUID()

        var presented: Self {
            guard renewingContent else { return self }
            var hidden = self
            hidden.homes = []
            hidden.homesResolved = false
            hidden.selected = nil
            hidden.inventory = nil
            hidden.review = nil
            return hidden
        }

        var showsRetry: Bool { load == .failed || (load == .loading && keepRetry) }
        var retryDisabled: Bool { networkUnavailable || (inventory == nil && load == .loading) }

        var showRefreshIndicator: Bool {
            load == .loading && !deferIndicator && (inventory != nil || (homesResolved && homes.isEmpty))
        }

        // Browsing an already loaded row conveys no permission to send a command.
        var canBrowseRows: Bool {
            guard page == .home, !networkUnavailable, let home = inventory?.home,
                  home.id == selected?.id, home.owner == selected?.owner else { return false }
            return true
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

    struct SessionTiming {
        var now: @MainActor () -> TimeInterval = { Date().timeIntervalSince1970 }
        var sleep: @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
        var retryNow: @MainActor () -> ContinuousClock.Instant = { .now }
        var retrySleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for:$0) }
    }

    private let api: MijiaAPI
    private let vault: MijiaVault
    private let sessionTiming: SessionTiming
    private var authorization: MijiaVault.RejectionCandidate?
    private var refusedWriteAuthorization: MijiaVault.RejectionCandidate?

    private func isCurrentSession(_ session: MijiaSession) throws -> Bool {
        guard let authorization else { return false }
        return try vault.rejectionCandidate(for: session) == authorization
    }

    private func requestAuthorization(_ session: MijiaSession) throws -> MijiaVault.RejectionCandidate {
        try Task.checkCancellation()
        #if targetEnvironment(simulator)
        if fixtureTerminationGate?.paused == true { throw CancellationError() }
        #endif
        guard let authorization, try isCurrentSession(session) else { throw MijiaFailure.identity }
        guard refusedWriteAuthorization != authorization else { throw MijiaFailure.auth }
        return authorization
    }

    private func verification(_ error: Error) -> MijiaVault.RequestVerification {
        switch error as? MijiaFailure {
        case .auth, .revoked: return .rejected
        case .limited, .forbidden, .rejected, .denied, .disconnected: return .verified
        default: return .unknown
        }
    }

    func readAuthorized(_ route: ReadAPI, _ payload: JSON, session: MijiaSession) async throws -> Any {
        let candidate = try requestAuthorization(session)
        let id = try vault.beginRequest(candidate)
        let startingRound = round
        let startingEpoch = requestEpoch
        do {
            let result = try await api.read(route, payload, session: session)
            try vault.finishRequest(candidate, id, .verified)
            return result
        } catch {
            let status = verification(error)
            if status == .rejected {
                let superseded = round != startingRound || requestEpoch != startingEpoch || Task.isCancelled
                settleRequestRefusal(candidate, id, superseded: superseded, retireIfUnverified: true)
            } else {
                try? vault.finishRequest(candidate, id, status)
            }
            if error is MijiaIndeterminateConnection { throw MijiaFailure.disconnected }
            throw error
        }
    }

    private func settleRequestRefusal(_ candidate: MijiaVault.RejectionCandidate, _ request: UUID,
                                      superseded: Bool, retireIfUnverified: Bool = false) {
        let matches: Bool?
        do { matches = try vault.refuseRequest(candidate, request) }
        catch { matches = nil }
        // A round is disposable, but a known refusal still applies to the same
        // authorization. A storage error is not proof of a replacement.
        guard authorization == candidate, matches != false,
              superseded || (retireIfUnverified && matches == nil) else { return }
        if matches == nil { pendingRequestRejections[request] = candidate }
        expireAuthorization()
    }

    func submitAuthorized(_ delivery: MijiaDelivery, via transport: MijiaPropertyTransport,
                          session: MijiaSession, did: String, property: MijiaProperty)
        async throws -> (MijiaWriteResult, MijiaVault.RejectionCandidate?) {
        let candidate = try requestAuthorization(session)
        let id = try vault.beginRequest(candidate)
        let result: MijiaWriteResult
        let accountRejected: Bool
        do {
            let reply = try await transport.submit(delivery, session: session)
            result = .parse(reply, did: did, property: property)
            accountRejected = delivery.didEncode && MijiaWriteResult.rejectsAccount(reply)
        } catch {
            let status: MijiaVault.RequestVerification
            if !delivery.didEncode { status = .verified }
            else if (error as? MijiaFailure) == .disconnected { status = .unknown }
            else { status = verification(error) }
            try? vault.finishRequest(candidate, id, status)
            if error is MijiaIndeterminateConnection { throw MijiaFailure.disconnected }
            throw error
        }
        let status: MijiaVault.RequestVerification
        if accountRejected {
            status = .rejected
            if candidate == authorization { refusedWriteAuthorization = candidate }
        } else {
            switch result {
            case .unknown, .redirected: status = .unknown
            default: status = result == .unauthorized ? .rejected : .verified
            }
        }
        // Receipt settlement still uses the actual result if storage stops
        // responding after the handoff. Reopening sees the outstanding marker.
        try? vault.finishRequest(candidate, id, status)
        return (result, accountRejected ? candidate : nil)
    }

    func receiveAccountRejection(_ rejected: MijiaVault.RejectionCandidate) {
        guard let session = credentials, authorization == rejected,
              (try? isCurrentSession(session)) == true else { return }
        commandFailure(.auth)
    }

    private func exchangeRenewal(_ session: MijiaSession, candidate: MijiaVault.RejectionCandidate,
                                 round id: UUID) async throws -> (MijiaSession, UUID) {
        try current(id)
        #if targetEnvironment(simulator)
        if fixtureTerminationGate?.paused == true { throw CancellationError() }
        #endif
        let request = try vault.beginRequest(candidate, renewing: true)
        do {
            let updated = try await api.renew(session, beforeTicket: {
                try self.current(id)
                guard try self.isCurrentSession(session) else { throw MijiaFailure.identity }
                try self.vault.verifyRequest(candidate, request)
            })
            return (updated, request)
        } catch {
            let result: MijiaVault.RequestVerification
            switch error as? MijiaFailure {
            case .rejected, .forbidden: result = .rejected
            case .disconnected: result = .unknown
            default: result = verification(error)
            }
            if result == .rejected {
                settleRequestRefusal(candidate, request, superseded: round != id || Task.isCancelled)
            } else {
                try? vault.finishRequest(candidate, request, result)
            }
            throw error
        }
    }

    private func useAuthenticatedSession(_ session: MijiaSession) throws {
        guard let candidate = try vault.rejectionCandidate(for: session) else { throw MijiaFailure.auth }
        authorization = candidate
        refusedWriteAuthorization = nil
        pendingRequestRejections.removeAll()
        credentials = session
    }
    private var credentials: MijiaSession? {
        didSet {
            if credentials == nil { authorization = nil; refusedWriteAuthorization = nil }
            requestEpoch = UUID()
            renewalRequired = false
            if oldValue?["userId"] != credentials?["userId"] { replacedExpiredRenewal = false }
            if let account = credentials?["userId"], let limitedAccount, limitedAccount != account {
                retryAt = sessionTiming.retryNow()
                backoff = 1
                self.limitedAccount = nil
            }
        }
    }
    private var requestEpoch = UUID()
    struct RequestScope {
        fileprivate let epoch: UUID
        fileprivate let session: MijiaSession
    }
    private var cached: [String: MijiaInventory] = [:]
    private var round = UUID()
    private var task: Task<Void, Never>?
    private var indicatorTask: Task<Void, Never>?
    private var sessionExpiryTask: Task<Void, Never>?
    private var ticket: MijiaTicket?
    private var deadline: ContinuousClock.Instant?
    // Only the signed-out or expired presentation can be a scan return target.
    private var scanOrigin = State()
    private var active = true
    private var online = true
    private var attached = false
    private var retryAt = ContinuousClock.now
    private var limitedAccount: String?
    private var backoff = 1
    private var needsRecovery = true
    private var renewalAttempted = false
    private var replacedExpiredRenewal = false
    private var renewalRequired = false
    private var renewalRound: UUID?
    private var deferredForegroundLoad: UUID?

    private(set) lazy var commands = MijiaCommands(owner: self, api: api, vault: vault)
    private var commandEpoch = UUID()
    private var migratedChecks = false
    private var awaitingCurrentInventory = true
    private var savedSnapshot: MijiaSnapshot?
    var changed: ((State) -> Void)?
    #if !os(iOS)
    var syntheticOwnershipRejected: (() -> Void)?
    var syntheticRenewalInProgress: Bool { renewalRound != nil }
    #endif
    private(set) var state = State() {
        didSet { changed?(state) }
    }

    init(api: MijiaAPI, vault: MijiaVault, sessionTiming: SessionTiming = SessionTiming()) {
        self.api = api
        self.vault = vault
        self.sessionTiming = sessionTiming
    }

    #if targetEnvironment(simulator)
    private var fixtureTerminationGate: MijiaFixtureTerminationGate?

    func enableFixtureTerminationGate(flush: @escaping () -> Bool) {
        fixtureTerminationGate = MijiaFixtureTerminationGate { [weak self] in
            guard let self, let candidate = self.authorization else { return false }
            return (try? self.vault.fixtureRequestsSettled(candidate)) == true && flush()
        }
    }
    #endif

    func commandChanged() { state.commandRevision &+= 1 }

    private func invalidateCommands(_ suspension: MijiaCommands.Suspension = .discard) {
        commandEpoch = UUID()
        commands.suspend(suspension)
    }

    private var controlSession: MijiaSession? {
        guard attached, active, online, !needsRecovery, !renewalRequired, !awaitingCurrentInventory, state.canBrowseRows,
              let session = credentials, isSessionUnexpired(session) else { return nil }
        return session
    }

    // Called again immediately before a write is encoded and before any result is applied.
    func commandContext(_ did: String) -> (MijiaCommandTarget, MijiaSession)? {
        guard migratedChecks, let session = controlSession, let account = session["userId"],
              let selected = state.selected, let raw = cached[selected.id], raw.home.owner == selected.owner,
              let row = raw.devices.first(where: { $0.id == did }), row.online != false,
              !row.controlRestricted, let spec = row.specType, row.specVersion != nil,
              let shown = state.inventory?.devices.first(where: { $0.id == did }),
              shown.specType == spec, shown.hasDisplayName,
              let key = raw.identity(row, account: account),
              state.inventory?.identity(shown, account: account) == key,
              raw.parentReady(for: row),
              !MijiaCatalog.fields(model: key.model, spec: spec).isEmpty ||
              !MijiaCatalog.additional(model: key.model, spec: spec).isEmpty else { return nil }
        do {
            guard try isCurrentSession(session) else { return nil }
            return (MijiaCommandTarget(identity: key, spec: spec, epoch: commandEpoch), session)
        } catch { return nil }
    }

    var statusContext: (MijiaInventory, String)? {
        guard let inventory = state.inventory, let account = credentials?["userId"] else { return nil }
        return (inventory, account)
    }

    func readContext() -> (MijiaInventory, MijiaSession)? {
        #if targetEnvironment(simulator)
        if fixtureTerminationGate?.paused == true { return nil }
        #endif
        guard let inventory = state.inventory, let session = controlSession,
              (try? isCurrentSession(session)) == true else { return nil }
        return (inventory, session)
    }

    func requestScope(_ session: MijiaSession) -> RequestScope {
        RequestScope(epoch:requestEpoch,session:session)
    }

    func recognizes(_ scope: RequestScope?) -> Bool {
        guard let scope, attached, state.page == .home, scope.epoch == requestEpoch,
              scope.session == credentials, isSessionUnexpired(scope.session) else { return false }
        return (try? isCurrentSession(scope.session)) == true
    }

    func receiveIsolation(_ failure: MijiaFailure, from scope: RequestScope?) {
        guard recognizes(scope) else { return }
        if renewalRound != nil || (awaitingCurrentInventory && state.inventory == nil && state.load == .loading) {
            // A recovery already blocks control and can finish with newer evidence.
            report(failure)
        } else {
            fail(failure,id:stop(),keepReceipts:true)
        }
    }

    func commandFailure(_ failure: MijiaFailure) {
        guard let session = credentials, attached, state.page == .home else { return }
        if failure == .auth {
            guard renewalRound == nil else { return }
            isolateRenewal()
            let id = stop()
            renewalRound = id
            state.load = .loading
            state.refreshingInPlace = false
            task = Task {
                do { try current(id); try await renew(session, id: id, isolated: true) }
                catch { fail(error, id: id) }
            }
        } else if failure == .limited {
            limitedAccount = session["userId"]
            retryAt = sessionTiming.retryNow() + .seconds(backoff)
            backoff = min(backoff * 2, 60)
        } else if failure != .disconnected {
            fail(failure, id: stop())
        }
    }

    var commandBackoff: Bool { sessionTiming.retryNow() < retryAt }

    private func stop(keepingCard: Bool = false) -> UUID {
        if !keepingCard { state.review = nil }
        indicatorTask?.cancel()
        indicatorTask = nil
        task?.cancel()
        task = nil
        round = UUID()
        renewalRound = nil
        deferredForegroundLoad = nil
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
        else {
            if active { retryRejectedSession() }
            if state.page == .home { load(nil, automatic: true) }
        }
    }

    func detach() {
        cancelSessionExpiry()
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
        active = visible
        guard attached else { return }
        if !visible {
            cancelSessionExpiry()
            persistSnapshot()
            invalidateCommands(.background)
            deferredForegroundLoad = nil
            if state.page == .home && renewalRound == nil { _ = stop(keepingCard: true) }
            return
        }
        retryRejectedSession()
        if state.page == .scan, state.scan == .waiting, let deadline, deadline <= .now {
            expireWait()
        } else if needsRecovery {
            restore()
        } else if state.page == .home {
            if let renewalRound {
                if online { deferredForegroundLoad = renewalRound }
            } else {
                load(nil, automatic: true)
            }
        }
    }

    func network(available: Bool, changed: Bool) {
        online = available
        guard attached, changed else { return }
        if active { retryRejectedSession() }
        switch state.page {
        case .scan:
            if state.scan == .waiting || state.scan == .fetching { expireWait(.disconnected) }
        case .home:
            invalidateCommands(.network)
            state.networkUnavailable = !available
            if let renewalRound {
                deferredForegroundLoad = available && active ? renewalRound : nil
                if !available {
                    state.load = .failed
                    state.diagnostic = .disconnected
                }
                return
            }
            if available && active { load(nil, automatic: true, revalidate: true) }
            else {
                _ = stop(keepingCard: true)
                state.load = .failed
                state.diagnostic = .disconnected
            }
        default: break
        }
    }

    private var pendingRejection: MijiaVault.RejectionCandidate?
    private var pendingRequestRejections: [UUID: MijiaVault.RejectionCandidate] = [:]

    private var expiryDiagnostic: MijiaFailure {
        pendingRejection == nil && pendingRequestRejections.isEmpty ? .auth : .storage
    }

    private func retryRejectedSession() {
        guard pendingRejection != nil || !pendingRequestRejections.isEmpty else { return }
        if let rejected = pendingRejection {
            do {
                try vault.recordRejectedSession(rejected)
                pendingRejection = nil
                pendingRequestRejections = pendingRequestRejections.filter { $0.value != rejected }
            } catch { /* Retain for a later verified retry. */ }
        }
        for (id, candidate) in pendingRequestRejections {
            do {
                // Only the original request journal is eligible. A new or
                // reused slot is not changed, and the archive is never replaced.
                try vault.finishRequest(candidate, id, .rejected)
                pendingRequestRejections[id] = nil
            } catch { /* Storage may still be locked. */ }
        }
        if state.page == .expired, state.diagnostic != expiryDiagnostic { state.diagnostic = expiryDiagnostic }
    }

    func restore() {
        guard attached, active else { return }
        retryRejectedSession()
        guard needsRecovery else { return }
        do {
            if let session = try vault.load() { try useAuthenticatedSession(session) }
            else { credentials = nil; authorization = nil }
            needsRecovery = false
            state = State()
            if let credentials {
                state.page = .home
                restoreSnapshot(account: credentials["userId"], showReadOnly: true)
                prepareCachedCommands(account: credentials["userId"])
                refresh()
            }
        } catch MijiaFailure.auth {
            credentials = nil
            needsRecovery = false
            state = State(page: .expired, diagnostic: .auth)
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
                migratedChecks = false
                awaitingCurrentInventory = true
                commands.clearCachedReadings()
                savedSnapshot = nil
                cached.removeAll()
                try vault.saveAuthenticated(result)
                pendingRejection = nil
                try useAuthenticatedSession(result)
                needsRecovery = false
                renewalAttempted = false
                self.ticket = nil
                self.deadline = nil
                state = State(page: .home, cleanupPhoto: true)
                restoreSnapshot(account: result["userId"])
                prepareCachedCommands(account: result["userId"])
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
        pendingRejection = nil
        invalidateCommands()
        _ = stop()
        cancelSessionExpiry()
        credentials = nil
        scanOrigin = State()
        ticket = nil
        deadline = nil
        migratedChecks = false
        awaitingCurrentInventory = true
        commands.clearCachedReadings()
        savedSnapshot = nil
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

    func canOpenControls(_ row: MijiaDevice) -> Bool {
        migratedChecks && controlSession != nil && state.inventory?.canOpenControls(row) == true
    }

    func beginReview(_ id: String) {
        guard state.review == nil, let row = state.inventory?.devices.first(where: { $0.id == id }),
              canOpenControls(row), let (target, _) = commandContext(id) else { return }
        state.review = MijiaReview(identity: target.identity, spec: target.spec)
        commands.open(id)
    }

    func cancelReview() {
        if let key = state.review?.identity { commands.close(key) }
        state.review = nil
    }

    private func refreshCard(_ list: MijiaInventory, account: String) {
        guard let card = state.review else { return }
        guard let row = list.devices.first(where: { $0.id == card.identity.did }),
              list.identity(row, account: account) == card.identity, row.specType == card.spec,
              list.canOpenControls(row) else {
            cancelReview()
            return
        }
    }

    func refresh() {
        if attached && active { retryRejectedSession() }
        guard renewalRound == nil else { return }
        if state.inventory == nil && state.load == .loading { return }
        load(nil)
    }

    func select(_ home: MijiaHome) {
        guard state.homes.contains(home), state.selected != home else { return }
        load(home)
    }

    private func cancelSessionExpiry() {
        sessionExpiryTask?.cancel()
        sessionExpiryTask = nil
    }

    private func isSessionUnexpired(_ session: MijiaSession) -> Bool {
        Double(Int(session["expireTime"] ?? "") ?? 0) > sessionTiming.now()
    }

    private func watchSessionExpiry(_ session: MijiaSession, deadline: TimeInterval) {
        cancelSessionExpiry()
        sessionExpiryTask = Task { [weak self, sessionTiming] in
            while deadline > sessionTiming.now() {
                let seconds = min(60, max(0, deadline - sessionTiming.now()))
                do { try await sessionTiming.sleep(seconds) } catch { return }
            }
            guard let self, self.attached, self.active, self.credentials == session else { return }
            self.load(nil, automatic: true)
        }
    }

    private func load(_ target: MijiaHome?, automatic: Bool = false, revalidate: Bool = false) {
        guard attached, active, state.page == .home, let session = credentials,
              let account = session["userId"] else { return }
        if target != nil {
            do {
                guard try isCurrentSession(session) else { return }
            } catch {
                report(error)
                return
            }
            invalidateCommands()
            requestEpoch = UUID()
        } else if revalidate {
            invalidateCommands(.keepReceipts)
        }
        let id = stop(keepingCard: target == nil)
        if let target {
            awaitingCurrentInventory = true
            do {
                try vault.remember(target.id, for: account)
                display(target)
            } catch {
                report(error)
                state.load = .failed
                return
            }
        }
        let expiresAt = Double(Int(session["expireTime"] ?? "") ?? 0)
        let naturallyExpired = !isSessionUnexpired(session)
        guard !renewalRequired, !naturallyExpired else {
            let allowRenewal = online && (!commandBackoff || (automatic && naturallyExpired))
            if !allowRenewal || (automatic && naturallyExpired && renewalAttempted && replacedExpiredRenewal) {
                isolateRenewal()
                state.networkUnavailable = !online
                state.load = .failed
            } else {
                // A renewed session can age out before its first complete inventory.
                if naturallyExpired && renewalAttempted {
                    replacedExpiredRenewal = true
                    renewalAttempted = false
                }
                commandFailure(.auth)
            }
            return
        }
        watchSessionExpiry(session, deadline: expiresAt)
        guard online, !commandBackoff else {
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
        if loading.canBrowseRows && !awaitingCurrentInventory &&
            (revalidate || (automatic && commands.devices.isEmpty)) {
            commands.synchronize()
        }
        guard round == id else { return }
        if loading.deferIndicator {
            indicatorTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                guard let self, self.round == id, self.state.load == .loading else { return }
                self.state.deferIndicator = false
            }
        }
        task = Task {
            var inventoryRequest: (MijiaVault.RejectionCandidate, UUID)?
            defer {
                if let (candidate, request) = inventoryRequest {
                    try? vault.finishRequest(candidate, request, .verified)
                }
            }
            do {
                try current(id)
                prepareCachedCommands(account: account)
                let reader = MijiaInventoryReader(api: api, session: session, foreignOwnership: { [weak control = self] in
                    guard let control, control.round == id, control.credentials == session, !Task.isCancelled else { return }
                    // Block encoding in the same actor turn that confirms the mismatch.
                    control.awaitingCurrentInventory = true
                    #if !os(iOS)
                    control.syntheticOwnershipRejected?()
                    #endif
                }, readAuthorized: { route, payload in
                    try self.current(id)
                    return try await self.readAuthorized(route, payload, session: session)
                })
                let candidate = try requestAuthorization(session)
                let priorUncertainty = try vault.unresolvedRequests(candidate)
                let request = try vault.beginRequest(candidate)
                inventoryRequest = (candidate, request)
                let homes = try await reader.homes()
                try current(id)
                guard try isCurrentSession(session) else { return }
                let remembered = try vault.house(for: account)
                let selected: MijiaHome?
                if let target {
                    selected = homes.first { $0.id == target.id && $0.owner == target.owner }
                        ?? homes.first { $0.id != target.id }
                } else {
                    selected = homes.first { $0.id == remembered } ?? homes.first
                }
                if homes.isEmpty {
                    // The request remains pending until the empty archive is read back.
                    // A failed write must not leave a clean restart with the old snapshot.
                    inventoryRequest = nil
                    try vault.remember(nil, for: account)
                    let archive = MijiaSnapshot(account: account, selected: nil, homes: [], inventories: [:],
                        readings: savedSnapshot?.readings ?? [:], sensors: savedSnapshot?.sensors ?? [:])
                    try vault.saveVerifiedEmptyInventory(archive)
                    savedSnapshot = archive
                    try vault.finishRequest(candidate, request, .verified, verifiedByInventory: priorUncertainty)
                } else {
                    try vault.remember(selected?.id, for: account)
                }
                cached = cached.filter { pair in
                    homes.contains { $0.id == pair.key && $0.owner == pair.value.home.owner }
                }
                var next = state
                next.homes = homes
                next.homesResolved = true
                if selected?.id != state.selected?.id || selected?.owner != state.selected?.owner {
                    requestEpoch = UUID()
                    awaitingCurrentInventory = true
                    invalidateCommands()
                    next.selected = selected
                    next.refreshingInPlace = false
                    next.review = nil
                    next.inventory = nil
                }
                state = next
                guard let chosen = selected else {
                    guard homes.isEmpty else { throw MijiaFailure.identity }
                    awaitingCurrentInventory = false
                    backoff = 1
                    renewalAttempted = false
                    replacedExpiredRenewal = false
                    var ready = state
                    ready.load = .loaded
                    ready.renewingContent = false
                    state = ready
                    return
                }
                let inventory = try await reader.devices(in: chosen).withoutSplitRows
                try current(id)
                guard try isCurrentSession(session) else { return }
                // Admission must see a changed route or newly restricted parent
                // before the optional lamp read can suspend this refresh.
                cached[chosen.id] = inventory
                var updated = inventory
                var verifiedOptionalReads = true
                do { updated = try await reader.readLampStates(inventory) }
                catch MijiaFailure.disconnected {
                    try current(id)
                    if renewalAttempted { throw MijiaFailure.disconnected }
                    verifiedOptionalReads = false
                    report(MijiaFailure.disconnected)
                }
                try current(id)
                guard try isCurrentSession(session) else { return }
                try vault.finishRequest(candidate, request, .verified,
                                        verifiedByInventory: verifiedOptionalReads ? priorUncertainty : [])
                cached[chosen.id] = updated
                requestEpoch = UUID()
                awaitingCurrentInventory = false
                refreshCard(updated, account: account)
                var ready = state
                ready.selected = chosen
                ready.inventory = updated
                ready.load = .loaded
                ready.renewingContent = false
                state = ready
                backoff = 1
                renewalAttempted = false
                replacedExpiredRenewal = false
                commands.synchronize(inventoryConfirmed: true)
                persistSnapshot()
            } catch MijiaFailure.auth {
                if let (candidate, request) = inventoryRequest {
                    try? vault.finishRequest(candidate, request, .rejected)
                }
                guard round == id, attached else { return }
                do { try await renew(session, id: id) }
                catch { fail(error, id: id) }
            } catch {
                if let (candidate, request) = inventoryRequest {
                    // The list transaction has stopped. Each actual request
                    // retains its own refusal or missing reply.
                    let status = error is CancellationError ? .verified : verification(error)
                    try? vault.finishRequest(candidate, request, status)
                }
                fail(error, id: id)
            }
        }
    }

    private func display(_ target: MijiaHome) {
        var next = state
        next.refreshingInPlace = false
        next.deferIndicator = false
        next.keepRetry = false
        next.selected = target
        next.inventory = nil
        next.load = .loading
        state = next
        commands.synchronize()
    }

    private func prepareCachedCommands(account: String?) {
        guard !migratedChecks, let account else { return }
        do {
            try vault.migrateChecks(account: account)
            migratedChecks = true
            if state.inventory != nil { commands.synchronize() }
        } catch { report(error) }
    }

    func persistSnapshot() {
        guard !awaitingCurrentInventory, state.inventory != nil,
              let session = credentials, let account = session["userId"], state.page == .home,
              (try? isCurrentSession(session)) == true else { return }
        // Stored observations are archival across launches, never live inputs.
        let readings = (savedSnapshot?.readings ?? [:]).merging(commands.storedReadings()) { _, current in current }
        let sensors = (savedSnapshot?.sensors ?? [:]).merging(commands.storedSensors) { _, current in current }
        let snapshot = MijiaSnapshot(account: account, selected: state.selected?.id,
                                     homes: state.homes, inventories: cached, readings: readings, sensors: sensors)
        guard snapshot != savedSnapshot else { return }
        do {
            try vault.saveSnapshot(snapshot)
            savedSnapshot = snapshot
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["SMARTHOME_I1_CASE_NAME"] == "testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld",
               snapshot.readings.keys.contains(where: { $0.field == 1315 }) {
                MijiaFixtureInventoryGate.reportSnapshotSaved()
            }
            #endif
        } catch { /* Keep the previous snapshot if storage is temporarily unavailable. */ }
    }

    var readOnlySnapshot: MijiaSnapshot? {
        guard awaitingCurrentInventory, state.inventory != nil, let account = credentials?["userId"],
              savedSnapshot?.account == account else { return nil }
        return savedSnapshot
    }

    private func restoreSnapshot(account: String?, showReadOnly: Bool = false) {
        guard let account, let snapshot = vault.snapshot(account: account) else { return }
        awaitingCurrentInventory = true
        savedSnapshot = snapshot
        cached = snapshot.inventories.mapValues(\.withoutSplitRows)
        state.networkUnavailable = !online
        if showReadOnly, let session = credentials, isSessionUnexpired(session),
           let homeID = snapshot.selected,
           let inventory = cached[homeID],
           let home = snapshot.homes.first(where: { $0.id == homeID && $0.owner == inventory.home.owner }) {
            do {
                let remembered = try vault.house(for: account)
                guard remembered == nil || remembered == homeID else { return }
            } catch { return }
            state.homes = snapshot.homes
            state.selected = home
            state.inventory = inventory
        }
    }

    private func isolateRenewal() {
        cancelSessionExpiry()
        awaitingCurrentInventory = true
        var isolated = state
        isolated.renewingContent = true
        isolated.housePanelEpoch = UUID()
        isolated.inventory = nil
        isolated.review = nil
        state = isolated
        invalidateCommands(.renewal)
    }

    private func waitForRecoveryBackoff(_ session: MijiaSession, id: UUID) async throws {
        while true {
            try current(id)
            guard active, online, state.page == .home, credentials == session,
                  try isCurrentSession(session) else { throw MijiaFailure.disconnected }
            let remaining = sessionTiming.retryNow().duration(to:retryAt)
            if remaining <= .zero { return }
            try await sessionTiming.retrySleep(remaining)
        }
    }

    private func renew(_ session: MijiaSession, id: UUID, isolated: Bool = false) async throws {
        if !isolated { isolateRenewal() }
        renewalRound = id
        defer { if renewalRound == id { renewalRound = nil } }
        guard !renewalAttempted, let rejection = authorization, try isCurrentSession(session) else {
            throw MijiaFailure.auth
        }
        let deferredInitialRenewal = commandBackoff
        if deferredInitialRenewal {
            renewalRequired = true
            try await waitForRecoveryBackoff(session,id:id)
        }
        state.refreshingInPlace = false
        let updated: MijiaSession
        let request: UUID
        var retriedRecovery = false
        do {
            do { (updated, request) = try await exchangeRenewal(session, candidate: rejection, round: id) }
            catch MijiaFailure.disconnected {
                try current(id)
                renewalRequired = true
                guard deferredForegroundLoad == id, active, online, credentials == session,
                      try isCurrentSession(session) else {
                    throw MijiaFailure.disconnected
                }
                // A skipped foreground load can retry the exchange once. A further
                // network failure leaves the old credential stored but unusable.
                deferredForegroundLoad = nil
                try await waitForRecoveryBackoff(session,id:id)
                retriedRecovery = true
                (updated, request) = try await exchangeRenewal(session, candidate: rejection, round: id)
            }
        } catch let failure as MijiaFailure where failure == .rejected || failure == .forbidden {
            try current(id)
            pendingRejection = rejection
            retryRejectedSession()
            throw MijiaFailure.auth
        }
        try current(id)
        guard try isCurrentSession(session),
              let account = session["userId"], updated["userId"] == account,
              isSessionUnexpired(updated) else {
            throw MijiaFailure.auth
        }
        try vault.saveRenewed(updated, replacing: rejection, request: request)
        try useAuthenticatedSession(updated)
        renewalAttempted = true
        if commandBackoff && active && online && (deferredInitialRenewal || retriedRecovery || deferredForegroundLoad == id) {
            try await waitForRecoveryBackoff(updated,id:id)
        }
        load(nil, automatic: true)
    }

    private func expireAuthorization() {
        _ = stop(keepingCard: true)
        cancelSessionExpiry()
        credentials = nil
        migratedChecks = false
        awaitingCurrentInventory = true
        savedSnapshot = nil
        cached.removeAll()
        state = State(page: .expired, diagnostic: expiryDiagnostic)
        invalidateCommands()
        commands.clearCachedReadings()
    }

    private func fail(_ error: Error, id: UUID, keepReceipts: Bool = false) {
        guard round == id, attached else { return }
        let failure = error as? MijiaFailure
        if failure == .auth {
            expireAuthorization()
            return
        }
        if (failure == .disconnected || failure == .limited), readContext() != nil {
            if failure == .limited { commandFailure(.limited) }
            report(error)
            state.load = .failed
            return
        }
        let preserve = keepReceipts || failure == .disconnected || failure == .limited ||
                       failure == .invalid || failure == .unsafe || failure == .forbidden
        invalidateCommands(preserve ? .keepReceipts : .discard)
        switch failure {
        case .revoked:
            logout(expired: true)
            return
        case .disconnected, .limited:
            if error as? MijiaFailure == .limited { commandFailure(.limited) }
            // Only keep controls for a completed inventory from this live scope.
            guard let session = credentials,
                  isSessionUnexpired(session),
                  (try? isCurrentSession(session)) == true, state.canBrowseRows else {
                awaitingCurrentInventory = true
                state.review = nil
                state.inventory = nil
                break
            }
        case .invalid:
            // Malformed responses provide no current route or permission evidence.
            awaitingCurrentInventory = true
            state.review = nil
        default:
            awaitingCurrentInventory = true
            state.review = nil
            state.inventory = nil
        }
        report(error)
        state.load = .failed
        if state.canBrowseRows { commands.synchronize() }
    }
}
