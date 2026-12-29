import Foundation

func runWebModeTests() throws {
    #if canImport(PDFKit)
    let paper = Data(base64Encoded: "JVBERi0xLjQKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2JqCjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9Db3VudCAxIC9LaWRzIFszIDAgUl0gPj4KZW5kb2JqCjMgMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVudCAyIDAgUiAvTWVkaWFCb3ggWzAgMCA2MTIgNzkyXSAvUmVzb3VyY2VzIDw8IC9Gb250IDw8IC9GMSA0IDAgUiA+PiA+PiAvQ29udGVudHMgNSAwIFIgPj4KZW5kb2JqCjQgMCBvYmoKPDwgL1R5cGUgL0ZvbnQgL1N1YnR5cGUgL1R5cGUxIC9CYXNlRm9udCAvSGVsdmV0aWNhID4+CmVuZG9iago1IDAgb2JqCjw8IC9MZW5ndGggNDkgPj4Kc3RyZWFtCkJUIC9GMSAxNiBUZiA0OCA2ODAgVGQgKFByb2pla3QgTGFib3IgMTIzKSBUaiBFVAplbmRzdHJlYW0KZW5kb2JqCnhyZWYKMCA2CjAwMDAwMDAwMDAgNjU1MzUgZiAKMDAwMDAwMDAwOSAwMDAwMCBuIAowMDAwMDAwMDU4IDAwMDAwIG4gCjAwMDAwMDAxMTUgMDAwMDAgbiAKMDAwMDAwMDI0MSAwMDAwMCBuIAowMDAwMDAwMzExIDAwMDAwIG4gCnRyYWlsZXIKPDwgL1NpemUgNiAvUm9vdCAxIDAgUiA+PgpzdGFydHhyZWYKNDA5CiUlRU9GCg==")!
    let extractedPaper = try FoldSearch.pdfText(paper)
    precondition(extractedPaper.contains("[PDF S. 1] Projekt Labor 123"))
    precondition((try? FoldSearch.pdfText(Data("keine PDF".utf8))) == nil)
    let topic = DeepResearch.pdfExcerpt(extractedPaper + "\n[PDF S. 2] " + String(repeating: "Wort ", count: 800) + "Klimawandel im Norden", topic: "Klimawandel", limit: 600)
    precondition(topic.hasPrefix("[PDF S. 2]") && topic.contains("Klimawandel"))
    print("RESEARCH_PDF_OK")
    #endif
    precondition(SearchMode.full.rawValue == "Vollzugriff")
    precondition(!SearchMode.offline.wants("Wetter heute"))
    precondition(!SearchMode.auto.wants("Erkläre die Fibonacci-Folge"))
    precondition(SearchMode.auto.wants("Wetter heute in München"))
    precondition(SearchMode.web.wants("Geschichte von Hamburg"))
    precondition(SearchMode.full.wants("Welche Funktionen hat Linux?"))
    for mode in [SearchMode.auto, .web, .full] {
        for prompt in ["Suche in Obsidian nach meinem Projekt", "Durchsuche meine Notizen für heute", "Was steht in meinem Wiki?", "Was kannst du alles?", "Was kannst DU heute alles?", "Wer bist du?",
                       "Welche Funktionen hast du?", "Kannst du im Internet suchen?",
                       "What can you do?", "Was weißt du über mich?", "Hallo", "Erinnere mich an meine Termine",
                       "Wetter heute ohne Websuche", "Bitte nicht online suchen", "/merke Wichtig"] {
            precondition(!mode.wants(prompt), "Local intent: " + prompt)
        }
        precondition(mode.wants("Suche im Web nach: Was kannst du alles?"))
        precondition(mode.wants("/web Was kannst du alles"))
    }
    let six = (1...6).map { "Thema \($0)" }.joined(separator: " || ")
    let split = try FoldSearch.parts(six, mode: .full)
    precondition(split.count == 6)
    precondition((try? FoldSearch.parts(six)) == nil)
    precondition((try? FoldSearch.parts(six + " || Extra", mode: .full)) == nil)
    let many = (1...6).map { "https://seite\($0).de/thema" }.joined(separator: " || ")
    let links = try FoldSearch.parts(many, mode: .full)
    precondition(links.count == 6)
    let dedup = try FoldSearch.parts("Test || test || https://example.com/a#first || https://example.com/a?utm_source=x", mode: .full)
    precondition(dedup.count == 2)
    for bad in ["http://example.org", "https://user:pw@example.org", "https://dev.local",
                "https://intranet.lan", "https://192.168.10.1", "https://[::1]", "https://dev.home.arpa",
                "https://127.0.0.1.nip.io", "https://site.org:8090/", "https://example.org/?access_token=hidden",
                "https://example.org/?%63ode=hidden", "https://example.org/?X-Amz-Signature=hidden",
                "https://example.org/?sessionid=hidden"] {
        precondition(FoldSearch.address(bad) == nil)
        precondition((try? FoldSearch.parts(bad, mode: .full)) == nil)
    }
    for bad in ["", "Sehr privat user@example.org", "passwort: privat", "Bearer privat",
                String(repeating: "a", count: 301), "C:\\Users\\Privat"] {
        precondition((try? FoldSearch.requestURL(bad)) == nil)
    }
    for ip: [UInt8] in [[127,0,0,1],[10,0,0,3],[172,16,0,1],[169,254,1,1],[192,168,0,3],[0,0,0,0],Array(repeating: 0, count: 16)] {
        precondition(!FoldSearch.globallyRoutable(ip))
    }
    precondition(FoldSearch.globallyRoutable([1,1,1,1]))
    let rows = (1...8).map { ["url":"https://seite\($0).de/a", "title":"<b>Seite \($0)</b>", "snippet":"<script>skip()</script>Beleg"] }
    let payload = try JSONSerialization.data(withJSONObject: ["results": rows + rows])
    let hits = try FoldSearch.parse(payload, limit: 6)
    precondition(hits.count == 6 && hits.first?.snippet == "Beleg" && hits.first?.pageRead == false)
    let page = SearchHit(title: "Direkt", url: URL(string: "https://text.de/a")!, snippet: "Text", pageRead: true)
    let mixed = FoldSearch.combine([[], hits, [page], hits])
    precondition(mixed.count == 7 && mixed.first?.pageRead == true)
    precondition(FoldSearch.pageCandidates(mixed, directCount: 2).count == 4)
    precondition(FoldSearch.pageCandidates(mixed, directCount: 6).isEmpty)
    print("WEB_MODE_TESTS_OK")
}
