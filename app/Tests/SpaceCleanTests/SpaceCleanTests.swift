import Foundation
import XCTest
@testable import SpaceClean

/// A throwaway home folder with a Library, removed after each test.
private final class FakeHome {
    let path: String

    init() throws {
        path = FileManager.default.temporaryDirectory
            .appendingPathComponent("spaceclean-tests-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: path + "/Library", withIntermediateDirectories: true)
    }

    @discardableResult
    func make(_ relative: String, file: Bool = false, age: TimeInterval = 0) throws -> String {
        let full = path + "/" + relative
        let fm = FileManager.default
        if file {
            try fm.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            fm.createFile(atPath: full, contents: Data("x".utf8))
        } else {
            try fm.createDirectory(atPath: full, withIntermediateDirectories: true)
        }
        if age > 0 {
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: full)
        }
        return full
    }

    deinit { try? FileManager.default.removeItem(atPath: path) }
}

final class ResidueScannerTests: XCTestCase {
    func testFindsOwnIDPathsByHostAndNamedFoldersOnly() throws {
        let home = try FakeHome()
        let id = "com.example.Writer"
        let support = try home.make("Library/Application Support/\(id)")
        let prefs = try home.make("Library/Preferences/\(id).plist", file: true)
        let byHost = try home.make("Library/Preferences/ByHost/\(id).0A1B2C3D-0000-1111-2222-333344445555.plist", file: true)
        try home.make("Library/Preferences/ByHost/\(id).helper.0A1B2C3D-0000-1111-2222-333344445555.plist", file: true)
        let named = try home.make("Library/Caches/Writer Pro")
        try home.make("Library/Application Support/com.example.WriterHelper")

        let found = ResidueScanner.scan(bundleID: id, name: "Writer Pro", home: home.path,
                                        systemRoot: home.path + "/none", teams: [], loginItems: [])
        let paths = Set(found.map(\.path))
        XCTAssertEqual(paths, [support, prefs, byHost, named])
        XCTAssertTrue(found.first { $0.path == support }!.preselected)
        XCTAssertFalse(found.first { $0.path == named }!.preselected, "a folder matched by name is never preselected")
    }

    func testGroupContainerPreselectedOnlyWhenNoAppOfThatTeamRemains() throws {
        let home = try FakeHome()
        let id = "com.example.Writer"
        let group = try home.make("Library/Group Containers/ABCDE12345.\(id)")

        let alone = ResidueScanner.scan(bundleID: id, name: "Writer", home: home.path,
                                        systemRoot: home.path + "/none", teams: [], loginItems: [])
        XCTAssertEqual(alone.first { $0.path == group }?.preselected, true)

        let shared = ResidueScanner.scan(bundleID: id, name: "Writer", home: home.path,
                                         systemRoot: home.path + "/none", teams: ["ABCDE12345"], loginItems: [])
        XCTAssertEqual(shared.first { $0.path == group }?.preselected, false)
    }

    func testGhostLoginItemPointingIntoTheRemovedApp() throws {
        let home = try FakeHome()
        let items = [
            LoginItem(name: "Writer", path: "/Applications/Writer.app"),
            LoginItem(name: "Other", path: "/Applications/Other.app"),
        ]
        let found = ResidueScanner.scan(bundleID: "com.example.Writer", name: "Writer",
                                        appPath: "/Applications/Writer.app", home: home.path,
                                        systemRoot: home.path + "/none", teams: [], loginItems: items)
        XCTAssertEqual(found.filter { $0.kind == .loginItem }.map(\.appName), ["Writer"])
    }

    func testRejectsIdsThatAreNotReverseDNS() {
        XCTAssertTrue(ResidueScanner.scan(bundleID: "../evil", name: "x", loginItems: []).isEmpty)
        XCTAssertFalse(ResidueScanner.isReverseDNS("com..x"))
        XCTAssertTrue(ResidueScanner.isReverseDNS("com.example.app-2"))
    }

    func testRemovablePathsStayInsideTheLibrary() {
        let home = "/Users/test"
        XCTAssertTrue(ResidueScanner.isRemovablePath("/Users/test/Library/Caches/com.x.y", home: home))
        XCTAssertFalse(ResidueScanner.isRemovablePath("/Users/test/Library/Caches", home: home))
        XCTAssertFalse(ResidueScanner.isRemovablePath("/Users/test/Documents/a", home: home))
        XCTAssertFalse(ResidueScanner.isRemovablePath("/Users/test/Library/Caches/../../Documents", home: home))
        XCTAssertFalse(ResidueScanner.isRemovablePath("/Users/tester/Library/Caches/x", home: home))
    }

