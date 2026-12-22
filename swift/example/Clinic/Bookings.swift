// The visits, as an ordinary list of UIKit. Nothing in here knows of the agent, and it can read and use the list all the same.

import SwiftUI
import UIKit

struct Bookings: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> VisitList { VisitList() }
    func updateUIViewController(_ list: VisitList, context: Context) {}
}

final class VisitList: UITableViewController {
    private(set) var visits = (1...60).map { "Visit \($0)" }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "visit")
    }

    override func tableView(_ table: UITableView, numberOfRowsInSection section: Int) -> Int { visits.count }

    override func tableView(_ table: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = table.dequeueReusableCell(withIdentifier: "visit", for: path)
        cell.textLabel?.text = "Cancel \(visits[path.row])"
        return cell
    }

    override func tableView(_ table: UITableView, didSelectRowAt path: IndexPath) {
        visits.remove(at: path.row)
        table.deleteRows(at: [path], with: .automatic)
    }
}
