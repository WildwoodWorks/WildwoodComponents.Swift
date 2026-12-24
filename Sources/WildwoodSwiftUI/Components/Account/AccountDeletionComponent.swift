#if os(iOS)
// "Delete my account" and "Download my data" for the signed-in user. Parity with .NET
// AccountDeletionComponent and the React / React Native AccountDeletionComponent; the decisions live
// in ``WildwoodAccountDeletionModel``.

import SwiftUI
import UIKit
import WildwoodCore
import WildwoodTestIDs

public struct AccountDeletionComponent: View {
    @Environment(\.wildwoodClient) private var client

    private let signOutOnDeletion: Bool
    private let onDeletionScheduled: ((AccountDeletionResult) -> Void)?
    private let onDeletionCompleted: ((AccountDeletionResult) -> Void)?
    private let onDeletionCancelled: (() -> Void)?
    private let onExport: ((AccountDataExport) -> Void)?

    @State private var model: WildwoodAccountDeletionModel?
    @State private var password = ""
    @State private var emailCode = ""
    @State private var typedWord = ""
    @State private var sharedFile: SharedExportFile?
    @State private var exportDirectory: URL?

    /// - Parameters:
    ///   - signOutOnDeletion: clear the local session after a scheduled or completed deletion.
    ///   - onDeletionScheduled: the API has signed the user out everywhere, and the local session is
    ///     cleared right after this runs.
    ///   - onDeletionCompleted: the account was erased at once; `erasureReference` is set.
    ///   - onDeletionCancelled: the user kept their account.
    ///   - onExport: saves the export yourself. By default the JSON file goes to the share sheet.
    public init(
        signOutOnDeletion: Bool = true,
        onDeletionScheduled: ((AccountDeletionResult) -> Void)? = nil,
        onDeletionCompleted: ((AccountDeletionResult) -> Void)? = nil,
        onDeletionCancelled: (() -> Void)? = nil,
        onExport: ((AccountDataExport) -> Void)? = nil
    ) {
        self.signOutOnDeletion = signOutOnDeletion
        self.onDeletionScheduled = onDeletionScheduled
        self.onDeletionCompleted = onDeletionCompleted
        self.onDeletionCancelled = onDeletionCancelled
        self.onExport = onExport
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let model {
                content(model)
            } else {
                LoadingSpinnerView(label: "Loading account settings…")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccountDeletionTestID.root)
        .sheet(item: $sharedFile, onDismiss: removeExportFile) { file in
            ShareSheet(url: file.url)
        }
        .task {
            if let model {
                if !model.loaded { await model.load() }
                return
            }
            guard let client = requireClient(client, component: "AccountDeletionComponent") else { return }
            let created = WildwoodAccountDeletionModel(client: client, signOutOnDeletion: signOutOnDeletion)
            created.onDeletionScheduled = onDeletionScheduled
            created.onDeletionCompleted = onDeletionCompleted
            created.onDeletionCancelled = onDeletionCancelled
            model = created
            await created.load()
        }
    }

    @ViewBuilder private func content(_ model: WildwoodAccountDeletionModel) -> some View {
        if let error = model.errorMessage {
            ErrorBannerView(message: error) { model.clearMessages() }
                .accessibilityIdentifier(AccountDeletionTestID.error)
        }
        if let success = model.successMessage, model.state != .erased {
            Label(success, systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(.green)
                .accessibilityIdentifier(AccountDeletionTestID.success)
        }

        if !model.loaded {
            LoadingSpinnerView(label: "Loading account settings…")
        } else if let state = model.state {
            if model.status?.exportEnabled == true, state != .erased, state != .scheduled {
                exportSection(model)
                Divider()
            }
            section(state, model: model)
        }
    }

    @ViewBuilder private func section(
        _ state: AccountDeletionTestID.State,
        model: WildwoodAccountDeletionModel
    ) -> some View {
        switch state {
        case .disabled:
            Text("To delete your account, contact the app's support team.")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(AccountDeletionTestID.state(.disabled))
        case .scheduled:
            Text("Your account will be deleted on \(Self.date(model.result?.scheduledFor)). You have been signed out. Sign in again before then if you change your mind.")
                .accessibilityIdentifier(AccountDeletionTestID.state(.scheduled))
        case .erased:
            stateGroup(.erased) { erasedSection(model) }
        case .pending:
            stateGroup(.pending) { pendingSection(model) }
        case .ready:
            stateGroup(.ready) { readySection(model) }
        }
    }

    private func stateGroup(
        _ state: AccountDeletionTestID.State,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AccountDeletionTestID.state(state))
    }

