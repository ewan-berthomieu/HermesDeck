import XCTest
@testable import HermesDeckCore

final class CoreTests: XCTestCase {
    func testBrainStatsJSONParsing() {
        let json = #"{"active": 379, "archived": 98, "edges": 4, "by_kind": {"decision": 12, "error_fix": 10, "fact": 143, "infra": 136, "preference": 21, "procedure": 57}}"#
        let stats = DeckParsers.parseBrainStatsJSON(json)
        XCTAssertEqual(stats.active, 379)
        XCTAssertEqual(stats.archived, 98)
        XCTAssertEqual(stats.edges, 4)
        XCTAssertEqual(stats.byKind["procedure"], 57)
        XCTAssertEqual(stats.byKind["fact"], 143)
    }

    func testPowerTelemetryParsingBypass() {
        let sample = """
          |   "ExternalConnected" = Yes
          |   "IsCharging" = No
          |   "CurrentCapacity" = 90
          |   "CycleCount" = 17
          |   "AdapterDetails" = {"Watts"=94,"AdapterVoltage"=20000}
          |   "BatteryData" = {"AppleRawMaxCapacity"=6458,"DesignCapacity"=6195}
          |   "PowerTelemetryData" = {"SystemLoad"=6877,"SystemPowerIn"=6877,"BatteryPower"=0,"SystemVoltageIn"=19996,"SystemCurrentIn"=344}
        """
        let p = DeckParsers.parseAppleSmartBattery(sample)
        XCTAssertTrue(p.valid)
        XCTAssertTrue(p.onAC)
        XCTAssertTrue(p.bypassActive)
        XCTAssertEqual(p.percent, 90)
        XCTAssertEqual(p.cycleCount, 17)
        XCTAssertEqual(p.adapterWatts, 94)
        XCTAssertEqual(p.systemLoadWatts, 6.877, accuracy: 0.01)
        XCTAssertEqual(p.systemPowerInWatts, 6.877, accuracy: 0.01)
        XCTAssertEqual(p.batteryPowerWatts, 0.0, accuracy: 0.01)
        XCTAssertEqual(p.voltageInV, 19.996, accuracy: 0.01)
        XCTAssertEqual(p.currentInA, 0.344, accuracy: 0.01)
        XCTAssertEqual(p.healthPercent, 104)
    }

    func testPowerTelemetryDictParsing() {
        let dictBypass: [String: Any] = [
            "ExternalConnected": true,
            "IsCharging": false,
            "CurrentCapacity": NSNumber(value: 90),
            "CycleCount": NSNumber(value: 17),
            "AdapterDetails": ["Watts": NSNumber(value: 94)],
            "BatteryData": ["AppleRawMaxCapacity": NSNumber(value: 6458), "DesignCapacity": NSNumber(value: 6195)],
            "PowerTelemetryData": [
                "SystemLoad": NSNumber(value: 6877),
                "SystemPowerIn": NSNumber(value: 6877),
                "BatteryPower": NSNumber(value: 0),
                "SystemVoltageIn": NSNumber(value: 19996),
                "SystemCurrentIn": NSNumber(value: 344),
            ],
        ]
        let p = DeckParsers.parseAppleSmartBatteryDict(dictBypass)
        XCTAssertTrue(p.valid)
        XCTAssertTrue(p.bypassActive)
        XCTAssertEqual(p.systemLoadWatts, 6.877, accuracy: 0.01)
        XCTAssertEqual(p.healthPercent, 104)

        let dictDischarge: [String: Any] = [
            "ExternalConnected": false,
            "IsCharging": false,
            "CurrentCapacity": 72,
            "PowerTelemetryData": [
                "SystemLoad": 11500,
                "SystemPowerIn": 0,
                "BatteryPower": Int64(-11500),
            ],
        ]
        let pd = DeckParsers.parseAppleSmartBatteryDict(dictDischarge)
        XCTAssertFalse(pd.onAC)
        XCTAssertFalse(pd.bypassActive)
        XCTAssertEqual(pd.batteryPowerWatts, -11.5, accuracy: 0.01)
    }

    func testPowerPolicyHysteresisAndBoost() {
        let policy = PowerPolicy()
        let onBattMid = PowerInfo(onAC: false, percent: 52, valid: true)
        let stayMid = PowerPolicyEngine.evaluate(
            policy: policy, power: onBattMid, previousBand: .mid,
            isInteractiveActive: false, splashHealthy: true, splashUnloaded: false, autoUnloadedByPolicy: false
        )
        XCTAssertEqual(stayMid.band, .mid)
        XCTAssertEqual(stayMid.gpuShare, 55)

        let boosted = PowerPolicyEngine.evaluate(
            policy: policy, power: onBattMid, previousBand: .mid,
            isInteractiveActive: true, splashHealthy: true, splashUnloaded: false, autoUnloadedByPolicy: false
        )
        XCTAssertEqual(boosted.gpuShare, 70)

        let critical = PowerInfo(onAC: false, percent: 14, valid: true)
        let unload = PowerPolicyEngine.evaluate(
            policy: policy, power: critical, previousBand: .low,
            isInteractiveActive: false, splashHealthy: true, splashUnloaded: false, autoUnloadedByPolicy: false
        )
        XCTAssertTrue(unload.shouldUnload)
    }

