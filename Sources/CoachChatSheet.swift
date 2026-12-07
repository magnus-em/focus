import SwiftUI
import FocusCore

/// Native in-app "Ask Focus" sheet backed by Grok (`Coach.client`) and `CoachChat`,
/// grounded in today's live evidence, recent saved day records, and the user's active categories.
struct CoachChatSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var profileStore = WorkspaceProfileStore.shared

    let initialPrompt: String?

    @State private var turns: [CoachChat.Turn] = []
    @State private var input = ""
    @State private var thinking = false
    @State private var errorMessage: String?

    private let accent = CategoryGroup.school.color

    private var starterPrompts: [String] {
        var list = CoachChat.suggestions
        if !profileStore.isLegacyPersonalInstall {
            list.append("Should I add, rename, or merge any of my Focus categories?")
        }
        return Array(list.prefix(4))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ask Focus")
                        .font(.system(size: 16, weight: .bold))
                    Text("Grounded in your timer log, on-screen activity, and daily summaries")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider().opacity(0.5)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if turns.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Ask anything about your day, stretches, scrolling, or categories:")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Color.secondaryText)
                                ForEach(starterPrompts, id: \.self) { prompt in
                                    Button {
                                        send(prompt)
                                    } label: {
                                        HStack {
                                            Text(prompt)
                                                .font(.system(size: 12.5, weight: .medium))
                                                .foregroundStyle(Color.primary)
                                                .multilineTextAlignment(.leading)
                                            Spacer()
                                            Image(systemName: "arrow.up.right")
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(accent)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 9)
                                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.05)))
                                    }
                                    .buttonStyle(.plainHit)
                                    .disabled(thinking)
                                }
                            }
                            .padding(.top, 8)
                        }

                        ForEach(Array(turns.enumerated()), id: \.offset) { idx, turn in
                            HStack {
                                if turn.fromUser { Spacer(minLength: 48) }
                                Text(turn.text)
                                    .font(.system(size: 13))
                                    .foregroundStyle(turn.fromUser ? .white : Color.primary)
                                    .textSelection(.enabled)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .fill(turn.fromUser ? accent : Color.primary.opacity(0.06))
                                    )
                                if !turn.fromUser { Spacer(minLength: 36) }
                            }
                            .id(idx)
                        }

                        if thinking {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Reading your day…")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.secondaryText)
                            }
                            .padding(.vertical, 4)
                            .id("thinking")
                        }

                        if let err = errorMessage {
                            Text(err)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.attention)
                        }
                    }
                    .padding(18)
                }
                .onChange(of: turns.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(max(0, turns.count - 1), anchor: .bottom)
                    }
                }
            }

            Divider().opacity(0.5)

            HStack(spacing: 8) {
                TextField("Ask about today, focus patterns, or categories…", text: $input)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                    .onSubmit {
                        let q = input
                        input = ""
                        send(q)
                    }
                Button {
                    let q = input
                    input = ""
                    send(q)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || thinking ? Color.secondary.opacity(0.3) : accent))
                }
                .buttonStyle(.plainHit)
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || thinking)
            }
            .padding(14)
        }
        .frame(width: 560, height: 520)
        .onAppear {
            if let p = initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty, turns.isEmpty {
                send(p)
            }
        }
    }

    private func send(_ raw: String) {
        let question = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !thinking else { return }
        guard let client = Coach.client else {
            errorMessage = "Add your xAI Grok API key in Settings → Tracking → Cloud AI to chat with Focus."
            return
        }
        let historySnapshot = turns
        turns.append(CoachChat.Turn(fromUser: true, text: question, at: Date()))
        thinking = true
        errorMessage = nil

        Task { @MainActor in
            defer { thinking = false }
            let records = CoachDayWorker.shared.recentRecords(days: 7)
            let todayEv = await CoachDayWorker.shared.todayEvidence()
            let prompt = CoachChat.prompt(records: records, today: todayEv, history: historySnapshot, question: question)
            let model = XAIClient.Model.fast
            let estimate = XAIClient.estimateUSD(model: model, text: CoachChat.system + prompt, images: 0, maxOutputTokens: 900, reasoningEffort: "low")
            do {
                let reply = try await Coach.budget.run(estimateUSD: estimate, model: model, purpose: "ask-focus") {
                    try await client.complete(
                        model: model,
                        system: CoachChat.system,
                        text: prompt,
                        schema: CoachChat.schema,
                        reasoningEffort: "low",
                        maxOutputTokens: 900,
                        timeout: 30
                    )
                }
                let answer = ((try? JSONSerialization.jsonObject(with: reply.json)) as? [String: Any])?["answer"] as? String
                    ?? "I couldn't read that reply — try asking again."
                turns.append(CoachChat.Turn(fromUser: false, text: answer, at: Date()))
            } catch {
                errorMessage = "Couldn't answer right now: \(CoachDayWorker.describe(error))"
            }
        }
    }
}
