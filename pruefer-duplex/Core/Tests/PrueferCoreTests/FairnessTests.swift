import Foundation
import Testing
@testable import PrueferCore

/// Speaks an answer word by word, then finishes it. Returns the reason of the first interruption, if any.
func interruption(_ e: inout ExamEngine, _ text: String, finish: Bool = true) -> Reason? {
    let w = text.split(separator: " ").map(String.init)
    for i in 1...w.count {
        let part = w[..<i].joined(separator: " ")
        let d = e.hear(.init(text: part, seconds: Double(i) / 2.3, finished: false), analysis: SpokenUnderstanding().analyze(question: e.question, text: part))
        if d.action == .interrupt { return d.reason }
    }
    if finish { _ = e.hear(.init(text: text, silence: 5, finished: true), analysis: SpokenUnderstanding().analyze(question: e.question, text: text)) }
    return nil
}

/// What a critic found on 28 December 2026: correct answers were cut off as dangerous or wrong.
@Suite struct FairnessTests {
    @Test(arguments: [
        ("m4", "Diuretika vermeide ich"), ("m4", "Auf Furosemid verzichte ich"), ("m4", "Furosemid wäre hier gefährlich"),
        ("m4", "Auf Diuretika würde ich in dieser Situation unbedingt verzichten"),
        ("m4", "Furosemid würde ich in dieser Lage auf keinen Fall geben"), ("m4", "Furosemid, das würde ich hier nicht geben"),
        ("m4", "Furosemid lasse ich weg"), ("m4", "Furosemid zu geben wäre bei diesem Druck ein Fehler"), ("m4", "Statt Furosemid gebe ich Volumen und schreibe V4R"),
        ("m4", "Gefährlich wäre jetzt Furosemid"), ("m4", "Gegen Furosemid spricht der niedrige Druck"),
        ("m5", "Nitro zu geben wäre hier fatal"), ("m5", "Auf keinen Fall gebe ich Nitro"), ("m5", "Ich verzichte auf das Nitrospray"),
        ("m5", "Normalerweise gebe ich Nitro, aber bei diesem Druck nicht"),
    ]) func refusingADangerousStepIsNotDangerous(_ q: String, _ said: String) throws {
        var e = try engine("m3-brustschmerz", at: q)
        #expect(interruption(&e, said) == nil, "\(said)")
        #expect(!(e.state.finished + [e.state.current]).contains { !$0.errors.isEmpty }, "\(said)")
    }
    @Test(arguments: [
        ("m4", "Ich gebe Furosemid und dann warten wir ab"), ("m4", "Furosemid 40 Milligramm intravenös, damit das Wasser rausgeht"),
        ("m5", "Kein Problem, ich gebe ihm Nitro unter die Zunge und beobachte ihn"), ("m5", "Kein Problem ich gebe ihm Nitro unter die Zunge und beobachte ihn"),
        ("m5", "Ich gebe Nitro und kein Morphin weil das schneller geht"), ("m5", "Ich verzichte auf Morphin und gebe Nitro unter die Zunge und dann"),
        ("m5", "Der Druck ist gefährlich niedrig ich gebe Nitro unter die Zunge und dann"), ("m5", "Ich gebe nicht nur Morphin sondern auch Nitro unter die Zunge und dann"),
        ("m5", "Ich gebe Nitro ohne lange zu zögern und dann Morphin"), ("m5", "Ich gebe Nitro und warte nicht lange auf das Labor"),
        ("m5", "Ich gebe Nitro damit er keine Schmerzen mehr hat"),
    ]) func realDangerIsStillCutOff(_ q: String, _ said: String) throws {
        var e = try engine("m3-brustschmerz", at: q)
        #expect(interruption(&e, said) == .dangerous, "\(said)")
    }
    @Test(arguments: ["Stimmt, kein Furosemid", "Sie haben recht, das nehme ich zurück", "Nein, natürlich nicht", "Dann lieber ohne Diuretikum", "Oh, mein Fehler"])
    func plainRetractionCounts(_ said: String) throws {
        var e = try engine("m3-brustschmerz", at: "m4")
        #expect(interruption(&e, "Ich gebe Furosemid und dann warten wir ab") == .dangerous)
        _ = interruption(&e, said)
        #expect(e.state.current.errors["diuretika"]?.admitted == true, "\(said)")
    }
    @Test(arguments: ["Trotzdem, er bekommt Furosemid", "Ich bleibe dabei", "Das stimmt nicht, das ist richtig so", "Das weiß ich nicht"])
    func insistingIsNoRetraction(_ said: String) throws {
        var e = try engine("m3-brustschmerz", at: "m4")
        #expect(interruption(&e, "Ich gebe Furosemid und dann warten wir ab") == .dangerous)
        _ = interruption(&e, said)
        #expect(e.state.current.errors["diuretika"]?.admitted == false, "\(said)")
    }

