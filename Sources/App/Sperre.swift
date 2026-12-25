import LocalAuthentication
import MorgenKern
import SwiftUI

/// App-Sperre (Einstellungen → App sperren): nach dem Start und nach jedem Wechsel in den Hintergrund Face ID / Touch ID
/// bzw. den iPhone-Code verlangen. Ohne eingerichteten Code bleibt die App offen.
struct AppSperre: ViewModifier {
    let an: Bool
    @State private var gesperrt: Bool
    @State private var laeuft = false
    @Environment(\.scenePhase) private var phase

    init(an: Bool) { self.an = an; _gesperrt = State(initialValue: an) }

    func body(content: Content) -> some View {
        content
            .overlay {
                if gesperrt {
                    VStack(spacing: 20) {
                        Image(systemName: "lock.fill").font(.system(size: 52)).foregroundStyle(.tint)
                        Text("\(Marke.schule ? "DammAPP" : "Guten Morgen") ist gesperrt").font(.title2.bold())
                        Button("Entsperren") { Task { await entsperren() } }.buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
                }
            }
            .onChange(of: phase) { _, p in
                if p == .background, an, !laeuft { gesperrt = true }
                if p == .active, gesperrt { Task { await entsperren() } }
            }
            .onChange(of: an) { _, neu in if !neu { gesperrt = false } }
            .task { if gesperrt { await entsperren() } }
    }

    private func entsperren() async {
        guard !laeuft else { return }
        let c = LAContext()
        var f: NSError?
        // kein Code eingerichtet → nichts zu prüfen
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: &f) else { gesperrt = false; return }
        laeuft = true
        let ok = (try? await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "App entsperren")) ?? false
        laeuft = false
        if ok { gesperrt = false }
    }
}
