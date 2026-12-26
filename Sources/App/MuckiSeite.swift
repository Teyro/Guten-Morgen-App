#if !SCHULE
import SwiftUI

/// Beginn für „Mucki + Mucki“ einstellen – aus den Einstellungen oder per Tipp aufs Widget (gutenmorgen://mucki)
struct MuckiSeite: View {
    @Bindable var kern: Kern

    private var seit: Binding<Date> {
        Binding(get: { Mucki.seit(kern.einstellungen) }, set: { kern.einstellungen.muckiSeit = $0.timeIntervalSince1970 })
    }

    var body: some View {
        Form {
            Section {
                MuckiAnsicht(seit: seit.wrappedValue, jetzt: Date(), familieVorgabe: .systemMedium)
                    .padding(16).frame(height: 158)
                    .background(MuckiGrund()).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            }
            Section {
                DatePicker("Tag", selection: seit, in: ...Date(), displayedComponents: .date).datePickerStyle(.graphical)
                DatePicker("Uhrzeit", selection: seit, displayedComponents: .hourAndMinute)
            } header: { Text("Zusammen seit") } footer: { Text("Nicht ganz sicher? Einfach eintragen, was ihr glaubt – das lässt sich jederzeit ändern.") }
            .environment(\.timeZone, Mucki.kalender.timeZone)
            if kern.einstellungen.muckiSeit > 0 {
                Button("Zurück auf 31. Dezember 2025, 22:23 Uhr") { kern.einstellungen.muckiSeit = Mucki.vorgabe.timeIntervalSince1970 }
            }
            Section {} footer: { Text("Widget für Home- und Sperrbildschirm: lange auf den Bildschirm drücken → Bearbeiten → Widget hinzufügen → GutenMorgen → „Mucki + Mucki“. Antippen des Widgets öffnet diese Seite.") }
        }
        .navigationTitle("Mucki + Mucki")
        // ohne App-Gruppe (Signulous) erfährt das Widget den neuen Beginn nur über die Übergabe
        .onDisappear { Task { await kern.widgetUebergeben() } }
    }
}
#endif