    func testAppConfigBackwardsCompatibility() throws {
        let legacyJSON = #"{"splashURL":"http://127.0.0.1:8000","splashLaunchAgent":"com.test.splash","hermesAppPath":"/Applications/Hermes.app","webAppURL":""}"#
        let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.appearanceMode, .system)
        XCTAssertEqual(decoded.glassStyle, .system)
        XCTAssertEqual(decoded.accentStyle, .system)
        XCTAssertTrue(decoded.ambientBackdrop)
        XCTAssertEqual(decoded.inferenceEngine, .auto)
        XCTAssertEqual(decoded.splashLaunchAgent, "com.test.splash")
    }

    func testBrainDatabaseNoTruncationAndFTS5() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("hd_test_\(UUID().uuidString)")
        let dbPath = tmpDir.appendingPathComponent("brain.db").path
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let db = BrainDatabase(dbPath: dbPath)
        db.ensureSchema()

        // Insert 65 facts + 15 preferences (more than old 60 limit!)
        for i in 1...15 {
            XCTAssertNotNil(db.remember(content: "Pref \(i): dark mode preferred", kind: "preference", subject: "Preference \(i)", tags: "ui,pref", importance: 7))
        }
        for i in 1...65 {
            XCTAssertNotNil(db.remember(content: "Fact \(i): swift native sqlite works", kind: "fact", subject: "Fact \(i)", tags: "swift,db", importance: 5))
        }

        let s = db.stats()
        XCTAssertEqual(s.active, 80)
        XCTAssertEqual(s.byKind["preference"], 15)
        XCTAssertEqual(s.byKind["fact"], 65)

        // All 15 preferences MUST be returned even though 65 newer facts exist!
        let prefs = db.listMemories(kind: "preference", limit: 500)
        XCTAssertEqual(prefs.count, 15)

        // FTS5 search with recordAccess
        let hits = db.search(query: "dark mode", kind: "preference", limit: 20, recordAccess: true)
        XCTAssertEqual(hits.count, 15)

        // Fallback LIKE search (punctuation / substring)
        let likeHits = db.search(query: "Pref 12:", kind: nil, limit: 10)
        XCTAssertTrue(likeHits.contains(where: { $0.subject == "Preference 12" }))

        // Forget & link
        XCTAssertTrue(db.forget(id: prefs[0].id))
        XCTAssertTrue(db.link(src: "HermesDeck", rel: "uses", dst: "SQLite"))
        let after = db.stats()
        XCTAssertEqual(after.active, 79)
        XCTAssertEqual(after.archived, 1)
        XCTAssertEqual(after.edges, 1)
    }

    func testMCPMemoryServerProtocol() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("hd_mcp_\(UUID().uuidString)")
        let dbPath = tmpDir.appendingPathComponent("brain.db").path
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let server = MCPMemoryServer(database: BrainDatabase(dbPath: dbPath))

        let initResp = server.handleRequestLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#)
        XCTAssertNotNil(initResp)
        XCTAssertTrue(initResp!.contains("hermesdeck-memory"))

        // Notification must not reply
        XCTAssertNil(server.handleRequestLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))

        let toolsResp = server.handleRequestLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        XCTAssertNotNil(toolsResp)
        XCTAssertTrue(toolsResp!.contains("brain_remember"))
        XCTAssertTrue(toolsResp!.contains("brain_recall"))
        XCTAssertTrue(toolsResp!.contains("brain_stats"))

        let rememberResp = server.handleRequestLine(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"brain_remember","arguments":{"content":"Local AI runs fast on Apple Silicon","kind":"fact","subject":"Apple Silicon","importance":8}}}"#)
        XCTAssertNotNil(rememberResp)
        XCTAssertTrue(rememberResp!.contains("ok"))

        let recallResp = server.handleRequestLine(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"brain_recall","arguments":{"query":"Apple Silicon"}}}"#)
        XCTAssertNotNil(recallResp)
        XCTAssertTrue(recallResp!.contains("Local AI runs fast"))

        let statsResp = server.handleRequestLine(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"brain_stats","arguments":{}}}"#)
        XCTAssertNotNil(statsResp)
        XCTAssertTrue(statsResp!.contains("\\\"active\\\":1") || statsResp!.contains("\"active\":1"))
    }

    func testHermesMCPConfiguratorSafeInstall() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("hd_cfg_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // 1. Existing brain-memory must NOT be overwritten
        let existingPath = tmpDir.appendingPathComponent("existing.yaml").path
        let existingYAML = """
        mcp_servers:
          brain-memory:
            command: /opt/python
            args:
              - brain_memory_mcp.py
        """
        try existingYAML.write(toFile: existingPath, atomically: true, encoding: .utf8)
        XCTAssertEqual(HermesMCPConfigurator.inspect(configPath: existingPath), .alreadyConfigured(serverName: "brain-memory"))
        _ = try HermesMCPConfigurator.installIntoHermesConfig(configPath: existingPath, executablePath: "/Applications/HermesDeck.app/Contents/MacOS/HermesDeck")
        let afterExisting = try String(contentsOfFile: existingPath, encoding: .utf8)
        XCTAssertFalse(afterExisting.contains("hermesdeck-memory"))

        // 2. Fresh config gets hermesdeck-memory cleanly injected
        let cleanPath = tmpDir.appendingPathComponent("clean.yaml").path
        let cleanYAML = """
        model: local
        mcp_servers:
          context7:
            command: context7-mcp
        """
        try cleanYAML.write(toFile: cleanPath, atomically: true, encoding: .utf8)
        XCTAssertEqual(HermesMCPConfigurator.inspect(configPath: cleanPath), .notConfigured)
        _ = try HermesMCPConfigurator.installIntoHermesConfig(configPath: cleanPath, executablePath: "/Applications/HermesDeck.app/Contents/MacOS/HermesDeck")
        XCTAssertEqual(HermesMCPConfigurator.inspect(configPath: cleanPath), .alreadyConfigured(serverName: "hermesdeck-memory"))
        let updated = try String(contentsOfFile: cleanPath, encoding: .utf8)
        XCTAssertTrue(updated.contains("context7:"))
        XCTAssertTrue(updated.contains("--mcp-memory"))
    }

    func testMultiEngineParsers() {
        let splashProm = """
        splash_decode_output_tokens_total 500
        splash_decode_wall_milliseconds_total 2500
        splash_prefill_input_tokens_total 1000
        splash_prefill_wall_milliseconds_total 500
        splash_ttft_p50_milliseconds 180
        splash_itl_p50_milliseconds 5.2
        splash_decode_tokens_per_second 192.4
        splash_prefill_tokens_per_second 2450.0
        splash_gpu_share_percent 85
        """
        let sp = InferenceEngineClient.parseSplashMetrics(splashProm)
        XCTAssertNotNil(sp)
        XCTAssertEqual(sp?.gpuSharePercent, 85)
        XCTAssertEqual(sp?.decodeAvgTokS ?? 0, 192.4, accuracy: 0.1)

        let llamaProm = """
        llamacpp:tokens_predicted_total 320
        llamacpp:prompt_tokens_total 640
        llamacpp:predicted_tokens_seconds 64.0
        llamacpp:prompt_tokens_seconds 320.0
        """
        let ll = InferenceEngineClient.parseLlamaCppMetrics(llamaProm)
        XCTAssertNotNil(ll)
        XCTAssertEqual(ll?.decodeAvgTokS ?? 0, 64.0, accuracy: 0.1)
        XCTAssertEqual(ll?.prefillAvgTokS ?? 0, 320.0, accuracy: 0.1)

        let ollamaPs = Data(#"{"models":[{"name":"qwen3:32b","size_vram":21474836480,"context_length":32768}]}"#.utf8)
        let ol = InferenceEngineClient.parseOllamaPs(ollamaPs)
        XCTAssertEqual(ol?.model, "qwen3:32b")
        XCTAssertEqual(ol?.vramGB ?? 0, 20.0, accuracy: 0.1)
        XCTAssertEqual(ol?.ctxLabel, "32K")

        let lms = Data(#"{"data":[{"id":"qwen-local","state":"loaded","loaded_context_length":65536}]}"#.utf8)
        let lm = InferenceEngineClient.parseLMStudioModels(lms)
        XCTAssertEqual(lm?.model, "qwen-local")
        XCTAssertEqual(lm?.loaded, true)
        XCTAssertEqual(lm?.ctxLabel, "64K")

        let oai = Data(#"{"data":[{"id":"mlx-model","context_length":1048576}]}"#.utf8)
        let oa = InferenceEngineClient.parseOpenAIModels(oai)
        XCTAssertEqual(oa?.model, "mlx-model")
        XCTAssertEqual(oa?.ctxLabel, "1M")
    }

    func testLoginItemLaunchAgentPlistRoundTrip() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("hermesdeck-login-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let plistURL = tmp.appendingPathComponent("\(LaunchAgentLoginHelper.defaultLabel).plist")
        let xml = LaunchAgentLoginHelper.plistXML(
            executablePath: "/Applications/HermesDeck.app/Contents/MacOS/HermesDeck",
            runAtLoad: true
        )
        try xml.write(to: plistURL, atomically: true, encoding: .utf8)

        let active = LaunchAgentLoginHelper.detectActiveLaunchAgent(launchAgentsDir: tmp)
        XCTAssertEqual(active?.label, LaunchAgentLoginHelper.defaultLabel)

        try LaunchAgentLoginHelper.setLaunchAgentRunAtLoad(plistURL: plistURL, enabled: false)
        XCTAssertNil(LaunchAgentLoginHelper.detectActiveLaunchAgent(launchAgentsDir: tmp))

        let data = try Data(contentsOf: plistURL)
        let dict = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        )
        XCTAssertEqual(dict["RunAtLoad"] as? Bool, false)
        XCTAssertEqual(dict["KeepAlive"] as? Bool, false)

        try LaunchAgentLoginHelper.setLaunchAgentRunAtLoad(plistURL: plistURL, enabled: true)
        XCTAssertEqual(
            LaunchAgentLoginHelper.detectActiveLaunchAgent(launchAgentsDir: tmp)?.label,
            LaunchAgentLoginHelper.defaultLabel
        )
    }

    func testSSEParserAndHermesEventMapping() {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: ": keep-alive"))
        XCTAssertNil(parser.feed(line: "event: message.delta"))
        XCTAssertNil(parser.feed(line: #"data: {"event":"message.delta","delta":"Bon"}"#))
        let f1 = parser.feed(line: "")
        XCTAssertEqual(f1?.event, "message.delta")
        XCTAssertEqual(HermesRunEventDTO.parse(frame: f1!), .messageDelta("Bon"))

        // Session chat stream wrapped payload with _thinking
        XCTAssertNil(parser.feed(line: #"data: {"event":"tool.progress","payload":{"tool_name":"_thinking","delta":"Analyse..."}}"#))
        let f2 = parser.feed(line: "")
        XCTAssertEqual(HermesRunEventDTO.parse(frame: f2!), .thinkingDelta("Analyse..."))

        // Tool started & completed
        XCTAssertNil(parser.feed(line: #"data: {"event":"tool.started","payload":{"tool_call_id":"tc_1","tool_name":"terminal","args":{"cmd":"ls"}}}"#))
        let f3 = parser.feed(line: "")
        if case .toolStarted(let id, let name, let args, _) = HermesRunEventDTO.parse(frame: f3!) {
            XCTAssertEqual(id, "tc_1")
            XCTAssertEqual(name, "terminal")
            XCTAssertTrue(args.contains("ls"))
        } else {
            XCTFail("Expected toolStarted")
        }

        // Approval request
        XCTAssertNil(parser.feed(line: #"data: {"event":"approval.request","run_id":"run_1","request_id":"req_9","command":"rm -rf /tmp/x","choices":["once","deny"]}"#))
        let f4 = parser.feed(line: "")
        if case .approvalRequest(let ap) = HermesRunEventDTO.parse(frame: f4!) {
            XCTAssertEqual(ap.runId, "run_1")
            XCTAssertEqual(ap.requestId, "req_9")
            XCTAssertEqual(ap.choices, ["once", "deny"])
        } else {
            XCTFail("Expected approvalRequest")
        }

        // Run completed
        XCTAssertNil(parser.feed(line: #"data: {"event":"run.completed","run_id":"run_1","session_id":"s_1","final_response":"Fait"}"#))
        let f5 = parser.feed(line: "")
        XCTAssertEqual(HermesRunEventDTO.parse(frame: f5!), .runCompleted(finalResponse: "Fait", sessionId: "s_1"))
    }

    func testRemoteProtocolRoundTripAndNetworkHelpers() throws {
        let snap = DeckSnapshotDTO(
            hostName: "TestMac",
            cpuPercent: 12.5,
            gpuPercent: 48.0,
            gpuMemGB: 21.4,
            ramUsedGB: 34.2,
            ramTotalGB: 48.0,
            powerWatts: 18.5,
            batteryPercent: 90,
            onAC: true,
            bypassActive: true,
            gatewayRunning: true,
            splashHealthy: true,
            activeModel: "muse-test",
            gpuShare: 100,
            decodeTokS: 120.5,
            brainTotal: 379,
            brainKindCounts: ["fact": 143],
            cronCount: 5
        )
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let data = try enc.encode(snap)
        let decoded = try dec.decode(DeckSnapshotDTO.self, from: data)
        XCTAssertEqual(decoded.hostName, "TestMac")
        XCTAssertEqual(decoded.brainTotal, 379)
        XCTAssertEqual(decoded.bypassActive, true)
        XCTAssertEqual(decoded.gpuShare, 100)

        XCTAssertTrue(CompanionNetworkHelpers.isVPNInterfaceName("utun5"))
        XCTAssertFalse(CompanionNetworkHelpers.isVPNInterfaceName("en0"))
        XCTAssertTrue(CompanionNetworkHelpers.isPrivateOrTunnelIPv4("10.20.30.40"))
        XCTAssertTrue(CompanionNetworkHelpers.isPrivateOrTunnelIPv4("192.168.50.10"))
        XCTAssertTrue(CompanionNetworkHelpers.isPrivateOrTunnelIPv4("100.80.1.2"))
        XCTAssertFalse(CompanionNetworkHelpers.isPrivateOrTunnelIPv4("8.8.8.8"))
        XCTAssertEqual(CompanionNetworkHelpers.profilePrefix("default"), "")
        XCTAssertEqual(CompanionNetworkHelpers.profilePrefix("work"), "/p/work")
        XCTAssertEqual(CompanionNetworkHelpers.normalizedBaseURL("10.20.30.40:8742/"), "http://10.20.30.40:8742")

        // PairingPayload backwards compatibility + fallbackURLs round-trip
        let legacyPair = #"{"version":1,"baseURL":"http://10.20.30.40:8742","pairCode":"abc","hostName":"TestMac"}"#
        let decodedLegacy = try JSONDecoder().decode(PairingPayload.self, from: Data(legacyPair.utf8))
        XCTAssertEqual(decodedLegacy.fallbackURLs, [])

        let multiPair = PairingPayload(
            baseURL: "http://10.20.30.40:8742",
            pairCode: "xyz",
            hostName: "TestMac",
            fallbackURLs: ["http://192.168.50.10:8742"]
        )
        let multiData = try JSONEncoder().encode(multiPair)
        let decodedMulti = try JSONDecoder().decode(PairingPayload.self, from: multiData)
        XCTAssertEqual(decodedMulti.fallbackURLs, ["http://192.168.50.10:8742"])
    }

    func testPhoneNodeProtocolAndMCPBridgeTools() throws {
        let status = PhoneNodeStatusDTO(
            connected: true,
            deviceName: "iPhone",
            iosVersion: "27.3",
            batteryPercent: 85,
            batteryState: "unplugged",
            capabilities: ["calendar", "reminders", "location"],
            allowedShortcuts: ["Matin"]
        )
        let env = PhoneNodeEnvelope(type: "hello", status: status)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let decoded = try dec.decode(PhoneNodeEnvelope.self, from: try enc.encode(env))
        XCTAssertEqual(decoded.type, "hello")
        XCTAssertEqual(decoded.status?.deviceName, "iPhone")
        XCTAssertEqual(decoded.status?.allowedShortcuts, ["Matin"])

        #if os(macOS)
        let bridge = MCPPhoneBridgeServer()
        let initResp = bridge.handleRequestLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#)
        XCTAssertTrue(initResp?.contains("hermesdeck-iphone-bridge") == true)
        let toolsResp = bridge.handleRequestLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        XCTAssertNotNil(toolsResp)
        for toolName in [
            "iphone_status", "iphone_calendar_list", "iphone_calendar_create",
            "iphone_reminders_list", "iphone_reminders_create", "iphone_reminders_complete",
            "iphone_location_get", "iphone_activity_get", "iphone_contacts_search",
            "iphone_clipboard_get", "iphone_clipboard_set", "iphone_shortcut_run"
        ] {
            XCTAssertTrue(toolsResp!.contains(toolName), "Missing MCP tool \(toolName)")
        }
        #endif
    }

    func testBrainUpsertContextMemoryDeduplication() {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("hd_upsert_\(UUID().uuidString)")
        let dbPath = tmpDir.appendingPathComponent("brain.db").path
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let db = BrainDatabase(dbPath: dbPath)
        db.ensureSchema()

        // 1. First write inserts
        let r1 = db.upsertContextMemory(subject: "Position iPhone", content: "Lyon, 69001, France", tags: "iphone,location", importance: 6, source: "iphone_context")
        if case .inserted = r1 {} else { XCTFail("Expected inserted, got \(r1)") }
        XCTAssertEqual(db.stats().active, 1)

        // 2. Identical content stays unchanged (0 duplicates, 0 archive bloat)
        let r2 = db.upsertContextMemory(subject: "Position iPhone", content: "Lyon, 69001, France", tags: "iphone,location", importance: 6, source: "iphone_context")
        if case .unchanged = r2 {} else { XCTFail("Expected unchanged, got \(r2)") }
        XCTAssertEqual(db.stats().active, 1)
        XCTAssertEqual(db.stats().archived, 0)

        // 3. Updated content supersedes previous row (active count stays 1!)
        let r3 = db.upsertContextMemory(subject: "Position iPhone", content: "Paris, 75001, France", tags: "iphone,location", importance: 6, source: "iphone_context")
        if case .updated = r3 {} else { XCTFail("Expected updated, got \(r3)") }
        XCTAssertEqual(db.stats().active, 1)
        XCTAssertEqual(db.stats().archived, 1)
        XCTAssertEqual(db.listMemories(limit: 10).first?.content, "Paris, 75001, France")
    }

    func testWebSocketRFC6455Codec() {
        // Official RFC 6455 Section 1.3 handshake vector
        let accept = WebSocketCodec.computeAcceptKey(clientKey: "dGhlIHNhbXBsZSBub25jZQ==")
        XCTAssertEqual(accept, "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")

        // Short masked client -> server frame + trailing bytes preserved
        func makeMaskedFrame(text: String) -> Data {
            let payload = Array(text.utf8)
            let mask: [UInt8] = [0x37, 0xFA, 0x21, 0x3D]
            var out = Data([0x81])
            if payload.count <= 125 {
                out.append(0x80 | UInt8(payload.count))
            } else {
                out.append(0x80 | 126)
                out.append(UInt8((payload.count >> 8) & 0xFF))
                out.append(UInt8(payload.count & 0xFF))
            }
            out.append(contentsOf: mask)
            for (i, b) in payload.enumerated() {
                out.append(b ^ mask[i & 3])
            }
            return out
        }

        var shortBuf = makeMaskedFrame(text: "Hello")
        shortBuf.append(contentsOf: [0xDE, 0xAD])
        let parsedShort = WebSocketCodec.parseNextFrame(from: &shortBuf)
        XCTAssertEqual(parsedShort?.opcode, 0x01)
        XCTAssertEqual(String(data: parsedShort?.payload ?? Data(), encoding: .utf8), "Hello")
        XCTAssertEqual(shortBuf, Data([0xDE, 0xAD]))

        // 16-bit extended masked frame (> 125 bytes)
        let longText = String(repeating: "A", count: 300)
        var longBuf = makeMaskedFrame(text: longText)
        let parsedLong = WebSocketCodec.parseNextFrame(from: &longBuf)
        XCTAssertEqual(parsedLong?.opcode, 0x01)
        XCTAssertEqual(String(data: parsedLong?.payload ?? Data(), encoding: .utf8), longText)
        XCTAssertTrue(longBuf.isEmpty)

        // Server unmasked frame round-trip
        var serverFrame = WebSocketCodec.encodeServerFrame(opcode: 0x01, payload: Data(longText.utf8))
        let decodedServer = WebSocketCodec.parseNextFrame(from: &serverFrame)
        XCTAssertEqual(decodedServer?.opcode, 0x01)
        XCTAssertEqual(String(data: decodedServer?.payload ?? Data(), encoding: .utf8), longText)
    }

    func testAgentNotificationsCRUDCategoryAndEnvelope() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let db = BrainDatabase(dbPath: tmpDir.appendingPathComponent("brain.db").path)
        db.ensureSchema()

        // Category inference
        XCTAssertEqual(AgentNotificationDTO.inferCategory(title: "Alerte Bourse", message: "NVDA +4%"), "bourse")
        XCTAssertEqual(AgentNotificationDTO.inferCategory(title: "Alerte CVE Homelab", message: "CVSS 9.8"), "security")
        XCTAssertEqual(AgentNotificationDTO.inferCategory(title: "Briefing Matinal", message: "Météo 12°C"), "briefing")
        XCTAssertEqual(AgentNotificationDTO.inferCategory(title: "Outlook", message: "Nouveau mail important"), "mail")

        // Create & list
        let n1 = try XCTUnwrap(db.createNotification(title: "Alerte Bourse", subtitle: "Intraday", message: "NVDA +5%"))
        let n2 = try XCTUnwrap(db.createNotification(title: "Homelab", subtitle: "PVE", message: "Conteneur redémarré"))
        XCTAssertEqual(n1.category, "bourse")
        XCTAssertEqual(n2.category, "homelab")
        XCTAssertEqual(db.unreadNotificationsCount(), 2)

        let all = db.listNotifications()
        XCTAssertEqual(all.map(\.id), [n2.id, n1.id])

        // afterId filtering
        let newer = db.listNotifications(afterId: n1.id)
        XCTAssertEqual(newer.map(\.id), [n2.id])

        // Update status + link session
        let linked = try XCTUnwrap(db.updateNotification(id: n1.id, status: "replied", sessionId: "sess_123"))
        XCTAssertEqual(linked.status, "replied")
        XCTAssertEqual(linked.sessionId, "sess_123")
        XCTAssertEqual(db.unreadNotificationsCount(), 1)

        // Mark all read
        XCTAssertEqual(db.markAllNotificationsRead(), 1)
        XCTAssertEqual(db.unreadNotificationsCount(), 0)

        // Archive excluded by default
        _ = db.updateNotification(id: n2.id, status: "archived", sessionId: nil)
        XCTAssertEqual(db.listNotifications().map(\.id), [n1.id])
        XCTAssertEqual(db.listNotifications(includeArchived: true).count, 2)

        // Prompts
        XCTAssertTrue(n1.makeReplyPrompt(userReply: "Achète ?").contains("NVDA +5%"))
        XCTAssertTrue(n1.makeReplyPrompt(userReply: "Achète ?").contains("Achète ?"))
        XCTAssertTrue(n1.makeDeepDivePrompt().contains("Approfondis"))

        // WebSocket envelope round-trip
        let env = PhoneNodeEnvelope(type: "notification", notification: linked)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let decoded = try dec.decode(PhoneNodeEnvelope.self, from: try enc.encode(env))
        XCTAssertEqual(decoded.type, "notification")
        XCTAssertEqual(decoded.notification?.id, n1.id)
        XCTAssertEqual(decoded.notification?.sessionId, "sess_123")
    }

    func testBonjourURLAndCandidateDeduplication() {
        XCTAssertEqual(
            CompanionNetworkHelpers.bonjourURL(hostName: "MacBook Pro", port: 8742),
            "http://MacBook-Pro.local:8742"
        )
        XCTAssertEqual(
            CompanionNetworkHelpers.bonjourURL(hostName: "MacBook-Pro.local", port: 8742),
            "http://MacBook-Pro.local:8742"
        )
        XCTAssertNil(CompanionNetworkHelpers.bonjourURL(hostName: "192.168.1.10", port: 8742))
        XCTAssertNil(CompanionNetworkHelpers.bonjourURL(hostName: "localhost", port: 8742))
        XCTAssertNil(CompanionNetworkHelpers.bonjourURL(hostName: "", port: 8742))

        let candidates = CompanionNetworkHelpers.candidateURLs(
            baseURL: "http://192.168.50.10:8742/",
            fallbackURLs: ["http://10.20.30.40:8742", "http://192.168.50.10:8742"],
            hostName: "MacBook Pro"
        )
        XCTAssertEqual(candidates, [
            "http://192.168.50.10:8742",
            "http://10.20.30.40:8742",
            "http://192.168.20.149:8742",
            "http://10.0.0.1:8742",
            "http://MacBook-Pro.local:8742",
        ])
    }

    func testDecodeSessionMessagesAndToolCallCoalescing() {
        let json = """
        {
          "object": "list",
          "data": [
            {"id": 101, "role": "user", "content": "Check status"},
            {
              "id": 102,
              "role": "assistant",
              "content": "",
              "reasoning": "Je vérifie.",
              "tool_calls": [
                {"id": "call_1", "function": {"name": "terminal", "arguments": "{\\"command\\":\\"uptime\\"}"}}
              ]
            },
            {"id": 103, "role": "tool", "tool_call_id": "call_1", "content": "up 2 days"},
            {
              "id": 104,
              "role": "assistant",
              "content": "Tout est OK.",
              "tool_calls": []
            }
          ]
        }
        """
        let decoded = RemoteClient.decodeSessionMessages(from: Data(json.utf8))
        XCTAssertEqual(decoded.count, 2)
        XCTAssertEqual(decoded[0].id, "101")
        XCTAssertEqual(decoded[0].role, "user")
        XCTAssertEqual(decoded[1].role, "assistant")
        XCTAssertEqual(decoded[1].content, "Tout est OK.")
        XCTAssertEqual(decoded[1].reasoning, "Je vérifie.")
        XCTAssertEqual(decoded[1].toolCalls.count, 1)
        XCTAssertEqual(decoded[1].toolCalls[0].name, "terminal")
        XCTAssertEqual(decoded[1].toolCalls[0].resultPreview, "up 2 days")

        // Tool progress without id preserves empty id so ViewModel matches running call by name
        let progFrame = SSEFrame(data: #"{"event":"tool.progress","tool_name":"terminal","delta":"loading..."}"#)
        if case .toolStarted(let id, let name, _, let preview) = HermesRunEventDTO.parse(frame: progFrame) {
            XCTAssertEqual(id, "")
            XCTAssertEqual(name, "terminal")
            XCTAssertEqual(preview, "loading...")
        } else {
            XCTFail("Expected toolStarted for tool.progress")
        }

        // Empty tool.progress ignored
        let emptyFrame = SSEFrame(data: #"{"event":"tool.progress","delta":""}"#)
        if case .unknown = HermesRunEventDTO.parse(frame: emptyFrame) {} else {
            XCTFail("Expected unknown for empty tool.progress")
        }
    }

    func testSentinelForgetTopicExportAndMarkdownBlockParser() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let db = BrainDatabase(dbPath: tmpDir.appendingPathComponent("brain.db").path)
        db.ensureSchema()

        // Default Sentinel rules seeded
        let seeded = db.listSentinelRules()
        XCTAssertGreaterThanOrEqual(seeded.count, 8)
        XCTAssertEqual(db.evaluateSentinel(tool: "iphone_reminders_list").policy, "auto")
        XCTAssertEqual(db.evaluateSentinel(tool: "infra_reboot_pve").policy, "deny")

        // Custom rule upsert + audit
        _ = db.upsertSentinelRule(toolPattern: "mail_send", accessLevel: "external", policy: "deny", note: "Strict")
        XCTAssertEqual(db.evaluateSentinel(tool: "mail_send").policy, "deny")
        let entry = try XCTUnwrap(db.recordSentinelAudit(tool: "mail_send", accessLevel: "external", decision: "denied", summary: "Test", secretName: "SMTP_KEY", source: "unit"))
        XCTAssertEqual(entry.secretName, "SMTP_KEY")
        XCTAssertEqual(db.listSentinelAudit(limit: 5).first?.decision, "denied")
        XCTAssertTrue(db.deleteSentinelRule(pattern: "mail_send"))

        // Transparent memory update / forget-topic / export
        let id = try XCTUnwrap(db.remember(content: "Ancien budget mensuel 500 euros", kind: "preference", subject: "Budget 2025", tags: "finance", importance: 6))
        XCTAssertTrue(db.updateMemory(id: Int(id), content: "Nouveau budget mensuel 700 euros"))
        let exported = db.exportActiveMemoriesMarkdown()
        XCTAssertTrue(exported.contains("700 euros"))
        XCTAssertEqual(db.forgetTopic(query: "budget"), 1)
        XCTAssertFalse(db.exportActiveMemoriesMarkdown().contains("700 euros"))

        // MarkdownBlockParser
        let md = """
        Voici le résumé :

        ```swift
        print("OK")
        ```

        | Outil | Statut |
        | --- | --- |
        | Sentinel | Actif |

        Voir rapport.pdf et capture.png.
        """
        let blocks = MarkdownBlockParser.parse(md)
        XCTAssertEqual(blocks.count, 4)
        XCTAssertEqual(blocks[1], .code(language: "swift", code: "print(\"OK\")"))
        XCTAssertEqual(blocks[2], .table(headers: ["Outil", "Statut"], rows: [["Sentinel", "Actif"]]))
        XCTAssertEqual(MarkdownBlockParser.extractArtifactNames(from: md), ["rapport.pdf", "capture.png"])
    }

    func testCoachingParserFiltersNoiseAndCleansWishlist() {
        let wishlist = """
        # Wishlist

        1. **Coque MacBook Pro 14" OLED XDR**
           - **Critères :** compatible A3468 uniquement.
           - **Statut :** 4 offres qualifiées alertées — https://www.amazon.fr/dp/B0HRZDXHSC blabla long.

        <!-- Exemple :
        2. **Filament PLA Noir**
           - **Statut :** actif.
        -->
        """
        let items = CoachingParser.parseWishlistItems(from: wishlist)
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(items[0].contains("Coque MacBook Pro 14\" OLED XDR"))
        XCTAssertTrue(items[0].contains("4 offres qualifiées"))
        XCTAssertFalse(items[0].contains("https://"))
        XCTAssertFalse(items[0].contains("Filament"))

        // Health filter never matches "Passions" substring
        XCTAssertFalse(CoachingParser.isGenuineHealthMemory(subject: "Passions & Lifestyle", tags: "user,plantes", source: "session"))
        XCTAssertTrue(CoachingParser.isGenuineHealthMemory(subject: "Santé iPhone 2026-12-28", tags: "iphone,healthkit", source: "iphone_health"))
        XCTAssertTrue(CoachingParser.isGenuineHealthMemory(subject: "Activité iPhone", tags: "iphone", source: "iphone_context"))

        // Budget filter excludes homelab/cornelius/file-habits
        XCTAssertFalse(CoachingParser.isGenuineBudgetMemory(subject: "CORNELIUS_INTEGRATION_HOMELAB", tags: "facturation"))
        XCTAssertFalse(CoachingParser.isGenuineBudgetMemory(subject: "file-habits", tags: "rules"))
        XCTAssertTrue(CoachingParser.isGenuineBudgetMemory(subject: "Facture fibre décembre", tags: "facture,budget"))
    }

    func testVoiceTextCleanerSentenceSplitterAndMediaDTOs() throws {
        let raw = "<think>Analyse interne.</think>\n**Salut Alex !** Voici [ton lien](https://example.com) et `code` :\n```py\nprint(1)\n```\nTout tourne."
        let cleaned = VoiceTextCleaner.cleanForSpeech(raw)
        XCTAssertFalse(cleaned.contains("<think>"))
        XCTAssertFalse(cleaned.contains("Analyse interne"))
        XCTAssertFalse(cleaned.contains("https://"))
        XCTAssertFalse(cleaned.contains("**"))
        XCTAssertFalse(cleaned.contains("print(1)"))
        XCTAssertTrue(cleaned.contains("Salut Alex !"))
        XCTAssertTrue(cleaned.contains("ton lien"))

        var buffer = "Bonjour, tout est parfaitement opérationnel sur ton Mac ! Veux-tu autre chose ? Suite en"
        let sentences = VoiceTextCleaner.popCompleteSentences(from: &buffer)
        XCTAssertEqual(sentences.count, 2)
        XCTAssertEqual(sentences[0], "Bonjour, tout est parfaitement opérationnel sur ton Mac !")
        XCTAssertEqual(sentences[1], "Veux-tu autre chose ?")
        XCTAssertEqual(buffer.trimmingCharacters(in: .whitespaces), "Suite en")

        // Backwards-compatible MediaStatusDTO decoding
        let oldJSON = Data(#"{"available":true,"backend":"mflux-z-image-turbo","detail":"OK"}"#.utf8)
        let status = try JSONDecoder().decode(MediaStatusDTO.self, from: oldJSON)
        XCTAssertTrue(status.available)
        XCTAssertFalse(status.ultraAvailable)
        XCTAssertFalse(status.glimmerPaused)

        // MediaGenerateRequest edit/ultra round-trip
        let req = MediaGenerateRequest(prompt: "Change sky to sunset", width: 768, height: 768, steps: 8, mode: "edit", tier: "ultra", inputImageBase64: "abc", imageStrength: 0.65)
        let data = try JSONEncoder().encode(req)
        let decoded = try JSONDecoder().decode(MediaGenerateRequest.self, from: data)
        XCTAssertEqual(decoded.mode, "edit")
        XCTAssertEqual(decoded.tier, "ultra")
        XCTAssertEqual(decoded.imageStrength, 0.65)

        // Ephemeral MediaGenerateResponse round-trip
        let genResp = MediaGenerateResponse(ok: true, artifact: nil, message: "Éphémère", imageBase64: "iVBORw0KGgo=")
        let respData = try JSONEncoder().encode(genResp)
        let decodedResp = try JSONDecoder().decode(MediaGenerateResponse.self, from: respData)
        XCTAssertTrue(decodedResp.ok)
        XCTAssertNil(decodedResp.artifact)
        XCTAssertEqual(decodedResp.imageBase64, "iVBORw0KGgo=")
    }

    func testSSEFrameIDAndRunStatusDecoding() throws {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: "id: 17"))
        XCTAssertNil(parser.feed(line: "event: message.delta"))
        XCTAssertNil(parser.feed(line: #"data: {"delta":"suite"}"#))
        let frame = parser.feed(line: "")
        XCTAssertEqual(frame?.id, "17")
        XCTAssertEqual(frame?.event, "message.delta")

        let outputJSON = Data(#"{"run_id":"run_1","status":"completed","session_id":"s1","output":"Réponse finale"}"#.utf8)
        let st1 = try JSONDecoder().decode(HermesRunStatusDTO.self, from: outputJSON)
        XCTAssertEqual(st1.runId, "run_1")
        XCTAssertEqual(st1.status, "completed")
        XCTAssertEqual(st1.sessionId, "s1")
        XCTAssertEqual(st1.finalResponse, "Réponse finale")

        let finalRespJSON = Data(#"{"run_id":"run_2","status":"failed","error":"boom"}"#.utf8)
        let st2 = try JSONDecoder().decode(HermesRunStatusDTO.self, from: finalRespJSON)
        XCTAssertEqual(st2.status, "failed")
        XCTAssertEqual(st2.error, "boom")
    }

    func testMarkdownImmichGalleryBlockParsing() throws {
        let md = """
        Voici les souvenirs trouvés :
        ```mox-immich
        [
          {"id":"img-1","type":"IMAGE","date":"2026-08-14","city":"Nice","caption":"Couché de soleil","immich_url":"http://192.0.2.10:2283/photos/img-1"},
          {"id":"vid-2","type":"VIDEO","date":"2026-08-15","city":"Nice","caption":"Vagues sur la plage","timecode":42.5,"snippet":"Audio: regarde le bateau","immich_url":"http://192.0.2.10:2283/photos/vid-2"}
        ]
        ```
        Bonne redécouverte !
        """
        let blocks = MarkdownBlockParser.parse(md)
        XCTAssertEqual(blocks.count, 3)
        if case .immichGallery(let cards) = blocks[1] {
            XCTAssertEqual(cards.count, 2)
            XCTAssertEqual(cards[0].id, "img-1")
            XCTAssertFalse(cards[0].isVideo)
            XCTAssertEqual(cards[1].id, "vid-2")
            XCTAssertTrue(cards[1].isVideo)
            XCTAssertEqual(cards[1].timecode, 42.5)
            XCTAssertEqual(cards[1].snippet, "Audio: regarde le bateau")
        } else {
            XCTFail("Expected .immichGallery block")
        }
    }

    func testBrainGraphQuestionsProposalsAndEventDateDecoding() throws {
        let dec = JSONDecoder()
        let memJSON = Data("""
        {"id":42,"kind":"fact","subject":"Test","content":"Body","tags":"t","importance":8,"source":"mox","createdAt":"2026-12-31T00:00:00Z","eventDate":"2026-12-30"}
        """.utf8)
        let mem = try dec.decode(BrainMemoryDTO.self, from: memJSON)
        XCTAssertEqual(mem.eventDate, "2026-12-30")

        let graphJSON = Data("""
        {"edges":[{"id":1,"src":"MOX","rel":"UTILISE","dst":"Splash","evidence":"local"}],"memoryLinks":[{"id":2,"srcId":10,"srcSubject":"A","dstId":11,"dstSubject":"B","rel":"COMPLETE","rationale":"R"}]}
        """.utf8)
        let graph = try dec.decode(BrainGraphDTO.self, from: graphJSON)
        XCTAssertEqual(graph.edges.count, 1)
        XCTAssertEqual(graph.memoryLinks.count, 1)
        XCTAssertEqual(graph.memoryLinks[0].rel, "COMPLETE")

        let qJSON = Data("""
        [{"id":3,"question":"30 ou 31 ?","context":"ctx","category":"contradiction","suggestedOptions":["30","31"],"relatedMemoryIds":[584,514],"status":"open","answer":""}]
        """.utf8)
        let qs = try dec.decode([BrainQuestionDTO].self, from: qJSON)
        XCTAssertEqual(qs.first?.suggestedOptions, ["30", "31"])

        let pJSON = Data("""
        [{"id":4,"title":"Nettoyer doublon","summary":"Vérifier hash","rationale":"SSD","actionPlan":"Compare hash","category":"optimization","priority":8,"status":"open"}]
        """.utf8)
        let ps = try dec.decode([ProactiveProposalDTO].self, from: pJSON)
        XCTAssertEqual(ps.first?.priority, 8)
    }

    func testCandidateURLsIncludesDiscoveredAndPermanentRelays() {
        let cands = CompanionNetworkHelpers.candidateURLs(
            baseURL: "http://192.168.1.99:8742",
            fallbackURLs: ["http://10.0.0.2:8742"],
            hostName: "MacBook Pro",
            discoveredURLs: ["http://192.168.1.153:8742"]
        )
        XCTAssertEqual(cands.first, "http://192.168.1.99:8742")
        XCTAssertTrue(cands.contains("http://192.168.1.153:8742"))
        XCTAssertTrue(cands.contains("http://192.168.20.149:8742"))
        XCTAssertTrue(cands.contains("http://10.0.0.1:8742"))
        XCTAssertTrue(cands.contains("http://MacBook-Pro.local:8742"))
    }
}
