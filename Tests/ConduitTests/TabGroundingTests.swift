import ConduitCore
import Testing

@Suite struct TabGroundingTests {
    private func snap() async -> TabSnapshot {
        let fake = FakeBrowser([
            BrowserWindow(
                isPrivate: false,
                tabs: [
                    BrowserTab(title: "Origin Medical — Product Manager", url: "https://origin.example/jobs/pm"),
                    BrowserTab(title: "Unrelated weather", url: "https://weather.example/today"),
                    BrowserTab(title: "Bank", url: "https://bank.example/secret"),
                ],
                activeIndex: 0
            ),
        ])
        fake.text = "The role is based in London."
        var settings = TabReadSettings()
        settings.consentedBrowsers = [.safari]
        settings.readPageText = true
        settings.excludedSites = ["bank.example"]
        return try! await TabReader(source: fake).read(.safari, settings: settings)
    }

    @Test func aTabQuestionIsAnsweredOnlyFromTheSnapshotAndCitesEachLink() async {
        let read = await snap()
        let text = TabGrounding.answer(
            question: "what's in my open tabs about Origin?",
            snapshot: read
        )
        #expect(text?.contains("https://origin.example/jobs/pm") == true)
        #expect(text?.contains("Origin Medical — Product Manager") == true)
        #expect(text?.contains("weather.example") == false)
        #expect(text?.contains("bank.example") == false)
        #expect(text?.contains("London") == true)
        let shown = TabGrounding.review(answer: text ?? "", snapshot: read)
        #expect(shown == text)
    }

    @Test func aTabThatWasNotReadCannotBeInvented() async {
        let read = await snap()
        let text = TabGrounding.answer(
            question: "what's in my open tabs about Acme?",
            snapshot: read
        )
        #expect(text == TabGrounding.unknown)
        #expect(text?.contains("http") == false)

        let rejected = TabGrounding.review(
            answer: "Acme is hiring at https://acme.example/jobs.",
            snapshot: read
        )
        #expect(rejected == TabGrounding.refused)
        #expect(!rejected.contains("acme.example"))
        #expect(!rejected.contains("hiring"))
    }

    @Test func noSnapshotDoesNotInventTabs() async {
        let text = TabGrounding.answer(
            question: "what's in my open tabs about this role?",
            snapshot: nil
        )
        #expect(text == TabGrounding.unread)
        #expect(TabGrounding.answer(question: "draft a note", snapshot: await snap()) == nil)
    }
}
