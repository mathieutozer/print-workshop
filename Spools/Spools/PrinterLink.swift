//
//  PrinterLink.swift
//  Spools
//
//  One connection to the printer, kept open: its MQTT on port 8883, over
//  TLS, signed in as bblp with its access code, as Bambu Studio does in LAN
//  mode. The printer sends its whole status about once a second; this keeps
//  the latest, merged, and sends it commands. Just enough MQTT 3.1.1 for
//  that: connect, subscribe, publish at QoS 0, ping.
//

import Foundation
import Network
import Observation

@Observable
final class PrinterLink {
    enum State: Equatable {
        case off, connecting, connected, failed(String)
    }

    private(set) var state: State = .off
    /// The printer's "print" object, every report merged into it.
    private(set) var report: [String: Any] = [:]
    private(set) var updatedAt: Date?
    /// Called on each report, after it's merged.
    @ObservationIgnored var onReport: (([String: Any]) -> Void)?

    @ObservationIgnored private var config: PrinterConfig?
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var buffer = Data()
    @ObservationIgnored private var pinger: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var attempts = 0
    @ObservationIgnored private var sequence = 1

    var isConnected: Bool { state == .connected }

    func start() {
        guard connection == nil else { return }
        guard let config = PrinterConfig.load() else {
            state = .failed("No printer saved: its address, serial and access code go in ~/.kiln/config.yaml")
            return
        }
        self.config = config
        connect()
    }

    func stop() {
        retry?.cancel()
        pinger?.cancel()
        if let connection {
            connection.send(content: Data([0xE0, 0]), completion: .idempotent)
            connection.cancel()
        }
        connection = nil
        state = .off
    }

    /// Asks the printer for everything, now.
    func refresh() {
        publish(["pushing": ["sequence_id": "0", "command": "pushall"]])
    }

    /// Sends a command, with a fresh sequence id put in.
    func send(_ section: String, _ command: [String: Any]) {
        sequence += 1
        var body = command
        body["sequence_id"] = String(sequence)
        publish([section: body])
    }

    // MARK: The connection

    private func connect() {
        guard let config else { return }
        state = .connecting
        buffer = Data()
        let tls = NWProtocolTLS.Options()
        // The printer's certificate is its own, self-signed: Bambu Studio
        // accepts it, and so does this, on the LAN only.
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in complete(true) }, .main)
        let parameters = NWParameters(tls: tls)
        let connection = NWConnection(host: NWEndpoint.Host(config.host), port: 8883, using: parameters)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] new in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.changed(new, on: connection) } }
        }
        connection.start(queue: .main)
    }

    private func changed(_ new: NWConnection.State, on connection: NWConnection) {
        guard connection === self.connection else { return }
        switch new {
        case .ready:
            sendConnect()
            receive(on: connection)
        case .failed(let error), .waiting(let error):
            lost("Can't reach the printer: \(error.localizedDescription)")
        case .cancelled:
            break
        default:
            break
        }
    }

    private func lost(_ why: String) {
        pinger?.cancel()
        connection?.cancel()
        connection = nil
        state = .failed(why)
        attempts += 1
        let wait = min(30.0, pow(2, Double(min(attempts, 5))))
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.connect()
        }
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, complete, error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, connection === self.connection else { return }
                    if let data { self.buffer.append(data); self.drain() }
                    if let error { self.lost("The printer's connection dropped: \(error.localizedDescription)"); return }
                    if complete { self.lost("The printer closed the connection"); return }
                    self.receive(on: connection)
                }
            }
        }
    }

    // MARK: MQTT

    private func sendConnect() {
        guard let config else { return }
        var body = MQTT.string("MQTT") + Data([4, 0xC2]) + MQTT.uint16(60)
        body += MQTT.string("spools-\(UUID().uuidString.prefix(8))")
        body += MQTT.string("bblp") + MQTT.string(config.accessCode)
        write(MQTT.packet(0x10, body))
    }

    private func publish(_ message: [String: Any]) {
        guard let config, isConnected, let json = try? JSONSerialization.data(withJSONObject: message) else { return }
        write(MQTT.packet(0x30, MQTT.string("device/\(config.serial)/request") + json))
    }

    private func write(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }

    /// Takes whole packets off the front of the buffer.
    private func drain() {
        while let (type, payload, used) = MQTT.packet(in: buffer) {
            buffer.removeSubrange(buffer.startIndex..<buffer.startIndex + used)
            handle(type, payload)
        }
    }

    private func handle(_ type: UInt8, _ payload: Data) {
        guard let config else { return }
        switch type {
        case 0x20:      // CONNACK
            guard payload.count >= 2, payload[payload.startIndex + 1] == 0 else {
                stop()
                state = .failed("The printer refused the connection: is the access code right, and LAN mode on?")
                return
            }
            state = .connected
            attempts = 0
            write(MQTT.packet(0x82, MQTT.uint16(1) + MQTT.string("device/\(config.serial)/report") + Data([0])))
            refresh()
            pinger?.cancel()
            pinger = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    self?.write(Data([0xC0, 0]))      // PINGREQ
                }
            }
        case 0x30:      // PUBLISH
            guard payload.count >= 2 else { return }
            let topicLength = Int(payload[payload.startIndex]) << 8 | Int(payload[payload.startIndex + 1])
            let body = payload.dropFirst(2 + topicLength)
            guard let message = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let print = message["print"] as? [String: Any] else { return }
            report = Self.merge(report, print)
            updatedAt = Date()
            onReport?(report)
        default:
            break
        }
    }

    /// The printer sends whole and partial reports; a partial one changes
    /// only what it names, objects merged into objects.
    static func merge(_ old: [String: Any], _ new: [String: Any]) -> [String: Any] {
        var merged = old
        for (key, value) in new {
            if let inner = value as? [String: Any], let existing = merged[key] as? [String: Any] {
                merged[key] = merge(existing, inner)
            } else {
                merged[key] = value
            }
        }
        return merged
    }
}

/// MQTT 3.1.1's wire format, the little of it this needs.
nonisolated enum MQTT {
    static func string(_ text: String) -> Data { uint16(text.utf8.count) + Data(text.utf8) }

    static func uint16(_ value: Int) -> Data { Data([UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]) }

    static func packet(_ header: UInt8, _ body: Data) -> Data {
        var length = Data(), n = body.count
        repeat {
            var byte = UInt8(n % 128)
            n /= 128
            if n > 0 { byte |= 0x80 }
            length.append(byte)
        } while n > 0
        return Data([header]) + length + body
    }

    /// The first whole packet in data: its type, payload and the bytes it
    /// took; nil if there isn't a whole one yet.
    static func packet(in data: Data) -> (UInt8, Data, Int)? {
        guard data.count >= 2 else { return nil }
        let bytes = [UInt8](data.prefix(5))
        var length = 0, shift = 0, index = 1
        while true {
            guard index < bytes.count else { return nil }
            let byte = bytes[index]
            length |= Int(byte & 0x7F) << shift
            index += 1
            if byte & 0x80 == 0 { break }
            shift += 7
            if shift > 21 { return nil }
        }
        guard data.count >= index + length else { return nil }
        let start = data.startIndex + index
        return (bytes[0] & 0xF0, data.subdata(in: start..<start + length), index + length)
    }
}
