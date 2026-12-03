import XCTest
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
        XCTAssertEqual(AIChat.parse(line:#"data: {"choices":[{"delta":{"content":"Hi"}}]}"#,anthropic:false),.text("Hi"))
        XCTAssertEqual(AIChat.parse(line:"data: [DONE]",anthropic:false),.done)
        XCTAssertNil(AIChat.parse(line:": OPENROUTER PROCESSING",anthropic:false))
        XCTAssertEqual(AIChat.parse(line:#"data: {"error":{"message":"Rate limited"}}"#,anthropic:false),.failure("Rate limited"))
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hello"}}"#,anthropic:true),.text("Hello"))
        XCTAssertNil(AIChat.parse(line:#"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":""}}"#,anthropic:true))
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"message_stop"}"#,anthropic:true),.done)
        XCTAssertEqual(AIChat.parse(line:#"data: {"type":"message_delta","delta":{"stop_reason":"refusal"}}"#,anthropic:true),.failure(AIError.refused.errorDescription!))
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
}
