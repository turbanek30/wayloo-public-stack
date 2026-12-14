import XCTest

extension XCUIApplication {
    /// The app under test, pinned to production. A UI-test process has no
    /// `XCTestConfigurationFilePath`, so `BackendEnvironment` cannot tell it from a developer's
    /// own run and would follow the Staging pick stored in Settings > Developer. The argument
    /// wins over that pick. It stays in `launchArguments` across `terminate()` and `launch()`,
    /// so a relaunch is pinned too; add other arguments with `+=`, never `=`.
    static func wayLoo() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-useProduction"]
        return app
    }
}
