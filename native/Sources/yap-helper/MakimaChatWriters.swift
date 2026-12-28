import Foundation

/// Who writes Makima's answers in Chats on this Mac: its own language model, Apple's in Private Cloud Compute, and the one
/// of macOS. `YapMakimaPriority` says in what order. Never a paired Linux server: what Ambient heard here is not sent to
/// one (`ComputeServers`), and the model here can do this.
enum MakimaChatWriters {
    static func live(keepsModelWarm: @escaping () -> Bool, isOpen: @escaping @Sendable () -> Bool) -> [YapMakimaMeans.Writer] {
        [
            .init(.mac, room: .computer, isReady: { hasOwnModel }) { toolbox, show in
                await YapMakimaChatModel.answer(toolbox, show: show) { messages, show in
                    await own(messages, keepsWarm: keepsModelWarm(), isOpen: isOpen, show: show)
                }.map { .init($0) }
            },
            .init(.cloud, room: .cloud, isReady: { YapMakimaAppleEngine.obstacle(.cloud) == nil }) { toolbox, show in
                isOpen() ? await YapMakimaAppleEngine.answer(.cloud, toolbox, show: show).map { .init($0) } : nil
            },
            .init(.device, room: .device, isReady: { YapMakimaAppleEngine.obstacle(.device) == nil }) { toolbox, show in
                isOpen() ? await YapMakimaAppleEngine.answer(.device, toolbox, show: show).map { .init($0) } : nil
            },
        ]
    }

    /// Yap's language model is on this Mac's disk already. Nothing is downloaded for a question.
    static var hasOwnModel: Bool { SpeechRewriter.isEngineAvailable && SpeechRewriter.isModelCachedOnDisk }

    /// Somebody on this Mac can write an answer. Without anybody the lines that fit are the answer.
    static var canWrite: Bool { hasOwnModel || YapMakimaAppleEngine.obstacle(.device) == nil }

    /// Where the next answer is written, going by what is there now.
    static func next(_ priority: YapMakimaPriority) -> YapMakimaPlace? {
        priority.order.first { one in
            switch one {
            case .mac: return hasOwnModel
            case .cloud: return YapMakimaAppleEngine.obstacle(.cloud) == nil
            case .device: return YapMakimaAppleEngine.obstacle(.device) == nil
            }
        }.map { YapMakimaPlace($0) }
    }

    /// Tool-calling agent step using this Mac's own local model (JSON-in-text multi-tool fallback).
    static func agentStep(
        for backend: YapMakimaBackend,
        keepsModelWarm: @escaping () -> Bool,
        isOpen: @escaping @Sendable () -> Bool
    ) -> YapMakimaAgent.ModelStep? {
        guard backend == .mac, hasOwnModel else { return nil }
        return { messages, tools, show in
            guard isOpen() else { return nil }
            let flattened = YapMakimaAgent.flattenForLocalChat(messages: messages, tools: tools)
            let written = await own(
                flattened, maxTokens: YapMakimaAgent.agentAnswerTokens, keepsWarm: keepsModelWarm(), isOpen: isOpen, show: show)
            guard let written, isOpen() else { return nil }
            let calls = YapMakimaAgent.parseTextToolCalls(written)
            return YapAgentModelTurn(content: written, toolCalls: calls, by: nil)
        }
    }

    /// What this Mac's own model writes, a piece at a time. The model is let go of as soon as nobody wants the rest.
    @MainActor
    private static func own(
        _ messages: [[String: String]], maxTokens: Int = YapMakimaPrompt.answerTokens, keepsWarm: Bool,
        isOpen: @escaping @Sendable () -> Bool, show: @escaping YapMakimaChatModel.Show
    ) async -> String? {
        guard isOpen() else { return nil }
        let job = PhoneSyncChatJob(messages: messages, maxTokens: maxTokens, temperature: 0.2)
        let (pieces, feed) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
        let work = Task.detached(priority: .userInitiated) { () -> String? in
            defer { feed.finish() }
            return try? await PhoneSyncComputePipeline.chat(job, keepServerWarm: keepsWarm, priority: "normal") {
                feed.yield($0)
            }.text
        }
        return await withTaskCancellationHandler {
            for await piece in pieces where !isOpen() || !show(piece) {
                work.cancel()
                return nil
            }
            let written = await work.value
            return isOpen() && !Task.isCancelled ? written : nil
        } onCancel: { work.cancel() }
    }
}
