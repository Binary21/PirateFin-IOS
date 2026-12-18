//
// PirateFin for iOS. Requests to the PirateFin server endpoints (same ones the web and Google TV apps use).
//

import Foundation
import Get
import JellyfinAPI
import Pulse

/// Namespace for PirateFin server models.
enum PirateFin {}

// MARK: - Models

extension PirateFin {

    /// GET PirateFin/Users/{id}/Profile: PIN and kids status of a profile.
    struct ProfileSettings: Decodable, Hashable, Sendable {

        var hasPin = false
        var isKids = false
        var maxParentalRating: Int?
        var parents: [String] = []

        /// A kids profile with a PIN can't be left (switch, settings, sign out) without that PIN.
        var isLocked: Bool {
            isKids && hasPin
        }

        init() {}

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: PFCodingKey.self)
            hasPin = values.pfValue("HasPin") ?? false
            isKids = values.pfValue("IsKids") ?? false
            maxParentalRating = values.pfValue("MaxParentalRating")
            parents = values.pfValue("Parents") ?? []
        }
    }

    /// POST PirateFin/Users/{id}/Pin/Verify answer.
    struct PinCheck: Decodable, Sendable {

        var valid = false
        var lockedOut = false

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: PFCodingKey.self)
            valid = values.pfValue("Valid") ?? false
            lockedOut = values.pfValue("LockedOut") ?? false
        }
    }

    struct PinBody: Encodable, Sendable {

        let pin: String
        let currentPin: String?

        enum CodingKeys: String, CodingKey {
            case pin = "Pin"
            case currentPin = "CurrentPin"
        }
    }
}

// MARK: - Requests

enum PirateFinPaths {

    static func profile(userID: String) -> Request<PirateFin.ProfileSettings> {
        Request(path: "/PirateFin/Users/\(userID)/Profile", method: "GET", id: "PirateFinProfile")
    }

    static func verifyPin(userID: String, pin: String) -> Request<PirateFin.PinCheck> {
        Request(
            path: "/PirateFin/Users/\(userID)/Pin/Verify",
            method: "POST",
            body: PirateFin.PinBody(pin: pin, currentPin: nil),
            id: "PirateFinVerifyPin"
        )
    }
}

// MARK: - Clients for saved profiles

extension UserState {

    /// The saved server this profile belongs to.
    var pfServer: ServerState? {
        StoredValues[.Server.servers].first { $0.id == serverID }
    }

    /// A client signed in as this saved profile (not necessarily the current one), e.g. to check its PIN.
    func pfClient() -> JellyfinClient? {
        guard let server = pfServer else { return nil }
        return JellyfinClient(
            configuration: .swiftfinConfiguration(url: server.effectiveServerURL, accessToken: accessToken),
            sessionConfiguration: .swiftfin,
            sessionDelegate: URLSessionProxyDelegate(logger: NetworkLogger.swiftfin())
        )
    }
}

// MARK: - Decoding helper

/// Matches JSON keys without caring about letter case ("HasPin" or "hasPin").
struct PFCodingKey: CodingKey {

    var stringValue: String
    var intValue: Int?

    init(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}

extension KeyedDecodingContainer where Key == PFCodingKey {

    func pfValue<T: Decodable>(_ name: String) -> T? {
        guard let key = allKeys.first(where: { $0.stringValue.caseInsensitiveCompare(name) == .orderedSame }) else {
            return nil
        }
        return try? decode(T.self, forKey: key)
    }
}
