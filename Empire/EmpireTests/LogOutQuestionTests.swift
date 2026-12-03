import Testing
@testable import Empire

@MainActor
struct LogOutQuestionTests {
    @Test func onlyTheQuestionsLogOutLogsOut() {
        let question = LogOutQuestion()
        var logOuts = 0
        question.ask()                                           // the row
        #expect(question.isAsking && logOuts == 0)
        question.cancel()
        #expect(!question.isAsking && logOuts == 0)
        question.ask()
        question.confirm { logOuts += 1 }
        #expect(!question.isAsking && logOuts == 1)
    }

    @Test func itSaysAllAresApps() {
        #expect(LogOutQuestion.title(.english) == "Log out?")
        #expect(LogOutQuestion.title(.german) == "Abmelden?")
        #expect(LogOutQuestion.message(language: .english)
                == "You'll be logged out of all Ares apps on this iPhone.")
        #expect(LogOutQuestion.message(language: .german)
                == "Du wirst in allen Ares-Apps auf diesem iPhone abgemeldet.")
    }
}
