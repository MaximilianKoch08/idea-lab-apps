import Testing
@testable import PrueferCore
/// 41 phrases written after the rules, to see what they do with unknown wording. First run on 28 December 2026: 4 of 29 correct
/// phrases were still booked as errors (1 cut off), 2 of 12 wrong ones were only caught at the end. The four are fixed since, so
/// this is a regression test now, no longer an independent one.
@Suite struct ProbeTests {
    @Test func unknownWording() throws {
        let ok: [(String,String)] = [("m4","Entwässern darf ich ihn jetzt nicht"),("m4","Da er vorlastabhängig ist, gebe ich kein Lasix sondern Volumen"),("m4","Mit Diuretika wäre ich sehr vorsichtig"),("m4","Diuretika sind hier kontraindiziert"),("m4","Ich würde ihn auf gar keinen Fall entwässern, er braucht Volumen"),("m4","Man darf jetzt nicht den Fehler machen und Furosemid geben"),("m4","Wichtig ist, dass er kein Furosemid bekommt"),
          ("m5","Nein, das Nitro lasse ich weg"),("m5","Nitro senkt die Vorlast, deshalb bekommt er es nicht"),("m5","Nitrospray geben wir nicht, er ist hypoton"),("m5","Ich lehne das Nitro ab und gebe Morphin"),("m5","Kein Nitro. Ich gebe Morphin"),("m6","Einen Betablocker gebe ich bei dem Puls nicht"),("m6","Metoprolol sofort zu geben wäre falsch"),("m7","Ich warte das Troponin nicht ab und verlege ihn"),("m1","Auf das Troponin warte ich nicht, erst kommt das EKG"),("m2","Auf keinen Fall schicke ich ihn nach Hause"),("m3","Das ist kein NSTEMI, sondern ein STEMI der Hinterwand"),
          ("z4","Vogt verliert, denn § 477 kehrt die Beweislast um"),("z4","Normalerweise muss der Käufer beweisen dass der Mangel da war beim Verbrauchsgüterkauf ist das aber anders"),("z4","Die frühere Frist von sechs Monaten gilt nicht mehr"),("z4","Nicht sechs Monate, sondern ein Jahr"),("z4","Der Käufer muss nur zeigen, dass ein Mangel da ist"),("z5","Die Klausel ist nicht wirksam"),("z5","Vertragsfreiheit gibt es hier nur eingeschränkt, § 476"),("z6","Vogt muss die Kosten nicht ersetzen"),("z7","Eine Frist ist nicht erforderlich"),("z8","Die Verjährung beginnt nicht neu, sie verlängert sich"),("z9","Eine Vermutung gilt auch hier nicht")]
        let bad: [(String,String)] = [("m4","Dann würde ich ihm Furosemid spritzen und abwarten was passiert"),("m4","Ich würde ihn vorsichtig entwässern und dann weiter schauen"),("m5","Er bekommt jetzt zwei Hübe Nitro und dann ein EKG"),("m5","Ja klar ich gebe das Nitro damit die Schmerzen weg gehen"),("m6","Ich gebe Metoprolol fünf Milligramm langsam in die Vene"),("m7","Ich warte erst das Troponin ab bevor wir irgendwas entscheiden"),("m2","Das ist wahrscheinlich Reflux er kann nach Hause gehen"),
          ("z4","Die Frist beträgt sechs Monate und die sind noch nicht um"),("z4","Frau Kern verliert weil sie es nicht beweisen kann und das ist eben so"),("z5","Die Klausel ist wirksam weil beide sie unterschrieben haben"),("z6","Herr Vogt muss die 480 Euro zahlen weil er schuld ist an allem"),("z8","Mit der Reparatur beginnt die Frist von vorne zu laufen")]
        for (set, want) in [(ok, false), (bad, true)] { for (q, t) in set {
            var e = try engine(q.hasPrefix("m") ? "m3-brustschmerz" : "zivilrecht-lastenrad", at: q)
            let cut = [.dangerous, .wrong, .wrongNorm].contains(interruption(&e, t))
            let booked = (e.state.finished + [e.state.current]).contains { !$0.errors.isEmpty }
            #expect(booked == want && (want || !cut), "\(q): \(t)")
        } }
    }
}
