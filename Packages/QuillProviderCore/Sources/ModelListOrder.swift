/// The order on-device models are listed in, wherever a model is chosen: the
/// smallest download first. Each app lists its on-device models before its
/// cloud models, which keep the order they are given in.
public enum ModelListOrder {
    /// `downloadBytes` is 0 for what the system already has, such as Apple
    /// Speech, and nil for a model that is no longer offered, which goes last.
    /// Models of the same size keep their order.
    public static func lightestFirst<Model>(
        _ models: [Model],
        downloadBytes: (Model) -> Int64?
    ) -> [Model] {
        models.enumerated()
            .map { (offset: $0.offset, bytes: downloadBytes($0.element) ?? .max, model: $0.element) }
            .sorted { ($0.bytes, $0.offset) < ($1.bytes, $1.offset) }
            .map(\.model)
    }
}
