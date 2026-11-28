import SwiftUI
import PDFKit
import MorgenKern

/// Fußballplatz: Pausenbelegung als Tabelle (heute + Woche) aus dem Fußball-Kalender der Schule, sonst nach Aushang.
/// Tippen öffnet die PDF-Pläne aus der Nextcloud der Schule (Ordner „DammAPP“) – zum Teilen, Sichern, Drucken.
struct FussballAnsicht: View {
    let kern: Kern
    @State private var pdfOffen = false

    private var woche: [Date] {
        let k = Zeit.kalender
        let start = k.dateInterval(of: .weekOfYear, for: kern.schulTag)?.start ?? kern.schulTag
        return (0..<5).compactMap { k.date(byAdding: .day, value: $0, to: start).map { k.date(bySettingHour: 12, minute: 0, second: 0, of: $0) ?? $0 } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Button { pdfOffen = true } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(kern.schulTagName.prefix(1).uppercased() + kern.schulTagName.dropFirst()).font(.title2.bold())
                            Spacer()
                            Label("PDF", systemImage: "doc.richtext").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        FussballTabelle(belegung: kern.fussballHeute, gross: true)
                    }
                    .padding(16)
                    .glas(26)
                }
                .buttonStyle(.plain)

                Text("Diese Woche").font(.headline).padding(.leading, 4)
                ForEach(woche, id: \.self) { d in
                    Button { pdfOffen = true } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(Zeit.wochentag(d) + ", " + d.formatted(.dateTime.day().month(.wide)))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Zeit.kalender.isDate(d, inSameDayAs: kern.schulTag) ? Color.green : .primary)
                            FussballTabelle(belegung: FussballPlan.tag(d, kalender: kern.fussballTage[Zeit.iso(d)]), gross: false)
                        }
                        .padding(12)
                        .glas(20)
                    }
                    .buttonStyle(.plain)
                }
                Label(kern.fussballTage.isEmpty ? "Nach dem Aushang (ab November 2026) – der Fußball-Kalender kann in den Einstellungen → Schule eingetragen werden."
                                                : "Aus dem Fußball-Kalender der Schule; Tage ohne Eintrag nach dem Aushang.", systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
            .glasVerbund()
        }
        .background(LinearGradient(colors: [Color.green.opacity(0.25), Color.blue.opacity(0.12), .clear], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .navigationTitle("Fußballplatz")
        .sheet(isPresented: $pdfOffen) { NavigationStack { FussballPDF(kern: kern) } }
    }
}

/// Tabelle Pause × Platz: Turnhalle (blau) und Haus 1 (bunt), je Zelle Jahrgänge und ggf. Mädchenfußball
struct FussballTabelle: View {
    let belegung: [FussballPlan.Belegung]
    var gross = false

