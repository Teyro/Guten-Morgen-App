#if !SCHULE
import WidgetKit
import SwiftUI
import MorgenKern

struct MuckiEintrag: TimelineEntry {
    let date: Date
    let seit: Date
}

/// Jede Minute ein Eintrag für die nächste Stunde – so laufen die Minuten mit, ohne das Widget-Budget zu belasten
struct MuckiZeitleiste: TimelineProvider {
    func placeholder(in context: Context) -> MuckiEintrag { MuckiEintrag(date: Date(), seit: Mucki.seit) }
    func getSnapshot(in context: Context, completion: @escaping (MuckiEintrag) -> Void) { completion(placeholder(in: context)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<MuckiEintrag>) -> Void) {
        let seit = Mucki.seit
        let jetzt = Date()
        let start = Mucki.kalender.dateInterval(of: .minute, for: jetzt)?.start ?? jetzt
        let eintraege = (0..<60).map { MuckiEintrag(date: start.addingTimeInterval(Double($0) * 60), seit: seit) }
        completion(Timeline(entries: eintraege, policy: .atEnd))
    }
}

struct MuckiWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Mucki.kind, provider: MuckiZeitleiste()) { e in
            MuckiAnsicht(seit: e.seit, jetzt: e.date)
                .widgetURL(URL(string: Marke.link("mucki")))
                .containerBackground(for: .widget) { MuckiGrund() }
        }
        .configurationDisplayName("Mucki + Mucki")
        .description("Wie viele Tage, Stunden und Minuten ihr schon zusammen seid.")
        #if os(iOS)
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline, .accessoryCircular])
        #endif
    }
}
#endif
