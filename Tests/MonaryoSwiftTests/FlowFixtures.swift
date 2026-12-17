import Foundation
@testable import MonaryoSwift

/// Akış testlerinin ortak verisi: sözleşmedeki örnek belge ve ondan türetilen belgeler.
enum FlowFixtures {
    typealias JSON = [String: Any]

    static var next: JSON { ["type": "next"] }

    /// Sözleşme deposundaki örnek belge (monaryo/contracts/examples/flow-v1.example.json).
    static func exampleDocument() throws -> JSON {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("contracts/examples/flow-v1.example.json")
        return (try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSON) ?? [:]
    }

    /// Örnek belgenin ekranları ya da alanları değiştirilmiş kopyası.
    static func document(screens: [JSON]? = nil, overrides: JSON = [:]) throws -> JSON {
        var document = try exampleDocument()
        if let screens { document["screens"] = screens }
        for (key, value) in overrides { document[key] = value }
        return document
    }

    /// `GET /sdk/v1/flows/{flowId}` yanıt gövdesi.
    static func responseJSON(document: JSON, id: String = "onboarding", version: Int = 3) throws -> String {
        let body: JSON = ["flow": ["id": id, "version": version, "document": document] as JSON]
        return String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    }

    static func flow(screens: [JSON]? = nil, overrides: JSON = [:]) throws -> MonaryoFlow {
        let json = try responseJSON(document: try document(screens: screens, overrides: overrides))
        return try MonaryoCoding.makeAPIDecoder().decode(FlowResponse.self, from: Data(json.utf8)).flow
    }

    static func screen(_ id: String, skip: JSON? = nil, _ components: [JSON]) -> JSON {
        var screen: JSON = ["id": id, "components": components]
        if let skip { screen["skip"] = ["action": skip] as JSON }
        return screen
    }

    static func button(_ action: JSON, textKey: String = "start") -> JSON {
        ["type": "button", "textKey": textKey, "action": action]
    }

    /// `a`, `b`, `c` seçenekli soru.
    static func choice(_ type: String, _ id: String, extra: JSON = [:]) -> JSON {
        var choice: JSON = [
            "type": type,
            "id": id,
            "options": ["a", "b", "c"].map { ["id": $0, "textKey": "goalWork"] as JSON },
        ]
        for (key, value) in extra { choice[key] = value }
        return choice
    }
}

extension FlowComponent {
    var button: FlowButton? {
        if case .button(let button) = self { return button }
        return nil
    }

    var choice: FlowChoice? {
        if case .choice(let choice) = self { return choice }
        return nil
    }
}