    func testTeamIDsAndSpecificNames() {
        XCTAssertTrue(ResidueScanner.isTeamID("ABCDE12345"))
        XCTAssertFalse(ResidueScanner.isTeamID("abcde12345"))
        XCTAssertEqual(ResidueScanner.teamPrefix("ABCDE12345.com.x.y", id: "com.x.y"), "ABCDE12345")
        XCTAssertNil(ResidueScanner.teamPrefix("group.com.x.y", id: "com.x.y"))
        XCTAssertFalse(ResidueScanner.isSpecificName("Data"))
        XCTAssertFalse(ResidueScanner.isSpecificName("Zed"))
        XCTAssertTrue(ResidueScanner.isSpecificName("Obsidian"))
    }
}

final class OrphanScannerTests: XCTestCase {
    private func context(installed: Set<String> = [], teams: Set<String> = []) -> OrphanScanner.Context {
        OrphanScanner.Context(installedIDs: installed, runningIDs: [], teams: teams)
    }

    func testOldLeftoverOfAMissingAppIsListedAndSelected() throws {
        let home = try FakeHome()
        let old = try home.make("Library/Application Support/com.gone.Editor", age: 90 * 86_400)
        let recent = try home.make("Library/Caches/com.gone.Viewer")

        let found = OrphanScanner.scan(home: home.path, context: context(), loginItems: [],
                                       launchServicesKnows: { _ in false })
        XCTAssertEqual(found.first { $0.path == old }?.preselected, true)
        XCTAssertEqual(found.first { $0.path == recent }?.preselected, false, "recently used data stays unselected")
    }

    func testInstalledFamilyAppleAndShortNamesAreNeverOffered() throws {
        let home = try FakeHome()
        try home.make("Library/Application Support/com.vendor.App", age: 90 * 86_400)
        try home.make("Library/Caches/com.vendor.App.helper", age: 90 * 86_400)
        try home.make("Library/Caches/com.apple.Safari", age: 90 * 86_400)
        try home.make("Library/Application Support/node.js", age: 90 * 86_400)
        try home.make("Library/Preferences/com.known.Tool.plist", file: true, age: 90 * 86_400)

        let found = OrphanScanner.scan(home: home.path, context: context(installed: ["com.vendor.App"]),
                                       loginItems: [], launchServicesKnows: { $0 == "com.known.Tool" })
        XCTAssertTrue(found.isEmpty, "found: \(found.map(\.path))")
    }

    func testTeamAndGroupPrefixesAreJudgedByTheIdBehindThem() throws {
        let home = try FakeHome()
        let old: TimeInterval = 90 * 86_400
        try home.make("Library/Application Scripts/243LU875E5.groups.com.apple.podcasts", age: old)
        try home.make("Library/Application Scripts/2DC432GLL2.com.openai.sky.Service", age: old)
        try home.make("Library/Application Scripts/group.com.vendor.App.shared", age: old)
        let gone = try home.make("Library/Application Scripts/ZZZZZ99999.com.gone.Tool", age: old)

        let found = OrphanScanner.scan(home: home.path,
                                       context: context(installed: ["com.vendor.App"], teams: ["2DC432GLL2"]),
                                       loginItems: [], launchServicesKnows: { _ in false })
        XCTAssertEqual(found.map(\.path), [gone])
    }

    func testSameVendorIsListedButNotSelected() throws {
        let home = try FakeHome()
        let keystone = try home.make("Library/Caches/com.google.Keystone", age: 90 * 86_400)
        let found = OrphanScanner.scan(home: home.path, context: context(installed: ["com.google.Chrome"]),
                                       loginItems: [], launchServicesKnows: { _ in false })
        XCTAssertEqual(found.first { $0.path == keystone }?.preselected, false)
    }

    func testFamilyMatchCoversParentsAndChildren() {
        let installed: Set<String> = ["com.x.app"]
        XCTAssertTrue(OrphanScanner.belongs("com.x.app.helper", to: installed))
        XCTAssertTrue(OrphanScanner.belongs("com.x", to: ["com.x.app"]))
        XCTAssertFalse(OrphanScanner.belongs("com.x.other", to: installed))
    }
}

final class UninstallPlanTests: XCTestCase {
    func testPersonalDataRowsCarryTheirPaths() {
        let lines = [
            "Arquivos a remover:",
            "✓ Writer.app · 120MB",
            "Dados pessoais a remover, pressione D para escolher",
            "✓ ~/Library/Application Support/com.example.Writer · 3MB",
            "Dados pessoais mantidos",
            "⊙ ~/Documents/Writer · 1MB",
        ]
        let rows = UninstallRunModel.parsePlan(lines, home: "/Users/test")
        XCTAssertEqual(rows[1].kind, .automatic)
        XCTAssertEqual(rows[2].text, "Dados pessoais a remover")
        XCTAssertEqual(rows[3].kind, .personal(path: "/Users/test/Library/Application Support/com.example.Writer"))
        XCTAssertEqual(rows[5].kind, .personal(path: "/Users/test/Documents/Writer"))
    }
}

