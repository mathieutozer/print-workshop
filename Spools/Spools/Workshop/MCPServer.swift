//
//  MCPServer.swift
//  Workshop
//
//  The app as an MCP server, so an agent can do what it can't with code:
//  look at a part in the viewport, run the project's make targets and read
//  their output, tweak parameters, read the printer and the spools, and
//  ask for a print (which the person still confirms in the app). Streamable
//  HTTP on the loopback only, as the Workbench editor and Chicago do it:
//  JSON-RPC posted to http://127.0.0.1:7350/mcp, no SDK.
//

import Foundation
import Network
import Observation

@Observable
final class MCPServer {
    static var port: UInt16 {
        let port = UserDefaults.standard.integer(forKey: "MCPServerPort")
        return (1...65535).contains(port) ? UInt16(port) : 7350
    }
    static var endpoint: String { "http://127.0.0.1:\(port)/mcp" }

    private(set) var status = "Starting"
    /// What the last tool call was, for the toolbar.
    private(set) var lastCall: (name: String, at: Date)?
    let tools: WorkshopTools
    @ObservationIgnored private var listener: NWListener?

    init(tools: WorkshopTools) { self.tools = tools }

    func start() {
        guard listener == nil else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .loopback
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: Self.port)!)
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    switch state {
                    case .ready: self?.status = "Listening on \(Self.endpoint)"
                    case .failed(let error): self?.status = error.localizedDescription; self?.listener = nil
                    default: break
                    }
                }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            status = error.localizedDescription
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        status = "Stopped"
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        // Long tools (make, waiting for a build) answer within ten minutes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 660) { connection.cancel() }
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, complete, error in
            MainActor.assumeIsolated {
                guard let self else { connection.cancel(); return }
                var buffer = buffer
                if let data { buffer.append(data) }
                if buffer.count > 4 << 20 { self.send(connection, status: 413); return }
                do {
                    if let request = try HTTPRequest.parse(buffer) { self.respond(connection, request); return }
                } catch {
                    self.send(connection, status: 400)
                    return
                }
                if complete || error != nil { connection.cancel() } else { self.receive(connection, buffer: buffer) }
            }
        }
    }

    private func send(_ connection: NWConnection, status: Int = 200, object: Any? = nil) {
        let body = object.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) } ?? Data()
        let head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Status")\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func respond(_ connection: NWConnection, _ request: HTTPRequest) {
        // Only pages on this machine, never a website's script, may call in.
        if let origin = request.headers["origin"], !["localhost", "127.0.0.1", "::1"].contains(URL(string: origin)?.host ?? "") {
            send(connection, status: 403)
            return
        }
        guard request.path == "/mcp" else { send(connection, status: 404); return }
        if request.method == "DELETE" { send(connection); return }
        guard request.method == "POST" else { send(connection, status: 405); return }
        guard let json = try? JSONSerialization.jsonObject(with: request.body) else {
            send(connection, object: Self.error(id: NSNull(), code: -32700, message: "Invalid JSON"))
            return
        }
        Task {
            if let batch = json as? [[String: Any]], !batch.isEmpty, batch.count <= 50 {
                var replies: [[String: Any]] = []
                for message in batch { if let reply = await handle(message) { replies.append(reply) } }
                send(connection, status: replies.isEmpty ? 202 : 200, object: replies.isEmpty ? nil : replies)
            } else if let message = json as? [String: Any] {
                let reply = await handle(message)
                send(connection, status: reply == nil ? 202 : 200, object: reply)
            } else {
                send(connection, object: Self.error(id: NSNull(), code: -32600, message: "Invalid JSON-RPC request"))
            }
        }
    }

    func handle(_ message: [String: Any]) async -> [String: Any]? {
        guard message["jsonrpc"] as? String == "2.0", let method = message["method"] as? String else {
            return Self.error(id: message["id"] ?? NSNull(), code: -32600, message: "Invalid JSON-RPC request")
        }
        guard let id = message["id"] else { return nil }        // a notification
        let params = message["params"] as? [String: Any] ?? [:]
        let result: [String: Any]
        switch method {
        case "initialize":
            result = ["protocolVersion": "2025-06-18", "capabilities": ["tools": ["listChanged": false]],
                      "serverInfo": ["name": "workshop", "version": "0.1.0"], "instructions": WorkshopTools.instructions]
        case "ping":
            result = [:]
        case "tools/list":
            result = ["tools": WorkshopTools.listing]
        case "tools/call":
            let name = params["name"] as? String ?? ""
            lastCall = (name, Date())
            do {
                result = try await tools.call(name, arguments: params["arguments"] as? [String: Any] ?? [:])
            } catch {
                result = ["isError": true, "content": [["type": "text", "text": error.localizedDescription]]]
            }
        default:
            return Self.error(id: id, code: -32601, message: "Unknown method \(method)")
        }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private static func error(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }
}

nonisolated struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    struct Failure: Error {}

    /// A whole request, or nil while more is coming.
    static func parse(_ data: Data) throws -> HTTPRequest? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > 16384 { throw Failure() }
            return nil
        }
        guard end.lowerBound <= 16384, let head = String(data: data[..<end.lowerBound], encoding: .utf8) else { throw Failure() }
        let lines = head.components(separatedBy: "\r\n"), request = lines[0].split(separator: " ")
        guard request.count == 3 else { throw Failure() }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw Failure() }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil, let length = Int(headers["content-length"] ?? "0"),
              (0...(4 << 20)).contains(length) else { throw Failure() }
        let body = data[end.upperBound...]
        guard body.count >= length else { return nil }
        return HTTPRequest(method: String(request[0]), path: String(request[1].split(separator: "?").first ?? ""),
                           headers: headers, body: Data(body.prefix(length)))
    }
}
