import XCTest
@testable import Scrolla

final class ScrollaTests: XCTestCase {
    func testHTMLParagraphExtraction() {
        let html = """
        <html><head><title>第一章</title><style>body{color:red}</style></head>
        <body>
            <h1>第一章 初遇</h1>
            <p>第一段&ldquo;你好&rdquo;&amp;世界。</p>
            <p>   </p>
            <div>第二段内容&#x4E2D;&#25991;</div>
        </body></html>
        """
        let paragraphs = EPUBParserService.extractParagraphs(fromHTML: html)
        XCTAssertEqual(paragraphs, [
            "第一章 初遇",
            "第一段“你好”&世界。",
            "第二段内容中文"
        ])
    }

    func testAzureSSMLGeneration() {
        let ssml = AzureTTSService.buildSSML(
            text: "A & B < C",
            voiceName: "zh-CN-XiaoxiaoNeural",
            rate: 1.2,
            pitch: -5,
            style: "narration-relaxed"
        )
        XCTAssertTrue(ssml.contains("A &amp; B &lt; C"))
        XCTAssertTrue(ssml.contains("rate=\"+20%\""))
        XCTAssertTrue(ssml.contains("pitch=\"-5%\""))
        XCTAssertTrue(ssml.contains("style=\"narration-relaxed\""))
    }

    func testTTSCacheStoreAndClear() async {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cache = TTSCacheService(directory: tempDir)
        let key = TTSCacheService.cacheKey(
            bookId: UUID(),
            chapterIndex: 0,
            paragraphText: "测试段落",
            voiceName: "zh-CN-XiaoxiaoNeural",
            rate: 1.0,
            style: ""
        )
        let payload = Data([0x01, 0x02, 0x03, 0x04])
        await cache.storeAudio(payload, forKey: key, maxCacheMB: 10)
        let loaded = await cache.cachedAudio(forKey: key)
        XCTAssertEqual(loaded, payload)

        let size = await cache.currentCacheSizeBytes()
        XCTAssertEqual(size, 4)

        await cache.clearAll()
        let clearedSize = await cache.currentCacheSizeBytes()
        XCTAssertEqual(clearedSize, 0)
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testZIPArchiveAndEPUBParsing() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let entries: [(String, Data)] = [
            ("mimetype", Data("application/epub+zip".utf8)),
            ("META-INF/container.xml", Data("""
                <?xml version="1.0"?>
                <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
                  <rootfiles>
                    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
                  </rootfiles>
                </container>
                """.utf8)),
            ("OEBPS/content.opf", Data("""
                <?xml version="1.0" encoding="utf-8"?>
                <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
                  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                    <dc:title>测试小说</dc:title>
                    <dc:creator>测试作者</dc:creator>
                    <dc:language>zh</dc:language>
                  </metadata>
                  <manifest>
                    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
                    <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
                  </manifest>
                  <spine>
                    <itemref idref="ch1"/>
                  </spine>
                </package>
                """.utf8)),
            ("OEBPS/nav.xhtml", Data("""
                <?xml version="1.0" encoding="utf-8"?>
                <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
                  <body>
                    <nav epub:type="toc">
                      <ol>
                        <li><a href="ch1.xhtml">序章</a></li>
                      </ol>
                    </nav>
                  </body>
                </html>
                """.utf8)),
            ("OEBPS/ch1.xhtml", Data("""
                <?xml version="1.0" encoding="utf-8"?>
                <html xmlns="http://www.w3.org/1999/xhtml">
                  <body><p>正文第一段。</p><p>正文第二段。</p></body>
                </html>
                """.utf8))
        ]

        let epubURL = tempRoot.appendingPathComponent("sample.epub")
        try makeStoredZip(entries: entries, to: epubURL)

        let extractedURL = tempRoot.appendingPathComponent("extracted")
        try ZIPArchiveReader.extract(archiveURL: epubURL, to: extractedURL)

        let parsed = try EPUBParserService.loadParsedEPUB(from: extractedURL)
        XCTAssertEqual(parsed.metadata.title, "测试小说")
        XCTAssertEqual(parsed.metadata.author, "测试作者")
        XCTAssertEqual(parsed.chapters.count, 1)
        XCTAssertEqual(parsed.chapters[0].title, "序章")
        XCTAssertEqual(parsed.chapters[0].paragraphs, ["正文第一段。", "正文第二段。"])
        XCTAssertEqual(parsed.toc.count, 1)
        XCTAssertEqual(parsed.toc[0].spineIndex, 0)
    }

