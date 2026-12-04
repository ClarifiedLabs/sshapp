import XCTest

final class SSHKeyGenerationUITests: XCTestCase {
    @MainActor
    func testGenerateKeyOpensWithPostQuantumLoginSelected() {
        let app = XCUIApplication()
        app.launchArguments = ["--sshapp-in-memory-store", "--sshapp-ui-test-duo-modal=generate-key"]
        UITestDeviceHealth.launch(app, for: self, rootElement: { $0.buttons["ssh-key-generation-type"] })
        defer { UITestDeviceHealth.terminate(app) }

        let picker = app.buttons["ssh-key-generation-type"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        let selected = "ML-DSA-44 + Ed25519"
        XCTAssertTrue(picker.label.contains(selected) || picker.value as? String == selected, picker.debugDescription)
    }
}
