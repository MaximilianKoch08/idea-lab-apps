import Foundation
import Testing
@testable import PrueferCore

struct Paraphrase: Decodable { let id, fall, frage, text: String; let soll: [String] }
struct ParaphraseFile: Decodable { let antworten: [Paraphrase] }

/// Correct answers in the candidate's own words. The keyword search misses most of them, and a synonym list does not fix that.
@Suite struct ParaphraseTests {
    func synonyms() throws -> Analyze {
        let u = ConceptUnderstanding(lexicon: try load(Lexicon.self, "lexikon-hand"))
        return { u.analyzeNow(question: $0, text: $1) }
    }
    func old() throws -> Candidate { try #require(candidates().first { $0.id == "j-umschreibt" }) }
    func score(_ f: Analyze) throws -> (hits: Int, all: Int, wrong: Int) {
        var r = (hits: 0, all: 0, wrong: 0)
        for a in try load(ParaphraseFile.self, "umschreibungen-neu").antworten {
            let q = try #require(examCase(a.fall).question(a.frage)), got = Set(f(q, a.text).points), want = Set(a.soll)
            r.hits += got.intersection(want).count; r.all += want.count; r.wrong += got.subtracting(want).count
        }
        return r
    }

    @Test func knownIssueKeywordsMissParaphrasedCandidate() throws {
        let c = try old(), g = try play(c).engine.result().grade.value
        withKnownIssue("Stichwortsuche erkennt Umschreibungen nicht, braucht ein Sprachmodell") { #expect(g >= c.erwartet.min) }
    }

    @Test func synonymsFixOnlyTheAnswerTheyWereWrittenFrom() throws {
        #expect(try play(old(), synonyms()).engine.result().grade.value == 12)
        let before = try score(keywords), after = try score(synonyms())
        #expect(before == (2, 18, 0))
        #expect(after == (4, 18, 0))
        withKnownIssue("Sechs neue Umschreibungen: weiterhin fast alles übersehen") { #expect(after.hits >= 14) }
    }

    @Test func synonymsLeaveTheOtherElevenAlone() throws {
        for c in try candidates() where c.id != "j-umschreibt" {
            let a = try play(c).engine.result(), b = try play(c, synonyms()).engine.result()
            #expect(a.grade == b.grade, "\(c.id)")
            #expect(a.interruptions == b.interruptions, "\(c.id)")
        }
    }
}
