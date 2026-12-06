import XCTest

/// Captures the main screens in Arabic (right-to-left) and at the largest accessibility
/// text size, so layout can be reviewed from CI screenshots without a device.
///
/// Screenshot-only by design: navigation uses soft waits and never asserts on layout, so a
/// slow screen records whatever is visible instead of failing the build. Screenshots are
/// attached to the test result (exported into the `ios-validation-<sha>` artifact).
@MainActor
final class LayoutScreenshotTests: XCTestCase {
    private enum Variant: String {
        case arabic = "ar"
        case largeText = "en-AX3"
        case arabicLargeText = "ar-AX3"

        var launchArguments: [String] {
            let arabic = ["-AppleLanguages", "(ar)", "-AppleLocale", "ar_EG"]
            let english = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            switch self {
            case .arabic: return arabic
            case .largeText: return english + largest
            case .arabicLargeText: return arabic + largest
            }
        }
    }

    /// Home hub links, in on-screen order, with the name used for each screenshot.
    private let screens: [(identifier: String, name: String)] = [
        ("openVault", "Vault"),
        ("openCollections", "Collections"),
        ("openBrain", "Brain"),
        ("openBriefing", "Briefing")
    ]

    override func setUp() {
        continueAfterFailure = true
    }

    func testCaptureArabicLayout() {
        captureScreens(.arabic)
    }

    func testCaptureLargestTextLayout() {
        captureScreens(.largeText)
    }

    func testCaptureArabicLargestTextLayout() {
        captureScreens(.arabicLargeText)
    }

    private func captureScreens(_ variant: Variant) {
        let app = XCUIApplication()
        app.launchArguments += variant.launchArguments
        app.launch()

        let homeAnchor = element(in: app, identifier: screens[0].identifier)
        _ = homeAnchor.waitForExistence(timeout: 20)
        snapshot(app, "Layout-\(variant.rawValue)-Home")

        for screen in screens {
            let link = element(in: app, identifier: screen.identifier)
            guard link.waitForExistence(timeout: 10), scrollIntoView(link, in: app) else { continue }
            link.tap()
            // Give data-backed screens a moment to render before capturing.
            _ = app.navigationBars.firstMatch.waitForExistence(timeout: 10)
            sleep(2)
            snapshot(app, "Layout-\(variant.rawValue)-\(screen.name)")

            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.waitForExistence(timeout: 5), back.isHittable {
                back.tap()
            } else {
                app.terminate()
                app.launch()
            }
            _ = homeAnchor.waitForExistence(timeout: 10)
        }
    }

    private func element(in app: XCUIApplication, identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Large text pushes hub cards below the fold; scroll down, then up, until hittable.
    private func scrollIntoView(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        for _ in 0..<4 where !element.isHittable { app.swipeUp() }
        for _ in 0..<6 where !element.isHittable { app.swipeDown() }
        return element.isHittable
    }

    private func snapshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
