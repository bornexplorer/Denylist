import Foundation
import Testing
@testable import Denylist

@Suite("Block tab")
struct BlockTabTests {
    @Test func settingsIsNotInTheTabBar() {
        #expect(!MainView.Tab.barTabs.contains(.settings))
        #expect(MainView.Tab.barTabs == [.denyList, .allowList, .block, .control, .devices])
    }

    @Test func everyBundledServiceAndCategoryHasItsOwnStyle() {
        for info in ParentalCatalog.services {
            let style = ServiceStyle.style(for: info.id, kind: .services)
            #expect(style.assetName == "service-\(info.id)")
            #expect(isValidHex(style.colorHex), "\(info.id) has a bad color")
            #expect(!style.monogram.isEmpty, "\(info.id) has no monogram")
        }
        for info in ParentalCatalog.categories {
            let style = ServiceStyle.style(for: info.id, kind: .categories)
            #expect(style.symbol != nil, "\(info.id) has no symbol")
            #expect(style.assetName == nil)
        }
    }

    @Test func allCategoriesShareOneColor() {
        let colors = ParentalCatalog.categories.map { ServiceStyle.style(for: $0.id, kind: .categories).colorHex }
        #expect(Set(colors) == [ServiceStyle.categoryColorHex])
        #expect(ServiceStyle.style(for: "something-new", kind: .categories).colorHex == ServiceStyle.categoryColorHex)
    }

    @Test func twelveHourLabels() {
        #expect(RecreationWindow.label12(minutes: 0) == "12:00 AM")
        #expect(RecreationWindow.label12(minutes: 1440) == "12:00 AM") // midnight at the end of the day
        #expect(RecreationWindow.label12(minutes: 15 * 60 + 30) == "3:30 PM")
        #expect(RecreationWindow.label12(minutes: 12 * 60) == "12:00 PM")
        #expect(RecreationWindow.label12(minutes: 9 * 60, compact: true) == "9 AM")
        #expect(RecreationWindow.label12(minutes: 9 * 60 + 30, compact: true) == "9:30 AM")
    }

    @Test func theCatalogHasEveryNextDNSServiceOnce() {
        let ids = ParentalCatalog.services.map(\.id)
        #expect(ids.count == 42)
        #expect(Set(ids).count == ids.count)
        // Every id must be one the client accepts, or adding it could never work.
        #expect(ids.allSatisfy { (try? NextDNSClient.validParentalID($0)) == $0 })
        // Every bundled service has its own look, not the gray fallback.
        for id in ids {
            #expect(ServiceStyle.style(for: id, kind: .services).colorHex != "8E8E93", "\(id) has no style")
        }
    }

    @Test func logoNamesAreUnique() {
        let names = ParentalCatalog.services.compactMap { ServiceStyle.style(for: $0.id, kind: .services).assetName }
        #expect(Set(names).count == names.count)
    }

    @Test func unknownServicesFallBackToANeutralMonogram() {
        let style = ServiceStyle.style(for: "examplesvc", kind: .services)
        #expect(style.monogram == "Ex")
        #expect(style.symbol == nil)
        #expect(ServiceStyle.style(for: "", kind: .services).monogram == "?")
    }

    @Test func lightTilesGetDarkText() {
        #expect(ServiceStyle.style(for: "snapchat", kind: .services).prefersDarkText)
        #expect(!ServiceStyle.style(for: "netflix", kind: .services).prefersDarkText)
    }

    private func isValidHex(_ hex: String) -> Bool {
        hex.count == 6 && UInt32(hex, radix: 16) != nil
    }
}
