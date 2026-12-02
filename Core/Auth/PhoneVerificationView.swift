import SwiftUI

struct PhoneVerificationView: View {
    let uid: String
    @Environment(AuthenticationViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var country = Country.unitedStates
    @State private var number = ""
    @State private var code = ""
    @State private var verificationID: String?
    @State private var resendAt = Date.distantPast
    @State private var working = false
    @State private var error: String?

    private enum Country: String, CaseIterable, Identifiable {
        case unitedStates = "United States (+1)"
        case canada = "Canada (+1)"
        case unitedKingdom = "United Kingdom (+44)"
        case india = "India (+91)"
        case international = "Other country"
        var id: Self { self }
        var prefix: String {
            switch self {
            case .unitedStates, .canada: "1"
            case .unitedKingdom: "44"
            case .india: "91"
            case .international: ""
            }
        }
    }

    var body: some View {
        Form {
            if verificationID != nil {
                Section {
                    TextField("SMS code", text: $code)
                        .keyboardType(.numberPad).textContentType(.oneTimeCode)
                    Button("Verify and Link") { verify() }.disabled(working || code.count != 6)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let wait = VerificationCooldown.seconds(until: resendAt, now: context.date)
                        Button(wait > 0 ? "Resend in \(wait)s" : "Resend Code") { send() }
                            .disabled(working || wait > 0)
                    }
                    Button("Change Number") { verificationID = nil; code = ""; error = nil }
                        .disabled(working)
                } footer: {
                    Text("Enter the latest code sent to the number ending in \(number.filter(\.isNumber).suffix(4)).")
                }
            } else {
                Section {
                    Picker("Country code", selection: $country) {
                        ForEach(Country.allCases) { Text($0.rawValue).tag($0) }
                    }
                    TextField(country == .international ? "Number including +country code" : "Phone number", text: $number)
                        .textContentType(.telephoneNumber).keyboardType(.phonePad)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Button("Send Code") { send() }.disabled(working || resendAt > context.date)
                    }
                } footer: {
                    Text("Optional. Firebase sends a verification text to link this number to your existing account. Standard SMS rates may apply.")
                }
            }
            if working { ProgressView() }
            FormSaveError(message: error)
        }
        .navigationTitle(auth.phoneVerified ? "Change Phone Number" : "Verify Phone Number")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func send() {
        let input = number.trimmed
        var digits = input.compactMap(\.wholeNumberValue).map(String.init).joined()
        if !input.hasPrefix("+"), !country.prefix.isEmpty {
            if country == .unitedKingdom, digits.hasPrefix("0") { digits.removeFirst() }
            if !([Country.unitedStates, .canada].contains(country) && digits.count == 11 && digits.hasPrefix("1")) {
                digits = country.prefix + digits
            }
        } else if !input.hasPrefix("+") {
            error = "Include the international calling code beginning with +."
            return
        }
        guard (8...15).contains(digits.count), digits.first != "0", !input.contains(where: \.isLetter) else {
            error = "Enter a valid phone number."
            return
        }
        code = ""
        run {
            verificationID = try await auth.requestPhoneCode("+" + digits, uid: uid)
            resendAt = .now.addingTimeInterval(60)
        }
    }

    private func verify() {
        guard let verificationID, code.count == 6, code.allSatisfy({ $0.isASCII && $0.isNumber }) else { return }
        run {
            try await auth.verifyPhoneCode(code, verificationID: verificationID, uid: uid)
            dismiss()
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do { try await operation() }
            catch is CancellationError { return }
            catch { self.error = error.localizedDescription }
        }
    }
}
