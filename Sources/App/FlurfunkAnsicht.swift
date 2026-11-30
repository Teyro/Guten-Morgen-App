import SwiftUI
import QuickLook
import MorgenKern

/// Experimentell: Flurfunk-Chat für den Vertretungsplan – Hinweise von heute und die Auswertung der letzten Wochen
@MainActor @Observable final class FlurfunkModell {
    static let shared = FlurfunkModell()
    var heute: [Flurfunk.Hinweis] = []
    var auswertung: Flurfunk.Auswertung?
    var fehler = ""
    var laedt = false
    var stand: Date?

    private func ich(_ e: MorgenEinstellungen) -> (kuerzel: [String], namen: [String], klassen: [String]) {
        let teile: (String) -> [String] = { $0.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty } }
        return ([e.kuerzel, e.untisKuerzel].filter { !$0.isEmpty }, teile(e.ichName).filter { $0.count >= 3 }, teile(e.abwesendKlassen))
    }

    /// Raum-ID merken (je Name), damit nicht jedes Mal gesucht wird
    private func raum(_ m: Matrix, _ name: String) async throws -> String {
        let k = "flurfunkRaum|" + name.lowercased()
        if let id = UserDefaults.standard.string(forKey: k) { return id }
        guard let id = try await Flurfunk.raumSuchen(m, name: name) else { throw Matrix.Fehler.server(404, "Kein Chat „\(name)“ gefunden") }
        UserDefaults.standard.set(id, forKey: k)
        return id
    }

    /// Nachrichten von heute ab 6 Uhr
    func heuteLaden(_ kern: Kern) async {
        let e = kern.einstellungen
        guard e.flurfunk, !laedt else { return }
        laedt = true; defer { laedt = false }
        do {
            guard let m = try await ChatModell.shared.anmelden(kern) else { fehler = ChatModell.shared.fehler; return }
            let k = Zeit.kalender
            let ab = k.date(bySettingHour: 6, minute: 0, second: 0, of: Date()) ?? Date()
            let r = try await Flurfunk.verlauf(m, raum: try await raum(m, e.flurfunkRaum), bis: ab, max: 5)
            let i = ich(e)
            heute = Flurfunk.hinweise(r, fenster: false, kuerzel: i.kuerzel, namen: i.namen, klassen: i.klassen)
            fehler = ""; stand = Date()
        } catch { fehler = error.localizedDescription }
    }

    /// Mo–Fr 7:30–9:30 der letzten [wochen] Wochen auswerten
    func auswerten(_ kern: Kern, wochen: Int = 9) async {
        let e = kern.einstellungen
        guard !laedt else { return }
        laedt = true; defer { laedt = false }
        do {
            guard let m = try await ChatModell.shared.anmelden(kern) else { fehler = ChatModell.shared.fehler; return }
            let bis = Zeit.kalender.date(byAdding: .day, value: -7 * wochen, to: Date()) ?? Date()
            let r = try await Flurfunk.verlauf(m, raum: try await raum(m, e.flurfunkRaum), bis: bis, max: 200)
            let i = ich(e)
            let h = Flurfunk.hinweise(r, kuerzel: i.kuerzel, namen: i.namen, klassen: i.klassen)
            auswertung = Flurfunk.auswerten(h, nachrichten: r.nachrichten.filter { Flurfunk.imFenster($0.zeit) }.count)
            fehler = ""
        } catch { fehler = error.localizedDescription }
    }
}

