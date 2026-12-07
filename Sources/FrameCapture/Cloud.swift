import AppKit
import SwiftUI

struct CloudClient {
    let database: URL
    let publishableKey: String
    let worker: URL

    init(database: String, publishableKey: String, worker: String) throws {
        guard !publishableKey.isEmpty, let database = Self.origin(database),
              let worker = Self.origin(worker) else { throw CloudError.configuration }
        self.database = database
        self.publishableKey = publishableKey
        self.worker = worker
    }

    static func origin(_ value: String) -> URL? {
        guard let parts = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return nil }
        return parts.url
    }

    func signIn(email: String, password: String) async throws -> String {
        var parts = URLComponents(url: database.appending(path: "auth/v1/token"), resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "grant_type", value: "password")]
        var request = URLRequest(url: parts.url!)
        request.httpMethod = "POST"
        request.setValue("rCapture/0.2.0", forHTTPHeaderField: "User-Agent")
        request.setValue(publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Login(email: email, password: password))
        let (data, result) = try await URLSession.shared.data(for: request)
        try validate(result, expectedStatus: 200)
        return try JSONDecoder().decode(Session.self, from: data).access_token
    }

    func upload(_ file: CaptureFile, token: String) async throws -> URL {
        let size = try file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 25 * 1024 * 1024 else { throw CloudError.limit }
        var request = URLRequest(url: worker.appending(path: "v1/shares"))
        request.httpMethod = "POST"
        request.setValue("rCapture/0.2.0", forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(file.isVideo ? "video/quicktime" : "image/png", forHTTPHeaderField: "Content-Type")
        let (data, result) = try await URLSession.shared.upload(for: request, fromFile: file.url)
        try validate(result, expectedStatus: 201)
        let link = try JSONDecoder().decode(Share.self, from: data).url
        guard owns(link) else { throw CloudError.unexpectedResponse }
        return link
    }

    func owns(_ link: URL) -> Bool {
        let parts = link.pathComponents
        return link.scheme == worker.scheme && link.host == worker.host && link.port == worker.port
            && link.user == nil && link.password == nil && link.query == nil && link.fragment == nil
            && parts.count == 3 && parts[1] == "s" && UUID(uuidString: parts[2]) != nil
    }

    func revoke(_ link: URL, token: String) async throws {
        guard owns(link) else { throw CloudError.configuration }
        var request = URLRequest(url: link)
        request.httpMethod = "DELETE"
        request.setValue("rCapture/0.2.0", forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (_, result) = try await URLSession.shared.data(for: request)
        try validate(result, expectedStatus: 204)
    }

    private func validate(_ response: URLResponse, expectedStatus: Int) throws {
        guard let response = response as? HTTPURLResponse else { throw CloudError.unexpectedResponse }
        guard response.statusCode == expectedStatus else { throw CloudError.rejected(response.statusCode) }
    }

    private struct Login: Encodable { let email: String; let password: String }
    private struct Session: Decodable { let access_token: String }
    private struct Share: Decodable { let url: URL }
}

enum CloudError: LocalizedError {
    case configuration, limit, unexpectedResponse, rejected(Int)

    var errorDescription: String? {
        switch self {
        case .configuration: "Enter the HTTPS origins and publishable key in Sharing settings."
        case .limit: "Shared files must be 25 MiB or smaller."
        case .unexpectedResponse: "The sharing service returned an unexpected response."
        case .rejected(400), .rejected(401): "Sign in with a valid account and try again."
        case .rejected(404): "This share is unavailable to your account."
        case .rejected(let code): "The sharing service returned HTTP \(code)."
        }
    }
}

@MainActor @Observable
final class CloudModel {
    var authenticated = false
    var busy = false
    var links: [String: String] = UserDefaults.standard.dictionary(forKey: "shareLinks") as? [String: String] ?? [:]
    private var client: CloudClient?
    private var token: String?

    func signIn(database: String, key: String, worker: String, email: String, password: String) async throws {
        let client = try CloudClient(database: database, publishableKey: key, worker: worker)
        let token = try await client.signIn(email: email, password: password)
        self.client = client
        self.token = token
        authenticated = true
    }

    func signOut() {
        client = nil
        token = nil
        authenticated = false
    }

    func link(for file: CaptureFile) -> URL? {
        links[file.url.lastPathComponent].flatMap(URL.init(string:))
    }

    func share(_ file: CaptureFile) async throws -> URL {
        guard let client, let token else { throw CloudError.rejected(401) }
        let link = try await client.upload(file, token: token)
        links[file.url.lastPathComponent] = link.absoluteString
        UserDefaults.standard.set(links, forKey: "shareLinks")
        return link
    }

    func revoke(_ file: CaptureFile) async throws {
        guard let client, let token, let link = link(for: file) else { throw CloudError.configuration }
        try await client.revoke(link, token: token)
        links[file.url.lastPathComponent] = nil
        UserDefaults.standard.set(links, forKey: "shareLinks")
    }
}

struct SharingSettings: View {
    let model: CaptureModel
    @AppStorage("cloudDatabase") private var database = (Bundle.main.object(forInfoDictionaryKey: "rCaptureSupabaseOrigin") ?? Bundle.main.object(forInfoDictionaryKey: "FrameCaptureSupabaseOrigin")) as? String ?? ""
    @AppStorage("cloudKey") private var key = (Bundle.main.object(forInfoDictionaryKey: "rCaptureSupabasePublicKey") ?? Bundle.main.object(forInfoDictionaryKey: "FrameCaptureSupabasePublicKey")) as? String ?? ""
    @AppStorage("cloudWorker") private var worker = (Bundle.main.object(forInfoDictionaryKey: "rCaptureShareOrigin") ?? Bundle.main.object(forInfoDictionaryKey: "FrameCaptureShareOrigin")) as? String ?? ""
    @State private var email = ""
    @State private var password = ""
    @State private var error: String?

    var body: some View {
        Form {
            if model.cloud.authenticated {
                Button("Sign Out") { model.cloud.signOut() }.disabled(model.cloud.busy)
            } else {
                TextField("Supabase URL", text: $database)
                TextField("Publishable key", text: $key)
                TextField("Sharing service URL", text: $worker)
                TextField("Email", text: $email)
                SecureField("Password", text: $password)
                Button("Sign In") { signIn() }
                    .disabled(model.cloud.busy || email.isEmpty || password.isEmpty)
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .formStyle(.grouped)
    }

    private func signIn() {
        model.cloud.busy = true
        error = nil
        let submittedPassword = password
        password = ""
        Task {
            defer { model.cloud.busy = false }
            do {
                try await model.cloud.signIn(
                    database: database, key: key, worker: worker, email: email, password: submittedPassword
                )
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct CloudActions: View {
    let file: CaptureFile
    let model: CaptureModel
    @State private var confirmRevocation = false

    var body: some View {
        if let link = model.cloud.link(for: file) {
            Menu("Share Link", systemImage: "link") {
                Button("Copy Link") { copy(link) }
                Link("Open Link", destination: link)
                Button("Revoke Link", role: .destructive) { confirmRevocation = true }
                    .disabled(!model.cloud.authenticated || model.cloud.busy)
            }
            .confirmationDialog("Revoke this share link?", isPresented: $confirmRevocation) {
                Button("Revoke Link", role: .destructive) {
                    perform {
                        try await model.cloud.revoke(file)
                        model.status = "Link revoked"
                    }
                }
            }
        } else if model.cloud.authenticated {
            Button("Share", systemImage: "link") {
                perform { copy(try await model.cloud.share(file)) }
            }
            .disabled(model.cloud.busy)
        } else {
            SettingsLink { Label("Set Up Sharing", systemImage: "link") }
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !model.cloud.busy else { return }
        model.cloud.busy = true
        Task {
            defer { model.cloud.busy = false }
            do { try await action() }
            catch { model.failure = error.localizedDescription }
        }
    }

    private func copy(_ link: URL) {
        try? CaptureClipboard.copyText(link.absoluteString)
        model.status = "Share link copied"
    }
}
