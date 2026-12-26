import Foundation
import SquircleSettings
import Testing

@Suite struct NotificationScopeTests {
    @Test func everyMessageNotifiesUnlessChosenOtherwise() {
        #expect(AppSettings().notifications == .all)
    }

    @Test func theChoiceSurvivesBeingSavedAndRead() throws {
        for scope in NotificationScope.allCases {
            var settings = AppSettings()
            settings.notifications = scope
            let data = try JSONEncoder().encode(settings)
            #expect(try JSONDecoder().decode(AppSettings.self, from: data).notifications == scope)
        }
    }

    @Test func aChoiceThatCannotBeReadFallsBackToTheDefault() throws {
        let data = Data(#"{"notifications":"loud","lineSpacing":3}"#.utf8)
        let read = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(read.notifications == .all)
        #expect(read.lineSpacing == 3)
    }

    @Test func everyChoiceHasANameInEveryLanguage() {
        for language in Language.allCases {
            let strings = Strings(language: language)
            let names = NotificationScope.allCases.map { strings.name(of: $0) }
            #expect(names.allSatisfy { !$0.isEmpty })
            #expect(Set(names).count == names.count)
        }
    }
}