/// Eine Zeile: Art, Uhrzeit, wer, Text, Klassen/Stunden; „betrifft dich“ rot
struct FlurfunkZeile: View {
    let h: Flurfunk.Hinweis
    var datum = false
    var planung = false
    @State private var vorschau: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(h.art.symbol)
                Text(h.art.name).font(.subheadline.weight(.semibold))
                if planung { Text("Planung").font(.caption2.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2).background(Color.purple, in: Capsule()) }
                if h.meins { Text("betrifft dich").font(.caption2.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2).background(Color.red, in: Capsule()) }
                Spacer()
                Text(datum ? h.zeit.formatted(.dateTime.weekday(.abbreviated).day().month(.twoDigits).hour().minute()) : h.zeit.formatted(date: .omitted, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !h.text.isEmpty { Text(h.text).font(.callout).lineLimit(4) }
            if !h.bild.isEmpty {
                Button { Task { vorschau = await ChatModell.shared.datei(Matrix.Anhang(art: .bild, mxc: h.bild, name: "Vertretungsplan.jpg")) } } label: {
                    MatrixBild(mxc: h.bild, groesse: 600).frame(height: 160).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 6) {
                Text(h.wer).font(.caption).foregroundStyle(.secondary)
                ForEach(h.klassen, id: \.self) { Text($0.uppercased()).font(.caption2.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 2).background(Color.blue.opacity(0.15), in: Capsule()) }
                if !h.stunden.isEmpty { Text(h.stunden.map { "\($0)." }.joined(separator: "/") + " Std").font(.caption2.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 2).background(Color.orange.opacity(0.18), in: Capsule()) }
            }
        }
        .padding(.vertical, 2)
        .quickLookPreview($vorschau)
    }
}

/// Abschnitt im Vertretungsplan: was heute im Flurfunk stand
struct FlurfunkHeute: View {
    let kern: Kern
    @State private var f = FlurfunkModell.shared

