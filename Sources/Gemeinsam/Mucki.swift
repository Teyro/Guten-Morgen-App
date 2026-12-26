#if !SCHULE
import SwiftUI
import WidgetKit
import MorgenKern

/// „Mucki + Mucki seit …“ – nur GutenMorgen (privat). Beginn änderbar in Einstellungen → Aussehen.
enum Mucki {
    static let kind = "mucki"
    static let kalender: Calendar = { var k = Calendar(identifier: .gregorian); k.timeZone = TimeZone(identifier: "Europe/Berlin")!; return k }()
    /// 31.12.2025, 22:23 Uhr
    static let vorgabe: Date = kalender.date(from: DateComponents(year: 2025, month: 12, day: 31, hour: 22, minute: 23))!

    /// Beginn aus den Einstellungen (App: kern.einstellungen, Widget: WidgetSpeicher – kommt so auch ohne App-Gruppe an)
    static func seit(_ e: MorgenEinstellungen?) -> Date {
        // bis 26.12.25 lag der Wert unter „muckiSeit“ in der App-Gruppe
        let eigen = e?.muckiSeit ?? 0
        let s = eigen > 0 ? eigen : MorgenAblage.defaults.double(forKey: "muckiSeit")
        return s > 0 ? Date(timeIntervalSince1970: s) : vorgabe
    }
    static var seit: Date { seit(WidgetSpeicher.einstellungen()?.0) }

    /// Ganze Tage, Stunden, Minuten seit [seit] (nach Kalender, Sommerzeit zählt richtig); vor dem Beginn alles 0
    static func zeit(seit: Date, jetzt: Date) -> (tage: Int, stunden: Int, minuten: Int) {
        guard jetzt > seit else { return (0, 0, 0) }
        let d = kalender.dateComponents([.day, .hour, .minute], from: seit, to: jetzt)
        return (d.day ?? 0, d.hour ?? 0, d.minute ?? 0)
    }

    static func seitText(_ seit: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "de_DE"); f.timeZone = kalender.timeZone; f.dateFormat = "d. MMMM yyyy, HH:mm"
        return "seit " + f.string(from: seit) + " Uhr"
    }
}

/// Ansicht für Home- und Sperrbildschirm – große Zahlen, gut lesbar
struct MuckiAnsicht: View {
    let seit: Date
    let jetzt: Date
    var familieVorgabe: WidgetFamily? = nil
    @Environment(\.widgetFamily) private var familieUmgebung
    private var familie: WidgetFamily { familieVorgabe ?? familieUmgebung }

    var body: some View {
        let z = Mucki.zeit(seit: seit, jetzt: jetzt)
        switch familie {
        case .accessoryInline:
            Text("❤️ Mucki + Mucki \(z.tage) T \(z.stunden) Std \(z.minuten) Min")
        case .accessoryCircular:
            VStack(spacing: -2) {
                Image(systemName: "heart.fill").font(.system(size: 11)).widgetAccentable()
                Text("\(z.tage)").font(.system(size: 22, weight: .bold, design: .rounded)).minimumScaleFactor(0.5).lineLimit(1)
                Text("Tage").font(.system(size: 10, weight: .semibold))
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) { Image(systemName: "heart.fill").widgetAccentable(); Text("Mucki + Mucki").font(.headline) }
                Text("\(z.tage) Tage").font(.system(size: 22, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                Text("\(z.stunden) Std · \(z.minuten) Min").font(.system(size: 14, weight: .semibold, design: .rounded))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemSmall:
            VStack(alignment: .leading, spacing: 2) {
                kopf(klein: true)
                Spacer(minLength: 0)
                Text("\(z.tage)").font(.system(size: 50, weight: .heavy, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
                Text(z.tage == 1 ? "Tag" : "Tage").font(.system(size: 18, weight: .bold, design: .rounded)).opacity(0.9)
                Text("\(z.stunden) Std · \(z.minuten) Min").font(.system(size: 15, weight: .semibold, design: .rounded)).opacity(0.85)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 6) {
                kopf(klein: false)
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    zahl(z.tage, z.tage == 1 ? "Tag" : "Tage")
                    zahl(z.stunden, "Stunden")
                    zahl(z.minuten, "Minuten")
                }
                Spacer(minLength: 0)
                Text(Mucki.seitText(seit)).font(.system(size: 13, weight: .medium)).opacity(0.85)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func kopf(klein: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "heart.fill").foregroundStyle(.white)
            Text("Mucki + Mucki").font(.system(size: klein ? 15 : 18, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func zahl(_ n: Int, _ einheit: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(n)").font(.system(size: 40, weight: .heavy, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
            Text(einheit).font(.system(size: 14, weight: .semibold, design: .rounded)).opacity(0.9)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Hintergrund für den Home-Bildschirm: warmes Rosa-Rot
struct MuckiGrund: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.98, green: 0.36, blue: 0.52), Color(red: 0.86, green: 0.16, blue: 0.36)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
#endif
