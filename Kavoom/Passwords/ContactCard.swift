import Contacts
import Foundation

/// Your own card in Contacts ("My Card"), for filling forms: name, email, phone, company and address. Read only when
/// you pick it in a form, never stored by Kavoom.
@MainActor
enum ContactCard {
    /// Fill forms from your card. On by default; the first fill asks macOS for access to Contacts.
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "FormsAutofill") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "FormsAutofill") }
    }

    /// The values a form can ask for, keyed like HTML's autocomplete tokens.
    static func values() async -> [String: String]? {
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            guard (try? await store.requestAccess(for: .contacts)) == true else { return nil }
        } else if status != .authorized {
            return nil
        }
        return await Task.detached { read() }.value
    }

    /// Reads the card off the main thread; only plain strings come back.
    nonisolated private static func read() -> [String: String]? {
        let keys: [CNKeyDescriptor] = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactEmailAddressesKey, CNContactPhoneNumbersKey,
                                       CNContactPostalAddressesKey, CNContactOrganizationNameKey].map { $0 as CNKeyDescriptor }
        guard let me = try? CNContactStore().unifiedMeContactWithKeys(toFetch: keys) else { return nil }
        var v: [String: String] = [:]
        let given = me.givenName, family = me.familyName
        if !given.isEmpty { v["given-name"] = given }
        if !family.isEmpty { v["family-name"] = family }
        let full = [given, family].filter { !$0.isEmpty }.joined(separator: " ")
        if !full.isEmpty { v["name"] = full }
        if let email = me.emailAddresses.first?.value as String? { v["email"] = email }
        if let phone = me.phoneNumbers.first?.value.stringValue { v["tel"] = phone }
        if !me.organizationName.isEmpty { v["organization"] = me.organizationName }
        if let address = (me.postalAddresses.first { $0.label == CNLabelHome } ?? me.postalAddresses.first)?.value {
            let lines = address.street.split(separator: "\n").map(String.init)
            if !address.street.isEmpty { v["street-address"] = address.street }
            if let first = lines.first { v["address-line1"] = first }
            if lines.count > 1 { v["address-line2"] = lines.dropFirst().joined(separator: ", ") }
            if !address.city.isEmpty { v["address-level2"] = address.city }
            if !address.state.isEmpty { v["address-level1"] = address.state }
            if !address.postalCode.isEmpty { v["postal-code"] = address.postalCode }
            if !address.country.isEmpty { v["country-name"] = address.country }
            if !address.isoCountryCode.isEmpty { v["country"] = address.isoCountryCode.uppercased() }
        }
        return v.isEmpty ? nil : v
    }

    /// Every value the card can give, by the form's names for them (`autocomplete`): what the form filler looks for.
    static let keys = ["name", "given-name", "family-name", "email", "tel", "organization", "street-address", "address-line1",
                       "address-line2", "address-level2", "address-level1", "postal-code", "country-name", "country"]

    /// What the menu says Fill from My Card fills in this form, like "Fills name, email and phone from Contacts".
    static func fills(_ kinds: [ContactKind]) -> String {
        let list = Words.list(kinds.map(\.word))
        return String(localized: "Fills \(list) from Contacts", comment: "Under Fill from My Card in the menu that fills a form. The placeholder lists the fields this form takes from the person's card in Contacts, like “name, email and phone”.")
    }
}

/// The kinds of fields a form takes from your card. The menu names those it would fill before you pick it, and only
/// those are filled: a page can't take your phone or address in fields you never saw it ask for.
nonisolated enum ContactKind: String, CaseIterable, Sendable {
    case name, email, phone, company, address

    /// As the menu lists it: "Fills name, email and phone from Contacts".
    var word: String {
        switch self {
        case .name: String(localized: "name", comment: "What a card in Contacts can fill, in “Fills name, email, phone and address from Contacts”.")
        case .email: String(localized: "email", comment: "What a card in Contacts can fill, in “Fills email, phone and address from Contacts”.")
        case .phone: String(localized: "phone", comment: "What a card in Contacts can fill, in “Fills email, phone and address from Contacts”.")
        case .company: String(localized: "company", comment: "What a card in Contacts can fill, in “Fills name, email and company from Contacts”: the company or organization the person works for.")
        case .address: String(localized: "address", comment: "What a card in Contacts can fill, in “Fills email, phone and address from Contacts”.")
        }
    }
}
