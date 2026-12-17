import AuthenticationServices
import SwiftUI

struct LoginView: View {
    @Environment(AuthService.self) private var auth
    @Environment(AppSettings.self) private var settings

    @State private var showEmail = false
    @State private var creating = false
    @State private var email = ""
    @State private var password = ""
    @State private var name = ""
    @State private var showServer = false
    @FocusState private var focus: Field?

    private enum Field { case name, email, password }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 28) {
                    header
                        .padding(.top, 96)
                        .padding(.bottom, 24)

                    SignInWithAppleButton(.signIn) { request in
                        request.requestedScopes = [.fullName, .email]
                    } onCompletion: { result in
                        Task { await auth.handleApple(result) }
                    }
                    .signInWithAppleButtonStyle(.white)
                    .frame(height: 52)
                    .clipShape(.rect(cornerRadius: Theme.pillRadius, style: .continuous))

                    if showEmail {
                        emailForm
                    } else {
                        Button("Sign in with email") {
                            withAnimation(.snappy) { showEmail = true }
                            focus = .email
                        }
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                    }

                    if let error = auth.errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }

                    serverLink
                        .padding(.top, 24)
                }
                .padding(.horizontal, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .preferredColorScheme(.dark)
        .task { auth.finishSignOut() }
        .disabled(auth.isWorking)
        .overlay {
            if auth.isWorking { ProgressView().controlSize(.large) }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(systemName: "dumbbell.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Theme.volt)
            Text("Beock")
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text("Track your lifts.")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }

    private var emailForm: some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                if creating {
                    field { TextField("Name", text: $name) }
                        .textContentType(.name)
                        .focused($focus, equals: .name)
                        .submitLabel(.next)
                        .onSubmit { focus = .email }
                    Divider().padding(.leading, 16)
                }
                field { TextField("Email", text: $email) }
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .email)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
                Divider().padding(.leading, 16)
                field { SecureField("Password", text: $password) }
                    .textContentType(creating ? .newPassword : .password)
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit(submit)
            }
            .background(Theme.card, in: .rect(cornerRadius: Theme.pillRadius, style: .continuous))

            Button(action: submit) {
                Text(creating ? "Create Account" : "Sign In")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(.black)
                    .background(Theme.volt, in: .rect(cornerRadius: Theme.pillRadius, style: .continuous))
            }
            .disabled(!canSubmit)
            .opacity(canSubmit ? 1 : 0.5)

            Button(creating ? "Have an account? Sign in" : "New here? Create an account") {
                withAnimation(.snappy) { creating.toggle() }
                auth.errorMessage = nil
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 4)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func field(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(.horizontal, 16)
            .frame(height: 50)
    }

    private var serverLink: some View {
        @Bindable var settings = settings
        return VStack(spacing: 8) {
            Button(showServer ? "Hide server" : "Server") {
                withAnimation(.snappy) { showServer.toggle() }
            }
            .font(.caption)
            .foregroundStyle(.tertiary)
            if showServer {
                TextField(AppSettings.defaultServerURL, text: $settings.serverURL)
                    .font(.footnote.monospaced())
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Theme.card, in: .rect(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private var canSubmit: Bool {
        email.contains("@") && !password.isEmpty
    }

    private func submit() {
        guard canSubmit else { return }
        focus = nil
        Task {
            if creating {
                await auth.register(email: email, password: password, name: name)
            } else {
                await auth.login(email: email, password: password)
            }
        }
    }
}
