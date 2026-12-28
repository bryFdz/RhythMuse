import SwiftUI

struct HomeView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var ui: UIState

    var body: some View {
        Group {
            if library.tracks.isEmpty { emptyState } else { content }
        }
        .background(Theme.background)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Text("RhythMuse").font(.inter(40, .heavy))
            Text(tr("Música, con estilo")).font(.inter(16, .medium)).foregroundStyle(Theme.dim)
            if library.scanning { ProgressView() }
            ImportCard().padding(.top, 20)
            chartsLink
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var content: some View {
        let top = library.mostPlayed
        let recent = Array(library.history.prefix(12))
        let added = Array(library.recentlyAdded.prefix(12))
        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                if let hero = top.first ?? added.first {
                    HeroView(track: hero, label: top.isEmpty ? tr("Recién añadida") : tr("En repetición"),
                             queue: top.isEmpty ? added : top)
                }
                chartsLink.padding(.horizontal, 20)
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle(title: tr("Escuchado recientemente"), route: .history).padding(.horizontal, 20)
                    shelf(recent, liked: true)
                }
                if !top.isEmpty {
                    VStack(spacing: 12) {
                        SectionTitle(title: tr("Lo más escuchado"), route: .topPlayed)
                        ForEach(Array(top.prefix(5).enumerated()), id: \.element.id) { i, track in
                            TrackRow(track: track, number: i + 1, scope: top.map(\.id)) { player.play(top, startAt: i) }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle(title: tr("Añadidas hace poco"), route: .recentlyAdded).padding(.horizontal, 20)
                    shelf(added, liked: false)
                }
            }
            .padding(.bottom, 170)
        }
        .ignoresSafeArea(edges: .top)
    }

    private var chartsLink: some View {
        NavigationLink(value: Route.charts) {
            Card {
                HStack(spacing: 12) {
                    Image(systemName: "chart.bar.fill").foregroundStyle(.tint)
                    Text(tr("Éxitos del momento")).font(.inter(15, .bold)).foregroundStyle(.white)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Theme.dim)
                }
            }
        }
        .buttonStyle(PressStyle())
    }

    private func shelf(_ tracks: [Track], liked: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                if liked {
                    NavigationLink(value: Route.liked) {
                        card(title: tr("Favoritos"), subtitle: songCount(library.favorites.count)) {
                            LikedCover(size: 132)
                        }
                    }
                    .buttonStyle(PressStyle())
                }
                ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                    Button { player.play(tracks, startAt: i) } label: {
                        card(title: track.title, subtitle: shownName(track.artist)) {
                            ArtworkView(id: track.id, size: 132)
                        }
                    }
                    .buttonStyle(PressStyle())
                    .contextMenu { TrackMenu(track: track) }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func card<Cover: View>(title: String, subtitle: String, @ViewBuilder cover: () -> Cover) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            cover()
            Text(title).font(.inter(13, .bold)).lineLimit(1)
            Text(subtitle).font(.inter(12, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
        }
        .foregroundStyle(.white)
        .frame(width: 132, alignment: .leading)
    }
}

struct HeroView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var ui: UIState
    let track: Track
    let label: String
    let queue: [Track]

    var body: some View {
        CoverImage(id: track.id, iconSize: 90)
            .frame(height: 440)
            .overlay {
                LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0),
                                       .init(color: .clear, location: 0.35),
                                       .init(color: .black, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(label).font(.inter(15, .semibold)).foregroundStyle(Theme.dim)
                    Text(track.title).font(.inter(26, .bold)).lineLimit(2)
                    Button {
                        player.play(queue, startAt: queue.firstIndex(of: track) ?? 0)
                    } label: {
                        Label(tr("Reproducir"), systemImage: "play.fill")
                    }
                    .buttonStyle(PillStyle())
                }
                .padding(20)
            }
    }
}

struct ImportCard: View {
    @EnvironmentObject var ui: UIState

    var body: some View {
        Button { ui.importing = true } label: {
            VStack(spacing: 14) {
                HStack(spacing: 14) {
                    ForEach(["folder.fill", "music.note", "waveform", "text.quote"], id: \.self) { icon in
                        Image(systemName: icon)
                            .font(.system(size: 20, weight: .bold))
                            .frame(width: 50, height: 50)
                            .background(Theme.chip, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                Text(tr("¡Importa tu música aquí!")).font(.inter(16, .bold))
            }
            .foregroundStyle(.white)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }
}