    private func makeStoredZip(entries: [(String, Data)], to url: URL) throws {
        var zipData = Data()
        var centralDirectory = Data()

        for (name, content) in entries {
            let nameData = Data(name.utf8)
            let localOffset = UInt32(zipData.count)

            // Local file header
            zipData.appendLE(UInt32(0x04034b50))
            zipData.appendLE(UInt16(20)) // version needed
            zipData.appendLE(UInt16(0x0800)) // UTF-8 flag
            zipData.appendLE(UInt16(0)) // stored
            zipData.appendLE(UInt16(0)) // mod time
            zipData.appendLE(UInt16(0)) // mod date
            zipData.appendLE(UInt32(0)) // crc32 (unused by reader)
            zipData.appendLE(UInt32(content.count))
            zipData.appendLE(UInt32(content.count))
            zipData.appendLE(UInt16(nameData.count))
            zipData.appendLE(UInt16(0)) // extra len
            zipData.append(nameData)
            zipData.append(content)

            // Central directory header
            centralDirectory.appendLE(UInt32(0x02014b50))
            centralDirectory.appendLE(UInt16(20))
            centralDirectory.appendLE(UInt16(20))
            centralDirectory.appendLE(UInt16(0x0800))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt32(0))
            centralDirectory.appendLE(UInt32(content.count))
            centralDirectory.appendLE(UInt32(content.count))
            centralDirectory.appendLE(UInt16(nameData.count))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt16(0))
            centralDirectory.appendLE(UInt32(0))
            centralDirectory.appendLE(localOffset)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(zipData.count)
        let cdSize = UInt32(centralDirectory.count)
        zipData.append(centralDirectory)

        // End of central directory
        zipData.appendLE(UInt32(0x06054b50))
        zipData.appendLE(UInt16(0))
        zipData.appendLE(UInt16(0))
        zipData.appendLE(UInt16(entries.count))
        zipData.appendLE(UInt16(entries.count))
        zipData.appendLE(cdSize)
        zipData.appendLE(cdOffset)
        zipData.appendLE(UInt16(0))

