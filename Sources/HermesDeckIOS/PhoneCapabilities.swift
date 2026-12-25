import Contacts
import CoreLocation
import EventKit
import Foundation
import HermesDeckCore
import UIKit

enum PhonePermissionState: Equatable {
    case notDetermined
    case authorized
    case denied
}

@MainActor
final class PhoneCapabilities: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var calendarState: PhonePermissionState = .notDetermined
    @Published var remindersState: PhonePermissionState = .notDetermined
    @Published var contactsState: PhonePermissionState = .notDetermined
    @Published var locationState: PhonePermissionState = .notDetermined
    @Published var allowedShortcuts: [String] = []

    var calendarAuthorized: Bool { calendarState == .authorized }
    var remindersAuthorized: Bool { remindersState == .authorized }
    var contactsAuthorized: Bool { contactsState == .authorized }
    var locationAuthorized: Bool { locationState == .authorized }

    private let eventStore = EKEventStore()
    private let contactStore = CNContactStore()
    private let locationManager = CLLocationManager()
    private var locationContinuation: CheckedContinuation<CLLocation, Error>?
    private let shortcutsKey = "hermesdeck_allowed_shortcuts"

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        allowedShortcuts = UserDefaults.standard.stringArray(forKey: shortcutsKey) ?? []
        refreshPermissionStates()
    }

    func refreshPermissionStates() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: calendarState = .authorized
        case .notDetermined: calendarState = .notDetermined
        default: calendarState = .denied
        }
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: remindersState = .authorized
        case .notDetermined: remindersState = .notDetermined
        default: remindersState = .denied
        }
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: contactsState = .authorized
        case .notDetermined: contactsState = .notDetermined
        default: contactsState = .denied
        }
        switch locationManager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: locationState = .authorized
        case .notDetermined: locationState = .notDetermined
        default: locationState = .denied
        }
    }

    func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    var activeCapabilities: [String] {
        var caps = ["clipboard", "shortcuts"]
        if calendarAuthorized { caps.append("calendar") }
        if remindersAuthorized { caps.append("reminders") }
        if contactsAuthorized { caps.append("contacts") }
        if locationAuthorized { caps.append("location") }
        return caps
    }

    // MARK: - Permissions

    func requestCalendarAccess() async {
        refreshPermissionStates()
        if calendarState == .denied {
            openAppSettings()
            return
        }
        _ = try? await eventStore.requestFullAccessToEvents()
        refreshPermissionStates()
    }

    func requestRemindersAccess() async {
        refreshPermissionStates()
        if remindersState == .denied {
            openAppSettings()
            return
        }
        _ = try? await eventStore.requestFullAccessToReminders()
        refreshPermissionStates()
    }

    func requestContactsAccess() async {
        refreshPermissionStates()
        if contactsState == .denied {
            openAppSettings()
            return
        }
        _ = try? await contactStore.requestAccess(for: .contacts)
        refreshPermissionStates()
    }

    func requestLocationAccess() {
        refreshPermissionStates()
        if locationState == .denied {
            openAppSettings()
            return
        }
        locationManager.requestWhenInUseAuthorization()
    }

    // MARK: - Shortcuts Whitelist

    func addShortcut(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !allowedShortcuts.contains(trimmed) else { return }
        allowedShortcuts.append(trimmed)
        UserDefaults.standard.set(allowedShortcuts, forKey: shortcutsKey)
    }

    func removeShortcut(_ name: String) {
        allowedShortcuts.removeAll { $0 == name }
        UserDefaults.standard.set(allowedShortcuts, forKey: shortcutsKey)
    }

    // MARK: - Command Dispatcher

    func execute(tool: String, argumentsJSON: String) async -> PhoneNodeInvokeResponse {
        let args = (argumentsJSON.data(using: .utf8).flatMap {
            try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
        }) ?? [:]

        switch tool {
        case "iphone_calendar_list":
            return await listCalendarEvents(daysAhead: (args["days_ahead"] as? Int) ?? 7)
        case "iphone_calendar_create":
            return await createCalendarEvent(args: args)
        case "iphone_reminders_list":
            return await listReminders(listName: args["list_name"] as? String)
        case "iphone_reminders_create":
            return await createReminder(args: args)
        case "iphone_reminders_complete":
            return await completeReminder(args: args)
        case "iphone_location_get":
            return await getCurrentLocation()
        case "iphone_contacts_search":
            return searchContacts(query: (args["query"] as? String) ?? "")
        case "iphone_clipboard_get":
            return jsonOK(["text": UIPasteboard.general.string ?? ""])
        case "iphone_clipboard_set":
            let text = (args["text"] as? String) ?? ""
            UIPasteboard.general.string = text
            return jsonOK(["ok": true, "length": text.count])
        case "iphone_shortcut_run":
            return runWhitelistedShortcut(name: (args["name"] as? String) ?? "", input: args["input"] as? String)
        default:
            return PhoneNodeInvokeResponse(ok: false, error: "Outil non supporté : \(tool)")
        }
    }

    // MARK: - Calendar

    private func listCalendarEvents(daysAhead: Int) async -> PhoneNodeInvokeResponse {
        if !calendarAuthorized {
            await requestCalendarAccess()
        }
        guard calendarAuthorized else {
            return PhoneNodeInvokeResponse(ok: false, error: "Permission Calendrier refusée sur l'iPhone.")
        }
        let start = Date()
        let end = Calendar.current.date(byAdding: .day, value: max(1, min(60, daysAhead)), to: start) ?? start.addingTimeInterval(7 * 86400)
        let pred = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = eventStore.events(matching: pred).sorted { $0.startDate < $1.startDate }.prefix(40)
        let fmt = ISO8601DateFormatter()
        let rows: [[String: Any]] = events.map { ev in
            [
                "id": ev.eventIdentifier ?? "",
                "title": ev.title ?? "",
                "start": fmt.string(from: ev.startDate),
                "end": fmt.string(from: ev.endDate),
                "location": ev.location ?? "",
                "calendar": ev.calendar?.title ?? "",
                "allDay": ev.isAllDay,
            ]
        }
        return jsonOK(["events": rows, "count": rows.count])
    }

    private func createCalendarEvent(args: [String: Any]) async -> PhoneNodeInvokeResponse {
        if !calendarAuthorized { await requestCalendarAccess() }
        guard calendarAuthorized else {
            return PhoneNodeInvokeResponse(ok: false, error: "Permission Calendrier refusée sur l'iPhone.")
        }
        guard let title = args["title"] as? String, !title.isEmpty,
              let startStr = args["start_iso"] as? String, let start = parseISO(startStr),
              let endStr = args["end_iso"] as? String, let end = parseISO(endStr) else {
            return PhoneNodeInvokeResponse(ok: false, error: "Paramètres requis : title, start_iso, end_iso (ISO-8601).")
        }
        let event = EKEvent(eventStore: eventStore)
        event.title = title
        event.startDate = start
        event.endDate = end
        event.location = args["location"] as? String
        event.notes = args["notes"] as? String
        event.calendar = eventStore.defaultCalendarForNewEvents
        do {
            try eventStore.save(event, span: .thisEvent)
            return jsonOK(["ok": true, "id": event.eventIdentifier ?? "", "title": title])
        } catch {
            return PhoneNodeInvokeResponse(ok: false, error: error.localizedDescription)
        }
    }

    // MARK: - Reminders

    private func listReminders(listName: String?) async -> PhoneNodeInvokeResponse {
        if !remindersAuthorized { await requestRemindersAccess() }
        guard remindersAuthorized else {
            return PhoneNodeInvokeResponse(ok: false, error: "Permission Rappels refusée sur l'iPhone.")
        }
        let calendars: [EKCalendar]? = listName.flatMap { name in
            let matches = eventStore.calendars(for: .reminder).filter { $0.title.localizedCaseInsensitiveContains(name) }
            return matches.isEmpty ? nil : matches
        }
        let pred = eventStore.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: calendars)
        let jsonData: Data = await withCheckedContinuation { cont in
            let fmt = ISO8601DateFormatter()
            eventStore.fetchReminders(matching: pred) { found in
                let mapped: [[String: Any]] = (found ?? []).prefix(50).map { r in
                    var dict: [String: Any] = [
                        "id": r.calendarItemIdentifier,
                        "title": r.title ?? "",
                        "list": r.calendar?.title ?? "",
                        "priority": r.priority,
                    ]
                    if let due = r.dueDateComponents, let date = Calendar.current.date(from: due) {
                        dict["due"] = fmt.string(from: date)
                    }
                    return dict
                }
                let payload: [String: Any] = ["reminders": mapped, "count": mapped.count]
                let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"reminders\":[],\"count\":0}".utf8)
                cont.resume(returning: data)
            }
        }
        return PhoneNodeInvokeResponse(ok: true, resultJSON: String(data: jsonData, encoding: .utf8) ?? "{}")
    }

    private func createReminder(args: [String: Any]) async -> PhoneNodeInvokeResponse {
        if !remindersAuthorized { await requestRemindersAccess() }
        guard remindersAuthorized else {
            return PhoneNodeInvokeResponse(ok: false, error: "Permission Rappels refusée sur l'iPhone.")
        }
        guard let title = args["title"] as? String, !title.isEmpty else {
            return PhoneNodeInvokeResponse(ok: false, error: "Paramètre requis : title")
        }
        let r = EKReminder(eventStore: eventStore)
        r.title = title
        r.notes = args["notes"] as? String
        if let p = args["priority"] as? Int { r.priority = p }
        if let dueStr = args["due_iso"] as? String, let dueDate = parseISO(dueStr) {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: dueDate)
        }
        r.calendar = eventStore.defaultCalendarForNewReminders()
        do {
            try eventStore.save(r, commit: true)
            return jsonOK(["ok": true, "id": r.calendarItemIdentifier, "title": title])
        } catch {
            return PhoneNodeInvokeResponse(ok: false, error: error.localizedDescription)
        }
    }

    private func completeReminder(args: [String: Any]) async -> PhoneNodeInvokeResponse {
        if !remindersAuthorized { await requestRemindersAccess() }
        guard remindersAuthorized else {
            return PhoneNodeInvokeResponse(ok: false, error: "Permission Rappels refusée sur l'iPhone.")
        }
        let targetId = (args["id"] as? String) ?? ""
        let targetTitle = (args["title"] as? String) ?? ""
        guard !targetId.isEmpty || !targetTitle.isEmpty else {
            return PhoneNodeInvokeResponse(ok: false, error: "Fournissez id ou title.")
        }
        let pred = eventStore.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let result: (ok: Bool, id: String, title: String, error: String?) = await withCheckedContinuation { cont in
            let store = self.eventStore
            store.fetchReminders(matching: pred) { found in
                guard let match = (found ?? []).first(where: {
                    (!targetId.isEmpty && $0.calendarItemIdentifier == targetId)
                        || (!targetTitle.isEmpty && ($0.title ?? "").localizedCaseInsensitiveContains(targetTitle))
                }) else {
                    cont.resume(returning: (false, "", "", "Rappel introuvable."))
                    return
                }
                match.isCompleted = true
                do {
                    try store.save(match, commit: true)
                    cont.resume(returning: (true, match.calendarItemIdentifier, match.title ?? "", nil))
                } catch {
                    cont.resume(returning: (false, "", "", error.localizedDescription))
                }
            }
        }
        guard result.ok else {
            return PhoneNodeInvokeResponse(ok: false, error: result.error ?? "Rappel introuvable.")
        }
        return jsonOK(["ok": true, "id": result.id, "title": result.title])
    }

    // MARK: - Location

    private func getCurrentLocation() async -> PhoneNodeInvokeResponse {
        refreshPermissionStates()
        guard locationAuthorized else {
            return PhoneNodeInvokeResponse(ok: false, error: "Permission Localisation non accordée sur l'iPhone.")
        }
        do {
            let loc: CLLocation = try await withCheckedThrowingContinuation { cont in
                self.locationContinuation?.resume(throwing: CancellationError())
                self.locationContinuation = cont
                self.locationManager.requestLocation()
            }
            var dict: [String: Any] = [
                "latitude": loc.coordinate.latitude,
                "longitude": loc.coordinate.longitude,
                "accuracy_m": loc.horizontalAccuracy,
            ]
            if let placemark = try? await CLGeocoder().reverseGeocodeLocation(loc).first {
                dict["city"] = placemark.locality ?? ""
                dict["street"] = placemark.name ?? ""
                dict["postalCode"] = placemark.postalCode ?? ""
                dict["country"] = placemark.country ?? ""
            }
            return jsonOK(dict)
        } catch {
            return PhoneNodeInvokeResponse(ok: false, error: error.localizedDescription)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor [weak self] in
            self?.locationContinuation?.resume(returning: loc)
            self?.locationContinuation = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.locationContinuation?.resume(throwing: error)
            self?.locationContinuation = nil
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            self?.refreshPermissionStates()
        }
    }

    // MARK: - Contacts

    private func searchContacts(query: String) -> PhoneNodeInvokeResponse {
        refreshPermissionStates()
        guard contactsAuthorized else {
            return PhoneNodeInvokeResponse(ok: false, error: "Permission Contacts non accordée sur l'iPhone.")
        }
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return PhoneNodeInvokeResponse(ok: false, error: "Requête vide.")
        }
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
        ]
        let pred = CNContact.predicateForContacts(matchingName: cleaned)
        do {
            let contacts = try contactStore.unifiedContacts(matching: pred, keysToFetch: keys).prefix(10)
            let rows: [[String: Any]] = contacts.map { c in
                [
                    "name": "\(c.givenName) \(c.familyName)".trimmingCharacters(in: .whitespaces),
                    "phones": c.phoneNumbers.map { $0.value.stringValue },
                    "emails": c.emailAddresses.map { String($0.value) },
                ]
            }
            return jsonOK(["contacts": rows, "count": rows.count])
        } catch {
            return PhoneNodeInvokeResponse(ok: false, error: error.localizedDescription)
        }
    }

    // MARK: - Whitelisted Shortcuts Gateway

    private func runWhitelistedShortcut(name: String, input: String?) -> PhoneNodeInvokeResponse {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard allowedShortcuts.contains(cleaned) else {
            return PhoneNodeInvokeResponse(
                ok: false,
                error: "Raccourci '\(cleaned)' non autorisé. Ajoutez-le dans HermesDeck iOS → Mac Deck → Nœud iPhone."
            )
        }
        var comps = URLComponents(string: "shortcuts://run-shortcut")
        var items = [URLQueryItem(name: "name", value: cleaned)]
        if let input, !input.isEmpty {
            items.append(URLQueryItem(name: "input", value: "text"))
            items.append(URLQueryItem(name: "text", value: input))
        }
        comps?.queryItems = items
        guard let url = comps?.url else {
            return PhoneNodeInvokeResponse(ok: false, error: "URL de raccourci invalide.")
        }
        UIApplication.shared.open(url)
        return jsonOK(["ok": true, "launched": cleaned])
    }

    // MARK: - Helpers

    private func jsonOK(_ obj: [String: Any]) -> PhoneNodeInvokeResponse {
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        return PhoneNodeInvokeResponse(ok: true, resultJSON: String(data: data, encoding: .utf8) ?? "{}")
    }

    private func parseISO(_ raw: String) -> Date? {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: raw) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: raw)
    }
}
