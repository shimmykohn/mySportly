import Testing
@testable import SportlyCore

/// Example messages use reserved example hosts and made-up logins.
struct ProviderDetailsTests {
    @Test func readsATypicalWelcomeEmail() {
        let text = """
        Thank you for your order!

        Username: demo_user42
        Password: Xy7pQ2kL
        Server URL: http://line.example.tv:8080
        M3U: http://line.example.tv:8080/get.php?username=demo_user42&password=Xy7pQ2kL&type=m3u_plus&output=ts
        EPG: http://line.example.tv:8080/xmltv.php?username=demo_user42&password=Xy7pQ2kL
        Max Connections: 2
        """
        let details = ProviderDetailsParser.parse(text)
        #expect(details.server == "http://line.example.tv:8080")
        #expect(details.username == "demo_user42")
        #expect(details.password == "Xy7pQ2kL")
        #expect(details.connections == 2)
        #expect(details.guideURL == nil, "The Xtream server's own guide is used automatically")
        #expect(details.playlistURL == nil, "An M3U link with a login is an Xtream source")
        #expect(details.hasLogin)
    }

    @Test func takesTheLoginFromAnM3ULinkAlone() {
        let details = ProviderDetailsParser.parse("Your link: https://srv.example.com:2096/get.php?username=ab12&password=cd34&type=m3u_plus")
        #expect(details.server == "https://srv.example.com:2096")
        #expect(details.username == "ab12" && details.password == "cd34")
    }

    @Test func readsLabelsOnOneLineAndInOtherLanguages() {
        let oneLine = ProviderDetailsParser.parse("User: demo1 | Pass: s3cret | Host: portal.example.net Port: 80")
        #expect(oneLine.username == "demo1" && oneLine.password == "s3cret")
        #expect(oneLine.server == "http://portal.example.net:80")
        let spaced = ProviderDetailsParser.parse("Username: demo1 Password: s3cret")
        #expect(spaced.username == "demo1" && spaced.password == "s3cret")
        let spanish = ProviderDetailsParser.parse("Usuario: cliente9\nContraseña: Ab12Cd\nServidor: http://tv.example.org:8000")
        #expect(spanish.username == "cliente9" && spanish.password == "Ab12Cd")
        #expect(spanish.server == "http://tv.example.org:8000")
        let prose = ProviderDetailsParser.parse("Hi! Your username is demo77 and your password is P4ss99. The DNS is http://dns.example.tv:8880.")
        #expect(prose.username == "demo77" && prose.password == "P4ss99")
        #expect(prose.server == "http://dns.example.tv:8880")
    }

    @Test func readsScreenshotTextWithValuesOnTheNextLine() {
        let text = """
        Login details
        Username
        demo_ocr
        Password
        Hk82mZ
        Server
        line.example.tv:25461
        """
        let details = ProviderDetailsParser.parse(text)
        #expect(details.username == "demo_ocr" && details.password == "Hk82mZ")
        #expect(details.server == "http://line.example.tv:25461")
    }

    @Test func findsABareServerAndIgnoresOtherLinks() {
        let text = "Support: https://wa.me/15550100 · Renew at https://shop.example.com/renew\nUse line.example.tv:8080 in your app"
        #expect(ProviderDetailsParser.parse(text).server == "http://line.example.tv:8080", "A host with a port beats a website link")
    }

    @Test func takesTheMostCommonLoginFromAPlaylist() {
        var lines = ["#EXTM3U"]
        for number in 1...5 {
            lines.append("#EXTINF:-1 group-title=\"News\",Channel \(number)")
            lines.append("http://line.example.tv:8080/live/demo_user/pa55/\(1000 + number).ts")
        }
        lines.append("http://other.example.tv/movie/someone/else/7.mkv")
        let text = lines.joined(separator: "\n")
        #expect(ProviderDetailsParser.isPlaylist(text))
        let details = ProviderDetailsParser.parse(text)
        #expect(details.server == "http://line.example.tv:8080")
        #expect(details.username == "demo_user" && details.password == "pa55")
    }

    @Test func keepsAPlainPlaylistAndAnOutsideGuide() {
        let text = "Playlist: https://lists.example.com/me.m3u\nEPG: https://epg.example.org/guide.xml.gz"
        let details = ProviderDetailsParser.parse(text)
        #expect(!details.hasXtreamField)
        #expect(details.playlistURL == "https://lists.example.com/me.m3u")
        #expect(details.guideURL == "https://epg.example.org/guide.xml.gz")
    }

    @Test func ignoresPlaceholdersAndProse() {
        let details = ProviderDetailsParser.parse("Username: ********\nPassword: <your password>\nThe pass is valid until June.")
        #expect(details.username == nil && details.password == nil)
    }

    @Test func modelAnswersMustAppearInTheText() {
        let text = "here u go: demo_ai / qW3rty  —  line.example.tv:8080 (2 devices)"
        let proposed = ProviderDetails(name: "Example TV", server: "http://line.example.tv:8080", username: "demo_ai", password: "qW3rty_",
                                       guideURL: "http://line.example.tv:8080/xmltv.php", connections: 2)
        let verified = ProviderDetailsParser.verified(proposed, in: text)
        #expect(verified.server == "http://line.example.tv:8080")
        #expect(verified.username == "demo_ai")
        #expect(verified.password == nil, "A password that isn't in the text is a guess")
        #expect(verified.guideURL == nil && verified.name == nil)
        #expect(verified.connections == 2)
        let guessedPort = ProviderDetailsParser.verified(ProviderDetails(server: "line.example.tv:8000"), in: "server line.example.tv")
        #expect(guessedPort.server == "http://line.example.tv")
    }

    @Test func fillingKeepsWhatWasFound() {
        let local = ProviderDetails(server: "http://a.example.tv", username: "one")
        let model = ProviderDetails(server: "http://b.example.tv", username: "two", password: "pw")
        let merged = local.filling(from: model)
        #expect(merged.server == "http://a.example.tv" && merged.username == "one" && merged.password == "pw")
        #expect(ProviderDetails(server: "http://a.example.tv").missingLogin == ["username", "password"])
    }

    @Test func namesTheSourceAfterItsServer() {
        #expect(ProviderDetailsParser.suggestedName(server: "http://line.streamtv.example") == "Streamtv")
        #expect(ProviderDetailsParser.suggestedName(server: "http://tvplus.co.uk:8080") == "Tvplus")
        #expect(ProviderDetailsParser.suggestedName(server: "http://203.0.113.7:80") == nil)
    }

    @Test func excerptKeepsTheUsefulLines() {
        let filler = Array(repeating: "Lorem ipsum dolor sit amet, consectetur adipiscing elit.", count: 120).joined(separator: "\n")
        let text = filler + "\nUsername:\ndemo_x\nServer: http://line.example.tv:8080\n" + filler
        let excerpt = ProviderDetailsParser.excerpt(text, limit: 500)
        #expect(excerpt.contains("demo_x") && excerpt.contains("line.example.tv:8080"))
        #expect(!excerpt.contains("Lorem"))
    }
}
