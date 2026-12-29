import Foundation

@main
struct GGUFTests {
    static func main() throws {
        let path = URL(fileURLWithPath: CommandLine.arguments[1])
        precondition(ModelDiscovery.gguf(path)?.isGGUF == true)
        let session = try GGUFSession(file: path, requested: 512, metal: false)
        let flag = GGUFStop()
        func reply() throws -> GGUFSession.ResultText {
            try session.generate(system: "A story.", history: [], question: "Once upon a time", maxTokens: 18,
                                 temperature: 0, stop: flag, onText: { _ in })
        }
        let first = try reply()
        let second = try reply()
        precondition(!first.text.isEmpty && first.output > 0 && first.output <= 18)
        precondition(first.text == second.text)
        flag.cancel()
        do { _ = try reply(); preconditionFailure("Cancellation ignored") }
        catch is CancellationError {}
        print("GGUF_TESTS_OK input=\(first.input) output=\(first.output)")
    }
}
