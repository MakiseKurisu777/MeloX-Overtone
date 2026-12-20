import Observation

/// The iOS 18 tracker fires before mutation. Read again on the main actor
/// after the mutation, coalescing invalidations until the next subscription.
@MainActor
func observeValues<Value: Sendable>(
    _ read: @escaping @MainActor () -> Value,
    onChange: @MainActor (Value) -> Void
) async {
    if #available(iOS 26, *) {
        for await value in Observations({ read() }) {
            guard !Task.isCancelled else { return }
            onChange(value)
        }
    } else {
        let (changes, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        defer { signal.finish() }
        signal.yield()
        for await _ in changes {
            guard !Task.isCancelled else { return }
            let value = withObservationTracking { read() } onChange: { signal.yield() }
            onChange(value)
        }
    }
}