        try zipData.write(to: url)
    }

    func testLegadoHTMLAndJSONRuleParsing() {
        let html = """
        <div class="result-list">
          <div class="item">
            <a class="book-title" href="/book/101.html">诡秘之主</a>
            <span class="author">作者：爱潜水的乌贼</span>
          </div>
          <div class="item">
            <a class="book-title" href="/book/202.html">三体</a>
            <span class="author">作者：刘慈欣</span>
          </div>
        </div>
        """
        let elements = LegadoSourceEngine.evaluateElements(rule: "class.result-list@class.item", in: html)
        XCTAssertEqual(elements.count, 2)
        let title0 = LegadoSourceEngine.evaluateString(rule: "class.book-title@text", in: elements[0])
        let url0 = LegadoSourceEngine.evaluateString(rule: "class.book-title@href", in: elements[0])
        let author0 = LegadoSourceEngine.evaluateString(rule: "class.author@text##作者：", in: elements[0])
        XCTAssertEqual(title0, "诡秘之主")
        XCTAssertEqual(url0, "/book/101.html")
        XCTAssertEqual(author0, "爱潜水的乌贼")

        let json = """
        {"data":{"list":[{"name":"凡人修仙传","author":"忘语"}]}}
        """
        let jsonItems = LegadoSourceEngine.evaluateElements(rule: "$.data.list[*]", in: json)
        XCTAssertEqual(jsonItems.count, 1)
        XCTAssertEqual(LegadoSourceEngine.evaluateString(rule: "$.name", in: jsonItems[0]), "凡人修仙传")
    }

    func testContentFilterRulesAndAIResponseParsing() {
        let rules = [
            ReplaceRule(name: "去域名", pattern: "请记住本书首发域名：www.example.com", replacement: "", isRegex: false, isEnabled: true, scope: ""),
            ReplaceRule(name: "去求票", pattern: #"^PS：.*$"#, replacement: "", isRegex: true, isEnabled: true, scope: "测试书")
        ]
        let input = [
            "请记住本书首发域名：www.example.com",
            "正文第一段：夜色深沉。",
            "PS：求月票求推荐！"
        ]
        let filtered = ContentFilterService.applyRules(rules, bookTitle: "测试书", to: input)
        XCTAssertEqual(filtered, ["正文第一段：夜色深沉。"])

        let indices = ContentFilterService.parseIndexArray(from: "```json\n[0, 2]\n```")
        XCTAssertEqual(indices, [0, 2])
    }

    func testWebDAVPropfindXMLParsing() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
          <D:response><D:href>/dav/Scrolla/</D:href></D:response>
          <D:response><D:href>/dav/Scrolla/scrolla-backup-latest.json</D:href></D:response>
          <D:response><D:href>/dav/Scrolla/scrolla-backup-20261221-2000.json</D:href></D:response>
        </D:multistatus>
        """
        let files = WebDAVSyncService.parsePropfindBackups(xml: xml, baseURL: URL(string: "https://dav.example.com/dav/")!)
        XCTAssertEqual(files.count, 2)
        XCTAssertTrue(files.contains(where: { $0.name == "scrolla-backup-latest.json" }))
    }

    @MainActor
    func testTTSResumeDoesNotResetPausedParagraph() {
        let manager = TTSPlaybackManager.shared
        manager.stop()
        let book = Book(title: "测试听书", folderRelativePath: "Books/test")
        let chapters = [
            EPUBChapter(
                id: "c0",
                index: 0,
                title: "第一章",
                href: "c0",
                fileURL: URL(fileURLWithPath: "/tmp/c0"),
                paragraphs: ["第零段", "第一段", "第二段"]
            )
        ]
        manager.isActive = true
        manager.currentBookId = book.id
        manager.currentChapterIndex = 0
        manager.currentParagraphIndex = 2
        manager.isPlaying = false

        // Calling startReading at the same paused position should preserve index 2 (not reset to 0)
        manager.startReading(book: book, chapters: chapters, chapterIndex: 0, paragraphIndex: 2)
        XCTAssertEqual(manager.currentParagraphIndex, 2)
        manager.stop()
    }

    func testResilientLegadoSourceParsing() throws {
        let json = """
        [
          {
            "bookSourceName": "起点读书（优+++）",
            "bookSourceUrl": "https://api-x.shrtxs.cn/qd",
            "bookSourceGroup": "小说 书源",
            "bookSourceType": "0",
            "enabled": 1,
            "ruleSearch": {"bookList": "$.data[*]", "name": "$.name"}
          },
          {
            "bookSourceName": "",
            "bookSourceUrl": ""
          }
        ]
        """
        let data = Data(json.utf8)
        let dtos = try OnlineBookService.parseLegadoSources(from: data)
        XCTAssertEqual(dtos.count, 1)
        XCTAssertEqual(dtos[0].bookSourceName, "起点读书（优+++）")
        XCTAssertEqual(dtos[0].bookSourceType, 0)
        XCTAssertEqual(dtos[0].enabled, true)
    }

    func testSearchRankingAggregationAndFuzzyMatch() {
        let s1 = UUID()
        let s2 = UUID()
        let s3 = UUID()
        let items = [
            LegadoSearchResult(id: "1", sourceId: s1, sourceName: "慢源", title: "诡秘之主同人", author: "路人甲", intro: "", kind: "", lastChapter: "", bookUrl: "https://a/1", coverUrl: nil),
            LegadoSearchResult(id: "2", sourceId: s2, sourceName: "快源A", title: "诡秘之主", author: "爱潜水的乌贼", intro: "蒸汽与机械", kind: "", lastChapter: "第100章", bookUrl: "https://b/2", coverUrl: "https://b/c.jpg"),
            LegadoSearchResult(id: "3", sourceId: s3, sourceName: "源B", title: "诡秘之主", author: "爱潜水的乌贼", intro: "", kind: "", lastChapter: "", bookUrl: "https://c/3", coverUrl: nil)
        ]
        let ranked = SearchRankingEngine.aggregateAndRank(
            results: items,
            query: "诡秘之主",
            latencyBySourceId: [s1: 2000, s2: 120, s3: 450]
        )
        XCTAssertEqual(ranked.count, 2)
        XCTAssertEqual(ranked[0].primary.title, "诡秘之主")
        XCTAssertEqual(ranked[0].sourceCount, 2)
        XCTAssertEqual(ranked[0].primary.sourceName, "快源A")
        XCTAssertTrue(SearchRankingEngine.matchesFuzzy("诡主", in: ["诡秘之主"]))
    }

    func testRealWorldLegadoIndexSelectorsBareJSONAndJS() {
        // 1. CSS + Legado index selectors (.novel_cell, .author.0@text, a.0@href, li.1@text)
        let html = """
        <div class="novel_cell">
          <h3>诡秘之主</h3>
          <ul>
            <li>分类：玄幻</li>
            <li>爱潜水的乌贼</li>
          </ul>
          <a href="/book/999.html">阅读</a>
          <span class="author">作者：爱潜水的乌贼</span>
        </div>
        """
        let cells = LegadoSourceEngine.evaluateElements(rule: ".novel_cell", in: html)
        XCTAssertEqual(cells.count, 1)
        XCTAssertEqual(LegadoSourceEngine.evaluateString(rule: "h3@text", in: cells[0]), "诡秘之主")
        XCTAssertEqual(LegadoSourceEngine.evaluateString(rule: "li.1@text", in: cells[0]), "爱潜水的乌贼")
        XCTAssertEqual(LegadoSourceEngine.evaluateString(rule: "a.0@href", in: cells[0]), "/book/999.html")
        XCTAssertEqual(LegadoSourceEngine.evaluateString(rule: ".author.0@text##作者：", in: cells[0]), "爱潜水的乌贼")

        // 2. Bare JSON path + {{...}} template + @js:
        let json = """
        {"data":{"books":[{"book_id":"10086","book_name":"凡人修仙传","original_author":"忘语"}]}}
        """
        let bookNodes = LegadoSourceEngine.evaluateElements(rule: "data.books", in: json)
        XCTAssertEqual(bookNodes.count, 1)
        XCTAssertEqual(LegadoSourceEngine.evaluateString(rule: "original_author", in: bookNodes[0]), "忘语")
        XCTAssertEqual(
            LegadoSourceEngine.evaluateString(rule: "https://example.com/book/{{$.book_id}}", in: bookNodes[0]),
            "https://example.com/book/10086"
        )
        XCTAssertEqual(
            LegadoSourceEngine.evaluateString(rule: "book_id@js:\"id=\" + result", in: bookNodes[0]),
            "id=10086"
        )
    }

    func testAuthorSearchAndUnknownAuthorDeduplication() {
        let s1 = UUID()
        let s2 = UUID()
        let items = [
            LegadoSearchResult(id: "1", sourceId: s1, sourceName: "源1", title: "诡秘之主", author: "未知作者", intro: "", kind: "", lastChapter: "", bookUrl: "https://a/1", coverUrl: nil),
            LegadoSearchResult(id: "2", sourceId: s2, sourceName: "源2", title: "诡秘之主", author: "作者：爱潜水的乌贼", intro: "", kind: "", lastChapter: "大结局", bookUrl: "https://b/2", coverUrl: "https://b/c.jpg")
        ]
        let ranked = SearchRankingEngine.aggregateAndRank(results: items, query: "爱潜水的乌贼")
        XCTAssertEqual(ranked.count, 1)
        XCTAssertEqual(ranked[0].sourceCount, 2)
        XCTAssertEqual(ranked[0].primary.title, "诡秘之主")
    }

    func testBookshelfDeduplicationAcrossSources() {
        let existing = [
            Book(title: "凡人修仙传", author: "忘语", folderRelativePath: "Books/1", fileFormat: "online")
        ]
        XCTAssertNotNil(OnlineBookCacheService.findExistingBook(title: "凡人修仙传", author: "作者：忘语", in: existing))
        XCTAssertNotNil(OnlineBookCacheService.findExistingBook(title: "凡人修仙传", author: "未知作者", in: existing))
        XCTAssertNil(OnlineBookCacheService.findExistingBook(title: "凡人修仙之仙界篇", author: "忘语", in: existing))
    }

    @MainActor
    func testChangeSourceMatchesSameChapterTitle() {
        let toc = [
            LegadoChapterItem(id: "0", index: 0, title: "序章", url: "https://x/0"),
            LegadoChapterItem(id: "1", index: 1, title: "第一章 绯红", url: "https://x/1"),
            LegadoChapterItem(id: "2", index: 2, title: "第二章 情况", url: "https://x/2")
        ]
        XCTAssertEqual(ChangeSourceSheet.matchChapterIndex(currentTitle: "第一章 绯红", fallbackIndex: 0, in: toc), 1)
        XCTAssertEqual(ChangeSourceSheet.matchChapterIndex(currentTitle: "绯红", fallbackIndex: 0, in: toc), 1)
        XCTAssertEqual(ChangeSourceSheet.matchChapterIndex(currentTitle: "不存在的章节", fallbackIndex: 2, in: toc), 2)
    }

    func testCSSAttributeSelectorsTextMatcherAndBaseURL() {
        let infoHTML = """
        <html><head>
          <meta property="og:novel:book_name" content="诡秘之主"/>
          <meta property="og:novel:author" content="爱潜水的乌贼"/>
          <meta property="og:novel:category" content="玄幻"/>
          <meta property="og:novel:read_url" content="/book/123/index.html"/>
        </head><body>
          <table><tbody>
            <tr><th>书名</th></tr>
            <tr><td><a href="/book/123.html">诡秘之主</a></td><td><a href="/ch/1">第一章</a></td><td>爱潜水的乌贼</td></tr>
          </tbody></table>
          <a href="/next/2.html">下一页</a>
        </body></html>
        """
        let ctx = LegadoSourceEngine.EvalContext(html: infoHTML)
        XCTAssertEqual(LegadoSourceEngine.evaluateString(rule: "[property=\"og:novel:book_name\"]@content", in: ctx), "诡秘之主")
        XCTAssertEqual(LegadoSourceEngine.evaluateString(rule: "[property$=author]@content", in: ctx), "爱潜水的乌贼")
        XCTAssertEqual(LegadoSourceEngine.evaluateString(rule: "[property~=category|status]@content", in: ctx), "玄幻")
        XCTAssertEqual(LegadoSourceEngine.evaluateString(rule: "text.下一页@href", in: ctx), "/next/2.html")

        let rows = LegadoSourceEngine.evaluateElements(rule: "tbody tr!0", in: infoHTML)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(LegadoSourceEngine.evaluateString(rule: "a.0@text", in: rows[0]), "诡秘之主")
        XCTAssertEqual(LegadoSourceEngine.resolveURL("/modules/article/search.php", base: "https://www.xbiquwx.la#"), "https://www.xbiquwx.la/modules/article/search.php")
    }

    func testChapterTypographySanitizer() {
        let dirtyHTML = """
        <!-- 广告注释 -->
        <script>alert('ad')</script>
        <p>&#12288;&#12288;夜色深沉&mdash;&mdash;他推开了门&hellip;</p>
        <div>　　第二段&emsp;内容。</div>
        """
        let paragraphs = LegadoSourceEngine.splitIntoParagraphs(dirtyHTML)
        XCTAssertEqual(paragraphs, [
            "夜色深沉——他推开了门…",
            "第二段 内容。"
        ])
    }

    func testHTMLNodePreservesMixedTextAndBreakOrder() {
        let html = """
        <div id="content">　　第一段内容。<br/><br/>　　第二段内容。<br/>　　第三段内容。</div>
        """
        let ctx = LegadoSourceEngine.EvalContext(html: html)
        let extractedHTML = LegadoSourceEngine.evaluateString(rule: "#content@html", in: ctx)
        let paragraphs = LegadoSourceEngine.splitIntoParagraphs(extractedHTML)
        XCTAssertEqual(paragraphs, ["第一段内容。", "第二段内容。", "第三段内容。"])

        let extractedText = LegadoSourceEngine.evaluateString(rule: "#content@text", in: ctx)
        let paragraphsFromText = LegadoSourceEngine.splitIntoParagraphs(extractedText)
        XCTAssertEqual(paragraphsFromText, ["第一段内容。", "第二段内容。", "第三段内容。"])
    }

    func testEdgeTTSSecMsGecAndVoiceNormalization() {
        let token = EdgeTTSService.generateSecMsGec(unixTimestamp: 1_700_000_000)
        let parts = token.split(separator: "-")
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[0].count, 16)
        XCTAssertEqual(parts[1].count, 64)
        XCTAssertEqual(token, token.uppercased())
        XCTAssertEqual(EdgeTTSService.normalizeEdgeVoiceName("zh-CN-Xiaoxiao2:DragonHDFlashLatestNeural"), "zh-CN-XiaoxiaoNeural")
        XCTAssertEqual(EdgeTTSService.normalizeEdgeVoiceName("zh-CN-YunxiNeural"), "zh-CN-YunxiNeural")
        XCTAssertEqual(EdgeTTSQuality.standard.rawValue, "standard")
        XCTAssertEqual(EdgeTTSQuality.high.rawValue, "high")
        XCTAssertEqual(EdgeTTSQuality.standard.openAIModel, "tts-1")
        XCTAssertEqual(EdgeTTSQuality.high.openAIModel, "tts-1-hd")
        XCTAssertFalse(EdgeTTSService.builtInEdgeVoices.isEmpty)
    }

    func testCustomHTTPTTSImportAndRequestBuilding() throws {
        let json = #"""
        [
          {
            "id": 1001,
            "name": "测试 HTTP 语音",
            "url": "https://tts.example.com/speak,{\"method\":\"POST\",\"body\":\"{\\\"text\\\":\\\"{{speakText}}\\\",\\\"speed\\\":{{speakSpeed}}}\",\"headers\":{\"Authorization\":\"Bearer abc\"}}"
          }
        ]
        """#
        let engines = try CustomHTTPTTSService.decodeImport(Data(json.utf8))
        XCTAssertEqual(engines.count, 1)
        XCTAssertEqual(engines[0].name, "测试 HTTP 语音")

        let req = try CustomHTTPTTSService.buildRequest(
            engine: engines[0],
            text: "你好\"世界\"",
            rate: 1.5,
            voiceName: "zh-CN-XiaoxiaoNeural"
        )
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.url?.absoluteString, "https://tts.example.com/speak")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        let bodyStr = String(data: req.httpBody ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(bodyStr.contains("\"speed\":15"))
        XCTAssertTrue(bodyStr.contains("你好\\\"世界\\\""))
    }

    func testMultiRoleDialogueScriptParsingAndAIJSON() {
        let paragraph = "他冷哼一声：“此地不宜久留。”少女轻声道：“那我们走吧。”长老捋须笑道：“不必惊慌。”"
        let segments = DialogueScriptService.parseLocally(paragraph: paragraph)
        XCTAssertEqual(segments.count, 6)
        XCTAssertEqual(segments[0].role, .narration)
        XCTAssertEqual(segments[1].role, .male)
        XCTAssertEqual(segments[1].text, "此地不宜久留。")
        XCTAssertEqual(segments[2].role, .narration)
        XCTAssertEqual(segments[3].role, .female)
        XCTAssertEqual(segments[3].text, "那我们走吧。")
        XCTAssertEqual(segments[4].role, .narration)
        XCTAssertEqual(segments[5].role, .other)
        XCTAssertEqual(segments[5].text, "不必惊慌。")

        let aiResponse = """
        ```json
        [{"i": 0, "s": [{"r": "n", "t": "他冷哼一声："}, {"r": "m", "t": "此地不宜久留。"}]}]
        ```
        """
        let parsed = DialogueScriptService.parseAIScriptArray(from: aiResponse)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].i, 0)
        XCTAssertEqual(parsed[0].s.count, 2)
        XCTAssertEqual(parsed[0].s[1].r, "m")

        // Pure unattributed quoted dialogue must NOT be treated as narration
        let pureQuote = DialogueScriptService.parseLocally(paragraph: "“这怎么可能？”", previousDialogueRole: .male)
        XCTAssertEqual(pureQuote.count, 1)
        XCTAssertEqual(pureQuote[0].role, .female)

        // Kinship titles such as 姑姐 must resolve to female
        let auntQuote = DialogueScriptService.parseLocally(paragraph: "姑姐道：“别胡闹。”", previousDialogueRole: .male)
        XCTAssertEqual(auntQuote.count, 2)
        XCTAssertEqual(auntQuote[0].role, .narration)
        XCTAssertEqual(auntQuote[1].role, .female)

        // URL normalization for OpenAI/DeepSeek endpoints
        XCTAssertEqual(
            ContentFilterService.resolveChatCompletionsURL(from: "api.deepseek.com")?.absoluteString,
            "https://api.deepseek.com/v1/chat/completions"
        )
        XCTAssertEqual(
            ContentFilterService.resolveChatCompletionsURL(from: "https://api.deepseek.com/v1/")?.absoluteString,
            "https://api.deepseek.com/v1/chat/completions"
        )

        let compactJSON = """
        ```json
        {"12": "mf", "15": "o"}
        ```
        """
        let roleMap = DialogueScriptService.parseCompactRoleMap(from: compactJSON)
        XCTAssertEqual(roleMap[12], [.male, .female])
        XCTAssertEqual(roleMap[15], [.other])
    }

    func testProtagonistGenderInferenceAndQuoteLeadingFallback() {
        let femaleProtagonistParas = [
            "她推开木门，发现院子里空无一人。",
            "“谁在外面？”",
            "她握紧长剑，目光警惕地扫过四周，心中暗自戒备，少女的身姿在月光下显得格外清冷。"
        ]
        let inferredFemale = DialogueScriptService.inferProtagonistRole(from: femaleProtagonistParas)
        XCTAssertEqual(inferredFemale, .female)

        // Quote-leading paragraph without speaker tag should follow known protagonist gender
        let quoteLeadingFemale = DialogueScriptService.parseLocally(
            paragraph: "“谁在外面？”",
            previousDialogueRole: .female,
            protagonistRole: .female
        )
        XCTAssertEqual(quoteLeadingFemale.count, 1)
        XCTAssertEqual(quoteLeadingFemale[0].role, .female)

        let compactWithProtagonist = """
        {"_p":"f","3":"f","5":"mf"}
        """
        let parsed = DialogueScriptService.parseCompactRoleResponse(from: compactWithProtagonist)
        XCTAssertEqual(parsed.protagonist, .female)
        XCTAssertEqual(parsed.roles[3], [.female])
        XCTAssertEqual(parsed.roles[5], [.male, .female])

        // Quoted nouns / terms / sound effects inside narration must stay .narration
        let nounPara = DialogueScriptService.parseLocally(paragraph: "他被称为“剑圣”，只听“咔嚓”一声，所谓的“灵气复苏”开始了。")
        XCTAssertEqual(nounPara.count, 1)
        XCTAssertEqual(nounPara[0].role, .narration)

        // Real dialogue with speech verb + punctuation still switches voice
        let realDialogue = DialogueScriptService.parseLocally(paragraph: "他笑道：“剑圣！”")
        XCTAssertEqual(realDialogue.count, 2)
        XCTAssertEqual(realDialogue[0].role, .narration)
        XCTAssertEqual(realDialogue[1].role, .male)
    }

    @MainActor
    func testTTSEngineFallbackOrderWithAzureLastResort() {
        XCTAssertEqual(
            TTSPlaybackManager.fallbackOrder(for: .edgeServer, hasEdgeServer: true, hasAzure: true),
            [.edgeServer, .azure]
        )
        XCTAssertEqual(
            TTSPlaybackManager.fallbackOrder(for: .edgeDirect, hasEdgeServer: true, hasAzure: true),
            [.edgeDirect, .edgeServer, .azure]
        )
        XCTAssertEqual(
            TTSPlaybackManager.fallbackOrder(for: .edgeDirect, hasEdgeServer: false, hasAzure: true),
            [.edgeDirect, .azure]
        )
        XCTAssertEqual(
            TTSPlaybackManager.fallbackOrder(for: .customHTTP, hasEdgeServer: true, hasAzure: true),
            [.customHTTP, .edgeServer, .azure]
        )
        XCTAssertEqual(
            TTSPlaybackManager.fallbackOrder(for: .azure, hasEdgeServer: true, hasAzure: true),
            [.azure]
        )
    }

    func testUnformattedChapterAutoParagraphReformatting() {
        let wallOfText = String(repeating: "夜色渐深，林动推开房门走进院子，四周一片寂静，只有风吹过树梢发出沙沙声响。", count: 5)
            + "“谁在那里？”"
            + String(repeating: "少女握紧长剑，目光警惕地扫过黑暗的角落，心中暗自戒备不敢有丝毫大意。", count: 4)
        let formatted = LegadoSourceEngine.splitIntoParagraphs(wallOfText)
        XCTAssertGreaterThanOrEqual(formatted.count, 3)
        XCTAssertTrue(formatted.allSatisfy { $0.count <= 260 })
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}
