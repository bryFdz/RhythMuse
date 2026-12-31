import Foundation
import TDLibKit

struct TelegramChat: Identifiable, Equatable {
    let id: Int64
    let title: String
}

// Signs in with the user's own account through TDLib, Telegram's official library.
@MainActor
final class Telegram: ObservableObject {
    static let shared = Telegram()

    enum Step: Equatable {
        case idle, connecting, phone, email, emailCode, code, password, ready, unsupported
    }

    @Published private(set) var step = Step.idle
    @Published private(set) var error = ""
    @Published private(set) var busy = false

    private var manager: TDLibClientManager? = nil
    private var client: TDLibClient? = nil
    private var finished: [Int64: String] = [:]     // temporary message id -> error, "" if sent

    // Creates the connection the first time it is needed.
    func start() {
        guard Keys.hasTelegram else { return }
        if client != nil {
            // A previous attempt was rejected (bad keys): try again with the current ones.
            if step == .idle { step = .connecting; configure() }
            return
        }
        step = .connecting
        error = ""
        let manager = self.manager ?? TDLibClientManager()
        self.manager = manager
        client = manager.createClient { data, client in
            guard let update = try? client.decoder.decode(Update.self, from: data) else { return }
            Task { @MainActor in Telegram.shared.handle(update) }
        }
    }

    private func handle(_ update: Update) {
        switch update {
        case .updateAuthorizationState(let change):
            switch change.authorizationState {
            case .authorizationStateWaitTdlibParameters: configure()
            case .authorizationStateWaitPhoneNumber: step = .phone
            case .authorizationStateWaitEmailAddress: step = .email
            case .authorizationStateWaitEmailCode: step = .emailCode
            case .authorizationStateWaitCode: step = .code
            case .authorizationStateWaitPassword: step = .password
            case .authorizationStateReady: step = .ready
            case .authorizationStateClosed:
                client = nil
                step = .idle
            case .authorizationStateLoggingOut, .authorizationStateClosing: step = .connecting
            default: step = .unsupported
            }
        case .updateMessageSendSucceeded(let sent): finished[sent.oldMessageId] = ""
        case .updateMessageSendFailed(let failed): finished[failed.oldMessageId] = failed.error.message
        default: break
        }
    }

    private func configure() {
        guard let client else { return }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("telegram")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        run(failed: .idle) {
            _ = try await client.setTdlibParameters(
                apiHash: Keys.apiHash, apiId: Keys.apiID, applicationVersion: "2.3",
                databaseDirectory: base.appendingPathComponent("db").path, databaseEncryptionKey: Data(),
                deviceModel: "iPhone", filesDirectory: base.appendingPathComponent("files").path,
                systemLanguageCode: Language.current, systemVersion: "",
                useChatInfoDatabase: true, useFileDatabase: false, useMessageDatabase: false,
                useSecretChats: false, useTestDc: false)
        }
    }

    // Sends what the user typed in the current sign-in step.
    func submit(_ text: String) {
        guard let client else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let current = step
        run {
            switch current {
            case .phone: _ = try await client.setAuthenticationPhoneNumber(phoneNumber: value, settings: nil)
            case .email: _ = try await client.setAuthenticationEmailAddress(emailAddress: value)
            case .emailCode:
                _ = try await client.checkAuthenticationEmailCode(
                    code: .emailAddressAuthenticationCode(.init(code: value)))
            case .code: _ = try await client.checkAuthenticationCode(code: value)
            case .password: _ = try await client.checkAuthenticationPassword(password: text)
            default: break
            }
        }
    }

    // Also used to start over, for example after correcting a wrong api_id.
    func logOut() {
        guard let client else { return }
        run { _ = try await client.logOut() }
    }

    private func run(failed: Step? = nil, _ work: @escaping () async throws -> Void) {
        busy = true
        error = ""
        Task {
            do {
                try await work()
            } catch {
                self.error = Telegram.describe(error)
                if let failed { self.step = failed }
            }
            busy = false
        }
    }

    static func describe(_ error: Swift.Error) -> String {
        (error as? TDLibKit.Error)?.message ?? error.localizedDescription
    }

    // Saved Messages first, then the recent chats or the ones that match the search.
    func chats(matching query: String) async throws -> [TelegramChat] {
        guard let client else { return [] }
        let me = try await client.getMe()
        let saved = try await client.createPrivateChat(force: false, userId: me.id)
        var ids: [Int64] = []
        if query.isEmpty {
            _ = try? await client.loadChats(chatList: .chatListMain, limit: 30)     // fails when all are loaded
            ids = try await client.getChats(chatList: .chatListMain, limit: 30).chatIds
        } else {
            ids = try await client.searchChats(limit: 20, query: query, typeFilter: nil).chatIds
        }
        var result = query.isEmpty ? [TelegramChat(id: saved.id, title: tr("Mensajes guardados"))] : []
        for id in ids where id != saved.id {
            if let chat = try? await client.getChat(chatId: id) {
                result.append(TelegramChat(id: chat.id, title: chat.title))
            }
        }
        return result
    }

    // True once Telegram confirms it; false if it is still waiting for the connection.
    func send(_ text: String, to chat: TelegramChat) async throws -> Bool {
        guard let client else { return false }
        // A chat saved in a node may not be loaded yet in this session.
        if (try? await client.getChat(chatId: chat.id)) == nil {
            if try await client.getMe().id == chat.id {
                _ = try await client.createPrivateChat(force: false, userId: chat.id)
            } else {
                _ = try? await client.loadChats(chatList: .chatListMain, limit: 100)
            }
        }
        let content = InputMessageContent.inputMessageText(InputMessageText(
            clearDraft: false, linkPreviewOptions: nil, text: FormattedText(entities: [], text: text)))
        let message = try await client.sendMessage(chatId: chat.id, inputMessageContent: content,
                                                   options: nil, replyMarkup: nil, replyTo: nil, topicId: nil)
        for _ in 0..<80 {
            if let failure = finished[message.id] {
                finished[message.id] = nil
                if failure.isEmpty { return true }
                throw SendError(text: failure)
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        return false
    }

    struct SendError: LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }
}