    var body: some View {
        Section {
            if f.laedt && f.heute.isEmpty { ProgressView() }
            if !f.fehler.isEmpty { Label(f.fehler, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            if !f.laedt && f.fehler.isEmpty && f.heute.isEmpty { Text("Heute noch nichts Wichtiges im Flurfunk.").foregroundStyle(.secondary) }
            // was mich betrifft zuerst, sonst neueste oben
            ForEach(f.heute.sorted { ($0.meins ? 1 : 0, $0.zeit) > ($1.meins ? 1 : 0, $1.zeit) }) { FlurfunkZeile(h: $0) }
        } header: { Text("Flurfunk – ganzer Verlauf heute") } footer: {
            Text("Aus dem Chat „\(kern.einstellungen.flurfunkRaum)“ gelesen und nach Regeln sortiert – Nachrichten der Vertretungsplanung zählen mehr, unbekannte Namen werden übergangen. Kann sich irren; der Vertretungsplan bleibt verbindlich.")
        }
        .task { await f.heuteLaden(kern) }
    }
}

/// Auswertung der letzten Wochen: was sich aus dem Flurfunk lernen lässt (mit Beispielen)
struct FlurfunkAuswertungAnsicht: View {
    let kern: Kern
    @State private var f = FlurfunkModell.shared

    var body: some View {
        List {
            Section {
                Button { Task { await f.auswerten(kern) } } label: {
                    HStack { Label("Letzte zwei Monate auswerten", systemImage: "wand.and.stars"); Spacer(); if f.laedt { ProgressView() } }
                }
                .disabled(f.laedt)
                if !f.fehler.isEmpty { Label(f.fehler, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            } footer: { Text("Liest Mo–Fr 7:30–9:30 im Chat „\(kern.einstellungen.flurfunkRaum)“. Alles bleibt auf diesem Gerät.") }
            if let a = f.auswertung {
                Section("Überblick") {
                    LabeledContent("Schultage", value: "\(a.tage)")
                    LabeledContent("Nachrichten im Zeitfenster", value: "\(a.nachrichten)")
                    ForEach(Flurfunk.Art.allCases, id: \.self) { art in
                        if let n = a.jeArt[art] { LabeledContent("\(art.symbol) \(art.name)", value: "\(n)") }
                    }
                    if let p = a.planUm { LabeledContent("Plan-Foto kommt meist um", value: p) }
                    if let k = a.krankUm { LabeledContent("Erste Krankmeldung meist um", value: k) }
                    if a.nachtraege > 0 { LabeledContent("Tage mit Plan-Nachtrag", value: "\(a.nachtraege)") }
                    if !a.klassen.isEmpty { LabeledContent("Oft genannt", value: a.klassen.map { "\($0.0.uppercased()) (\($0.1))" }.joined(separator: ", ")) }
                    if !a.stunden.isEmpty { LabeledContent("Oft betroffen", value: a.stunden.map { "\($0.0). Std (\($0.1))" }.joined(separator: ", ")) }
                    LabeledContent("Betraf dich", value: "\(a.meins)×")
                }
                Section("Beispiele") { ForEach(a.beispiele) { FlurfunkZeile(h: $0, datum: true) } }
            }
        }
        .navigationTitle("Flurfunk-Auswertung")
    }
}

extension FlurfunkModell {
    func neues(_ kern: Kern) -> Flurfunk.Neues {
        Flurfunk.neues(heute, fehlen: kern.vertretung?.fehlen ?? [], kollegium: kern.einstellungen.kollegium, planer: Flurfunk.planer(kern.einstellungen.flurfunkPlaner))
    }
}

/// „Neues aus dem Flurfunk“ – kurz auf der Startseite unter dem Vertretungsplan: wer sich nach dem Plan krankgemeldet hat, was sich geändert hat
struct FlurfunkKurz: View {
    let kern: Kern
    @State private var f = FlurfunkModell.shared

    var body: some View {
        let n = f.neues(kern)
        Group {
            if !n.nachtraeglich.isEmpty || !n.aenderungen.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Neues aus dem Flurfunk", systemImage: "antenna.radiowaves.left.and.right").font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                    ForEach(n.nachtraeglich, id: \.self) { k in
                        HStack(spacing: 6) {
                            Text("🤒")
                            Text(Kuerzel.ersetzt(k.person, kern.einstellungen.kollegium)).font(.callout.weight(.semibold))
                            Text("krank · " + k.zeit.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(n.aenderungen.suffix(3)) { h in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(h.art.symbol)
                            Text(h.text).font(.caption).lineLimit(2)
                            Spacer(minLength: 0)
                            Text(h.zeit.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else { Color.clear.frame(height: 0) }   // damit .task auch ohne Inhalt läuft
        }
        .task { if f.stand.map({ Date().timeIntervalSince($0) > 300 }) ?? true { await f.heuteLaden(kern) } }
    }
}

/// Im Vertretungsplan: aufgeräumte Übersicht über dem ganzen Verlauf
struct FlurfunkNeues: View {
    let kern: Kern
    @State private var f = FlurfunkModell.shared

    var body: some View {
        let n = f.neues(kern)
        if !n.leer {
            Section {
                ForEach(n.krank, id: \.self) { k in
                    HStack(spacing: 10) {
                        Text("🤒").font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Kuerzel.ersetzt(k.person, kern.einstellungen.kollegium)).font(.body.weight(.semibold))
                            Text("\(k.zeit.formatted(date: .omitted, time: .shortened)) · \(k.wer)" + (k.vonPlanung ? " · Vertretungsplanung" : "") + (k.sicher ? "" : " · unsicher"))
                                .font(.caption).foregroundStyle(k.sicher ? Color.secondary : Color.orange)
                        }
                        Spacer()
                        Text(k.imPlan ? "steht im Plan" : "nach dem Plan")
                            .font(.caption2.weight(.bold)).foregroundStyle(k.imPlan ? Color.secondary : Color.white)
                            .padding(.horizontal, 8).padding(.vertical, 3).background(k.imPlan ? Color.secondary.opacity(0.15) : Color.orange, in: Capsule())
                    }
                }
                ForEach(n.aenderungen) { FlurfunkZeile(h: $0, planung: Flurfunk.istPlanung($0.wer, Flurfunk.planer(kern.einstellungen.flurfunkPlaner))) }
                if !n.wiederDa.isEmpty { Label("Wieder da: " + n.wiederDa.joined(separator: ", "), systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                if let p = n.plan { FlurfunkZeile(h: p) }
            } header: { Text("Neues aus dem Flurfunk") } footer: {
                Text("„Nach dem Plan“: im Flurfunk krankgemeldet, steht aber (noch) nicht im Vertretungsplan.")
            }
        }
    }
}
