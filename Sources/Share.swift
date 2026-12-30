import SwiftUI

struct SongRef: Identifiable, Equatable {
    let title: String
    let artist: String
    var id: String { "\(artist) - \(title)" }
}

// "Send to…": find the full song on YouTube Music, then copy the link or send it to a Telegram chat.
struct SendView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var telegram = Telegram.shared
    let song: SongRef

    @State private var matches: [YouTubeMatch] = []
    @State private var chosen: YouTubeMatch? = nil
    @State private var loading = false
    @State private var message = ""
    @State private var choosingChat = false
    @State private var setup = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                Text(tr("Enviar a…")).font(.inter(26, .heavy)).frame(maxWidth: .infinity, alignment: .leading)
                Text(song.id).font(.inter(13, .medium)).foregroundStyle(Theme.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if setup {
                    ShareSetup()
                    Button(tr("Listo")) {
                        setup = false
                        Task { await search() }
                    }
                    .buttonStyle(PillStyle())
                } else if choosingChat, let chosen {
                    ChatPicker(text: "\(song.id)\n\(chosen.link)", back: { choosingChat = false }, done: { dismiss() })
                } else {
                    results
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background)
        .foregroundStyle(.white)
        .overlay(alignment: .top) { ToastView() }
        .task { await search() }
    }

    @ViewBuilder private var results: some View {
        if Keys.youtube.isEmpty {
            Text(tr("Falta tu clave de YouTube.")).font(.inter(14, .medium)).foregroundStyle(Theme.dim)
        }
        if loading { ProgressView() }
        if !message.isEmpty { Text(message).font(.inter(13)).foregroundStyle(Theme.dim) }
        ForEach(matches) { match in
            Button { chosen = match } label: {
                HStack(spacing: 12) {
                    AsyncImage(url: match.thumbnail) { $0.resizable().scaledToFill() } placeholder: { Theme.card }
                        .frame(width: 64, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(match.title).font(.inter(14, .semibold)).lineLimit(2)
                        Text(match.channel).font(.inter(12, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: chosen == match ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(.tint)
                }
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
        }
        if let chosen, let url = URL(string: chosen.link) {
            Link(tr("Comprobar el enlace"), destination: url).font(.inter(14, .semibold))
            HStack(spacing: 12) {
                Button(tr("Copiar enlace")) {
                    UIPasteboard.general.string = chosen.link
                    Toast.shared.show(tr("Enlace copiado"))
                }
                .buttonStyle(PillStyle(filled: false))
                Button("Telegram") { choosingChat = true }
                    .buttonStyle(PillStyle())
            }
        }
        Button(tr("Claves y cuenta")) { setup = true }
            .font(.inter(13, .semibold))
            .buttonStyle(TextPressStyle())
            .padding(.top, 8)
    }

    private func search() async {
        guard !Keys.youtube.isEmpty else {
            setup = true
            return
        }
        loading = true
        message = ""
        do {
            matches = try await YouTube.search("\(song.artist) \(song.title)")
            chosen = matches.first
            if matches.isEmpty { message = tr("Sin resultados") }
        } catch {
            message = tr("No se pudo conectar") + ": " + error.localizedDescription
        }
        loading = false
    }
}

private struct ChatPicker: View {
    @ObservedObject private var telegram = Telegram.shared
    let text: String
    let back: () -> Void
    let done: () -> Void

    @State private var query = ""
    @State private var chats: [TelegramChat] = []
    @State private var sending: Int64? = nil
    @State private var message = ""

    var body: some View {
        VStack(spacing: 14) {
            Button(tr("Atrás"), action: back).font(.inter(14, .semibold)).buttonStyle(TextPressStyle())
                .frame(maxWidth: .infinity, alignment: .leading)
            if telegram.step == .ready {
                SearchField(prompt: tr("Buscar chat"), text: $query)
                if !message.isEmpty { Text(message).font(.inter(13)).foregroundStyle(Theme.dim) }
                ForEach(chats) { chat in
                    Button { send(to: chat) } label: {
                        HStack {
                            Text(chat.title).font(.inter(16, .semibold)).lineLimit(1)
                            Spacer()
                            if sending == chat.id { ProgressView() }
                            else { Image(systemName: "paperplane.fill").foregroundStyle(.tint) }
                        }
                        .frame(height: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .disabled(sending != nil)
                }
            } else {
                ShareSetup(showKeys: !Keys.hasTelegram)
            }
        }
        .task(id: "\(query)|\(telegram.step == .ready)") { await load() }
        .onAppear { telegram.start() }
    }

    private func load() async {
        guard telegram.step == .ready else { return }
        do {
            let found = try await telegram.chats(matching: query)
            if !Task.isCancelled { chats = found }
        } catch {
            message = Telegram.describe(error)
        }
    }

    private func send(to chat: TelegramChat) {
        sending = chat.id
        message = ""
        Task {
            do {
                let sent = try await telegram.send(text, to: chat)
                Toast.shared.show(sent ? trf("Enviado a %@", chat.title) : tr("Se enviará cuando haya conexión"))
                done()
            } catch {
                message = Telegram.describe(error)
            }
            sending = nil
        }
    }
}

// Keys and Telegram sign-in, used from Settings and from "Send to…".
struct ShareSetup: View {
    @ObservedObject private var telegram = Telegram.shared
    var showKeys = true

    @AppStorage("youtubeKey") private var youtubeKey = ""
    @AppStorage("telegramApiId") private var apiID = ""
    @AppStorage("telegramApiHash") private var apiHash = ""
    @State private var answer = ""

    var body: some View {
        VStack(spacing: 14) {
            if showKeys {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(tr("Tus claves")).font(.inter(17, .bold))
                        field("YouTube API key", $youtubeKey, secret: true)
                        field("Telegram api_id", $apiID, keyboard: .numberPad)
                        field("Telegram api_hash", $apiHash, secret: true)
                        Text(tr("Se guardan solo en este teléfono.")).font(.inter(12)).foregroundStyle(Theme.dim)
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Telegram").font(.inter(17, .bold))
                    signIn
                    if !telegram.error.isEmpty {
                        Text(telegram.error).font(.inter(13)).foregroundStyle(.red)
                    }
                }
            }
        }
        .onChange(of: telegram.step) { _ in answer = "" }
        .onAppear { telegram.start() }
    }

    @ViewBuilder private var signIn: some View {
        switch telegram.step {
        case .idle:
            Button(tr("Conectar")) { telegram.start() }
                .buttonStyle(PillStyle())
                .disabled(Int(apiID.trimmingCharacters(in: .whitespaces)) == nil || apiHash.isEmpty)
        case .connecting:
            ProgressView()
        case .phone:
            ask(tr("Número de teléfono con el código del país (+53…)"), keyboard: .phonePad)
        case .email:
            ask(tr("Correo electrónico"), keyboard: .emailAddress)
        case .emailCode:
            ask(tr("Código que llegó al correo"), keyboard: .numberPad)
        case .code:
            ask(tr("Código que te envió Telegram"), keyboard: .numberPad)
        case .password:
            ask(tr("Contraseña de verificación en dos pasos"), secret: true)
        case .ready:
            Label(tr("Sesión iniciada"), systemImage: "checkmark.circle.fill").font(.inter(14, .semibold))
            Button(tr("Cerrar sesión")) { telegram.logOut() }.buttonStyle(PillStyle(filled: false))
        case .unsupported:
            Text(tr("Telegram pide un paso que la app no admite. Complétalo en la app oficial."))
                .font(.inter(13)).foregroundStyle(Theme.dim)
        }
        if [.phone, .email, .emailCode, .code, .password, .unsupported].contains(telegram.step) {
            Button(tr("Empezar de nuevo")) { telegram.logOut() }
                .font(.inter(13, .semibold))
                .buttonStyle(TextPressStyle())
        }
    }

    @ViewBuilder private func ask(_ prompt: String, keyboard: UIKeyboardType = .default, secret: Bool = false) -> some View {
        Text(prompt).font(.inter(13, .medium)).foregroundStyle(Theme.dim)
        field("", $answer, keyboard: keyboard, secret: secret)
        HStack {
            Button(tr("Continuar")) { telegram.submit(answer) }
                .buttonStyle(PillStyle())
                .disabled(telegram.busy)
            if telegram.busy { ProgressView() }
        }
    }

    private func field(_ prompt: String, _ text: Binding<String>, keyboard: UIKeyboardType = .default,
                       secret: Bool = false) -> some View {
        Group {
            if secret { SecureField(prompt, text: text) } else { TextField(prompt, text: text) }
        }
        .keyboardType(keyboard)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .font(.inter(15, .medium))
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct SharingSettingsView: View {
    var body: some View {
        SubScreen(title: tr("Enviar a…")) { ShareSetup() }
    }
}
