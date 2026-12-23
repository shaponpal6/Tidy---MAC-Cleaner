import Foundation
import XCTest
@testable import TidyCore

/// Which background helpers may be offered for stopping. Nothing is stopped here.
final class BackgroundProcessTests: XCTestCase {
    func testOnlyJavaBuildHelpersCount() {
        let java = "/usr/bin/java"
        XCTAssertEqual(BackgroundProcesses.title(.java, name: "java", path: java, arguments: { ["java", "org.gradle.launcher.daemon.bootstrap.GradleDaemon"] }),
                       "Gradle build helper")
        XCTAssertNil(BackgroundProcesses.title(.java, name: "java", path: java, arguments: { ["java", "-jar", "server.jar"] }))
        XCTAssertNil(BackgroundProcesses.title(.java, name: "node", path: java, arguments: { ["GradleDaemon"] }))
    }

    func testNodeInsideAnAppIsNeverOffered() {
        XCTAssertNil(BackgroundProcesses.title(.node, name: "node", path: "/Applications/X.app/Contents/node", arguments: { ["node", "a.js"] }))
        XCTAssertEqual(BackgroundProcesses.title(.node, name: "node", path: "/usr/local/bin/node", arguments: { ["node", "--x", "/a/vite.js"] }),
                       "Node running vite.js")
    }

    func testOwnerNamesMapToAKind() {
        XCTAssertEqual(BackgroundKind(owner: "Java"), .java)
        XCTAssertEqual(BackgroundKind(owner: "node"), .node)
        XCTAssertNil(BackgroundKind(owner: "Google Chrome"))
    }
}
