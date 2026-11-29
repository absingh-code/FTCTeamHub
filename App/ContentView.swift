import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(AuthenticationViewModel.self) private var auth

    var body: some View {
        switch auth.authState {
        case .checking:
            ProgressView("Restoring session")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DS.Color.background)
        case .signedOut, .signingIn, .error:
            AuthenticationView()
        case .verifyEmail(let address):
            VerifyEmailView(address: address)
        case .membership:
            MembershipView()
        case .signedIn(let user):
            if let team = auth.team, let workspace = auth.workspace {
                if workspace.recordsReady {
                    MainTabView(team: team, scope: user.id + ":" + team.id, packetFolder: workspace.privateFolder)
                        .modelContainer(workspace.container)
                        .environment(\.teamWorkspace, workspace)
                        .id(user.id + ":" + team.id)
                } else {
                    VStack(spacing: DS.Spacing.lg) {
                        if let error = workspace.syncError {
                            DataNotice(title: "Workspace unavailable", detail: error,
                                       icon: "arrow.trianglehead.clockwise", retry: workspace.reconnect)
                        } else {
                            ProgressView("Loading \(team.name)")
                        }
                        Button("Team Access", action: auth.switchTeam)
                        Button("Sign Out", action: auth.signOut)
                    }
                    .padding()
                }
            } else {
                #if DEBUG
                if let team = auth.team {
                    PreviewWorkspace(team: team)
                        .modelContainer(PreviewSupport.fixtureContainer)
                }
                #endif
            }
        }
    }
}

@MainActor
struct MainTabView: View {
    let team: TeamAccess
    @Environment(\.teamWorkspace) private var shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: Tab = .today
    @State private var competition: CompetitionWorkspace
    @State private var scoutSection = ScoutTabView.ScoutSection.matches
    @State private var teamsFilter = TeamsTabView.Filter.search
    @State private var hubPath: [HubArea] = []
    @State private var previewWatchlist = SavedTeamsStore()

    init(team: TeamAccess, scope: String, packetFolder: URL? = nil, competition: CompetitionWorkspace? = nil) {
        self.team = team
        _competition = State(initialValue: competition ?? CompetitionWorkspace(teamNumber: team.number, scope: scope, packetFolder: packetFolder))
    }

    enum Tab: Hashable {
        case today, competition, scout, teams, hub, work, pit, assignments, savedTeams
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            TodayTabView(openTab: open)
                .tabItem { Label("Home", systemImage: "house") }
                .tag(Tab.today)
            CompetitionTabView()
                .tabItem { Label("Events", systemImage: "flag.checkered") }
                .tag(Tab.competition)
            ScoutTabView(section: $scoutSection)
                .tabItem { Label("Scout", systemImage: "binoculars") }
                .tag(Tab.scout)
            TeamsTabView(filter: $teamsFilter)
                .tabItem { Label("Teams", systemImage: "person.2") }
                .tag(Tab.teams)
            NavigationStack(path: $hubPath) {
                TeamTabView()
                    .navigationDestination(for: HubArea.self) { area in
                        switch area {
                        case .work: WorkTabView()
                        case .pit: PitTabView()
                        }
                    }
            }
            .tabItem { Label("Hub", systemImage: "square.grid.2x2") }
            .tag(Tab.hub)
        }
        .environment(competition)
        .environment(\.savedTeams, shared?.watchlist ?? previewWatchlist)
        .task(id: competition.season) { await competition.loadEvents() }
        .task(id: competition.selected?.id) { await competition.loadSelected() }
        .onChange(of: shared?.activeSeason, initial: true) { previous, current in
            if let current, competition.season == (previous ?? 2026) || (previous == current && competition.season == 2026) {
                competition.season = current
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            shared?.resumePendingWrites()
            Task { await competition.refreshIfStale() }
        }
    }

    private func open(_ tab: Tab) {
        switch tab {
        case .work: hubPath = [.work]; selectedTab = .hub
        case .pit: hubPath = [.pit]; selectedTab = .hub
        case .assignments: scoutSection = .assignments; selectedTab = .scout
        case .savedTeams: teamsFilter = .saved; selectedTab = .teams
        case .scout: scoutSection = .matches; selectedTab = .scout
        default: selectedTab = tab
        }
    }
}

enum HubArea: Hashable { case work, pit }
