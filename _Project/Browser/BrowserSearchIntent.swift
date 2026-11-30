import AppIntents
import Foundation

/// Lets Siri start the browser with a search keyword ("<app name> search", then the keyword).
/// The keyword is handed to the Objective-C side through UserDefaults; ViewController reads it when
/// the app comes to the foreground and opens the first URL template of the search list.
struct SearchSiteIntent: AppIntent {
    static let title: LocalizedStringResource = "Search"
    static let description = IntentDescription("Search the site by voice.")
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Keyword", requestValueDialog: "What do you want to search for?")
    var keyword: String

    static var parameterSummary: some ParameterSummary {
        Summary("Search \(\.$keyword)")
    }

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(keyword, forKey: "PendingVoiceSearch")
        NotificationCenter.default.post(name: Notification.Name("BrowserPendingVoiceSearch"), object: nil)
        return .result()
    }
}

struct BrowserShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SearchSiteIntent(),
            phrases: [
                "Search \(.applicationName)",
                "Search in \(.applicationName)"
            ],
            shortTitle: "Search",
            systemImageName: "magnifyingglass"
        )
    }
}
