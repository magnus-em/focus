import FocusCore
import SwiftUI

/// Strict-clock Timed Mock Interview cards & debrief sheet for Interview Prep Hub v2.
struct PrepMockLauncherCard: View {
    @ObservedObject var store: PrepStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Timed mock interview")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Simulate real interview pressure: multi-problem timed sets with hints & solutions locked until submission.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                ForEach(PrepMockPreset.allCases) { preset in
                    Button { store.startMock(preset: preset) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                Circle().fill(preset.primaryTrack.color).frame(width: 7, height: 7)
                                Text(preset.rawValue)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            Text(preset.subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondaryText)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plainHit)
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }
}

struct PrepActiveMockCard: View {
    @ObservedObject var store: PrepStore
    let mock: PrepMockSession

    private var activeSlot: PrepMockSlot? {
        mock.slots.indices.contains(mock.activeIndex) ? mock.slots[mock.activeIndex] : nil
    }

    private var activeItem: PrepItem? {
        activeSlot.flatMap { store.item(for: $0.itemID) }
    }

    var body: some View {
        let remaining = mock.remainingTotal(at: store.now)
        let urgent = remaining < 300
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: "timer").foregroundStyle(urgent ? .red : .orange)
                        Text(mock.preset.rawValue)
                            .font(.system(size: 15, weight: .semibold))
                        Text("· HINTS LOCKED")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.orange)
                    }
                    Text("Switch freely between questions; split times are tracked per problem.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                Text(PrepClock.format(remaining))
                    .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(urgent ? .red : .primary)

                Button { store.cancelMock() } label: {
                    Text("Abort")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                        .padding(.horizontal, 10).frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plainHit)

                Button { store.finishMock() } label: {
                    Text("Submit mock")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange))
                }
                .buttonStyle(.plainHit)
            }

            HStack(spacing: 8) {
                ForEach(Array(mock.slots.enumerated()), id: \.offset) { idx, slot in
                    let isSel = idx == mock.activeIndex
                    Button { store.switchMockSlot(to: idx) } label: {
                        HStack(spacing: 6) {
                            Text("Q\(idx + 1)")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(slot.track.color)
                            Text(slot.title)
                                .font(.system(size: 12, weight: isSel ? .semibold : .regular))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            let secs = isSel ? mock.currentSlotElapsed(at: store.now) : slot.elapsedSeconds
                            Text(PrepClock.format(secs))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                        }
                        .padding(.horizontal, 10).frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isSel ? slot.track.color.opacity(0.16) : Color.primary.opacity(0.04)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(isSel ? slot.track.color.opacity(0.6) : .clear, lineWidth: 1))
                    }
                    .buttonStyle(.plainHit)
                }
            }

            if let item = activeItem {
                Divider().opacity(0.4)
                HStack(spacing: 8) {
                    Text(item.displayTitle).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    if item.format == .mlCoding || item.format == .practical {
                        Button { store.openStarterInIDE(for: item) } label: {
                            Label("Open starter in IDE", systemImage: "curlybraces")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10).frame(height: 28)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                        .buttonStyle(.plainHit)
                    }
                    if let url = URL(string: item.url), !item.url.isEmpty {
                        Button { NSWorkspace.shared.open(url) } label: {
                            Label("Open link", systemImage: "arrow.up.right.square")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10).frame(height: 28)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                        .buttonStyle(.plainHit)
                    }
                }
                if !mock.preset.checkpoints.isEmpty {
                    let elapsedMins = mock.elapsedTotal(at: store.now) / 60.0
                    HStack(spacing: 8) {
                        ForEach(mock.preset.checkpoints) { cp in
                            let reached = elapsedMins >= Double(cp.minute)
                            let activeAlert = mock.activeCheckpointAlert(at: store.now)?.minute == cp.minute
                            HStack(spacing: 5) {
                                Image(systemName: reached ? "checkmark.circle.fill" : "clock")
                                    .font(.system(size: 11))
                                    .foregroundStyle(activeAlert ? Color.orange : (reached ? Color.good : Color.secondaryText))
                                Text("\(cp.minute)m · \(cp.title)")
                                    .font(.system(size: 11.5, weight: activeAlert ? .semibold : .medium))
                                    .foregroundStyle(activeAlert ? Color.orange : (reached ? .primary : Color.secondaryText))
                            }
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Capsule().fill(activeAlert ? Color.orange.opacity(0.16) : Color.primary.opacity(0.05)))
                            .help(cp.detail)
                        }
                        Spacer()
                    }
                }

                if item.hasInlinePrompt {
                    AutoSizingMathView(content: item.prompt, fontSize: 13.5)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.03)))
                }

                if let targetMatch = store.targetItem(for: item.id), !targetMatch.item.followUps.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(targetMatch.list.company) follow-ups (save for minute 20–60 after base code is green)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.secondaryText)
                        ForEach(targetMatch.item.followUps) { fu in
                            HStack(spacing: 6) {
                                Image(systemName: fu.status == .coded ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(fu.status == .coded ? Color.good : Color.orange)
                                Text(fu.prompt)
                                    .font(.system(size: 12))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035)))
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.background.secondary)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.orange.opacity(0.45), lineWidth: 1.5))
        )
    }
}

