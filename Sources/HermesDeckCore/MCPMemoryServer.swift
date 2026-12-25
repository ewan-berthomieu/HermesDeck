#if os(macOS)
import Foundation

public final class MCPMemoryServer: @unchecked Sendable {
    public let database: BrainDatabase

    public init(database: BrainDatabase) {
        self.database = database
    }

    public func runStdioLoop() {
        let stdin = FileHandle.standardInput
        let stdout = FileHandle.standardOutput
        var buffer = Data()

        while true {
            let chunk = stdin.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)

            while let nlIndex = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[..<nlIndex]
                buffer.removeSubrange(...nlIndex)
                guard let line = String(data: lineData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                      !line.isEmpty else {
                    continue
                }
                if let response = handleRequestLine(line),
                   let outData = (response + "\n").data(using: .utf8) {
                    stdout.write(outData)
                }
            }
        }
    }

    public func handleRequestLine(_ line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let req = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return jsonString([
                "jsonrpc": "2.0",
                "id": NSNull(),
                "error": ["code": -32700, "message": "Parse error"],
            ])
        }

        let id = req["id"]
        let method = (req["method"] as? String) ?? ""
        let params = (req["params"] as? [String: Any]) ?? [:]

        // Notifications have no id and require no response
        if id == nil || method.hasPrefix("notifications/") {
            return nil
        }

        switch method {
        case "initialize":
            return jsonResult(id: id!, result: [
                "protocolVersion": "2024-11-05",
                "capabilities": [
                    "tools": ["listChanged": false],
                ],
                "serverInfo": [
                    "name": "hermesdeck-memory",
                    "version": "2.2.3",
                ],
            ])

        case "ping":
            return jsonResult(id: id!, result: [:])

        case "tools/list":
            return jsonResult(id: id!, result: [
                "tools": toolDefinitions(),
            ])

        case "tools/call":
            let toolName = (params["name"] as? String) ?? ""
            let args = (params["arguments"] as? [String: Any]) ?? [:]
            return handleToolCall(id: id!, name: toolName, args: args)

        default:
            return jsonString([
                "jsonrpc": "2.0",
                "id": id!,
                "error": ["code": -32601, "message": "Method not found: \(method)"],
            ])
        }
    }

    private func toolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "brain_remember",
                "description": "Store a new persistent memory in the local SQLite+FTS5 HermesDeck brain database.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "content": ["type": "string", "description": "Memory content to store."],
                        "kind": ["type": "string", "description": "Category: fact, preference, decision, infra, procedure, error_fix."],
                        "subject": ["type": "string", "description": "Short title or subject."],
                        "tags": ["type": "string", "description": "Optional comma-separated tags."],
                        "importance": ["type": "integer", "description": "Importance from 1 to 10 (default 5)."],
                    ],
                    "required": ["content"],
                ],
            ],
            [
                "name": "brain_recall",
                "description": "Search memories using SQLite FTS5 BM25 ranking with LIKE fallback.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Search query."],
                        "kind": ["type": "string", "description": "Optional category filter."],
                        "limit": ["type": "integer", "description": "Max results (default 10)."],
                    ],
                    "required": ["query"],
                ],
            ],
            [
                "name": "brain_forget",
                "description": "Archive (soft-delete) an active memory by its numeric ID.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "id": ["type": "integer", "description": "ID of the memory to archive."],
                    ],
                    "required": ["id"],
                ],
            ],
            [
                "name": "brain_stats",
                "description": "Return counts of active memories, archived memories, graph edges, and categories.",
                "inputSchema": [
                    "type": "object",
                    "properties": [String: Any](),
                ],
            ],
            [
                "name": "brain_link",
                "description": "Create a directed knowledge graph edge (src, rel, dst).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "src": ["type": "string", "description": "Source entity or subject."],
                        "rel": ["type": "string", "description": "Relation label."],
                        "dst": ["type": "string", "description": "Destination entity or subject."],
                    ],
                    "required": ["src", "rel", "dst"],
                ],
            ],
        ]
    }

    private func handleToolCall(id: Any, name: String, args: [String: Any]) -> String {
        switch name {
        case "brain_remember":
            let content = (args["content"] as? String) ?? ""
            let kind = (args["kind"] as? String) ?? "fact"
            let subject = (args["subject"] as? String) ?? ""
            let tags = (args["tags"] as? String) ?? ""
            let importance = (args["importance"] as? Int) ?? 5
            guard let rowId = database.remember(
                content: content,
                kind: kind,
                subject: subject,
                tags: tags,
                importance: importance,
                source: "mcp"
            ) else {
                return toolTextError(id: id, message: "Failed to store memory (content may be empty).")
            }
            return toolTextJSON(id: id, payload: ["ok": true, "id": rowId, "kind": kind])

        case "brain_recall":
            let query = (args["query"] as? String) ?? ""
            let kind = args["kind"] as? String
            let limit = (args["limit"] as? Int) ?? 10
            let items = database.search(query: query, kind: kind, limit: limit, recordAccess: true)
            let rows: [[String: Any]] = items.map { m in
                [
                    "id": m.id,
                    "kind": m.kind,
                    "subject": m.subject,
                    "content": m.content,
                    "importance": m.importance,
                    "tags": m.tags,
                    "source": m.source,
                ]
            }
            return toolTextJSON(id: id, payload: ["memories": rows, "count": rows.count])

        case "brain_forget":
            guard let memId = args["id"] as? Int else {
                return toolTextError(id: id, message: "Missing integer parameter: id")
            }
            let ok = database.forget(id: memId)
            return toolTextJSON(id: id, payload: ["ok": ok, "id": memId])

        case "brain_stats":
            let s = database.stats()
            return toolTextJSON(id: id, payload: [
                "active": s.active,
                "archived": s.archived,
                "edges": s.edges,
                "by_kind": s.byKind,
            ])

        case "brain_link":
            let src = (args["src"] as? String) ?? ""
            let rel = (args["rel"] as? String) ?? ""
            let dst = (args["dst"] as? String) ?? ""
            let ok = database.link(src: src, rel: rel, dst: dst)
            return toolTextJSON(id: id, payload: ["ok": ok])

        default:
            return jsonString([
                "jsonrpc": "2.0",
                "id": id,
                "error": ["code": -32602, "message": "Unknown tool: \(name)"],
            ]) ?? ""
        }
    }

    private func toolTextJSON(id: Any, payload: [String: Any]) -> String {
        let text = jsonString(payload) ?? "{}"
        return jsonResult(id: id, result: [
            "content": [["type": "text", "text": text]],
        ])
    }

    private func toolTextError(id: Any, message: String) -> String {
        jsonResult(id: id, result: [
            "isError": true,
            "content": [["type": "text", "text": message]],
        ])
    }

    private func jsonResult(id: Any, result: [String: Any]) -> String {
        jsonString([
            "jsonrpc": "2.0",
            "id": id,
            "result": result,
        ]) ?? "{}"
    }

    private func jsonString(_ object: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}
#endif
