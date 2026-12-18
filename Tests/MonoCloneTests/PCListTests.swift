import XCTest
@testable import MonoClone

final class PCListTests: XCTestCase {
    func testTheListIsKeptForNextTime() {
        let defaults = UserDefaults(suiteName: "PCListTests")!
        defer { defaults.removePersistentDomain(forName: "PCListTests") }
        XCTAssertTrue(Store.savedPCModels(defaults).isEmpty)
        var model = OllamaModelInfo(name: "gemma:26b", sizeBytes: 5)
        model.capabilities = ["tools", "thinking"]; model.contextLength = 8192
        Store.savePCModels([model], defaults)
        XCTAssertEqual(Store.savedPCModels(defaults), [model])
    }
}
