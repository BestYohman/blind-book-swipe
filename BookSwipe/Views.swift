import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: Model

    var body: some View {
        if model.signedIn {
            SortView()
        } else {
            SignInView()
        }
    }
}

// MARK: - signing in

struct SignInView: View {
    @EnvironmentObject var model: Model
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Server address", text: $model.server, prompt: Text("http://example.com:8770"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Username", text: $model.username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .onSubmit { go() }
                } footer: {
                    Text("Use the same username and password as the audiobook helper web page. The server address is the page's address with its port, for example http://example.com:8770.")
                }
                Section {
                    Button(action: go) {
                        if model.busy {
                            ProgressView()
                                .accessibilityLabel("Signing in")
                        } else {
                            Text("Sign in")
                        }
                    }
                    .disabled(model.busy || model.server.isEmpty || model.username.isEmpty || password.isEmpty)
                }
                if let e = model.error {
                    Section {
                        Text(e)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Book Swipe")
        }
    }

    private func go() {
        guard !model.busy, !password.isEmpty else { return }
        Task {
            await model.signIn(password: password)
            if model.signedIn { password = "" }
        }
    }
}

// MARK: - one book at a time

struct SortView: View {
    @EnvironmentObject var model: Model
    @Environment(\.scenePhase) private var scenePhase
    @AccessibilityFocusState private var bookFocused: Bool
    @State private var drag: CGFloat = 0
    @State private var askSignOut = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let b = model.current {
                    card(b)
                    synopsis(b)
                    buttons
                } else if !model.loaded {
                    Spacer()
                    ProgressView("Getting the books")
                    Spacer()
                } else {
                    done
                }
                if let e = model.error {
                    Text(e)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
            .navigationTitle("Book Swipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Undo") { model.undo() }
                        .disabled(!model.canUndo)
                        .accessibilityHint("Takes back the last keep or delete.")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            model.refresh()
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        Button(role: .destructive) {
                            askSignOut = true
                        } label: {
                            Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
            .confirmationDialog("Sign out of Book Swipe?", isPresented: $askSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { model.signOut() }
                Button("Cancel", role: .cancel) {}
            }
        }
        .task {
            model.refresh(first: true)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && model.loaded {
                model.refresh()
            }
        }
        .onChange(of: model.focusBook) { _, _ in
            bookFocused = true
        }
    }

    // The book: one element for VoiceOver. Swipe up keeps it, swipe down deletes it (VoiceOver's adjust gesture);
    // without VoiceOver, drag the card up or down.
    private func card(_ b: Book) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(model.left) left")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(b.title)
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
            Text("by \(b.author)")
                .font(.headline)
            if let s = b.series {
                Text(model.seriesText(s, b.number))
                    .font(.subheadline)
            }
            if b.onAudiobookshelf {
                Label("Already on Audiobookshelf", systemImage: "checkmark.circle")
                    .font(.subheadline)
            }
            Text("Swipe up to keep, down to delete")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(drag < -40 ? Color.green.opacity(0.25) : (drag > 40 ? Color.red.opacity(0.25) : Color(.secondarySystemBackground)))
        )
        .offset(y: drag)
        .gesture(
            DragGesture(minimumDistance: 20)
                .onChanged { v in drag = v.translation.height }
                .onEnded { v in
                    let h = v.translation.height
                    withAnimation(.easeOut(duration: 0.2)) { drag = 0 }
                    if h < -80 {
                        model.swipe(.keep)
                    } else if h > 80 {
                        model.swipe(.delete)
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.spoken(b))
        .accessibilityHint("Swipe up to keep. Swipe down to delete.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                model.swipe(.keep)
            case .decrement:
                model.swipe(.delete)
            @unknown default:
                break
            }
        }
        .accessibilityAction(named: "Keep") { model.swipe(.keep) }
        .accessibilityAction(named: "Delete") { model.swipe(.delete) }
        .accessibilityAction(named: "Read synopsis") { model.readSynopsis() }
        .accessibilityAction(named: "Undo") { model.undo() }
        .accessibilityFocused($bookFocused)
    }

    private func synopsis(_ b: Book) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Synopsis")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(b.synopsis ?? "No synopsis was found for this book.")
                    .font(.body)
                if let s = b.source, b.synopsis != nil {
                    Text("From \(s)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button {
                model.swipe(.delete)
            } label: {
                Label("Delete", systemImage: "arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            Button {
                model.swipe(.keep)
            } label: {
                Label("Keep", systemImage: "arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
        }
        .controlSize(.large)
    }

    private var done: some View {
        VStack(spacing: 12) {
            Spacer()
            Text("All done")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text("There are no more books to go through.")
            Button("Check again") { model.refresh() }
                .buttonStyle(.bordered)
            Spacer()
        }
    }
}
