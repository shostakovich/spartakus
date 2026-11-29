import Foundation
import Testing
@testable import SpartakusCore

/// What kind of failure the interface is told about. Classified from the error's type, domain and code only.
@Suite struct ProblemTests {
    private func kind(domain: String, code: Int) -> Problem.Kind {
        Problem(NSError(domain: domain, code: code)).kind
    }

    @Test(arguments: [URLError.Code.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dataNotAllowed])
    func aMissingConnectionIsOffline(code: URLError.Code) {
        #expect(Problem(URLError(code)).kind == .offline)
    }

    @Test func otherURLErrorsStayUnknown() {
        #expect(Problem(URLError(.badServerResponse)).kind == .unknown)
    }

    @Test func cloudKitWithoutNetworkIsOffline() {
        #expect(kind(domain: "CKErrorDomain", code: 3) == .offline)
        #expect(kind(domain: "CKErrorDomain", code: 4) == .offline)
    }

    @Test func cloudKitWithoutAnAccountAsksForTheSignIn() {
        #expect(kind(domain: "CKErrorDomain", code: 9) == .iCloudAccount)
    }

    @Test func anyOtherCloudKitErrorIsICloud() {
        #expect(kind(domain: "CKErrorDomain", code: 1) == .iCloud)
        #expect(kind(domain: "CKErrorDomain", code: 7) == .iCloud)
    }

    @Test func deniedOrUndecidedHealthAccessAsksForIt() {
        #expect(kind(domain: "com.apple.healthkit", code: 4) == .healthAccess)
        #expect(kind(domain: "com.apple.healthkit", code: 5) == .healthAccess)
        #expect(kind(domain: "com.apple.healthkit", code: 6) == .health)
    }

    @Test func ouraErrorsSayWhatToDo() {
        #expect(Problem(OuraAuthError.missingClientID).kind == .ouraSetup)
        #expect(Problem(OuraAuthError.notConnected).kind == .ouraReconnect)
        #expect(Problem(OuraAuthError.reconnectRequired).kind == .ouraReconnect)
        #expect(Problem(OuraAuthError.authorizationDenied("access_denied")).kind == .ouraDenied)
        #expect(Problem(OuraAuthError.stateMismatch).kind == .oura)
        #expect(Problem(OuraAuthError.tokenRequestFailed(status: 500, body: "")).kind == .oura)
    }

    @Test func aPackageFromANewerAppAsksForAnUpdate() {
        #expect(Problem(DayPackageCodec.Error.unsupportedVersion(9)).kind == .newerVersion)
    }

    @Test func anythingElseIsUnknownAndKeepsTheRawText() {
        struct Odd: Error {}
        let problem = Problem(Odd())
        #expect(problem.kind == .unknown)
        #expect(problem.detail.contains("Odd"))
    }

    @Test func aFailedImporterIsReportedAsAProblem() async {
        let broken = MockImporter(id: "healthkit", result: .failure(URLError(.notConnectedToInternet)))
        let report = await SyncCoordinator(importers: [broken], store: MockStore()).sync()
        #expect(report.failures["healthkit"]?.kind == .offline)
    }
}
