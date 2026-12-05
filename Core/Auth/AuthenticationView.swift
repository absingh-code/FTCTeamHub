import GoogleSignInSwift
import SwiftUI

// Clamp before converting to Int so invalid or extreme dates cannot trap.
enum VerificationCooldown {
    static func seconds(until date: Date, now: Date) -> Int {
        let interval = date.timeIntervalSince(now)
        guard interval.isFinite, interval > 0 else { return 0 }
        return Int(ceil(min(interval, 60)))
    }
}

struct AuthenticationView: View {
    @Environment(AuthenticationViewModel.self) private var auth
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var email = ""
    @State private var showingEmail = false
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 46

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.xxl) {
                TeamIdentity(name: "Wild Circuits", number: 36611)
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    Text("Team Hub").font(.system(size: heroSize, weight: .bold)).tracking(-1.8).accessibilityAddTraits(.isHeader)
                    Text("Your team, from practice to competition.")
                        .font(.body).foregroundStyle(DS.Color.detail)
                    HStack(spacing: 5) {
                        Image(systemName: "flag.checkered")
                        Text("Competition")
                        Text("·")
                        Text("Engineering")
                    }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                }
                if auth.isEmailConfigured || auth.isGoogleConfigured {
                    VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                        if auth.isEmailConfigured {
                            Button { showingEmail = true } label: {
                                if textSize.isAccessibilitySize {
                                    Text("Email Sign-In").fixedSize(horizontal: false, vertical: true)
                                } else {
                                    Label("Continue with Email", systemImage: "envelope")
                                }
                            }
                            .buttonStyle(HubPrimaryAction())
                            .accessibilityLabel("Continue with Email")
                            .disabled(auth.isSigningIn)
                        }
                        if auth.isGoogleConfigured {
                            GoogleSignInButton(scheme: .light, style: .wide, state: auth.isSigningIn ? .disabled : .normal) {
                                Task { await auth.signIn() }
                            }
                            .frame(minHeight: DS.Control.minimum)
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                            .accessibilityIdentifier("google-sign-in")
                        }
                        if auth.isSigningIn { ProgressView("Signing in") }
                        if case .error(let message) = auth.authState { FormSaveError(message: message) }
                    }
                    Label("Private team access · Invitation required", systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    DataNotice(title: "Sign-in unavailable",
                               detail: "Contact your team administrator for a build connected to the team workspace.",
                               icon: "person.crop.circle.badge.exclamationmark", retry: nil)
                }
            }
            .frame(maxWidth: 400, alignment: .leading)
            .padding(DS.Spacing.xxl)
            .padding(.top, textSize.isAccessibilitySize ? DS.Spacing.sm : DS.Spacing.xxxl)
            .frame(maxWidth: .infinity)
        }
        .background(DS.Color.background)
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showingEmail) { EmailAccountView(email: $email) }
    }
}

private struct EmailAccountView: View {
    enum Step { case signIn, create, reset }

    @Environment(AuthenticationViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Binding var email: String
    @State private var password = ""
    @State private var step = Step.signIn
    @State private var working = false
    @State private var message: String?
    @State private var resetSent = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email address", text: $email)
                        .textContentType(.emailAddress).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if step != .reset {
                        SecureField("Password", text: $password)
                            .textContentType(step == .create ? .newPassword : .password)
                            .submitLabel(.go).onSubmit(submit)
                    }
                    Button(title, action: submit).disabled(working || resetSent)
                    if working { ProgressView() }
                    FormSaveError(message: message)
                    if resetSent {
                        Text("If this address can receive a reset link, it will arrive by email.")
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    if step == .signIn {
                        Button("Create an Account") { move(to: .create) }
                        Button("Forgot Password?") { move(to: .reset) }
                    } else {
                        Button("Back to Sign In") { move(to: .signIn) }
                    }
                }
                .disabled(working)
            }
            .scrollContentBackground(.hidden)
            .background(DS.Color.background)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(working) } }
            .interactiveDismissDisabled(working)
        }
    }

    private var title: String {
        switch step {
        case .signIn: "Sign In with Email"
        case .create: "Create Account"
        case .reset: "Send Reset Link"
        }
    }

    private func move(to destination: Step) {
        password = ""
        message = nil
        resetSent = false
        step = destination
    }

    private func submit() {
        guard !working, !resetSent else { return }
        working = true
        message = nil
        Task {
            defer { working = false }
            do {
                if step == .reset {
                    try await auth.sendPasswordReset(email: email)
                    resetSent = true
                } else {
                    try await auth.authenticate(email: email, password: password, create: step == .create)
                    password = ""
                    // Auth state owns navigation; do not dismiss an already removed presenter.
                }
            } catch {
                password = ""
                message = error.localizedDescription
            }
        }
    }
}