    @ViewBuilder private func exportSection(_ model: WildwoodAccountDeletionModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Download my data").font(.headline)
            Text("A copy of the personal data we hold about you, as a JSON file.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Download my data") { Task { await export(model) } }
                .buttonStyle(.bordered)
                .disabled(model.isLoading)
                .accessibilityIdentifier(AccountDeletionTestID.exportButton)
        }
    }

    @ViewBuilder private func erasedSection(_ model: WildwoodAccountDeletionModel) -> some View {
        Text("Your account and personal data have been deleted.")
        if let reference = model.result?.erasureReference, !reference.isEmpty {
            Text("Your erasure reference:")
            Text(reference)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .accessibilityIdentifier(AccountDeletionTestID.erasureReference)
            Text("Keep it in case you need to ask us about this deletion.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func pendingSection(_ model: WildwoodAccountDeletionModel) -> some View {
        Text("Your account is scheduled for deletion").font(.headline)
        Text("It will be deleted on \(Self.date(model.status?.pending?.scheduledFor)), with all of your personal data.")
        Button("Keep my account") { Task { await model.cancelDeletion() } }
            .buttonStyle(.borderedProminent)
            .disabled(model.isLoading)
            .accessibilityIdentifier(AccountDeletionTestID.cancel)
    }

    @ViewBuilder private func readySection(_ model: WildwoodAccountDeletionModel) -> some View {
        Text("Delete my account").font(.headline)
        Text(Self.gracePeriodText(days: model.status?.gracePeriodDays ?? 0))
        Text("We delete your account and your personal data. An organization you belong to may keep the work you did there, no longer linked to your account. Records the law requires us to keep, such as payments, are kept without your name or email.")
            .font(.callout)
            .foregroundStyle(.secondary)

        if model.status?.confirmation == .password {
            WildwoodSecureField("Password", text: $password, identifier: AccountDeletionTestID.password)
        } else if model.status?.confirmation == .emailCode {
            Button(model.codeSent ? "Send another code" : "Email me a code") { Task { await model.sendCode() } }
                .buttonStyle(.bordered)
                .disabled(model.isLoading)
                .accessibilityIdentifier(AccountDeletionTestID.sendCode)
            TextField("Confirmation code", text: $emailCode)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .accessibilityIdentifier(AccountDeletionTestID.code)
        }

        TextField("Type \(WildwoodAccountDeletionModel.confirmWord) to confirm", text: $typedWord)
            .textFieldStyle(.roundedBorder)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .accessibilityIdentifier(AccountDeletionTestID.confirm)

        Button("Delete my account", role: .destructive) { Task { await delete(model) } }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canSubmit(password: password, emailCode: emailCode, typedWord: typedWord))
            .accessibilityIdentifier(AccountDeletionTestID.submit)
    }

    // MARK: - Actions

    private func delete(_ model: WildwoodAccountDeletionModel) async {
        let confirmation = model.status?.confirmation
        let outcome = await model.requestDeletion(
            password: confirmation == .password ? password : nil,
            emailCode: confirmation == .emailCode ? emailCode : nil
        )
        password = ""
        if outcome != nil {
            typedWord = ""
            emailCode = ""
        }
    }

    private func export(_ model: WildwoodAccountDeletionModel) async {
        guard let exported = await model.exportData() else { return }
        if let onExport {
            onExport(exported)
            return
        }
        // Its own directory, so the shared file keeps the name the API gave it.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("wildwood-export-\(UUID().uuidString)", isDirectory: true)
        exportDirectory = directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(exported.fileName)
            try exported.content.write(to: url, options: [.atomic, .completeFileProtection])
            sharedFile = SharedExportFile(url: url)
        } catch {
            removeExportFile()
            model.reportShareFailure()
        }
    }

    /// The file holds the user's personal data, so it goes as soon as the share sheet closes.
    private func removeExportFile() {
        guard let directory = exportDirectory else { return }
        exportDirectory = nil
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Text

    private static func date(_ date: Date?) -> String {
        date?.formatted(date: .long, time: .omitted) ?? ""
    }

    private static func gracePeriodText(days: Int) -> String {
        days > 0
            ? "Your account will be deleted \(days) day\(days == 1 ? "" : "s") after you confirm. You will be signed out, and you can cancel by signing in again before then."
            : "Your account will be deleted as soon as you confirm. This cannot be undone."
    }
}

private struct SharedExportFile: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
