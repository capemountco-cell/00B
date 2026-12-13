import Foundation
import BenterCore

/// Talks to the benter-api function. The OpenAI key lives there, never in the app.
struct API {
    static let endpoint = URL(string: "https://qxicmbqqyedtggaowvrr.supabase.co/functions/v1/benter-api")!
    /// Supabase's public (anon) key. It only lets the app reach the function; it is not a secret.
    static let publicKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InF4aWNtYnFxeWVkdGdnYW93dnJyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQxNTM1MDAsImV4cCI6MjEwOTcyOTUwMH0.-Maqm6RtG8nLqHyNa1OPo1kE5yQbgYOwlYatvZsHeV0"

    struct Failure: LocalizedError {
        let code: String
        var errorDescription: String? {
            switch code {
            case "ai_not_configured": return "AI isn't switched on yet. The server is waiting for its OpenAI key."
            case "ai_key_rejected": return "OpenAI rejected the server's key. It needs replacing."
            case "ai_busy": return "OpenAI is busy or out of credit. Try again shortly."
            case "daily_limit": return "Daily AI limit reached. It resets at midnight UTC."
            case "too_large": return "That's too big to send. Try a tighter screenshot."
            case "nothing_to_read": return "Add a screenshot or some text first."
            case "no_card": return "No race card found in that. Try a clearer screenshot."
            case "forbidden": return "This device's backup key doesn't match. Re-link it in Guide."
            case "offline": return "Can't reach the server. Check your connection."
            default: return "Something went wrong on the server. Try again."
            }
        }
    }

    /// A random id and secret made on first launch. Together they are the key to this install's backup.
    struct Identity: Codable, Equatable {
        var deviceID: String
        var secret: String

        var linkCode: String { "\(deviceID).\(secret)" }

        static var url: URL { Store.directory.appendingPathComponent("identity.json") }

        static func random() -> Identity {
            func hex(_ bytes: Int) -> String {
                (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
            }
            return Identity(deviceID: UUID().uuidString.lowercased(), secret: hex(32))
        }

        static func load() -> Identity {
            if let data = try? Data(contentsOf: url), let id = try? JSONDecoder().decode(Identity.self, from: data) {
                return id
            }
            let fresh = random()
            fresh.save()
            return fresh
        }

        func save() {
            try? FileManager.default.createDirectory(at: Store.directory, withIntermediateDirectories: true)
            try? JSONEncoder().encode(self).write(to: Identity.url, options: .atomic)
        }

        /// Reads a code copied from another device.
        static func parse(linkCode: String) -> Identity? {
            let parts = linkCode.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
            guard parts.count == 2, parts[0].count >= 16, parts[0].count <= 64, parts[1].count >= 24, parts[1].count <= 128,
                  parts[0].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return nil }
            return Identity(deviceID: String(parts[0]), secret: String(parts[1]))
        }
    }

    func call(_ action: String, _ extra: [String: Any] = [:]) async throws -> [String: Any] {
        let identity = Identity.load()
        var body = extra
        body["action"] = action
        body["device_id"] = identity.deviceID
        body["secret"] = identity.secret
        var request = URLRequest(url: API.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(API.publicKey)", forHTTPHeaderField: "Authorization")
        request.setValue(API.publicKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw Failure(code: "offline")
        }
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw Failure(code: object["error"] as? String ?? "server_error")
        }
        return object
    }

    func parseCard(text: String?, imageBase64: String?) async throws -> ImportedCard {
        var extra: [String: Any] = [:]
        if let text, !text.isEmpty { extra["text"] = text }
        if let imageBase64 { extra["image_base64"] = imageBase64 }
        let out = try await call("parse_card", extra)
        guard let card = out["card"] else { throw Failure(code: "no_card") }
        let data = try JSONSerialization.data(withJSONObject: card)
        do {
            return try JSONDecoder().decode(ImportedCard.self, from: data)
        } catch {
            throw Failure(code: "no_card")
        }
    }

    func brief(race: [String: Any]) async throws -> String {
        let out = try await call("brief", ["race": race])
        guard let text = out["brief"] as? String else { throw Failure(code: "server_error") }
        return text
    }

    func push(state: Any) async throws {
        _ = try await call("push", ["state": state])
    }

    func pull() async throws -> Any? {
        let out = try await call("pull")
        guard let state = out["state"], !(state is NSNull) else { return nil }
        return state
    }
}
