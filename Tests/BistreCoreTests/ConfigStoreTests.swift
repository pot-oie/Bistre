import XCTest
@testable import BistreCore

final class ConfigStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var store: ConfigStore!

    override func setUp() {
        super.setUp()
        suiteName = "dev.bistre.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        store = ConfigStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testMirrorEnvironmentVariablesTable() {
        // Official defaults produce empty env
        XCTAssertEqual(store.mirrorEnvironmentVariables(), [:])

        // TUNA + HF-Mirror presets
        store.pypiMirrorPreset = .tuna
        store.hfMirrorPreset = .hfMirror
        let presetEnv = store.mirrorEnvironmentVariables()
        XCTAssertEqual(presetEnv["PIP_INDEX_URL"], "https://pypi.tuna.tsinghua.edu.cn/simple")
        XCTAssertEqual(presetEnv["UV_INDEX_URL"], "https://pypi.tuna.tsinghua.edu.cn/simple")
        XCTAssertEqual(presetEnv["UV_DEFAULT_INDEX"], "https://pypi.tuna.tsinghua.edu.cn/simple")
        XCTAssertEqual(presetEnv["HF_ENDPOINT"], "https://hf-mirror.com")

        // Custom URLs trim whitespace and trailing slashes on HF endpoint
        store.pypiMirrorPreset = .custom
        store.customPyPIIndexURL = "  https://mirror.example.com/simple  "
        store.hfMirrorPreset = .custom
        store.customHFEndpoint = "  https://hf.example.com///  "
        let customEnv = store.mirrorEnvironmentVariables()
        XCTAssertEqual(customEnv["PIP_INDEX_URL"], "https://mirror.example.com/simple")
        XCTAssertEqual(customEnv["HF_ENDPOINT"], "https://hf.example.com")
    }

    func testBindHostAndZoomClamping() {
        store.host = "127.0.0.1"
        store.allowLANAccess = false
        XCTAssertEqual(store.bindHost, "127.0.0.1")

        store.allowLANAccess = true
        XCTAssertEqual(store.bindHost, "0.0.0.0")

        store.webPageZoom = 0.2
        XCTAssertEqual(store.webPageZoom, 0.6, accuracy: 0.001)
        store.webPageZoom = 5.0
        XCTAssertEqual(store.webPageZoom, 2.0, accuracy: 0.001)
    }
}