final class VersionAndFinderTests: XCTestCase {
    func testVersionsCompareNumerically() {
        XCTAssertEqual(AppVersionCheck.compare("1.0.0", "1.0"), .orderedSame)
        XCTAssertEqual(AppVersionCheck.compare("1.10.0", "1.9.9"), .orderedDescending)
        XCTAssertEqual(AppVersionCheck.compare("0.9", "1.0.0"), .orderedAscending)
    }

    func testDuplicatesNeedTheSameBytesAndKeepTheOldestFirst() throws {
        let home = try FakeHome()
        let payload = Data(repeating: 7, count: 2_000_000)
        var other = payload
        other[1_000_000] = 8 // same size and edges, different middle
        let a = home.path + "/a.bin", b = home.path + "/b.bin", c = home.path + "/c.bin"
        try payload.write(to: URL(fileURLWithPath: a))
        try payload.write(to: URL(fileURLWithPath: b))
        try other.write(to: URL(fileURLWithPath: c))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-86_400)], ofItemAtPath: b)

        var options = FileFinder.Options()
        options.minimumLargeSize = 1_000_000
        options.notUsedFor = 0
        let result = FileFinder.scan(root: home.path, options: options)
        XCTAssertEqual(result.duplicates.count, 1)
        guard let group = result.duplicates.first else { return }
        // The walk reports /private/var for the /var temp folder: compare names.
        XCTAssertEqual(Set(group.files.map { ($0.path as NSString).lastPathComponent }),
                       Set([a, b].map { ($0 as NSString).lastPathComponent }))
        XCTAssertEqual(group.reclaimable, 2_000_000)
        XCTAssertEqual(result.large.count, 3)
    }

    func testFinderDoesNotCountHardLinksAsDuplicates() throws {
        let home = try FakeHome()
        let a = home.path + "/a.bin", link = home.path + "/link.bin"
        try Data(repeating: 7, count: 1_500_000).write(to: URL(fileURLWithPath: a))
        try FileManager.default.linkItem(atPath: a, toPath: link)
        let result = FileFinder.scan(root: home.path)
        // One file under two names: trashing one name frees nothing.
        XCTAssertTrue(result.duplicates.isEmpty)
    }

    func testFinderSkipsTheLibrary() throws {
        let home = try FakeHome()
        let payload = Data(repeating: 1, count: 1_500_000)
        try payload.write(to: URL(fileURLWithPath: home.path + "/Library/x.bin"))
        try payload.write(to: URL(fileURLWithPath: home.path + "/y.bin"))
        let result = FileFinder.scan(root: home.path)
        XCTAssertTrue(result.duplicates.isEmpty)
    }
}

final class LaunchContextTests: XCTestCase {
    func testLoginAppleEventAlwaysStartsHidden() {
        XCTAssertTrue(LaunchContext.isLoginLaunch(appleEventSaysLogin: true, loginItemEnabled: false, secondsSinceConsoleLogin: nil))
    }

    func testLaunchSoonAfterLoginWithLoginItemOnStartsHidden() {
        XCTAssertTrue(LaunchContext.isLoginLaunch(appleEventSaysLogin: false, loginItemEnabled: true, secondsSinceConsoleLogin: 10))
        XCTAssertTrue(LaunchContext.isLoginLaunch(appleEventSaysLogin: false, loginItemEnabled: true, secondsSinceConsoleLogin: LaunchContext.loginGrace))
    }

    func testManualOpenShowsTheWindow() {
        // Login item off: even right after login, a launch is the user's.
        XCTAssertFalse(LaunchContext.isLoginLaunch(appleEventSaysLogin: false, loginItemEnabled: false, secondsSinceConsoleLogin: 10))
        // Login item on, but long after login.
        XCTAssertFalse(LaunchContext.isLoginLaunch(appleEventSaysLogin: false, loginItemEnabled: true, secondsSinceConsoleLogin: 3600))
        // No console login record.
        XCTAssertFalse(LaunchContext.isLoginLaunch(appleEventSaysLogin: false, loginItemEnabled: true, secondsSinceConsoleLogin: nil))
    }

    func testConsoleLoginDateIsInThePast() {
        if let date = LaunchContext.consoleLoginDate() {
            XCTAssertLessThan(date, Date().addingTimeInterval(1))
        }
    }
}
