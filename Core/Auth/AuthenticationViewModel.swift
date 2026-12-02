import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import GoogleSignIn
import SwiftUI

struct TeamAccess: Identifiable, Equatable, Codable {
    let id: String
    let name: String
    let number: Int
    let role: String

    var canEdit: Bool { role != "viewer" }
    var canCoordinate: Bool { role == "admin" || role == "mentor" }
    var roleLabel: String { role == "admin" ? "Administrator" : role.capitalized }
}

@MainActor
@Observable
final class AuthenticationViewModel {
    enum AuthState {
        case checking
        case signedOut
        case signingIn
        case verifyEmail(String)
        case membership
        case signedIn(AppUser)
        case error(String)
    }

    private(set) var authState: AuthState = .checking
    private(set) var currentUser: AppUser?
    private(set) var teams: [TeamAccess] = []
    private(set) var team: TeamAccess?
    private(set) var workspace: SharedWorkspace?
    private(set) var membershipError: String?
    private(set) var checkingMembership = false
    private(set) var isGoogleConfigured = false
    private(set) var isEmailConfigured = false
    private(set) var isPhoneConfigured = false
    private(set) var phoneVerified = false
    private(set) var verificationResendAt = Date.distantPast
    private(set) var previousGoogleID: String?
    var isSigningIn: Bool { if case .signingIn = authState { true } else { false } }

    private var backend: Firestore?
    private var authListener: AuthStateDidChangeListenerHandle?
    private var membershipListener: ListenerRegistration?
    private var generation = UUID()
    private var restoringAccount = true
    private var emailAuthenticationInProgress = false
    private var verificationSendInProgress = false
    private var verificationCheckInProgress = false
    private var cachedMemberships = false

    private struct MembershipSnapshot: Codable {
        let checkedAt: Date
        let teams: [TeamAccess]

        var usable: Bool {
            let age = Date.now.timeIntervalSince(checkedAt)
            return age >= 0 && age <= 12 * 60 * 60
        }
    }

    func restore() {
        guard authListener == nil, case .checking = authState else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing-workspace") {
            let user = AppUser(id: "fixture-member", name: "Taylor Rivera", email: "", role: "Member")
            currentUser = user
            team = TeamAccess(id: "fixture", name: "Wild Circuits", number: 36611, role: "member")
            authState = .signedIn(user)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-testing-verification") {
            authState = .verifyEmail("test@example.invalid")
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-testing-login") {
            isGoogleConfigured = true
            isEmailConfigured = true
            authState = .signedOut
            return
        }
        #endif
        guard let url = Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist"),
              let options = FirebaseOptions(contentsOfFile: url.path),
              options.bundleID == Bundle.main.bundleIdentifier else {
            authState = .signedOut
            return
        }

