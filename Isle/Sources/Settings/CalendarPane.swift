import SwiftUI

/// Settings › Calendar: the token btd's work items and calendar are read with.
struct CalendarPane: View {
    @Bindable var prefs: Preferences
    let calendar: BtdCalendar
    let recorder: ScreenTimeRecorder
    @State private var server = ScreenTimeRecorder.productionServer
    @State private var token = ""

    var body: some View {
        Section {
            Toggle("Show the calendar in the notch", isOn: $prefs.showCalendar)
        } footer: {
            Text("The calendar button shows btd's day list: events, work items due and finished, and the weather. Click it again for the full calendar.")
        }

        if calendar.isConnected {
            Section("btd") {
                LabeledContent("Account", value: calendar.accountName ?? "Connected")
                LabeledContent("Server", value: calendar.session?.server.host() ?? "")
                LabeledContent("Updated") {
                    if let at = calendar.refreshedAt {
                        Text("\(at, style: .relative) ago")
                    } else {
                        Text("Not yet")
                    }
                }
                HStack {
                    Spacer()
                    Button("Refresh") {
                        Task {
                            await calendar.checkAccess()
                            await calendar.refresh(force: true)
                        }
                    }
                    Button("Disconnect", role: .destructive) { calendar.disconnect() }
                }
            }
            Section {
                ForEach(BtdCalendar.Part.allCases) { part in
                    let allowed = calendar.readable.contains(part)
                    LabeledContent(part.title) {
                        Label(allowed ? "Can read" : "Not allowed", systemImage: allowed ? "checkmark.circle.fill" : "xmark.circle")
                            .foregroundStyle(allowed ? .green : .secondary)
                    }
                }
            } header: {
                Text("What the token can read")
            } footer: {
                Text("Marking work items done needs Work items › write as well.")
            }
        } else {
            Section {
                TextField("Server", text: $server)
                SecureField("Token", text: $token)
                HStack {
                    Spacer()
                    if calendar.isBusy { ProgressView().controlSize(.small) }
                    Button("Connect") { Task { await calendar.connect(server: server, token: token) } }
                        .buttonStyle(.borderedProminent)
                        .disabled(calendar.isBusy || token.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Connect to btd")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Make a token in btd › Settings › Security & API with these permissions: Work items (read and write), Calendar (read), Brief (read), Screen time (read) and, for the launcher's Mail, Mail (read and write). The recorder token can only upload screen time, so it can't be used here.")
                    if let url = URL(string: server.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/" + BtdCalendar.tokenPage),
                       ["http", "https"].contains(url.scheme ?? "") {
                        Link("Open btd Settings", destination: url)
                    }
                }
            }
            .onAppear {
                if let screenTime = recorder.session?.server.absoluteString {
                    server = screenTime.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                }
            }
        }

        if let error = calendar.error {
            Section {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
    }
}
