import Foundation
import Testing
@testable import MonaryoSwift

@Suite("Paywall belgesi çözme")
struct PaywallDocumentTests {
    @Test("Sözleşmedeki örnek belge tüm bileşenleriyle çözülür")
    func decodesExample() throws {
        let document = try PaywallDocument.decode(from: Data(PaywallFixtures.exampleDocumentJSON.utf8))
        #expect(document.schemaVersion == 1)
        #expect(document.defaultLocale == "tr")
        #expect(document.closeButton)
        #expect(Set(document.strings.keys) == ["tr", "en", "ar"])
        #expect(document.strings["tr"]?["legal.restore"] == "Satın alımları geri yükle")
        #expect(document.theme.cornerRadius == 12)
        #expect(document.theme.light.accent == "#4268EA")
        #expect(document.theme.dark.background == "#0B1220")
        #expect(document.components.count == 7)

        guard case .image(let image) = document.components[0] else { Issue.record("image bekleniyordu"); return }
        #expect(image.url == "https://cdn.monaryo.com/paywall/hero.png")
        #expect(image.aspectRatio == 1.78)
        #expect(image.fit == .cover)
        #expect(image.altKey == "heroAlt")
        #expect(document.components[1] == .title(textKey: "title"))
        #expect(document.components[2] == .subtitle(textKey: "subtitle"))
        #expect(document.components[3] == .features(items: [
            PaywallFeatureItem(icon: .check, titleKey: "f1", bodyKey: "f1Body"),
            PaywallFeatureItem(icon: .cloud, titleKey: "f2"),
            PaywallFeatureItem(icon: .shield, titleKey: "f3"),
        ]))
        let packages = try #require(document.packagesComponent)
        #expect(packages.packageIds == ["$annual", "$monthly"])
        #expect(packages.defaultPackageId == "$annual")
        #expect(packages.style == .list)
        #expect(packages.showPricePerMonth)
        #expect(packages.badges == ["$annual": "badgeBestValue"])
        #expect(document.ctaComponent == PaywallCTAComponent(textKey: "cta", trialTextKey: "ctaTrial"))
        let legal = try #require(document.legalComponent)
        #expect(legal.termsUrl == "https://monaryo.com/legal/terms")
        #expect(legal.privacyUrl == "https://monaryo.com/legal/privacy")
        #expect(legal.footnoteKey == "footnote")
    }

    @Test("Kodlanıp yeniden çözülen belge aynı kalır")
    func roundTrips() throws {
        let document = try PaywallDocument.decode(from: Data(PaywallFixtures.exampleDocumentJSON.utf8))
        let data = try JSONEncoder().encode(document)
        #expect(try PaywallDocument.decode(from: data) == document)
    }

    @Test("Varsayılanlar: closeButton true, cornerRadius 12, style list, fit cover")
    func appliesDefaults() throws {
        let json = #"""
        { "schemaVersion": 1, "defaultLocale": "en",
          "strings": { "en": { "t": "T", "c": "C", "legal.terms": "a", "legal.privacy": "b", "legal.restore": "c", "close": "d" } },
          "theme": { "light": { "background": "#FFFFFF", "surface": "#FFFFFF", "text": "#000000", "secondaryText": "#000000", "accent": "#000000", "onAccent": "#FFFFFF", "border": "#000000" },
                     "dark": { "background": "#000000", "surface": "#000000", "text": "#FFFFFF", "secondaryText": "#FFFFFF", "accent": "#FFFFFF", "onAccent": "#000000", "border": "#FFFFFF" } },
          "components": [
            { "type": "image", "url": "https://x.test/a.png", "aspectRatio": 2 },
            { "type": "title", "textKey": "t" },
            { "type": "packages", "packageIds": ["$monthly"], "defaultPackageId": "$monthly" },
            { "type": "cta", "textKey": "c" },
            { "type": "spacer", "size": 8 },
            { "type": "legal", "termsUrl": "https://x.test/t", "privacyUrl": "https://x.test/p", "restore": true }
          ] }
        """#
        let document = try PaywallDocument.decode(from: Data(json.utf8))
        #expect(document.closeButton)
        #expect(document.theme.cornerRadius == 12)
        #expect(document.packagesComponent?.style == .list)
        #expect(document.packagesComponent?.showPricePerMonth == true)
        #expect(document.packagesComponent?.badges.isEmpty == true)
        #expect(document.components[4] == .spacer(size: 8))
        guard case .image(let image) = document.components[0] else { Issue.record("image bekleniyordu"); return }
        #expect(image.fit == .cover)
        #expect(image.altKey == nil)
    }

    @Test("schemaVersion 1'den büyükse tipli 'desteklenmeyen şema' hatası döner", arguments: [2, 7])
    func rejectsNewerSchema(version: Int) {
        let data = Data(PaywallFixtures.documentJSON(schemaVersion: version).utf8)
        #expect(throws: MonaryoError.unsupportedPaywallSchema(version: version)) {
            try PaywallDocument.decode(from: data)
        }
        #expect(MonaryoError.unsupportedPaywallSchema(version: version).code == "unsupported_paywall_schema")
    }

    @Test("Daha yeni şemada bilinmeyen alanlar olsa da önce sürüm denetlenir")
    func checksVersionBeforeShape() {
        let data = Data(#"{ "schemaVersion": 2, "layout": { "kind": "carousel" } }"#.utf8)
        #expect(throws: MonaryoError.unsupportedPaywallSchema(version: 2)) {
            try PaywallDocument.decode(from: data)
        }
    }

    @Test("Bozuk belge invalid_paywall hatası verir")
    func rejectsMalformed() {
        let missingDefaultStrings = PaywallFixtures.exampleDocumentJSON
            .replacingOccurrences(of: #""defaultLocale": "tr""#, with: #""defaultLocale": "de""#)
        do {
            _ = try PaywallDocument.decode(from: Data(missingDefaultStrings.utf8))
            Issue.record("Hata bekleniyordu")
        } catch let error as MonaryoError {
            #expect(error.code == "invalid_paywall")
        } catch {
            Issue.record("Beklenmeyen hata: \(error)")
        }
        #expect(throws: MonaryoError.self) { try PaywallDocument.decode(from: Data("{}".utf8)) }
    }

    @Test("Tanınmayan bileşen türü unknown olarak çözülür")
    func decodesUnknownComponent() throws {
        let json = PaywallFixtures.exampleDocumentJSON.replacingOccurrences(
            of: #"{ "type": "title", "textKey": "title" },"#,
            with: #"{ "type": "title", "textKey": "title" }, { "type": "video", "url": "https://x.test/v.mp4" },"#
        )
        let document = try PaywallDocument.decode(from: Data(json.utf8))
        #expect(document.components.contains(.unknown(type: "video")))
    }

    @Test("PaywallInfo şema sürümünü okur ve desteklenip desteklenmediğini bildirir")
    func paywallInfoSupport() throws {
        let supported = try PaywallFixtures.paywallInfo()
        #expect(supported.schemaVersion == 1)
        #expect(supported.isSupported)
        #expect(try supported.document().defaultLocale == "tr")

        let newer = try PaywallFixtures.paywallInfo(document: PaywallFixtures.documentJSON(schemaVersion: 2))
        #expect(newer.schemaVersion == 2)
        #expect(!newer.isSupported)
        #expect(throws: MonaryoError.unsupportedPaywallSchema(version: 2)) { try newer.document() }
    }
}