struct PrepMockDebriefSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: PrepStore
    let mock: PrepMockSession
    var onFollowUp: (String, String?) -> Void

    @State private var ratings: [String: Confidence] = [:]
    @State private var failureModes: [String: PrepFailureMode] = [:]
    @State private var notes: [String: String] = [:]
    @State private var revealed: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mock interview debrief · \(mock.preset.rawValue)")
                        .font(.system(size: 18, weight: .semibold))
                    Text("Rate each slot honestly — all reps enter your spaced repetition queue.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                Button("Skip") {
                    store.finishedMockForDebrief = nil
                    dismiss()
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(mock.slots.enumerated()), id: \.offset) { idx, slot in
                        let item = store.item(for: slot.itemID)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Q\(idx + 1). \(slot.title)")
                                    .font(.system(size: 14, weight: .semibold))
                                Spacer()
                                Text("\(PrepClock.format(slot.elapsedSeconds)) / \(slot.allocatedMinutes)m")
                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                    .foregroundStyle(slot.elapsedSeconds <= Double(slot.allocatedMinutes * 60) ? Color.good : Color.orange)
                            }

                            HStack(spacing: 8) {
                                ForEach([Confidence.solid, .shaky, .struggled], id: \.self) { c in
                                    let picked = ratings[slot.itemID] == c
                                    Button { ratings[slot.itemID] = c } label: {
                                        Text(c == .solid ? "Got it" : c == .shaky ? "Shaky" : "Struggled")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(picked ? c.color : Color.secondaryText)
                                            .padding(.horizontal, 12).frame(height: 30)
                                            .background(Capsule().fill(picked ? c.color.opacity(0.18) : Color.primary.opacity(0.05)))
                                    }
                                    .buttonStyle(.plainHit)
                                }
                                Spacer()
                                if let item, !item.answer.isEmpty {
                                    Button(revealed.contains(slot.itemID) ? "Hide solution" : "Show solution") {
                                        if revealed.contains(slot.itemID) { revealed.remove(slot.itemID) } else { revealed.insert(slot.itemID) }
                                    }
                                    .buttonStyle(.plainHit)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.secondaryText)
                                }
                                Button("AI follow-ups") {
                                    let fm = failureModes[slot.itemID]?.rawValue ?? "general edge cases & complexity"
                                    dismiss()
                                    onFollowUp("Act as a sharp technical interviewer. I just finished \"\(slot.title)\" (\(slot.track.rawValue)) in a mock interview (focus on: \(fm)). Ask me 3 targeted follow-up questions one at a time on complexity, edge cases, scaling, or variations.",
                                               item?.prompt)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }

                            if revealed.contains(slot.itemID), let item, !item.answer.isEmpty {
                                AutoSizingMathView(content: item.answer, fontSize: 13)
                                    .padding(10)
                                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.good.opacity(0.07)))
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.background.secondary))
                    }
                }
            }

            HStack {
                Spacer()
                Button("Save all ratings") {
                    var payload: [String: (Confidence, PrepFailureMode?, String)] = [:]
                    for slot in mock.slots {
                        if let r = ratings[slot.itemID] {
                            payload[slot.itemID] = (r, failureModes[slot.itemID], notes[slot.itemID] ?? "")
                        }
                    }
                    store.commitMockDebrief(mock, ratings: payload)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(ratings.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 660, height: 560)
    }
}
