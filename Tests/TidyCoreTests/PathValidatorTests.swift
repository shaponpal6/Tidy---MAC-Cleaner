import Foundation
import XCTest
@testable import TidyCore

final class PathValidatorTests: XCTestCase {
    var box: Sandbox!
    var cacheRoot: URL!
    var validator: PathValidator!

    override func setUpWithError() throws {
        box = try Sandbox()
        cacheRoot = try box.dir("Library/Caches/com.example.app")
        validator = PathValidator(env: box.env, allowlist: [AllowedRoot(box.home.appendingPathComponent("Library/Caches"))])
    }

    override func tearDown() { box.cleanup() }

    func testAllowsAFileInsideTheAllowlist() throws {
        let file = try box.file("Library/Caches/com.example.app/data.bin")
        XCTAssertNoThrow(try validator.validate(file, context: .safeClean))
    }

    func testRejectsEmptyPath() {
        XCTAssertViolation(.emptyPath) { try validator.validate(path: "", context: .safeClean) }
        XCTAssertViolation(.emptyPath) { try validator.validate(path: "   ", context: .safeClean) }
    }

    func testRejectsRelativePath() {
        XCTAssertViolation(.notAbsolute) { try validator.validate(path: "Library/Caches/x", context: .safeClean) }
    }

    func testRejectsRoot() {
        XCTAssertViolation(.rootPath) { try validator.validate(path: "/", context: .safeClean) }
    }

    func testRejectsParentTraversal() throws {
        try box.file("Library/Caches/com.example.app/data.bin")
        let sneaky = box.home.path + "/Library/Caches/com.example.app/../../../Documents"
        XCTAssertViolation(.parentTraversal) { try validator.validate(path: sneaky, context: .safeClean) }
        let dot = box.home.path + "/Library/Caches/./com.example.app"
        XCTAssertViolation(.parentTraversal) { try validator.validate(path: dot, context: .safeClean) }
    }