    var body: some View {
        if belegung.isEmpty {
            Text("Kein Fußball").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Color.clear.frame(width: gross ? 70 : 56, height: 1)
                    kopf("Turnhalle", .blue)
                    kopf("Haus 1 · bunt", .orange)
                }
                ForEach([1, 2], id: \.self) { p in
                    GridRow {
                        Text("\(p). Pause").font(gross ? .subheadline.weight(.semibold) : .caption.weight(.semibold)).foregroundStyle(.secondary)
                        zelle(belegung.filter { $0.pause == p && $0.platz == "blau" }, .blue)
                        zelle(belegung.filter { $0.pause == p && $0.platz == "bunt" }, .orange)
                    }
                }
            }
        }
    }

    private func kopf(_ t: String, _ f: Color) -> some View {
        Label(t, systemImage: "soccerball").font(gross ? .footnote.weight(.bold) : .caption2.weight(.bold)).foregroundStyle(f)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func zelle(_ b: [FussballPlan.Belegung], _ f: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if b.isEmpty { Text("–").foregroundStyle(.tertiary) }
            ForEach(b, id: \.self) { x in
                Text(x.klassen).font(gross ? .title3.bold() : .subheadline.bold())
                if x.maedchen {
                    Text("♀ Mädchen").font(.caption2.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.pink.gradient, in: Capsule())
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: gross ? 54 : 36, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(f.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Die PDF-Pläne aus der Nextcloud: alle PDFs, zwischengespeichert, nur bei Änderung neu geladen (ETag). Offline der letzte Stand.
/// Teilen-Knopf: sichern, drucken, weiterschicken.
struct FussballPDF: View {
    let kern: Kern
    @State private var dateien: [Nextcloud.Datei] = []
    @State private var wahl = UserDefaults.standard.string(forKey: "fussballWahl") ?? ""
    @State private var pdf: PDFDocument?
    @State private var datei: URL?
    @State private var fehler = ""
    @State private var laedt = false
    @Environment(\.dismiss) private var schliessen

    private static var ordner: URL {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("fussball", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    var body: some View {
        VStack(spacing: 10) {
            if dateien.count > 1 {
                Picker("Plan", selection: $wahl) {
                    ForEach(dateien, id: \.name) { d in Text(Nextcloud.planName(d.name)).tag(d.name) }
                }.pickerStyle(.segmented).padding(.horizontal)
            }
            if let pdf { PDFAnsicht(dokument: pdf) } else if laedt { Spacer(); ProgressView(); Spacer() }
            else { Spacer(); Text(fehler.isEmpty ? "Noch kein Plan." : fehler).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(); Spacer() }
            if !fehler.isEmpty && pdf != nil { Label(fehler, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
        }
        .navigationTitle("Fußballplatz-Plan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Fertig") { schliessen() } }
            if let datei { ToolbarItem(placement: .topBarLeading) { ShareLink(item: datei) { Image(systemName: "square.and.arrow.up") } } }
        }
        .task { await laden() }
        .refreshable { await laden() }
        .onChange(of: wahl) { _, neu in UserDefaults.standard.set(neu, forKey: "fussballWahl"); Task { await zeigen(neu) } }
    }

    private var zugang: Nextcloud? {
        let e = kern.einstellungen
        return kern.nextcloudBereit ? Nextcloud(server: e.nextcloudServer, benutzer: e.nextcloudBenutzer, passwort: kern.nextcloudPasswort) : nil
    }

    private func laden() async {
        // offline: was zuletzt da war
        let gemerkt = (try? Data(contentsOf: Self.ordner.appendingPathComponent("liste.json"))).flatMap { try? JSONDecoder().decode([Nextcloud.Datei].self, from: $0) } ?? []
        if dateien.isEmpty { dateien = gemerkt }
        guard let n = zugang else { fehler = "Die Nextcloud der Schule ist noch nicht eingerichtet (Einstellungen → Schule)."; await zeigen(wahl); return }
        laedt = pdf == nil
        defer { laedt = false }
        do {
            let neu = try await n.liste(Nextcloud.planOrdner).filter { !$0.ordner && $0.name.lowercased().hasSuffix(".pdf") }.sorted { $0.name < $1.name }
            dateien = neu
            try? JSONEncoder().encode(neu).write(to: Self.ordner.appendingPathComponent("liste.json"))
            fehler = ""
        } catch { fehler = error.localizedDescription }
        if !dateien.contains(where: { $0.name == wahl }) { wahl = dateien.first?.name ?? "" }
        await zeigen(wahl)
    }

    private func zeigen(_ name: String) async {
        guard let d = dateien.first(where: { $0.name == name }) else { pdf = nil; datei = nil; return }
        let ziel = Self.ordner.appendingPathComponent(d.name)
        let etagDatei = Self.ordner.appendingPathComponent(d.name + ".etag")
        let alt = (try? String(contentsOf: etagDatei, encoding: .utf8)) ?? ""
        // nur bei Änderung neu laden
        if alt != d.etag || !FileManager.default.fileExists(atPath: ziel.path), let n = zugang, let daten = try? await n.laden(Nextcloud.planOrdner + "/" + d.name) {
            try? daten.write(to: ziel); try? d.etag.write(to: etagDatei, atomically: true, encoding: .utf8)
        }
        pdf = PDFDocument(url: ziel)
        datei = pdf == nil ? nil : ziel
    }
}

/// PDFKit in SwiftUI: ganze Breite, zoombar
struct PDFAnsicht: UIViewRepresentable {
    let dokument: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView(); v.autoScales = true; v.displayMode = .singlePageContinuous; v.backgroundColor = .clear; return v
    }
    func updateUIView(_ v: PDFView, context: Context) { if v.document !== dokument { v.document = dokument } }
}
