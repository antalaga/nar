import XCTest
import AppKit
import PDFKit
@testable import NarCore

final class AIConnectionTests:XCTestCase {
    private func json(_ text:String) -> Data { Data(text.utf8) }

    func testOpenRouterModelsReadPricesVisionAndSkipImageOnlyModels() throws {
        let models=try AIModelCatalog.parseOpenRouter(json("""
        {"data":[
          {"id":"anthropic/claude-sonnet-5.5","name":"Claude Sonnet 5.5","context_length":1000000,"pricing":{"prompt":"0.000002","completion":"0.00001"},"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]}},
          {"id":"meta/free-model:free","name":"Free","context_length":8192,"pricing":{"prompt":"0","completion":"0"},"architecture":{"input_modalities":["text"],"output_modalities":["text"]}},
          {"id":"openrouter/auto","pricing":{"prompt":"-1","completion":"-1"}},
          {"id":"x/image-maker","architecture":{"input_modalities":["text"],"output_modalities":["image"]}}
        ]}
        """))
        XCTAssertEqual(models.map(\.id),["anthropic/claude-sonnet-5.5","meta/free-model:free","openrouter/auto"])
        XCTAssertEqual(models[0].inputPrice ?? 0,2,accuracy:0.0001)
        XCTAssertEqual(models[0].outputPrice ?? 0,10,accuracy:0.0001)
        XCTAssertTrue(models[0].vision)
        XCTAssertTrue(models[1].isFree)
        XCTAssertFalse(models[1].vision)
        XCTAssertNil(models[2].inputPrice)
        XCTAssertEqual(AIModelCatalog.recommended(.openRouter,in:models)?.id,"anthropic/claude-sonnet-5.5")
    }

    func testOpenAIListKeepsOnlyChatModelsAndPicksNewestGPT() throws {
        let models=try AIModelCatalog.parseOpenAI(json("""
        {"data":[{"id":"gpt-4o","created":1},{"id":"text-embedding-3-large","created":2},{"id":"gpt-5.1","created":5},{"id":"gpt-5","created":4},
                 {"id":"whisper-1","created":3},{"id":"o3-mini","created":3},{"id":"gpt-4o-realtime-preview","created":6},{"id":"dall-e-3","created":1}]}
        """))
        XCTAssertEqual(Set(models.map(\.id)),["gpt-4o","gpt-5.1","gpt-5","o3-mini"])
        XCTAssertEqual(AIModelCatalog.recommended(.openAI,in:models)?.id,"gpt-5.1")
        XCTAssertFalse(models.first { $0.id == "o3-mini" }!.vision)
    }

    func testAnthropicListReadsLimitsAndPicksOpus() throws {
        let models=try AIModelCatalog.parseAnthropic(json("""
        {"data":[{"id":"claude-sonnet-5-5","display_name":"Claude Sonnet 5.5","max_input_tokens":1000000,"max_tokens":128000,"capabilities":{"image_input":{"supported":true}}},
                 {"id":"claude-opus-5-5","display_name":"Claude Opus 5.5","max_input_tokens":1000000,"max_tokens":128000,"capabilities":{"image_input":{"supported":true}}}]}
        """))
        XCTAssertEqual(models.count,2)
        XCTAssertEqual(models[0].contextLength,1_000_000)
        XCTAssertEqual(models[0].maxOutput,128_000)
        XCTAssertEqual(AIModelCatalog.recommended(.anthropic,in:models)?.id,"claude-opus-5-5")
    }

    func testGeminiListDropsNonChatModelsAndPicksNewestFlash() throws {
        let models=try AIModelCatalog.parseGemini(json("""
        {"models":[{"name":"models/gemini-2.0-flash","displayName":"Gemini 2.0 Flash","inputTokenLimit":1048576,"supportedGenerationMethods":["generateContent"]},
                   {"name":"models/gemini-2.5-flash","displayName":"Gemini 2.5 Flash","inputTokenLimit":1048576,"supportedGenerationMethods":["generateContent"]},
                   {"name":"models/gemini-2.5-pro","supportedGenerationMethods":["generateContent"]},
                   {"name":"models/text-embedding-004","supportedGenerationMethods":["embedContent"]},
                   {"name":"models/gemini-2.5-flash-preview-tts","supportedGenerationMethods":["generateContent"]}]}
        """))
        XCTAssertEqual(models.map(\.id),["gemini-2.0-flash","gemini-2.5-flash","gemini-2.5-pro"])
        XCTAssertEqual(AIModelCatalog.recommended(.gemini,in:models)?.id,"gemini-2.5-flash")
    }