        if FirebaseApp.app() == nil { FirebaseApp.configure(options: options) }
        let db = Firestore.firestore()
        let settings = db.settings
        settings.cacheSettings = MemoryCacheSettings()
        db.settings = settings
        backend = db
        isEmailConfigured = true
        let callbacks = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        isPhoneConfigured = callbacks.contains { $0["CFBundleURLName"] as? String == "Firebase Phone Verification" }
        if let clientID = options.clientID, clientID.hasSuffix(".apps.googleusercontent.com"),
           callbacks.contains(where: {
               ($0["CFBundleURLSchemes"] as? [String])?.contains(
                   clientID.split(separator: ".").reversed().joined(separator: ".")) == true
           }) {
            GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
            isGoogleConfigured = true
        }
        authListener = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in
                guard let self, !self.emailAuthenticationInProgress, user?.uid == Auth.auth().currentUser?.uid else { return }
                await self.receive(user)
            }
        }
    }

    func authenticate(email: String, password: String, create: Bool) async throws {
        guard backend != nil else { throw WorkspaceError.message("Email sign-in needs a configured build.") }
        guard !emailAuthenticationInProgress else { throw WorkspaceError.message("Sign-in is already in progress.") }
        emailAuthenticationInProgress = true
        defer { emailAuthenticationInProgress = false }
        restoringAccount = false
        let address = email.trimmed.lowercased()
        guard address.contains("@"), !address.contains("/"), !password.isEmpty else {
            throw WorkspaceError.message("Enter your email address and password.")
        }
        let account: FirebaseAuth.User
        do {
            if create {
                account = try await Auth.auth().createUser(withEmail: address, password: password).user
            } else {
                account = try await Auth.auth().signIn(withEmail: address, password: password).user
            }
        } catch {
            let message = create ? "Couldn’t create the account. Check that your password meets the requirements or use your existing sign-in method."
                : "Couldn’t sign in. Check your email, password and connection, or use your existing sign-in method."
            throw WorkspaceError.message(message)
        }
        guard Auth.auth().currentUser?.uid == account.uid else { throw CancellationError() }
        if create, !account.isEmailVerified {
            // Complete the initial send before transitioning away from the sign-up form.
            try? await sendVerification()
        }
        await receive(account)
    }

    func sendPasswordReset(email: String) async throws {
        guard backend != nil else { throw WorkspaceError.message("Account recovery needs a configured build.") }
        let address = email.trimmed.lowercased()
        guard address.contains("@"), !address.contains("/") else {
            throw WorkspaceError.message("Enter your email address.")
        }
        do {
            try await Auth.auth().sendPasswordReset(withEmail: address)
        } catch {
            let code = (error as NSError).code
            if code == AuthErrorCode.userNotFound.rawValue { return }
            throw WorkspaceError.message("Couldn’t request a reset link. Check your connection and try again.")
        }
    }

    func sendVerification() async throws {
        guard backend != nil, let user = Auth.auth().currentUser, !user.isEmailVerified,
              verificationResendAt <= .now, !verificationSendInProgress else {
            throw WorkspaceError.message("A verification email cannot be sent right now. Check your account or wait for the resend timer.")
        }
        verificationSendInProgress = true
        defer { verificationSendInProgress = false }
        verificationResendAt = .now.addingTimeInterval(60)
        do {
            try await user.sendEmailVerification()
        } catch {
            if Auth.auth().currentUser?.uid == user.uid { verificationResendAt = .distantPast }
            throw WorkspaceError.message("Couldn’t send a verification link. Check your connection and try again.")
        }
    }

    func checkEmailVerification() async throws -> Bool {
        guard backend != nil, case .verifyEmail = authState, let account = Auth.auth().currentUser,
              !verificationCheckInProgress, !verificationSendInProgress else { return false }
        verificationCheckInProgress = true
        defer { verificationCheckInProgress = false }
        try await account.reload()
        guard let refreshed = Auth.auth().currentUser, refreshed.uid == account.uid, refreshed.isEmailVerified else { return false }
        _ = try await refreshed.getIDToken(forcingRefresh: true)
        guard Auth.auth().currentUser?.uid == account.uid else { return false }
        await receive(refreshed)
        return true
    }

    func requestPhoneCode(_ number: String, uid: String) async throws -> String {
        guard isPhoneConfigured, let account = Auth.auth().currentUser,
              account.uid == uid, account.isEmailVerified else {
            throw WorkspaceError.message("Sign in with your verified email before adding a phone number.")
        }
        let token = try await account.getIDTokenResult()
        guard Date.now.timeIntervalSince(token.authDate) < 10 * 60 else {
            throw WorkspaceError.message("Sign out and sign in again with your existing method before changing your phone number.")
        }
        guard Auth.auth().currentUser?.uid == uid else { throw CancellationError() }
        Auth.auth().useAppLanguage()
        do { return try await PhoneAuthProvider.provider().verifyPhoneNumber(number, uiDelegate: nil) }
        catch { throw WorkspaceError.message("Couldn’t send a code. Check the country code, number and connection before trying again.") }
    }

    func verifyPhoneCode(_ code: String, verificationID: String, uid: String) async throws {
        guard isPhoneConfigured, let account = Auth.auth().currentUser,
              account.uid == uid, account.isEmailVerified else { throw CancellationError() }
        let token = try await account.getIDTokenResult()
        guard Date.now.timeIntervalSince(token.authDate) < 10 * 60, Auth.auth().currentUser?.uid == uid else {
            throw WorkspaceError.message("Sign in again with your existing method, then request a new code.")
        }
        let credential = PhoneAuthProvider.provider().credential(withVerificationID: verificationID, verificationCode: code)
        do {
            if account.phoneNumber == nil { _ = try await account.link(with: credential) }
            else { try await account.updatePhoneNumber(credential) }
        } catch {
            let code = (error as NSError).code
            if code == AuthErrorCode.sessionExpired.rawValue {
                throw WorkspaceError.message("This code expired. Request a new one.")
            }
            if code == AuthErrorCode.invalidVerificationCode.rawValue {
                throw WorkspaceError.message("That code didn’t match. Check the latest text message and try again.")
            }
            throw WorkspaceError.message("Couldn’t verify this number. Try again or ask your team administrator about account recovery.")
        }
        if Auth.auth().currentUser?.uid == uid { phoneVerified = account.phoneNumber != nil }
    }

    func signIn() async {
        guard isGoogleConfigured, backend != nil, !isSigningIn else { return }
        restoringAccount = false
        guard let presenter = Self.presentationController() else {
            authState = .error("Open the app and try signing in again.")
            return
        }
        authState = .signingIn
        do {
            let google = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter).user
            guard let token = google.idToken?.tokenString else {
                authState = .error("Google did not return an identity token. Try signing in again.")
                return
            }
            let credential = GoogleAuthProvider.credential(withIDToken: token, accessToken: google.accessToken.tokenString)
            _ = try await Auth.auth().signIn(with: credential)
        } catch {
            let failure = error as NSError
            if failure.domain == "com.google.GIDSignIn", failure.code == -5 {
                authState = .signedOut
            } else {
                GIDSignIn.sharedInstance.signOut()
                authState = .error("Couldn’t sign in. Check your connection and try again.")
            }
        }
    }

    func signOut() {
        guard backend != nil else { return }
        do {
            try Auth.auth().signOut()
            GIDSignIn.sharedInstance.signOut()
            if let id = currentUser?.id { removeMembershipSnapshot(uid: id) }
            restoringAccount = false
            reset()
            verificationResendAt = .distantPast
            authState = .signedOut
        } catch {
            membershipError = "Couldn’t sign out. Try again."
        }
    }

    func switchTeam() {
        closeWorkspace()
        authState = .membership
        Task { await refreshMemberships(autoSelect: false) }
    }

    func refreshMemberships(autoSelect: Bool = true) async {
        guard let db = backend, let user = currentUser, !checkingMembership else { return }
        let request = generation
        checkingMembership = true
        membershipError = nil
        defer { if generation == request { checkingMembership = false } }
        do {
            let refs = try await db.collection("workspaceUsers").document(user.id)
                .collection("memberships").getDocuments(source: .server).documents
            var result: [TeamAccess] = []
            for ref in refs {
                let tenant = db.collection("workspaces").document(ref.documentID)
                let member = try await tenant.collection("members").document(user.id).getDocument(source: .server)
                guard let data = member.data(), data["active"] as? Bool == true,
                      let role = data["role"] as? String else { continue }
                let info = try await tenant.getDocument(source: .server)
                guard let name = info.get("name") as? String, let number = info.get("number") as? Int else { continue }
                result.append(TeamAccess(id: ref.documentID, name: name, number: number, role: role))
            }
            guard request == generation else { return }
            teams = result.sorted { ($0.number, $0.id) < ($1.number, $1.id) }
            cachedMemberships = false
            if let url = try? membershipURL(uid: user.id),
               let data = try? JSONEncoder().encode(MembershipSnapshot(checkedAt: .now, teams: teams)) {
                try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            if autoSelect { openPreferredTeam(uid: user.id) }
        } catch {
            guard request == generation else { return }
            let failure = error as NSError
            let networkFailure = failure.domain == NSURLErrorDomain && failure.code == NSURLErrorNotConnectedToInternet
                || failure.domain == "FIRFirestoreErrorDomain" && [4, 14].contains(failure.code)
            if restoringAccount, networkFailure, let url = try? membershipURL(uid: user.id),
               let data = try? Data(contentsOf: url),
               let cache = try? JSONDecoder().decode(MembershipSnapshot.self, from: data), cache.usable {
                teams = cache.teams
                cachedMemberships = true
                if autoSelect { openPreferredTeam(uid: user.id) }
                if workspace != nil { return }
            }
            membershipError = "Couldn’t verify your team access. Connect to the internet and retry."
        }
    }

    private func membershipURL(uid: String) throws -> URL {
        let folder = try WorkspaceStore.sharedFolder(project: backend?.app.options.projectID ?? "",
                                                     team: "membership-directory:", uid: uid)
        return folder.appendingPathComponent("memberships.json")
    }

    private func removeMembershipSnapshot(uid: String) {
        if let url = try? membershipURL(uid: uid) { try? FileManager.default.removeItem(at: url) }
    }

    private func openPreferredTeam(uid: String) {
        let preferred = UserDefaults.standard.string(forKey: "last-team-" + uid)
        if let choice = teams.first(where: { $0.id == preferred }) ?? (teams.count == 1 ? teams.first : nil) {
            open(choice)
        }
    }

    func acceptInvite(_ input: String) async throws {
        let key = input.trimmed.lowercased()
        guard let db = backend, let user = currentUser,
              let account = Auth.auth().currentUser, account.uid == user.id, account.isEmailVerified,
              !user.email.isEmpty, !user.email.contains("/"),
              key.range(of: "^[a-z0-9-]{4,64}$", options: .regularExpression) != nil else {
            throw WorkspaceError.message("Enter the workspace code for your verified email.")
        }
        let tenant = db.collection("workspaces").document(key)
        let invitation = tenant.collection("invites").document(user.email)
        let invite = try await invitation.getDocument(source: .server)
        guard invite.get("active") as? Bool == true, let role = invite.get("role") as? String else {
            throw WorkspaceError.message("There’s no active invitation for this email and workspace code.")
        }
        let member = tenant.collection("members").document(user.id)
        let index = db.collection("workspaceUsers").document(user.id).collection("memberships").document(key)
        let batch = db.batch()
        batch.setData([
            "name": user.name, "role": role, "active": true,
            "joinedAt": FieldValue.serverTimestamp()
        ], forDocument: member)
        batch.setData(["joinedAt": FieldValue.serverTimestamp()], forDocument: index)
        batch.updateData(["active": false, "acceptedBy": user.id], forDocument: invitation)
        try await batch.commit()
        await refreshMemberships()
    }

    func open(_ access: TeamAccess) {
        guard let current = currentUser, let db = backend, teams.contains(access) else { return }
        closeWorkspace()
        do {
            let shared = try SharedWorkspace(db: db, team: access, uid: current.id)
            if cachedMemberships, !shared.recordsReady {
                shared.stop()
                membershipError = "This workspace hasn’t been saved on this device yet. Connect and try again."
                return
            }
            workspace = shared
            team = access
            UserDefaults.standard.set(access.id, forKey: "last-team-" + current.id)
            authState = .signedIn(current)
            let listener = shared.tenant.collection("members").document(current.id)
            membershipListener = listener.addSnapshotListener { [weak self, weak shared] snapshot, error in
                Task { @MainActor in
                    guard let self, let shared, self.workspace === shared else { return }
                    if let snapshot, !snapshot.metadata.isFromCache {
                        if snapshot.get("active") as? Bool != true {
                            self.accessChanged("Your access to this team was revoked.")
                        } else if let role = snapshot.get("role") as? String, role != access.role {
                            self.accessChanged("Your team role changed. Reopen the workspace to continue.")
                        }
                    } else if (error as NSError?)?.code == 7 {
                        self.accessChanged("Your team access is no longer available.")
                    }
                }
            }
        } catch {
            membershipError = "Couldn’t open the team’s records on this device. Try again."
        }
    }

    private func receive(_ account: FirebaseAuth.User?) async {
        if let account, account.uid == currentUser?.id { return }
        reset()
        guard let account else {
            authState = .signedOut
            return
        }
        guard let email = account.email else {
            try? Auth.auth().signOut()
            authState = .error("Use an account with a verified email address to join a team.")
            return
        }
        guard account.isEmailVerified else {
            authState = .verifyEmail(email)
            return
        }
        currentUser = AppUser(id: account.uid, name: String((account.displayName ?? "Team member").prefix(120)),
                              email: email.lowercased(), role: "", profileImageURL: account.photoURL?.absoluteString)
        previousGoogleID = account.providerData.first { $0.providerID == "google.com" }?.uid
        phoneVerified = account.phoneNumber != nil
        authState = .membership
        await refreshMemberships()
    }

    private func accessChanged(_ message: String) {
        if let uid = currentUser?.id { removeMembershipSnapshot(uid: uid) }
        cachedMemberships = false
        closeWorkspace()
        teams = []
        authState = .membership
        membershipError = message
    }

    private func closeWorkspace() {
        membershipListener?.remove()
        membershipListener = nil
        workspace?.stop()
        workspace = nil
        team = nil
    }

    private func reset() {
        closeWorkspace()
        generation = UUID()
        currentUser = nil
        previousGoogleID = nil
        phoneVerified = false
        teams = []
        membershipError = nil
        checkingMembership = false
        cachedMemberships = false
    }

    private static func presentationController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let root = scenes.first(where: { $0.activationState == .foregroundActive })?
            .windows.first(where: { $0.isKeyWindow })?.rootViewController else { return nil }
        var presenter = root
        while let presented = presenter.presentedViewController { presenter = presented }
        return presenter
    }
}
