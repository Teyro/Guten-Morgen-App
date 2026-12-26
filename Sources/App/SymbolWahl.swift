#if !SCHULE
import SwiftUI
import UIKit

/// App-Symbol wählen (nur GutenMorgen): Original oder eins der zehn alternativen (Symbol<Name>.appiconset)
struct SymbolWahl: View {
    static let namen = ["Sonnenaufgang", "Kaffee", "Wecker", "Nacht", "Croissant", "Berge", "Meer", "Herz", "Sonne", "Gold"]
    @State private var aktuell = UIApplication.shared.alternateIconName
    @State private var fehler = ""

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 14)], spacing: 14) {
            knopf(nil, Image("VorschauOriginal").resizable())
            ForEach(Self.namen, id: \.self) { n in knopf("Symbol" + n, Image("Vorschau" + n).resizable()) }
        }
        .padding(.vertical, 6)
        if !fehler.isEmpty { Text(fehler).font(.footnote).foregroundStyle(.red) }
    }

    private func knopf(_ name: String?, _ bild: Image) -> some View {
        Button {
            UIApplication.shared.setAlternateIconName(name) { f in
                Task { @MainActor in if let f { fehler = "Symbol wechseln ging nicht: \(f.localizedDescription)" } else { aktuell = name; fehler = "" } }
            }
        } label: {
            bild.scaledToFit().frame(width: 62, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.accentColor, lineWidth: aktuell == name ? 3 : 0).padding(-4) }
                .accessibilityLabel(name.map { String($0.dropFirst(6)) } ?? "Original")
        }
        .buttonStyle(.plain)
    }
}
#endif
