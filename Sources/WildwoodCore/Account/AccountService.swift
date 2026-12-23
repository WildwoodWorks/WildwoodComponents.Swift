// Account deletion and data export, ported from @wildwood/core/src/account/accountService.ts.
// Every call acts on the signed-in user only; there is no user id to pass.
//
// PARITY: endpoint paths are double-quoted string literals so the Sync parity script extracts them.

import Foundation

public final class AccountService: Sendable {
    static let defaultExportFileName = "account-export.json"

    private let http: WildwoodHttpClient

    public init(http: WildwoodHttpClient) {
        self.http = http
    }

    /// Settings for the signed-in user's app, how to confirm, and any scheduled deletion.
    public func getDeletionStatus() async throws -> AccountDeletionStatus {
        try await http.get("api/account/deletion")
    }

    /// Emails a one-time confirmation code. Only for ``AccountDeletionConfirmation/emailCode``
    /// (users with no password).
    public func sendDeletionCode() async throws {
        try await http.postVoid("api/account/deletion/code")
    }

    /// Schedules the deletion, or erases at once when the app's grace period is 0. When the result's
    /// ``AccountDeletionResult/endedSessions`` is true the API has signed the user out everywhere, so
    /// sign out locally too. A wrong password or code throws a ``WildwoodError`` with status 401.
    public func requestDeletion(password: String? = nil, emailCode: String? = nil) async throws -> AccountDeletionResult {
        let code = emailCode?.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = DeletionRequestBody(
            password: password?.isEmpty == false ? password : nil,
            emailCode: code?.isEmpty == false ? code : nil
        )
        // The handler answers a wrong confirmation with 401; a refresh-and-replay would repeat the
        // attempt and count it twice toward the account lockout.
        return try await http.post("api/account/deletion", body: body, skipRefreshReplay: true)
    }

    /// Cancels a scheduled deletion. Throws when there is nothing to cancel or it has already started.
    public func cancelDeletion() async throws {
        try await http.deleteVoid("api/account/deletion")
    }

    /// A JSON copy of everything the platform holds about the signed-in user. The API allows one
    /// export every 10 minutes; a second call inside that window throws with status 429.
    public func exportData() async throws -> AccountDataExport {
        let download = try await http.getDownload("api/account/export")
        let mediaType = download.contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces)
        return AccountDataExport(
            content: download.data,
            fileName: Self.fileName(fromContentDisposition: download.contentDisposition) ?? Self.defaultExportFileName,
            contentType: mediaType?.isEmpty == false ? mediaType! : "application/json"
        )
    }

    /// Reads the file name from a Content-Disposition header (RFC 6266), preferring `filename*`.
    static func fileName(fromContentDisposition header: String?) -> String? {
        guard let header else { return nil }
        var plain: String?
        for part in header.split(separator: ";") {
            guard let equals = part.firstIndex(of: "=") else { continue }
            let key = part[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            let value = part[part.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if key == "filename*", value.lowercased().hasPrefix("utf-8''") {
                if let decoded = String(value.dropFirst(7)).removingPercentEncoding,
                   let name = sanitizedFileName(decoded) {
                    return name
                }
            } else if key == "filename" {
                plain = sanitizedFileName(value.trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
            }
        }
        return plain
    }

    /// The last path component only: the name decides where the app writes the file.
    private static func sanitizedFileName(_ name: String) -> String? {
        let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let base = last.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty || base == "." || base == ".." ? nil : base
    }
}

/// Synthesized encoding leaves nil fields out, so only the confirmation the user gave is sent.
private struct DeletionRequestBody: Encodable, Sendable {
    let password: String?
    let emailCode: String?
}
