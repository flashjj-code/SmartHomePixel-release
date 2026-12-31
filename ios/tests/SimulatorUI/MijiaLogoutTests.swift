import XCTest

final class MijiaLogoutTests: XCTestCase {
    @MainActor func testLogoutPersistenceFaults() async throws {
        try await Check.logoutFaults()
    }
}
