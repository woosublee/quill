import QuillProviderCore

@main
struct ModelListOrderTests {
    static func main() {
        let models: [(name: String, bytes: Int64?)] = [
            ("large", 30), ("retired", nil), ("small", 10), ("built in", 0), ("same as small", 10), ("middle", 20)
        ]
        let order = ModelListOrder.lightestFirst(models) { $0.bytes }.map(\.name)
        precondition(order == ["built in", "small", "same as small", "middle", "large", "retired"])
        precondition(ModelListOrder.lightestFirst([Int]()) { Int64($0) }.isEmpty)
        print("ModelListOrderTests passed")
    }
}