    func testOllamaShowSetsVisionAndContext() throws {
        let base=try AIModelCatalog.parseOllamaTags(json(#"{"models":[{"name":"llama3.2:latest","model":"llama3.2:latest"},{"name":"nomic-embed-text","model":"nomic-embed-text"}]}"#))
        XCTAssertEqual(base.map(\.id),["llama3.2:latest"])
        XCTAssertTrue(base[0].isFree)
        let shown=AIModelCatalog.applyOllamaShow(json(#"{"capabilities":["completion","vision"],"model_info":{"llama.context_length":131072}}"#),to:base[0])
        XCTAssertTrue(shown.vision)
        XCTAssertEqual(shown.contextLength,131_072)
    }

    func testStreamLinesFromBothFormats() {
        XCTAssertEqual(AIChat.parse(line:#"data: {"choices":[{"delta":{"content":"Hi"}}]}"#,format:.chat),[.text("Hi")])
        XCTAssertEqual(AIChat.parse(line:"data: [DONE]",format:.chat),[.done])
        XCTAssertEqual(AIChat.parse(line:": OPENROUTER PROCESSING",format:.chat),[])
        XCTAssertEqual(AIChat.parse(line:#"data: {"error":{"message":"Rate limited"}}"#,format:.chat),[.failure("Rate limited")])
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hello"}}"#,format:.anthropic),[.text("Hello")])
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":""}}"#,format:.anthropic),[])
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"message_stop"}"#,format:.anthropic),[.done])
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"message_delta","delta":{"stop_reason":"refusal"}}"#,format:.anthropic),[.failure(AIError.refused.errorDescription!)])
        XCTAssertEqual(AIChat.errorMessage(json(#"[{"error":{"message":"API key not valid"}}]"#),status:400),"API key not valid")
    }

    func testRequestsPutKeysAndImagesWhereEachProviderExpects() throws {
        let image=AIImage(name:"a.jpg",data:Data([1,2,3]))
        let messages=[AIChatMessage(role:.user,text:"What is this?",images:[image])]
        let claude=try AIChat.request(AIConnection(kind:.anthropic,baseURL:URL(string:"https://api.anthropic.com/v1")!,key:"k",model:AIModel(id:"claude-opus-5-5",maxOutput:128_000)),system:"S",messages:messages)
        XCTAssertEqual(claude.url?.absoluteString,"https://api.anthropic.com/v1/messages")
        XCTAssertEqual(claude.value(forHTTPHeaderField:"x-api-key"),"k")
        XCTAssertEqual(claude.value(forHTTPHeaderField:"anthropic-beta"),"server-side-fallback-2026-07-01")
        let claudeBody=try XCTUnwrap(JSONSerialization.jsonObject(with:claude.httpBody!) as? [String:Any])
        XCTAssertEqual(claudeBody["max_tokens"] as? Int,64_000)
        XCTAssertEqual(claudeBody["fallbacks"] as? String,"default")
        XCTAssertEqual(((claudeBody["messages"] as? [[String:Any]])?.first?["content"] as? [[String:Any]])?.first?["type"] as? String,"image")

        let gemini=try AIChat.request(AIConnection(kind:.gemini,baseURL:URL(string:"https://generativelanguage.googleapis.com/v1beta")!,key:"g",model:AIModel(id:"gemini-2.5-flash")),system:"S",messages:[AIChatMessage(role:.user,text:"Hi")])
        XCTAssertEqual(gemini.url?.absoluteString,"https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
        XCTAssertEqual(gemini.value(forHTTPHeaderField:"x-goog-api-key"),"g")
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:gemini.httpBody!) as? [String:Any])
        let sent=try XCTUnwrap(body["messages"] as? [[String:Any]])
        XCTAssertEqual(sent.first?["role"] as? String,"system")
        XCTAssertEqual(sent.last?["content"] as? String,"Hi")

        let ollama=try AIChat.request(AIConnection(kind:.ollama,baseURL:URL(string:"http://127.0.0.1:11434")!,key:nil,model:AIModel(id:"llama3.2")),system:"S",messages:messages)
        XCTAssertEqual(ollama.url?.absoluteString,"http://127.0.0.1:11434/v1/chat/completions")
        XCTAssertNil(ollama.value(forHTTPHeaderField:"Authorization"))
    }

    func testActionTagsBecomeButtonsAndAreHiddenFromText() {
        let answer="""
        This is a Word file.
        <nar-action>{"action":"convert","format":"PDF","files":["Report.docx"]}</nar-action>
        <nar-action>{"action":"rename","files":["Report.docx"],"name":"Q3 Report"}</nar-action>
        <nar-action>{"action":"tool","tool":"compress"}</nar-action>
        <nar-action>{"action":"explode"}</nar-action>
        Anything else?
        """
        let split=AIActionParser.split(answer)
        XCTAssertEqual(split.text,"This is a Word file.\nAnything else?")
        XCTAssertEqual(split.actions.count,3)
        XCTAssertEqual(split.actions[0],AIActionSuggestion(kind:.convert,files:["Report.docx"],format:"pdf"))
        XCTAssertEqual(split.actions[1].name,"Q3 Report")
        XCTAssertEqual(split.actions[2].tool,.compress)
        XCTAssertEqual(AIActionParser.split("Sure.\n<nar-ac").text,"Sure.")
        XCTAssertEqual(AIActionParser.split(#"Sure. <nar-action>{"action":"rev"#).text,"Sure.")
    }

    func testRenamedNameKeepsExtensionAndRefusesPaths() {
        let file=URL(fileURLWithPath:"/tmp/Report.docx")
        XCTAssertEqual(AIActionParser.renamedName("Q3 Report",original:file),"Q3 Report.docx")
        XCTAssertEqual(AIActionParser.renamedName("Q3 Report.DOCX",original:file),"Q3 Report.DOCX")
        XCTAssertNil(AIActionParser.renamedName("../evil.docx",original:file))
        XCTAssertNil(AIActionParser.renamedName(".hidden",original:file))
        XCTAssertNil(AIActionParser.renamedName("  ",original:file))
    }

    func testContextReadsFolderTextAndCutsLongText() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("nar-ai-\(UUID().uuidString)")
        let folder=root.appendingPathComponent("Notes")
        try FileManager.default.createDirectory(at:folder.appendingPathComponent("Inner"),withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        try "Buy milk".write(to:folder.appendingPathComponent("todo.txt"),atomically:true,encoding:.utf8)
        try "# Plan\nShip it".write(to:folder.appendingPathComponent("Inner/plan.md"),atomically:true,encoding:.utf8)
        let long=root.appendingPathComponent("long.txt")
        try String(repeating:"word ",count:20_000).write(to:long,atomically:true,encoding:.utf8)

        let folderContext=await AIFileContextBuilder.build([folder],budget:50_000,images:false)
        XCTAssertEqual(folderContext.subject,.folder)
        XCTAssertTrue(folderContext.text.contains("Notes/Inner/plan.md"))
        XCTAssertTrue(folderContext.text.contains("Buy milk"))
        XCTAssertTrue(folderContext.text.contains("Ship it"))
        XCTAssertNotNil(folderContext.files["Notes/todo.txt"])
        XCTAssertFalse(folderContext.truncated)

        let longContext=await AIFileContextBuilder.build([long],budget:5_000,images:false)
        XCTAssertTrue(longContext.truncated)
        XCTAssertTrue(longContext.text.contains("Nar cut the text here"))
        XCTAssertLessThan(longContext.text.count,7_000)
        XCTAssertEqual(longContext.subject,.file(.document))
    }

    func testThinkingSupportIsReadAndSentOnlyToModelsThatTakeIt() throws {
        let router=try AIModelCatalog.parseOpenRouter(json("""
        {"data":[{"id":"deepseek/v4","supported_parameters":["reasoning","tools"]},{"id":"meta/old","supported_parameters":["tools"]}]}
        """))
        XCTAssertEqual(router.map(\.supportsThinking),[true,false])
        let openAI=try AIModelCatalog.parseOpenAI(json(#"{"data":[{"id":"gpt-5.1"},{"id":"gpt-5-chat-latest"},{"id":"gpt-4o"},{"id":"o3"}]}"#))
        XCTAssertEqual(Dictionary(uniqueKeysWithValues:openAI.map { ($0.id,$0.supportsThinking) }),["gpt-5.1":true,"gpt-5-chat-latest":false,"gpt-4o":false,"o3":true])
        let claude=try AIModelCatalog.parseAnthropic(json(#"{"data":[{"id":"claude-opus-5-5","capabilities":{"effort":{"supported":true}}},{"id":"claude-haiku-4-5","capabilities":{"effort":{"supported":false}}}]}"#))
        XCTAssertEqual(claude.map(\.supportsThinking),[true,false])
        let gemini=try AIModelCatalog.parseGemini(json(#"{"models":[{"name":"models/gemini-2.0-flash","supportedGenerationMethods":["generateContent"]},{"name":"models/gemini-2.5-pro","supportedGenerationMethods":["generateContent"]}]}"#))
        XCTAssertEqual(gemini.map(\.supportsThinking),[false,true])

        func body(_ kind:AIProviderKind,_ model:AIModel) throws -> [String:Any] {
            let request=try AIChat.request(AIConnection(kind:kind,baseURL:URL(string:"https://example.com/v1")!,key:"k",model:model,thinking:.high),system:"S",messages:[AIChatMessage(role:.user,text:"Q")])
            return try XCTUnwrap(JSONSerialization.jsonObject(with:request.httpBody!) as? [String:Any])
        }
        XCTAssertEqual((try body(.openRouter,router[0])["reasoning"] as? [String:String])?["effort"],"high")
        XCTAssertNil(try body(.openRouter,router[1])["reasoning"])
        XCTAssertEqual(try body(.openAI,AIModel(id:"o3",thinking:true))["reasoning_effort"] as? String,"high")
        XCTAssertEqual((try body(.anthropic,claude[0])["output_config"] as? [String:String])?["effort"],"high")
        XCTAssertNil(try body(.anthropic,claude[1])["output_config"])
    }

    func testUnknownFilesAreOpenedAsFarAsPossible() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("nar-ai-probe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        // A gzip-compressed JSON export, like an unencrypted Raycast config.
        let json=root.appendingPathComponent("settings.json")
        try #"{"hotkey":"cmd+space","extensions":["clipboard"]}"#.write(to:json,atomically:true,encoding:.utf8)
        let packed=root.appendingPathComponent("Export.rayconfig")
        XCTAssertNotNil(AIFileText.run("/bin/sh",["-c","/usr/bin/gzip -c '\(json.path)' > '\(packed.path)'"]) ?? Data([1]))
        let gzip=try XCTUnwrap(AIFileText.probe(packed))
        XCTAssertTrue(gzip.title.contains("gzip"))
        XCTAssertTrue(gzip.body.contains("cmd+space"))
        // A password-encrypted file says so instead of showing noise.
        let locked=root.appendingPathComponent("Locked.rayconfig")
        try (Data("Salted__".utf8)+Data((0..<512).map { _ in UInt8.random(in:0...255) })).write(to:locked)
        XCTAssertTrue(try XCTUnwrap(AIFileText.probe(locked)).title.contains("encrypted"))
        // Random-looking data names its format tag and is not sent as noise.
        let export=root.appendingPathComponent("Raycast.rayconfig")
        try (Data("RAYCFG3".utf8)+Data((0..<65_536).map { _ in UInt8.random(in:0...255) })).write(to:export)
        let random=try XCTUnwrap(AIFileText.probe(export))
        XCTAssertTrue(random.title.contains("encrypted or compressed"))
        XCTAssertTrue(random.title.contains("RAYCFG3"))
        XCTAssertTrue(random.body.isEmpty)
        // Any other binary file gives its readable fragments.
        let binary=root.appendingPathComponent("blob.bin")
        try (Data([0,1,2,3])+Data("sample-text=ABCDEF123456".utf8)+Data([0,0,9,0])+Data("owner name: Test Person".utf8)+Data([0])).write(to:binary)
        let fragments=try XCTUnwrap(AIFileText.probe(binary))
        XCTAssertTrue(fragments.body.contains("sample-text=ABCDEF123456"))
        XCTAssertTrue(fragments.body.contains("owner name: Test Person"))
        // A database lists its tables and first rows.
        let database=root.appendingPathComponent("notes.db")
        _=AIFileText.run("/usr/bin/sqlite3",[database.path,"CREATE TABLE notes(title TEXT); INSERT INTO notes VALUES('Buy milk');"])
        let sqlite=try XCTUnwrap(AIFileText.probe(database))
        XCTAssertTrue(sqlite.body.contains("notes"))
        XCTAssertTrue(sqlite.body.contains("Buy milk"))
    }

    func testWebSearchRequestsUseEachServicesFormat() throws {
        let question=[AIChatMessage(role:.user,text:"Q",images:[AIImage(name:"a.jpg",data:Data([1,2]))])]
        func make(_ kind:AIProviderKind,_ base:String,_ model:String,search:Bool=true) throws -> (URLRequest,[String:Any]) {
            let request=try AIChat.request(AIConnection(kind:kind,baseURL:URL(string:base)!,key:"k",model:AIModel(id:model),webSearch:search),system:"S",messages:question)
            return (request,try XCTUnwrap(JSONSerialization.jsonObject(with:request.httpBody!) as? [String:Any]))
        }
        let (routerRequest,router)=try make(.openRouter,"https://openrouter.ai/api/v1","deepseek/v4")
        XCTAssertEqual(routerRequest.url?.absoluteString,"https://openrouter.ai/api/v1/chat/completions")
        XCTAssertEqual((router["plugins"] as? [[String:String]])?.first?["id"],"web")
        XCTAssertNil(try make(.openRouter,"https://openrouter.ai/api/v1","deepseek/v4",search:false).1["plugins"])

        let opus=try make(.anthropic,"https://api.anthropic.com/v1","claude-opus-5-5").1
        XCTAssertEqual((opus["tools"] as? [[String:Any]])?.first?["type"] as? String,"web_search_20260209")
        let haiku=try make(.anthropic,"https://api.anthropic.com/v1","claude-haiku-4-5").1
        XCTAssertEqual((haiku["tools"] as? [[String:Any]])?.first?["type"] as? String,"web_search_20250305")

        let (openAIRequest,openAI)=try make(.openAI,"https://api.openai.com/v1","gpt-5.1")
        XCTAssertEqual(openAIRequest.url?.absoluteString,"https://api.openai.com/v1/responses")
        XCTAssertEqual(openAI["instructions"] as? String,"S")
        XCTAssertEqual((openAI["tools"] as? [[String:String]])?.first?["type"],"web_search")
        let parts=try XCTUnwrap(((openAI["input"] as? [[String:Any]])?.first?["content"]) as? [[String:Any]])
        XCTAssertEqual(parts.map { $0["type"] as? String },["input_text","input_image"])
        XCTAssertEqual(try make(.openAI,"https://api.openai.com/v1","gpt-5.1",search:false).0.url?.lastPathComponent,"completions")

        let (geminiRequest,gemini)=try make(.gemini,"https://generativelanguage.googleapis.com/v1beta","gemini-2.5-flash")
        XCTAssertEqual(geminiRequest.url?.absoluteString,"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:streamGenerateContent?alt=sse")
        XCTAssertEqual(geminiRequest.value(forHTTPHeaderField:"x-goog-api-key"),"k")
        XCTAssertNotNil((gemini["tools"] as? [[String:Any]])?.first?["google_search"])
        XCTAssertEqual(((gemini["contents"] as? [[String:Any]])?.first?["parts"] as? [[String:Any]])?.count,2)

        // A local server cannot search: the request stays a plain chat request.
        let (ollamaRequest,ollama)=try make(.ollama,"http://127.0.0.1:11434","llama3.2")
        XCTAssertEqual(ollamaRequest.url?.path,"/v1/chat/completions")
        XCTAssertNil(ollama["plugins"]);XCTAssertNil(ollama["tools"])
    }

    func testWebSearchStreamsGiveTextSourcesAndSearching() {
        let page=AISource(title:"Adile Naşit",url:URL(string:"https://tr.wikipedia.org/wiki/Adile_Na%C5%9Fit")!)
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"content_block_start","index":1,"content_block":{"type":"server_tool_use","id":"s1","name":"web_search"}}"#,format:.anthropic),[.searching])
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"content_block_delta","index":2,"delta":{"type":"citations_delta","citation":{"type":"web_search_result_location","url":"https://tr.wikipedia.org/wiki/Adile_Na%C5%9Fit","title":"Adile Naşit","cited_text":"..."}}}"#,format:.anthropic),[.source(page)])
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"response.web_search_call.searching","item_id":"ws"}"#,format:.responses),[.searching])
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"response.output_text.delta","delta":"She"}"#,format:.responses),[.text("She")])
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"response.output_text.annotation.added","annotation":{"type":"url_citation","url":"https://tr.wikipedia.org/wiki/Adile_Na%C5%9Fit","title":"Adile Naşit"}}"#,format:.responses),[.source(page)])
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"response.completed","response":{}}"#,format:.responses),[.done])
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"response.failed","response":{"error":{"message":"Tool not supported"}}}"#,format:.responses),[.failure("Tool not supported")])
        XCTAssertEqual(AIChat.parse(line:#"data: {"candidates":[{"content":{"parts":[{"text":"plan","thought":true},{"text":"An actress."}]},"groundingMetadata":{"groundingChunks":[{"web":{"uri":"https://example.com/a","title":"example.com"}},{"web":{"uri":"https://example.org/b","title":"b"}}]}}]}"#,format:.gemini).count,3)
        XCTAssertEqual(AIChat.parse(line:#"data: {"candidates":[{"content":{"parts":[{"text":"plan","thought":true},{"text":"An actress."}]}}]}"#,format:.gemini),[.text("An actress.")])
        XCTAssertEqual(AIChat.parse(line:#"data: {"choices":[{"delta":{"annotations":[{"type":"url_citation","url_citation":{"url":"https://tr.wikipedia.org/wiki/Adile_Na%C5%9Fit","title":"Adile Naşit"}}]}}]}"#,format:.chat),[.source(page)])
        XCTAssertEqual(page.site,"tr.wikipedia.org")
    }

    func testSearchWordsStepAndUsedSources() throws {
        // The search words request is a short, non-streamed chat request without the search add-on.
        let connection=AIConnection(kind:.openRouter,baseURL:URL(string:"https://openrouter.ai/api/v1")!,key:"k",model:AIModel(id:"deepseek/v4",thinking:true),thinking:.high,webSearch:true)
        let request=try AIChat.searchWordsRequest(connection,brief:"Last question: who is she?",images:[])
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:request.httpBody!) as? [String:Any])
        XCTAssertEqual(body["stream"] as? Bool,false)
        XCTAssertNil(body["plugins"])
        XCTAssertEqual((body["reasoning"] as? [String:Any])?["effort"] as? String,"low")
        XCTAssertEqual((body["reasoning"] as? [String:Any])?["exclude"] as? Bool,true)
        XCTAssertEqual(AIChat.cleanSearchWords("Search query: \"Adile Naşit Google Doodle\"\nmore"),"Adile Naşit Google Doodle")
        XCTAssertNil(AIChat.cleanSearchWords("NONE"))
        XCTAssertNil(AIChat.cleanSearchWords("  \n"))

        // The tag is hidden, also while it streams, and keeps only the pages the answer used.
        XCTAssertEqual(AISourceTag.split("She is an actress.\n<nar-sou").text,"She is an actress.")
        let done=AISourceTag.split("She is an actress.\n<nar-sources>https://tr.wikipedia.org/wiki/Adile_Naşit</nar-sources>")
        XCTAssertEqual(done.text,"She is an actress.")
        XCTAssertEqual(done.used,["https://tr.wikipedia.org/wiki/Adile_Naşit"])
        XCTAssertNil(AISourceTag.split("No tag here < 5").used)
        XCTAssertEqual(AISourceTag.split("No tag here < 5").text,"No tag here < 5")
        let pages=[AISource(title:"A",url:URL(string:"https://dictionary.cambridge.org/x")!),AISource(title:"B",url:URL(string:"https://www.sabah.com.tr/adile-nasit")!)]
        XCTAssertEqual(AISourceTag.filter(pages,used:["https://sabah.com.tr/adile-nasit/"]).map(\.title),["B"])
        XCTAssertEqual(AISourceTag.filter(pages,used:["sabah.com.tr"]).map(\.title),["B"])
        XCTAssertEqual(AISourceTag.filter(pages,used:[]),[])
    }

    func testFileDetailsIncludeDownloadAddress() throws {
        let file=FileManager.default.temporaryDirectory.appendingPathComponent("nar-where-\(UUID().uuidString).jpg")
        try Data([0xff,0xd8,0xff]).write(to:file)
        defer { try? FileManager.default.removeItem(at:file) }
        let list=try PropertyListSerialization.data(fromPropertyList:["https://www.sabah.com.tr/galeri/adile-nasit-google-doodle","https://www.sabah.com.tr/"],format:.binary,options:0)
        let result=list.withUnsafeBytes { setxattr(file.path,"com.apple.metadata:kMDItemWhereFroms",$0.baseAddress,list.count,0,0) }
        XCTAssertEqual(result,0)
        XCTAssertTrue(AIFileText.details(file).contains("Downloaded from: https://www.sabah.com.tr/galeri/adile-nasit-google-doodle"))
    }

    func testKeysAreKeptInAnOwnerOnlyFile() throws {
        let saved=AIKeyStore.folder
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("nar-keys-\(UUID().uuidString)",isDirectory:true)
        AIKeyStore.folder=folder
        defer { AIKeyStore.folder=saved;try? FileManager.default.removeItem(at:folder) }
        let account="test-\(UUID().uuidString)"
        XCTAssertNil(AIKeyStore.key(for:account))
        try AIKeyStore.save("sk-or-123",for:account)
        try AIKeyStore.save("sk-ant-456",for:account+"-b")
        XCTAssertEqual(AIKeyStore.key(for:account),"sk-or-123")
        let permissions=try FileManager.default.attributesOfItem(atPath:AIKeyStore.file.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions,0o600)
        AIKeyStore.remove(for:account)
        XCTAssertNil(AIKeyStore.key(for:account))
        XCTAssertEqual(AIKeyStore.key(for:account+"-b"),"sk-ant-456")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:folder.path),["AI Keys.json"])
    }

    func testFirecrawlSearchRequestAndResults() throws {
        let request=try FirecrawlSearch.searchRequest("Adile Naşit Google Doodle",key:"fc-123",limit:4)
        XCTAssertEqual(request.url?.absoluteString,"https://api.firecrawl.dev/v2/search")
        XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fc-123")
        let body=try XCTUnwrap(JSONSerialization.jsonObject(with:request.httpBody!) as? [String:Any])
        XCTAssertEqual(body["query"] as? String,"Adile Naşit Google Doodle")
        XCTAssertEqual(body["limit"] as? Int,4)
        XCTAssertEqual(body["domainTools"] as? Bool,false)
        XCTAssertEqual(((body["scrapeOptions"] as? [String:Any])?["formats"] as? [[String:String]])?.first?["type"],"markdown")

        let answer=json("""
        {"success":true,"data":{"web":[
          {"title":"Adile Naşit'in 86. doğum günü","url":"https://www.sabah.com.tr/a","description":"Google Doodle","markdown":"\(String(repeating:"x",count:5000))"},
          {"title":"","url":"https://example.com/b","description":"Short description only"},
          {"title":"Again","url":"https://www.sabah.com.tr/a","markdown":"duplicate"},
          {"title":"Bad","url":"ftp://example.com/c","markdown":"no"}
        ]}}
        """)
        let results=FirecrawlSearch.parseResults(answer)
        XCTAssertEqual(results.count,2)
        XCTAssertEqual(results[0].title,"Adile Naşit'in 86. doğum günü")
        XCTAssertTrue(results[0].text.hasSuffix(" […]"))
        XCTAssertLessThan(results[0].text.count,4_100)
        XCTAssertEqual(results[1].title,"example.com")
        XCTAssertEqual(results[1].text,"Short description only")
        XCTAssertTrue(FirecrawlSearch.promptText(results).hasPrefix("[1] Adile Naşit'in 86. doğum günü\nhttps://www.sabah.com.tr/a\n"))
        XCTAssertEqual(FirecrawlSearch.parseCredits(json(#"{"success":true,"data":{"remainingCredits":4321,"planCredits":5000}}"#)),4321)
        XCTAssertNil(FirecrawlSearch.parseCredits(json(#"{"success":true}"#)))
    }

    func testDeleteAndOrderedActionsAreRead() {
        let split=AIActionParser.split("""
        Renaming it to Photos 2024.
        <nar-action>{"action":"rename","name":"Photos 2024","now":true}</nar-action>
        <nar-action>{"action":"delete","files":["old.txt"]}</nar-action>
        """)
        XCTAssertEqual(split.text,"Renaming it to Photos 2024.")
        XCTAssertEqual(split.actions.map(\.kind),[.rename,.trash])
        XCTAssertEqual(split.actions[0].now,true)
        XCTAssertEqual(split.actions[0].files,[])
        XCTAssertEqual(split.actions[1].now,false)
        XCTAssertEqual(split.actions[1].files,["old.txt"])
    }

    func testPlanPDFsAreSentAsPictures() async throws {
        // A one-page PDF that is a picture with no text, like a scanned or drawn floor plan.
        let image=NSImage(size:NSSize(width:842,height:595),flipped:false) { rect in
            NSColor.white.setFill();rect.fill()
            NSColor.black.setStroke();NSBezierPath(rect:rect.insetBy(dx:60,dy:60)).stroke()
            return true
        }
        let file=FileManager.default.temporaryDirectory.appendingPathComponent("nar-plan-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at:file) }
        let document=PDFDocument();document.insert(try XCTUnwrap(PDFPage(image:image)),at:0)
        XCTAssertTrue(document.write(to:file))
        XCTAssertTrue(AIFileText.pdfIsVisual(file))
        let pictures=AIFileText.pdfPagePictures(file,limit:4)
        XCTAssertEqual(pictures.count,1)
        XCTAssertEqual(Array(pictures[0].prefix(2)),[0xff,0xd8])
        let context=await AIFileContextBuilder.build([file],budget:20_000,images:true)
        XCTAssertEqual(context.images.count,1)
        XCTAssertTrue(context.text.contains("attached page 1 of this PDF as picture"))
        XCTAssertTrue(context.text.contains("Page size:"))
        let blind=await AIFileContextBuilder.build([file],budget:20_000,images:false)
        XCTAssertTrue(blind.images.isEmpty)
    }

    /// A plan keeps its numbers and labels in the drawing, not in the text layer: the model must get them as text.
    func testPlanPDFsGiveTheNumbersDrawnInThePicture() async throws {
        let image=NSImage(size:NSSize(width:842,height:595),flipped:false) { rect in
            NSColor.white.setFill();rect.fill()
            let attributes:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:30),.foregroundColor:NSColor.black]
            ("Cocina 7,14 m2" as NSString).draw(at:NSPoint(x:70,y:430),withAttributes:attributes)
            ("Salon 16,99 m2" as NSString).draw(at:NSPoint(x:380,y:430),withAttributes:attributes)
            ("Dormitorio 11,01 m2" as NSString).draw(at:NSPoint(x:380,y:270),withAttributes:attributes)
            return true
        }
        let file=FileManager.default.temporaryDirectory.appendingPathComponent("nar-plan-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at:file) }
        let document=PDFDocument();document.insert(try XCTUnwrap(PDFPage(image:image)),at:0)
        XCTAssertTrue(document.write(to:file))
        XCTAssertNil(AIFileText.pdfText(file),"the labels are drawn as shapes, so the text layer is empty")
        let context=await AIFileContextBuilder.build([file],budget:20_000,images:true)
        XCTAssertEqual(context.images.count,1)
        XCTAssertTrue(context.text.contains("Cocina"),context.text)
        XCTAssertTrue(context.text.contains("16"),context.text)
        // A model without vision gets the same numbers, as text.
        let blind=await AIFileContextBuilder.build([file],budget:20_000,images:false)
        XCTAssertTrue(blind.images.isEmpty)
        XCTAssertTrue(blind.text.contains("Cocina"),blind.text)
    }

    func testPictureTextDropsWhatTheTextLayerAlreadySays() {
        let read="Baño\n≈5,0 m²\nCocina 7,14 m²\n10.93 m\n00"
        let fresh=AIFileText.withoutRepeats(read,of: "Baño añadido. Medidas interiores estimadas: ≈5,0 m²")
        XCTAssertEqual(fresh,"Cocina 7,14 m²\n10.93 m\n00")
        XCTAssertFalse(AIFileText.isUseful("00"))
        XCTAssertTrue(AIFileText.isUseful("5.92m"))
    }
}