    func testRejectsSymlinkThatLeadsOutside() throws {
        let documents = try box.dir("Documents/Important")
        try box.file("Documents/Important/thesis.pdf")
        let link = box.home.appendingPathComponent("Library/Caches/com.example.app/escape")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: documents)
        // Deleting something *through* the link must be refused.
        let through = link.appendingPathComponent("thesis.pdf")
        XCTAssertThrowsError(try validator.validate(through, context: .safeClean)) { error in
            let v = error as? PathViolation
            XCTAssertTrue(v == .symlinkEscape || v == .outsideAllowlist || v == .personalFolder, "got \(String(describing: v))")
        }
        // The link itself may go (only the link is removed, never its target).
        XCTAssertNoThrow(try validator.validate(link, context: .safeClean))
    }

    func testRejectsOutsideAllowlist() throws {
        let file = try box.file("Library/Application Support/Other/data.bin")
        XCTAssertViolation(.outsideAllowlist) { try validator.validate(file, context: .safeClean) }
    }

    func testRejectsTheAllowlistRootItself() throws {
        let caches = box.home.appendingPathComponent("Library/Caches")
        XCTAssertThrowsError(try validator.validate(caches, context: .safeClean))
    }

    func testRejectsHomeAndTopLevelFolders() throws {
        try box.dir("Documents")
        XCTAssertViolation(.rootPath) { try validator.validate(box.home, context: .userPicked) }
        XCTAssertViolation(.rootPath) { try validator.validate(box.home.appendingPathComponent("Documents"), context: .userPicked) }
    }

    func testCaseVariantsMatchTheAllowlist() throws {
        try box.file("Library/Caches/com.example.app/data.bin")
        let upper = box.home.path + "/LIBRARY/CACHES/com.example.app/data.bin"
        // On a case-insensitive disk this is the same file and stays allowed;
        // on a case-sensitive disk it does not exist. Either way it must never
        // be reported as outside the allowlist.
        do {
            try validator.validate(path: upper, context: .safeClean)
        } catch let error as PathViolation {
            XCTAssertEqual(error, .missing)
        }
    }

    func testCaseVariantOfLockedNameIsLocked() throws {
        let file = try box.file("Library/Caches/com.example.app/.GIT/config")
        XCTAssertLocked { try validator.validate(file, context: .safeClean) }
    }

    func testLockedGitSSHEnvKeysAndSource() throws {
        let git = try box.file("Library/Caches/com.example.app/repo/.git/HEAD")
        let ssh = try box.file("Library/Caches/com.example.app/.ssh/id_ed25519")
        let env = try box.file("Library/Caches/com.example.app/.env.local")
        let key = try box.file("Library/Caches/com.example.app/server.pem")
        let source = try box.file("Library/Caches/com.example.app/main.swift")
        let repoDir = box.home.appendingPathComponent("Library/Caches/com.example.app/repo")
        for url in [git, ssh, env, key, source, repoDir] {
            XCTAssertLocked { try validator.validate(url, context: .safeClean) }
        }
    }

    func testLockedSystemFolders() {
        for path in ["/System/Library", "/usr/bin", "/Library/Caches", "/private/etc"] {
            XCTAssertThrowsError(try validator.validate(path: path, context: .userPicked), path)
        }
    }

    func testPersonalFolderNeedsExplicitPermission() throws {
        let movies = box.home.appendingPathComponent("Movies/CapCut/User Data/Cache")
        try box.file("Movies/CapCut/User Data/Cache/thumb.bin")
        try box.file("Movies/CapCut/User Data/Projects/com.lveditor.draft/draft.json")
        let strict = PathValidator(env: box.env, allowlist: [AllowedRoot(movies)])
        XCTAssertViolation(.personalFolder) {
            try strict.validate(movies.appendingPathComponent("thumb.bin"), context: .safeClean)
        }
        let capcut = PathValidator(env: box.env, allowlist: [
            AllowedRoot(box.home.appendingPathComponent("Movies/CapCut/User Data"),
                        allowsPersonalFolder: true, forbiddenComponents: ["Projects"])
        ])
        XCTAssertNoThrow(try capcut.validate(movies.appendingPathComponent("thumb.bin"), context: .safeClean))
        let project = box.home.appendingPathComponent("Movies/CapCut/User Data/Projects/com.lveditor.draft")
        XCTAssertLocked { try capcut.validate(project, context: .safeClean) }
    }

    func testHistoryLogIsNeverDeleted() throws {
        let history = box.env.historyFile
        try FileManager.default.createDirectory(at: history.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: history)
        let logs = PathValidator(env: box.env, allowlist: [AllowedRoot(box.home.appendingPathComponent("Library/Logs"))])
        XCTAssertViolation(.historyLog) { try logs.validate(history, context: .safeClean) }
        XCTAssertViolation(.historyLog) { try logs.validate(history.deletingLastPathComponent(), context: .safeClean) }
    }

    func testExclusionsWinAndProtectTheirParents() throws {
        let keep = try box.file("Library/Caches/com.example.app/keep/me.bin")
        let excluded = PathValidator(env: box.env,
                                     allowlist: [AllowedRoot(box.home.appendingPathComponent("Library/Caches"))],
                                     exclusions: [keep.deletingLastPathComponent()])
        XCTAssertViolation(.excludedByUser) { try excluded.validate(keep, context: .safeClean) }
        XCTAssertViolation(.excludedByUser) { try excluded.validate(cacheRoot, context: .safeClean) }
    }

    func testIdentityChangeIsCaught() throws {
        let file = try box.file("Library/Caches/com.example.app/data.bin")
        let identity = FileIdentity.of(file)
        try FileManager.default.removeItem(at: file)
        try box.file("Library/Caches/com.example.app/data.bin")
        XCTAssertViolation(.identityChanged) {
            try validator.validate(file, context: .safeClean, expectedIdentity: identity)
        }
    }

    func testMissingFile() {
        let ghost = box.home.appendingPathComponent("Library/Caches/com.example.app/ghost")
        XCTAssertViolation(.missing) { try validator.validate(ghost, context: .safeClean) }
    }

    func testUserPickedNeverReachesInsidePackages() throws {
        let inside = try box.file("Documents/Report.pages/Data/image.png")
        XCTAssertThrowsError(try validator.validate(inside, context: .userPicked))
        let library = try box.file("Pictures/Photos Library.photoslibrary/originals/IMG_1.heic")
        XCTAssertLocked { try validator.validate(library, context: .userPicked) }
        let whole = box.home.appendingPathComponent("Documents/Report.pages")
        XCTAssertNoThrow(try validator.validate(whole, context: .userPicked))
    }

    func testUserPickedStaysOutOfLibrary() throws {
        let file = try box.file("Library/Application Support/Big/model.bin")
        XCTAssertViolation(.outsideAllowlist) { try validator.validate(file, context: .userPicked) }
    }

    func testAppRemovalOnlyTouchesTheAppsOwnFiles() throws {
        let app = box.env.applicationFolders[0].appendingPathComponent("Example.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let support = try box.dir("Library/Application Support/com.example.app")
        let other = try box.dir("Library/Application Support/com.other.app")
        let ctx = DeletionContext.appRemoval(bundleID: "com.example.app", appName: "Example")
        XCTAssertNoThrow(try validator.validate(app, context: ctx))
        XCTAssertNoThrow(try validator.validate(support, context: ctx))
        XCTAssertViolation(.outsideAllowlist) { try validator.validate(other, context: ctx) }
    }
}
