import Testing
import TrackerCore

@Test func forYouAsksWithTwoAnswers() {
    #expect(parseForYou("Done.\n\nFor you: Put it live? (Push it / Not yet)") == .ask(question: "Put it live?", answers: ["Push it", "Not yet"]))
}

@Test func forYouBoldLabelWithTrailingNewline() {
    #expect(parseForYou("**For you:** Which one? (A / B / C)\n") == .ask(question: "Which one?", answers: ["A", "B", "C"]))
}

@Test func forYouWholeLineBold() {
    #expect(parseForYou("**For you: Push it? (Push / Hold)**") == .ask(question: "Push it?", answers: ["Push", "Hold"]))
}

@Test func forYouWholeLineInBackticks() {
    #expect(parseForYou("`For you: nothing`") == .nothing)
}

@Test func forYouWithoutAnswersKeepsTheQuestion() {
    #expect(parseForYou("For you: What should the title say?") == .ask(question: "What should the title say?", answers: []))
}

@Test func forYouBracketWithoutSlashIsPartOfTheQuestion() {
    #expect(parseForYou("For you: Drop the card (F11)? (Drop / Keep)") == .ask(question: "Drop the card (F11)?", answers: ["Drop", "Keep"]))
    #expect(parseForYou("For you: Pick one (red)") == .ask(question: "Pick one (red)", answers: []))
}

@Test func forYouNothingCanEndWithAFullStop() {
    #expect(parseForYou("For you: nothing") == .nothing)
    #expect(parseForYou("For you: Nothing.") == .nothing)
}

@Test func forYouLabelIgnoresCase() {
    #expect(parseForYou("for you: Push? (Yes / No)") == .ask(question: "Push?", answers: ["Yes", "No"]))
}

@Test func forYouOnlyTheLastLineCounts() {
    #expect(parseForYou("For you: Push? (Yes / No)\nOne more thing.") == nil)
}

@Test func forYouNoLineMeansNil() {
    #expect(parseForYou("All done.") == nil)
}

@Test func forYouKeepsTheFirstThreeAnswers() {
    #expect(parseForYou("For you: Which? (A / B / C / D / E)") == .ask(question: "Which?", answers: ["A", "B", "C"]))
}

@Test func forYouTrimsSpacesAroundAnswers() {
    #expect(parseForYou("For you:   Ship it?   ( Push it  /  Not yet )  ") == .ask(question: "Ship it?", answers: ["Push it", "Not yet"]))
}

@Test func forYouAcceptsCRLFLineEndings() {
    #expect(parseForYou("Done.\r\n\r\nFor you: Put it live? (Push it / Not yet)\r\n") == .ask(question: "Put it live?", answers: ["Push it", "Not yet"]))
}

@Test func forYouEmptyStringIsNil() {
    #expect(parseForYou("") == nil)
}

@Test func forYouEmptyTextAfterLabelIsNil() {
    #expect(parseForYou("For you:") == nil)
    #expect(parseForYou("**For you:**   ") == nil)
}

@Test func forYouAnswersMayHaveBrackets() {
    #expect(parseForYou("For you: Which? (Keep (safe) / Drop)") == .ask(question: "Which?", answers: ["Keep (safe)", "Drop"]))
    #expect(parseForYou("For you: Run it? (Yes (recommended) / No)") == .ask(question: "Run it?", answers: ["Yes (recommended)", "No"]))
    #expect(parseForYou("For you: Pick? (Keep all (12) / Drop (3))") == .ask(question: "Pick?", answers: ["Keep all (12)", "Drop (3)"]))
}

@Test func forYouUnmatchedBracketIsPartOfTheQuestion() {
    #expect(parseForYou("For you: Really? a) b)") == .ask(question: "Really? a) b)", answers: []))
}

@Test func forYouStarsAndBackticksInTheQuestionStay() {
    #expect(parseForYou("For you: Delete src/*") == .ask(question: "Delete src/*", answers: []))
    #expect(parseForYou("For you: `a.txt` stays? (Yes / No)") == .ask(question: "`a.txt` stays?", answers: ["Yes", "No"]))
}

@Test func forYouAnswersLoseTheirBoldAndBackticks() {
    #expect(parseForYou("For you: Ship? (**Push** / `Hold`)") == .ask(question: "Ship?", answers: ["Push", "Hold"]))
}

@Test func forYouBracketWithoutSlashIsTheWholeQuestionEvenAtTheStart() {
    #expect(parseForYou("For you: (later)") == .ask(question: "(later)", answers: []))
}

@Test func forYouEmptyQuestionBeforeAnswersIsNil() {
    #expect(parseForYou("For you: (Yes / No)") == nil)
}
