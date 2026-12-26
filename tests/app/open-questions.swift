// Open questions of the sessions (OpenQuestions.swift, `deploys questions --json`): reading the list and the age.
import Foundation

func suite_open_questions() {
    let json = #"{"questions":[{"id":"local_1","title":"Export","folder":"shop","waitingMin":200,"kind":"choice","text":"Which format?","options":["CSV","JSON"]},{"id":"local_2","title":"","folder":null,"waitingMin":null,"kind":"text","text":"Go on?","options":[],"unread":true}],"waitingHours":3.3}"#
    let l = try? JSONDecoder().decode(OpenQuestionList.self, from: Data(json.utf8))
    expect("open questions: read", "\(l?.questions.map(\.id) ?? [])", "[\"local_1\", \"local_2\"]")
    expect("open questions: choices and unread", "\(l?.questions.first?.options ?? []) \(l?.questions.last?.unread == true)", "[\"CSV\", \"JSON\"] true")
    expect("open questions: minutes", OpenQuestionList.age(8), "8 min")
    expect("open questions: hours", OpenQuestionList.age(200), "3 h")
    expect("open questions: days", OpenQuestionList.age(3000), "2 d")
    expect("open questions: unknown age", OpenQuestionList.age(nil) == nil, true)
}
