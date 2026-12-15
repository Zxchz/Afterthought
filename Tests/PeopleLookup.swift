import Foundation

@main struct PeopleLookup {
  static func main() throws {
    let a = Entry(kind: .span, text: "Mr. Alder teaches government this year.", source: "one")
    let b = Entry(kind: .span, text: "I talked to Mr Alder about the project.", source: "two")
    let other = Entry(kind: .span, text: "Coach Silver was early.", source: "three")
    let questions = PeopleIndex.questions([a, b, other])
    guard let q = questions.first(where: { $0.name == "Mr. Alder" }) else { throw Issue.storage }
    precondition(q.role == "government teacher" && q.evidence.count == 2)
    precondition(!questions.contains { $0.name == "Coach Silver" })
    precondition(PeopleIndex.questions([a]).isEmpty)
    precondition(!PeopleIndex.mentions("Ann", in: "Joanne asked me"))
    precondition(PeopleIndex.mentions("Mr. Alder", in: b.text))
    let docs = ["Mr. Alder": ["My government teacher"], "Robin": ["Worked together on robotics"]]
    for query in ["Who teaches me government?", "my gov instructor", "alder"] {
      precondition(PeopleIndex.rank(query, documents: docs, semantic: false) == ["Mr. Alder"])
    }
    precondition(PeopleIndex.rank("robotics", documents: docs, semantic: false) == ["Robin"])
    precondition(PeopleIndex.rank("sailing", documents: docs, semantic: false).isEmpty)
    let rejected = Memory(text: "Unverified speculation", status: .suggested, subject: "Mr. Alder")
    let confirmed = Memory(text: "My government teacher", status: .confirmed, subject: "Mr. Alder")
    let index = PeopleIndex.documents(names: ["Mr. Alder", "Robin"], facts: [confirmed, rejected], topics: [], rows: [a,b])
    precondition(index["Mr. Alder"] == [confirmed.text, a.text, b.text])
    precondition(index["Robin"]?.isEmpty == true)
    precondition(PeopleIndex.rank("Who did I talk about the project with?", documents: index, semantic: false) == ["Mr. Alder"])
    let cleared = PeopleIndex.documents(names: ["Mr. Alder"], facts: [], topics: [], rows: [])
    precondition(PeopleIndex.rank("government", documents: cleared, semantic: false).isEmpty)
    print("Repeated names, evidence, role, removal, partial names and people lookup passed")
  }
}