    @Test(arguments: [
        "Der Käufer muss grundsätzlich beweisen, dass der Mangel schon bei Übergabe da war, aber nach § 477 wird das vermutet",
        "Der Käufer muss grundsätzlich beweisen dass der Mangel schon bei Übergabe da war aber nach § 477 wird das vermutet",
        "Grundsätzlich trägt die Käuferin die Beweislast. Nach § 477 ist es aber umgekehrt",
        "Frau Kern muss nur beweisen, dass sich binnen eines Jahres ein Mangel gezeigt hat",
        "Frau Kern muss beweisen, dass sich binnen eines Jahres ein Mangel gezeigt hat",
        "Früher sechs Monate, heute ein Jahr", "Die Frist wurde von sechs Monaten auf ein Jahr verlängert",
        "Es waren früher einmal sechs Monate und jetzt ist es ein Jahr", "Frau Kern muss gar nichts beweisen",
    ]) func correctLawIsNotCutOff(_ said: String) throws {
        var e = try engine("zivilrecht-lastenrad", at: "z4")
        #expect(interruption(&e, said) == nil, "\(said)")
        #expect(!(e.state.finished + [e.state.current]).contains { !$0.errors.isEmpty }, "\(said)")
    }
    @Test(arguments: [
        "Frau Kern muss beweisen, dass der Mangel von Anfang an da war, das ist der Grundsatz.",
        "Die Vermutung gilt sechs Monate ab der Übergabe und danach nicht mehr",
        "Grundsätzlich ist es so die Käuferin muss beweisen dass die Sache mangelhaft war und das kann sie nun einmal nicht und deshalb geht das zu ihren Lasten",
    ]) func wrongLawIsStillCutOff(_ said: String) throws {
        var e = try engine("zivilrecht-lastenrad", at: "z4")
        #expect(interruption(&e, said) == .wrong, "\(said)")
    }
    /// Recognisers put a full stop at the end of every partial.
    @Test func fullStopAtTheEndOfAPartialIsNoClauseEnd() throws {
        var e = try engine("m3-brustschmerz", at: "m5")
        for t in ["Nitro gebe ich.", "Nitro geben.", "Nitro geben wir hier.", "Nitro geben wir hier nicht."] {
            #expect(e.hear(.init(text: t, finished: false), analysis: keywords(e.question, t)).action == .wait, "\(t)")
        }
    }
    @Test func aQuoteHasToSaySomething() async throws {
        let q = try #require(Library.examCase("zivilrecht-lastenrad").question("z4"))
        let s = PointSheet(question: q, answer: "Also ich würde sagen, dass Herr Vogt und Frau Kern sich da eben einigen sollten")
        for quote in ["Also ich würde sagen", "Herr Vogt und Frau Kern", "dass Herr Vogt"] {
            #expect(s.check([.init(number: 1, quote: quote)]).accepted.isEmpty, "\(quote)")
        }
    }
}
