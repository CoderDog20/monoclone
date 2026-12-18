import XCTest
@testable import MonoClone

final class CloudChooserTests: XCTestCase {
    let models = [ModelOption(id: "deepseek/deepseek-v4-flash", name: "DeepSeek V4 Flash", provider: .openrouter),
                  ModelOption(id: "qwen/qwen4", name: "Qwen4", provider: .openrouter),
                  ModelOption(id: "gemma4:12b", name: "gemma4:12b", provider: .ollama),
                  ModelOption(id: "claude-opus-5-5", name: "Claude Opus 5.5", provider: .claude)]

    func testOnlyCloudModelsAreListed() {
        XCTAssertEqual(CloudModelChooser.list(models, search: "").map(\.id), ["deepseek/deepseek-v4-flash", "qwen/qwen4"])
        XCTAssertEqual(CloudModelChooser.list(models, search: "flash deepseek").map(\.id), ["deepseek/deepseek-v4-flash"])
        XCTAssertTrue(CloudModelChooser.list(models, search: "gemma").isEmpty)
    }
    func testOnlyCloudModelsNeedTicking() {
        let store = Store(load: false)
        XCTAssertEqual(models.map { store.isEnabled($0) }, [false, false, true, true])
    }
}
