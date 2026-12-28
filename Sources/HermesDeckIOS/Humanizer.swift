import Foundation

enum ToolHumanizer {
    struct Info {
        let title: String
        let subtitle: String
        let icon: String
    }

    static func describe(pattern rawPattern: String, fallbackNote: String = "") -> Info {
        let p = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if p == "iphone_*_list" || p.contains("calendar_list") || p.contains("reminders_list") {
            return Info(title: "Calendrier & rappels", subtitle: "Consulter tes événements et listes", icon: "calendar")
        }
        if p == "iphone_clipboard_read" || p.contains("clipboard") {
            return Info(title: "Presse-papiers iPhone", subtitle: "Lire le texte copié récemment", icon: "doc.on.clipboard")
        }
        if p.hasPrefix("iphone_contacts") || p.contains("contact") {
            return Info(title: "Contacts iPhone", subtitle: "Chercher un numéro ou un e-mail", icon: "person.crop.circle")
        }
        if p.hasPrefix("iphone_location") || p.contains("location") {
            return Info(title: "Position GPS", subtitle: "Lire ta localisation actuelle", icon: "location.fill")
        }
        if p == "iphone_calendar_create" || p.contains("calendar_create") || p.contains("calendar_add") {
            return Info(title: "Créer un événement", subtitle: "Ajouter un rendez-vous au calendrier", icon: "calendar.badge.plus")
        }
        if p == "iphone_reminders_create" || p.contains("reminder") {
            return Info(title: "Créer un rappel", subtitle: "Ajouter une tâche dans Rappels", icon: "checklist")
        }
        if p == "iphone_shortcut_run" || p.contains("shortcut") {
            return Info(title: "Raccourcis Apple", subtitle: "Lancer un Raccourci sur l'iPhone", icon: "command.square.fill")
        }
        if p == "mail_send" || p.contains("mail_send") || p.contains("send_mail") {
            return Info(title: "Envoi d'e-mails", subtitle: "Expédier un mail vers l'extérieur", icon: "envelope.badge.fill")
        }
        if p == "send_message" || p.contains("whatsapp") || p.contains("imessage_send") {
            return Info(title: "Messages externes", subtitle: "Envoyer un message (SMS, WhatsApp…)", icon: "paperplane.fill")
        }
        if p.hasPrefix("infra_reboot") || p.contains("reboot") || p.contains("shutdown") {
            return Info(title: "Redémarrage serveurs", subtitle: "Actions critiques sur ton homelab", icon: "power.circle.fill")
        }
        if p.hasPrefix("payment") || p.contains("purchase") || p.contains("checkout") {
            return Info(title: "Paiements & achats", subtitle: "Toute transaction financière", icon: "creditcard.fill")
        }
        if p == "live_browser_navigate" || p.contains("browser") {
            return Info(title: "Navigateur isolé", subtitle: "Ouvrir une page dans Live Browser", icon: "globe")
        }
        if p == "terminal" || p == "shell" || p == "bash" || p.contains("exec") {
            return Info(title: "Commande Mac", subtitle: "Exécuter une action sur le Mac", icon: "terminal.fill")
        }
        if p.contains("brain") || p.contains("memory") || p.contains("remember") {
            return Info(title: "Mémoire Cerveau", subtitle: "Lire ou enregistrer un souvenir", icon: "brain.head.profile")
        }
        if p.contains("search") || p.contains("web") || p.contains("fetch") {
            return Info(title: "Recherche web", subtitle: "Consulter des informations en ligne", icon: "magnifyingglass")
        }
        if p.contains("file") || p.contains("read") || p.contains("write") {
            return Info(title: "Fichiers locaux", subtitle: "Manipuler des fichiers du Mac", icon: "doc.text.fill")
        }
        if p.contains("pve") || p.contains("vm110") || p.contains("hl_") || p.contains("homelab") {
            return Info(title: "Infrastructure homelab", subtitle: "Interagir avec tes serveurs locaux", icon: "server.rack")
        }

        // Smart readable fallback
        let cleaned = rawPattern
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let title = cleaned.isEmpty ? "Action outil" : cleaned.prefix(1).uppercased() + cleaned.dropFirst()
        let sub = fallbackNote.isEmpty ? "Outil de l'agent local" : fallbackNote
        return Info(title: title, subtitle: sub, icon: "wrench.and.screwdriver")
    }
}

enum Humanizer {
    static func memoryKindLabel(_ kind: String) -> String {
        switch kind {
        case "all": return "Tous"
        case "fact": return "Faits"
        case "infra": return "Infra"
        case "procedure": return "Procédures"
        case "preference": return "Préférences"
        case "decision": return "Décisions"
        case "error_fix": return "Correctifs"
        default: return kind.capitalized
        }
    }

    static func runStatusLabel(_ status: String) -> String {
        switch status {
        case "running": return "En cours"
        case "waiting_approval": return "Approbation"
        case "completed": return "Terminé"
        case "failed": return "Échec"
        case "cancelled": return "Annulé"
        case "interrupted": return "Interrompu"
        default: return status.capitalized
        }
    }

    static func auditDecisionLabel(_ decision: String) -> String {
        switch decision {
        case "allowed": return "Autorisé"
        case "denied": return "Bloqué"
        case "error": return "Erreur"
        default: return "Demande"
        }
    }

    static func policyLabel(_ policy: String) -> String {
        switch policy {
        case "auto": return "Auto"
        case "deny": return "Bloqué"
        default: return "Demander"
        }
    }

    static func formatInvoiceFilename(_ filename: String) -> (title: String, dateLabel: String, ext: String) {
        let url = URL(fileURLWithPath: filename)
        let ext = url.pathExtension.uppercased()
        var stem = url.deletingPathExtension().lastPathComponent
        var dateLabel = ""

        // Extract leading YYYY-MM if present
        if let regex = try? NSRegularExpression(pattern: #"^(\d{4})-(\d{2})[_ -]*(.+)$"#),
           let match = regex.firstMatch(in: stem, range: NSRange(stem.startIndex..<stem.endIndex, in: stem)),
           let yr = Range(match.range(at: 1), in: stem),
           let mo = Range(match.range(at: 2), in: stem),
           let rest = Range(match.range(at: 3), in: stem) {
            dateLabel = "\(stem[mo])/\(stem[yr])"
            stem = String(stem[rest])
        }

        // Clean underscores and trailing noisy order IDs (e.g. FR630TE1JAEUD)
        var words = stem.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map(String.init)
        if let last = words.last, last.count >= 9, last.rangeOfCharacter(from: .decimalDigits) != nil, last == last.uppercased() {
            words.removeLast()
        }
        let title = words.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return (title.isEmpty ? filename : title, dateLabel, ext.isEmpty ? "DOC" : ext)
    }

    static func formatWishlistEntry(_ raw: String) -> (title: String, status: String) {
        let parts = raw.components(separatedBy: " · ")
        let title = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? raw
        let status = parts.count > 1 ? parts.dropFirst().joined(separator: " · ").trimmingCharacters(in: .whitespacesAndNewlines) : "Veille active"
        return (title, status)
    }
}
