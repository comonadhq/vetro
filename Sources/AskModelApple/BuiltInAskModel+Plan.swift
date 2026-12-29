import FoundationModels

public extension BuiltInAskModel {
    static let mostSteps = 8
    private static let noPlan = "No matching plan"

    @concurrent
    func plan(for goal: String, options: [String]) async throws -> [String] {
        guard !Task.isCancelled, !options.isEmpty, state == .ready else { return [] }
        let choice = DynamicGenerationSchema(name: "Choice", anyOf: options + [Self.noPlan])
        let steps = DynamicGenerationSchema(arrayOf: choice, minimumElements: 1, maximumElements: Self.mostSteps)
        let schema = try GenerationSchema(root: steps, dependencies: [])
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: """
        Translate the person's goal to an ordered list of actions for a Mac.
        Use only available actions. Select the shortest list that fully meets the goal.
        Do not add an action the person did not request or include both directions.
        If any part is unsupported, select "\(Self.noPlan)" alone. Read the text whenever reading is requested.
        """)
        let prompt = """
        Available actions
        \(options.joined(separator: "\n"))

        Person's goal
        \(goal)
        """
        let result = try await session.respond(
            to: prompt, schema: schema, options: GenerationOptions(samplingMode: .greedy)
        )
        return try result.content.value([String].self)
    }
}
