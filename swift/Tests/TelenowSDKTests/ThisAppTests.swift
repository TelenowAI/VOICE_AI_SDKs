// Which app this is (`ThisApp.swift`). That a call says it is seen on an iPhone only: on a Mac there is no app to name.
import Foundation
import XCTest
@testable import TelenowSDK

final class ThisAppTests: XCTestCase {
    private func bundle(_ info: [String: String]) throws -> Bundle {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bundle")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: folder.appendingPathComponent("Info.plist"))
        return try XCTUnwrap(Bundle(url: folder))
    }

    func testAnAppIsNamedAsUnderItsIcon() throws {
        let all = try bundle(["CFBundleIdentifier": "com.lotusclinic.app", "CFBundleDisplayName": "Lotus Clinic", "CFBundleName": "Lotus", "CFBundleShortVersionString": "2.4.0"])
        XCTAssertEqual(app(of: all), ["platform": "ios", "id": "com.lotusclinic.app", "name": "Lotus Clinic", "version": "2.4.0"])
        let little = try bundle(["CFBundleIdentifier": "com.lotusclinic.app", "CFBundleName": "Lotus"])
        XCTAssertEqual(app(of: little), ["platform": "ios", "id": "com.lotusclinic.app", "name": "Lotus"])
        XCTAssertNil(app(of: try bundle([:])), "without an id there is nothing to list")
    }

    func testOnlyAPhoneIsAnApp() {
        #if os(iOS)
        XCTAssertEqual(TelenowCall.thisApp?["id"], Bundle.main.bundleIdentifier)
        #else
        XCTAssertNil(TelenowCall.thisApp)
        #endif
    }
}
