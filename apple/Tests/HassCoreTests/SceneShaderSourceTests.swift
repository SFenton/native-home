import Foundation
import HassDesign
import Testing

struct SceneShaderSourceTests {
    @Test func sharedShaderAndPalettesMatch() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("ContractCorpus/scene")
        let shader = try String(contentsOf: root.appendingPathComponent("atmosphere.shader"), encoding: .utf8)
        #expect(SceneShaderSource.body == shader)
        let data = try Data(contentsOf: root.appendingPathComponent("palettes.json"))
        let values = try #require(JSONSerialization.jsonObject(with: data) as? [String: [String: [Int]]])
        let names = ["sunny", "night", "clouds", "fog", "rain", "storm", "snow", "wind", "exceptional", "neutral"]
        for (index, name) in names.enumerated() {
            for (stop, key) in [(ScenePalette.palette(kind: Int32(index)).top, "top"), (ScenePalette.palette(kind: Int32(index)).bottom, "bottom")] {
                let c = stop.dark
                let bytes = [Int((c.red * 255).rounded()), Int((c.green * 255).rounded()), Int((c.blue * 255).rounded())]
                #expect(bytes == values[name]?[key])
            }
        }
    }
}
