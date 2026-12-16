import Foundation

/// `codex exec --json` 输出的一行事件
public enum CodexEvent: Equatable, Sendable {
    case threadStarted(id: String)
    case turnStarted
    case itemStarted(CodexItem)
    case itemUpdated(CodexItem)
    case itemCompleted(CodexItem)
    case turnCompleted(inputTokens: Int?, outputTokens: Int?)
    case turnFailed(message: String)
    case error(message: String)
    case unknown(type: String)

    public static func parse(_ line: String) -> CodexEvent? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return nil }
        switch type {
        case "thread.started":
            return .threadStarted(id: obj["thread_id"] as? String ?? "")
        case "turn.started":
            return .turnStarted
        case "item.started", "item.updated", "item.completed":
            guard let raw = obj["item"] as? [String: Any] else { return .unknown(type: type) }
            let item = CodexItem(raw)
            switch type {
            case "item.started": return .itemStarted(item)
            case "item.updated": return .itemUpdated(item)
            default: return .itemCompleted(item)
            }
        case "turn.completed":
            let usage = obj["usage"] as? [String: Any]
            return .turnCompleted(inputTokens: usage?["input_tokens"] as? Int, outputTokens: usage?["output_tokens"] as? Int)
        case "turn.failed":
            let err = obj["error"] as? [String: Any]
            return .turnFailed(message: err?["message"] as? String ?? obj["message"] as? String ?? "Codex 执行失败")
        case "error":
            return .error(message: obj["message"] as? String ?? (obj["error"] as? [String: Any])?["message"] as? String ?? "未知错误")
        default:
            return .unknown(type: type)
        }
    }
}

public struct CodexItem: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case agentMessage, reasoning, commandExecution, fileChange, mcpToolCall, webSearch, todoList, error
        case other(String)
    }

    public struct FileChange: Equatable, Sendable {
        public let path: String
        public let kind: String
    }

    public struct Todo: Equatable, Sendable {
        public let text: String
        public let completed: Bool
    }

    public let id: String
    public let kind: Kind
    public let text: String?
    public let command: String?
    public let output: String?
    public let exitCode: Int?
    public let status: String?
    public let changes: [FileChange]
    public let query: String?
    public let tool: String?
    public let todos: [Todo]

    init(_ o: [String: Any]) {
        id = o["id"] as? String ?? UUID().uuidString
        let type = o["type"] as? String ?? ""
        switch type {
        case "agent_message": kind = .agentMessage
        case "reasoning": kind = .reasoning
        case "command_execution": kind = .commandExecution
        case "file_change": kind = .fileChange
        case "mcp_tool_call": kind = .mcpToolCall
        case "web_search": kind = .webSearch
        case "todo_list": kind = .todoList
        case "error": kind = .error
        default: kind = .other(type)
        }
        text = o["text"] as? String ?? o["message"] as? String
        command = o["command"] as? String
        output = o["aggregated_output"] as? String
        exitCode = o["exit_code"] as? Int
        status = o["status"] as? String
        changes = (o["changes"] as? [[String: Any]] ?? []).compactMap { c in
            guard let p = c["path"] as? String else { return nil }
            return FileChange(path: p, kind: c["kind"] as? String ?? "update")
        }
        query = o["query"] as? String
        if let server = o["server"] as? String, let t = o["tool"] as? String {
            tool = "\(server).\(t)"
        } else {
            tool = o["tool"] as? String
        }
        todos = (o["items"] as? [[String: Any]] ?? []).compactMap { t in
            guard let text = t["text"] as? String else { return nil }
            return Todo(text: text, completed: t["completed"] as? Bool ?? false)
        }
    }

    public var isFailed: Bool {
        status == "failed" || (exitCode.map { $0 != 0 } ?? false)
    }

    /// 去掉 Codex 外面包的 `/bin/zsh -lc '…'`，只显示真正执行的命令
    public var displayCommand: String? {
        guard var c = command else { return nil }
        for prefix in ["/bin/zsh -lc ", "/bin/bash -lc ", "bash -lc ", "zsh -lc ", "/bin/sh -c "] where c.hasPrefix(prefix) {
            c = String(c.dropFirst(prefix.count))
            if c.count >= 2, let f = c.first, f == c.last, f == "'" || f == "\"" {
                c = String(c.dropFirst().dropLast())
            }
            break
        }
        return c
    }
}

public enum CodexNotices {
    /// 中途换模型时 Codex 给出的提醒（不是错误）：返回 (原来的模型, 现在的模型)
    public static func modelSwitch(_ message: String) -> (from: String, to: String)? {
        guard message.hasPrefix("This session was recorded with model") else { return nil }
        let parts = message.components(separatedBy: "`")
        // This session was recorded with model `a` but is resuming with `b`. …
        guard parts.count >= 4 else { return ("", "") }
        return (parts[1], parts[3])
    }
}