struct VerifyEmailView: View {
    let address: String
    @Environment(AuthenticationViewModel.self) private var auth
    @Environment(\.scenePhase) private var scenePhase
    @State private var working = false
    @State private var error: String?
    @State private var sent = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                TeamIdentity(name: "Wild Circuits", number: 36611)
                Text("Verify your email").font(DS.Font.display).accessibilityAddTraits(.isHeader)
                Image(systemName: "envelope.badge.shield.half.filled").font(.system(size: 44)).foregroundStyle(DS.Color.accent).accessibilityHidden(true)
                Text("Open the verification link for \(address), then return here. If the link has expired, request a new one.")
                    .foregroundStyle(DS.Color.detail)
                Button("I’ve Verified My Email") { check(showResult: true) }
                    .buttonStyle(HubPrimaryAction()).disabled(working)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let wait = VerificationCooldown.seconds(until: auth.verificationResendAt, now: context.date)
                    Button(wait > 0 ? "Resend in \(wait)s" : "Send Verification Link") { resend() }
                        .disabled(working || wait > 0)
                }
                Button("Use a Different Email", action: auth.signOut).disabled(working)
                if working { ProgressView() }
                if sent { Text("Verification link sent.").foregroundStyle(.secondary) }
                FormSaveError(message: error)
            }
            .frame(maxWidth: 400, alignment: .leading)
            .padding(DS.Spacing.xxl)
            .frame(maxWidth: .infinity)
        }
        .background(DS.Color.background)
        .task { check(showResult: false) }
        .onChange(of: scenePhase) { _, phase in if phase == .active { check(showResult: false) } }
    }

    private func check(showResult: Bool) {
        guard !working else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                let verified = try await auth.checkEmailVerification()
                if !verified, showResult {
                    error = "Verification is still pending. Open the latest email link and check again."
                }
            } catch {
                if showResult { self.error = "Couldn’t check verification. Connect and try again." }
            }
        }
    }

    private func resend() {
        guard !working else { return }
        working = true
        error = nil
        sent = false
        Task {
            defer { working = false }
            do {
                try await auth.sendVerification()
                sent = true
            }
            catch { self.error = error.localizedDescription }
        }
    }
}

struct MembershipView: View {
    @Environment(AuthenticationViewModel.self) private var auth
    @State private var code = ""
    @State private var joining = false
    @State private var joinError: String?

    var body: some View {
        NavigationStack {
            Form {
                if let user = auth.currentUser {
                    Section("Signed in") {
                        Text(user.name).font(.headline)
                        Text(user.email).foregroundStyle(.secondary)
                    }
                }
                if auth.checkingMembership { ProgressView("Checking team access") }
                FormSaveError(message: auth.membershipError)
                if !auth.teams.isEmpty {
                    Section("Your teams") {
                        ForEach(auth.teams) { team in
                            Button {
                                auth.open(team)
                            } label: {
                                TeamIdentity(name: team.name, number: team.number)
                            }
                        }
                    }
                }
                Section {
                    if auth.teams.isEmpty {
                        Button("Join Wild Circuits", systemImage: "person.badge.plus") { join("wildcircuits36611") }
                            .disabled(joining || auth.checkingMembership)
                        Text("Use the email your team administrator invited.").font(.footnote).foregroundStyle(.secondary)
                    }
                    TextField("Workspace code", text: $code)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(joining ? "Accepting invitation" : "Accept Invitation") { join(code) }
                    .disabled(code.trimmed.isEmpty || joining || auth.checkingMembership)
                    FormSaveError(message: joinError)
                } header: {
                    Text("Join your team")
                } footer: {
                    Text("Your administrator must invite your verified email first. For other teams, enter their workspace code.")
                }
                Button("Check Team Access Again") { Task { await auth.refreshMemberships() } }
                    .disabled(auth.checkingMembership || joining)
            }
            .navigationTitle("Team Access")
            .toolbar { Button("Sign Out", action: auth.signOut).disabled(joining) }
        }
    }

    private func join(_ workspaceCode: String) {
        guard !joining, !auth.checkingMembership else { return }
        joining = true
        joinError = nil
        Task {
            defer { joining = false }
            do { try await auth.acceptInvite(workspaceCode) }
            catch let error as WorkspaceError { joinError = error.localizedDescription }
            catch { joinError = "Couldn’t accept the invitation. Confirm your invited email and try again." }
        }
    }

}
