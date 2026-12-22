// A small clinic app, to try the help on the screen on a real iPhone: a home screen, a form with a list to choose from and a
// question before it books, bookings behind a login. Your agent sees each of them and helps there.
//
// The app is SwiftUI; the list of bookings (`Bookings.swift`) is UIKit, so that both are tried. How to run it: README.md.

import SwiftUI
import TelenowSDK

/// Where `start-call.mjs` runs: on an iPhone the address of your computer in your Wi-Fi, for example http://192.168.1.20:4000
let backend = "http://localhost:4000"

let doctors = ["Dr Rao", "Dr Iyer", "Dr Khan"]

/// What the app knows. For all screens the same.
@MainActor
final class Clinic: ObservableObject {
    static let shared = Clinic()
    @Published var tab = "Home"
    @Published var loggedIn = false
    @Published var booked = ""
    @Published var call: TelenowCall?
    @Published var state = ""

    @Published var name = ""
    @Published var phone = ""
    @Published var notes = ""
    @Published var doctor = ""
    @Published var card = ""
    @Published var remind = false
    @Published var error = ""
    @Published var asks = false

    func talk() async {
        do {
            var request = URLRequest(url: URL(string: backend)!)
            request.httpMethod = "POST"
            struct Session: Decodable { let sessionId, websocketUrl: String }
            let session = try JSONDecoder().decode(Session.self, from: try await URLSession.shared.data(for: request).0)
            let next = TelenowCall(TelenowCallOptions(sessionId: session.sessionId, websocketUrl: session.websocketUrl))
            next.onState = { [weak self] now in
                self?.state = now.rawValue
                if now == .ended || now == .error { self?.call = nil }
            }
            call = next
            try await next.start()
        } catch { state = error.localizedDescription }
    }
}

@main
struct ClinicApp: App {
    @StateObject private var clinic = Clinic.shared

    var body: some Scene {
        WindowGroup {
            TabView(selection: $clinic.tab) {
                NavigationView { Home() }.tabItem { Label("Home", systemImage: "house") }.tag("Home")
                NavigationView { Book() }.tabItem { Label("Book a visit", systemImage: "calendar") }.tag("Book a visit")
                NavigationView { if clinic.loggedIn { Visits() } else { Login() } }.tabItem { Label("My bookings", systemImage: "list.bullet") }.tag("My bookings")
            }
            .navigationViewStyle(.stack)
            .environmentObject(clinic)
            .agentHelp(
                call: clinic.call,
                screens: [
                    AppScreen("Home"),
                    AppScreen("Book a visit", about: "choose a doctor and a time"),
                    AppScreen("My bookings", about: "your visits, and how to cancel one", login: !clinic.loggedIn),
                ],
                open: { clinic.tab = $0 },
                color: .pink
            )
        }
    }
}

struct Home: View {
    @EnvironmentObject var clinic: Clinic
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Lotus Clinic").font(.largeTitle).agentHeading("Lotus Clinic")
            if let call = clinic.call {
                AgentButton("End the call") { call.stop() }.buttonStyle(.borderedProminent)
            } else {
                AgentButton("Talk to us") { Task { await clinic.talk() } }.buttonStyle(.borderedProminent)
            }
            Text(clinic.state)
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .navigationTitle("Home")
    }
}

struct Book: View {
    @EnvironmentObject var clinic: Clinic

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TextField("Full name", text: $clinic.name)
                // The app writes a number in its own way, and the agent hears how.
                TextField("Phone", text: $clinic.phone).keyboardType(.phonePad).onChange(of: clinic.phone) { now in
                    let digits = now.filter(\.isNumber)
                    clinic.phone = digits.count > 5 ? "\(digits.prefix(5)) \(digits.dropFirst(5))" : digits
                }
                TextField("Anything we should know?", text: $clinic.notes)
                // A choice of your own making. The agent does not see from the outside that these belong together.
                HStack {
                    ForEach(doctors, id: \.self) { one in
                        Text(one).padding(10).border(one == clinic.doctor ? Color.teal : .gray, width: one == clinic.doctor ? 2 : 1).onTapGesture { clinic.doctor = one }
                    }
                }
                .agentChoice("Doctor", options: doctors, value: clinic.doctor) { clinic.doctor = $0 }
                Toggle("Remind me by SMS", isOn: $clinic.remind).agentLabel("Remind me by SMS")
                // The agent points at it, and only the user fills it in.
                TextField("Card number", text: $clinic.card).keyboardType(.numberPad)
                Text("How we work. This part is long, so that the button below is out of sight.").frame(maxWidth: .infinity, minHeight: 900, alignment: .topLeading).background(Color.gray.opacity(0.1))
                if !clinic.error.isEmpty { Text(clinic.error).foregroundColor(.red).agentMessage(clinic.error) }
                AgentButton("Book") {
                    clinic.error = clinic.name.isEmpty || clinic.doctor.isEmpty ? "Please fill in your name and the doctor." : ""
                    clinic.asks = clinic.error.isEmpty
                }
                .buttonStyle(.borderedProminent)
            }
            .textFieldStyle(.roundedBorder)
            .padding()
        }
        .navigationTitle("Book a visit")
        // A question of the phone: the agent sees it, and only the user answers it.
        .alert("Book with \(clinic.doctor)?", isPresented: $clinic.asks) {
            Button("Not yet", role: .cancel) {}
            Button("Yes, book it") {
                clinic.booked = clinic.doctor
                clinic.tab = "My bookings"
            }
        }
    }
}

struct Login: View {
    @EnvironmentObject var clinic: Clinic
    @State private var email = ""
    @State private var password = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Email", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
            SecureField("Password", text: $password)
            AgentButton("Log in") { clinic.loggedIn = true }.buttonStyle(.borderedProminent)
            Spacer()
        }
        .textFieldStyle(.roundedBorder)
        .padding()
        .navigationTitle("Log in")
    }
}

struct Visits: View {
    @EnvironmentObject var clinic: Clinic
    var body: some View {
        VStack(alignment: .leading) {
            // The agent does not know that this is here.
            AgentButton("Blood group: B+") {}.agentPrivate().padding(.horizontal)
            if !clinic.booked.isEmpty { Text("Booked with \(clinic.booked)").padding(.horizontal).agentMessage("Booked with \(clinic.booked)") }
            Bookings()
        }
        .navigationTitle("My bookings")
    }
}
