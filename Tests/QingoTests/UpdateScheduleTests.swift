import Testing
@testable import Qingo

@Suite("自动更新检查")
@MainActor
struct UpdateScheduleTests {
    @Test("启动即查；持续运行每四小时查一次")
    func firstAndRecurring() async {
        var events: [String] = []
        var sleeps: [Duration] = []
        await UpdateCheckSchedule.run(sleep: { duration in
            events.append("sleep")
            sleeps.append(duration)
            if sleeps.count == 3 { throw CancellationError() }
        }, check: {
            events.append("check")
        })
        #expect(events == ["check", "sleep", "check", "sleep", "check", "sleep"])
        #expect(sleeps == Array(repeating: .seconds(14_400), count: 3))
    }

    @Test("取消等待后不触发下一次检查")
    func cancelStopsChecks() async {
        let (stream, continuation) = AsyncStream<Int>.makeStream()
        let task = Task {
            await UpdateCheckSchedule.run(sleep: { _ in
                try await Task.sleep(for: .seconds(60))
            }, check: {
                continuation.yield(1)
            })
            continuation.finish()
        }
        for await _ in stream { break }
        task.cancel()
        await task.value
        var iterator = stream.makeAsyncIterator()
        #expect(await iterator.next() == nil)
    }
}

