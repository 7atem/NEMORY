import XCTest

/// Captures the main screens in Arabic (right-to-left) and at the largest accessibility
/// text size, so layout can be reviewed from CI screenshots without a device.
///
/// Screenshot-only by design: navigation uses soft waits and never asserts on layout, so a
/// slow screen records whatever is visible instead of failing the build. Screenshots are
/// attached to the test result (exported into the `ios-validation-<sha>` artifact).
///
/// The app is launched with `-NemoryUITestSeedItem` (debug builds only), which saves one
/// sample receipt into an empty vault so the item detail screen and populated lists can
/// be captured. Capture review is opened directly with `-NemoryUITestCaptureReview`,
/// because the camera and the out-of-process photo picker can't be driven reliably here.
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

    /// Screens reached from Home, in on-screen order, with the name used for each
    /// screenshot. `scrolls` adds a second screenshot further down long screens.
    private let screens: [(identifier: String, name: String, scrolls: Bool)] = [
        ("openSettings", "Settings", true),
        ("openVault", "Vault", false),
        ("openCollections", "Collections", false),
        ("openBrain", "Brain", false),
        ("openBriefing", "Briefing", true),
        ("hubDayOne", "DayOne", true),
        ("hubFinance", "Finance", true),
        ("hubTravel", "Travel", true),
        ("hubHealth", "Health", true),
        ("hubDeliveries", "Deliveries", true)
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

    private func launch(_ variant: Variant, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += variant.launchArguments + ["-NemoryUITestSeedItem", "YES"] + extra
        app.launch()
        return app
    }

    private func captureScreens(_ variant: Variant) {
        var app = launch(variant)
        let prefix = "Layout-\(variant.rawValue)"

        _ = element(in: app, identifier: "homeAskBrainBar").waitForExistence(timeout: 20)
        usleep(500_000)
        snapshot("\(prefix)-Home")
        // The lower half of Home (setup card, recent captures, Life Hubs list). Captured
        // even when the row can't be brought fully clear of the Scan bar.
        _ = scrollIntoView(element(in: app, identifier: "hubDeliveries"), in: app)
        snapshot("\(prefix)-Home-2")

        for screen in screens {
            guard open(screen.identifier, in: app) else {
                app = relaunch(app, variant)
                continue
            }
            waitForScreen(app)
            snapshot("\(prefix)-\(screen.name)")
            if screen.scrolls {
                if let scroll = scrollSurface(in: app) {
                    drag(scroll, from: 0.85, to: 0.20)
                    usleep(400_000)
                    snapshot("\(prefix)-\(screen.name)-2")
                }
            }
            if !goBack(in: app) { app = relaunch(app, variant) }
        }

        // Item detail, through the vault list (the seeded item, or any existing one).
        if open("openVault", in: app) {
            waitForScreen(app)
            let row = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@", "vaultItem_"))
                .firstMatch
            if row.waitForExistence(timeout: 10), row.isHittable {
                row.tap()
                waitForScreen(app)
                snapshot("\(prefix)-ItemDetail")
                if let scroll = scrollSurface(in: app) {
                    drag(scroll, from: 0.85, to: 0.20)
                    usleep(400_000)
                    snapshot("\(prefix)-ItemDetail-2")
                }
            }
        }

        // The capture sheet, opened from Home's Scan bar.
        app = relaunch(app, variant)
        let scan = element(in: app, identifier: "homeFloatingCapture")
        if scan.waitForExistence(timeout: 10), scan.isHittable {
            scan.tap()
            usleep(800_000)
            snapshot("\(prefix)-CaptureSheet")
        }

        // Capture review, opened directly with a rendered sample receipt.
        app.terminate()
        app = launch(variant, extra: ["-NemoryUITestCaptureReview", "YES"])
        let review = app.navigationBars.firstMatch
        _ = review.waitForExistence(timeout: 20)
        // On-device OCR runs before the form appears.
        sleep(3)
        snapshot("\(prefix)-CaptureReview")
        if let scroll = scrollSurface(in: app) {
            drag(scroll, from: 0.85, to: 0.20)
            usleep(400_000)
            snapshot("\(prefix)-CaptureReview-2")
        }
    }

    // MARK: - Navigation helpers

    private func element(in app: XCUIApplication, identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Scrolls Home until the link is on screen (it may not exist yet: lazy content is only
    /// created once scrolled to), then taps it. Returns false when it can't be reached.
    private func open(_ identifier: String, in app: XCUIApplication) -> Bool {
        _ = element(in: app, identifier: "homeAskBrainBar").waitForExistence(timeout: 10)
        let link = element(in: app, identifier: identifier)
        guard scrollIntoView(link, in: app) else { return false }
        link.tap()
        return true
    }

    /// Short, momentum-free drags so a tall card can't be skipped, first down the page and
    /// then back up. "Visible" means hittable and clear of the docked Scan bar, which
    /// covers the bottom of the screen and would take the tap instead.
    private func scrollIntoView(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        let homeScroll = app.scrollViews["homeScroll"]
        let surface: XCUIElement = homeScroll.exists ? homeScroll : app
        let scanBar = self.element(in: app, identifier: "homeFloatingCapture")
        let limit = scanBar.exists ? scanBar.frame.minY : app.windows.firstMatch.frame.height * 0.78

        func visible() -> Bool {
            guard element.exists, element.isHittable else { return false }
            let frame = element.frame
            return frame.minY >= 0 && min(frame.maxY, frame.midY + 60) <= limit
        }

        for _ in 0..<8 where !visible() { drag(surface, from: 0.72, to: 0.35) }
        for _ in 0..<10 where !visible() { drag(surface, from: 0.30, to: 0.72) }
        return visible()
    }

    /// The pushed screen's scrolling container: a ScrollView, or a List (a collection
    /// view, or a table on older runtimes).
    private func scrollSurface(in app: XCUIApplication) -> XCUIElement? {
        [app.scrollViews.firstMatch, app.collectionViews.firstMatch, app.tables.firstMatch]
            .first { $0.exists }
    }

    private func drag(_ surface: XCUIElement, from startY: CGFloat, to endY: CGFloat) {
        let start = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: startY))
        let end = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: endY))
        start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.02)
    }

    private func waitForScreen(_ app: XCUIApplication) {
        // Give data-backed screens a moment to render before capturing.
        _ = app.navigationBars.firstMatch.waitForExistence(timeout: 10)
        usleep(500_000)
    }

    /// Pops back to Home with the navigation bar's back button (the first bar button,
    /// whichever side it sits on).
    private func goBack(in app: XCUIApplication) -> Bool {
        for _ in 0..<2 {
            if element(in: app, identifier: "homeAskBrainBar").exists,
               !app.navigationBars.firstMatch.exists { return true }
            let back = app.navigationBars.buttons
                .matching(NSPredicate(format: "identifier != %@", "vaultArchivedButton"))
                .firstMatch
            guard back.waitForExistence(timeout: 5), back.isHittable else { return false }
            back.tap()
            _ = element(in: app, identifier: "homeAskBrainBar").waitForExistence(timeout: 5)
        }
        return element(in: app, identifier: "homeAskBrainBar").exists
    }

    private func relaunch(_ app: XCUIApplication, _ variant: Variant) -> XCUIApplication {
        app.terminate()
        let fresh = launch(variant)
        _ = element(in: fresh, identifier: "homeAskBrainBar").waitForExistence(timeout: 20)
        return fresh
    }

    private func snapshot(_ name: String) {
        // Full-screen capture (same as the smoke tests); app.screenshot() is cropped to
        // the app's frame and would hide letterboxing or content running off-screen.
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
