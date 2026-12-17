import SwiftUI

/// İptal ve iade akışının adımları: neden anketi ve teklif. "Devam et" düğmesi her adımda aynı yerde ve görünürdür.
struct CustomerCenterFlowView: View {
    @ObservedObject var viewModel: CustomerCenterViewModel
    let flow: CustomerCenterFlowSession
    let open: (URL) -> Void

    @State private var selectedReasonID: String?
    @State private var comment = ""

    private var strings: CustomerCenterStrings { viewModel.strings }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch flow.step {
                case .survey: survey
                case .offer(let offer): offerStep(offer)
                case .store: EmptyView()
                }
                Button(strings.string("flow.\(flow.kind.rawValue).continue")) { run { await viewModel.skipFlow() } }
                    .frame(maxWidth: .infinity, minHeight: 44)
                Button(strings.string("flow.back")) { Task { await viewModel.closeFlow() } }
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .disabled(viewModel.isBusy)
        .overlay {
            if viewModel.isBusy { ProgressView() }
        }
    }

    private var survey: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading(flow.flow.title ?? strings.string("flow.\(flow.kind.rawValue).title"))
            ForEach(flow.reasons) { reason in
                reasonButton(reason)
                if selectedReasonID == reason.id {
                    commentField(reason)
                }
            }
        }
    }

    private func reasonButton(_ reason: CustomerCenterConfig.Reason) -> some View {
        Button {
            if reason.freeText == true {
                selectedReasonID = reason.id
            } else {
                run { await viewModel.answerFlow(reasonID: reason.id) }
            }
        } label: {
            HStack {
                Text(reason.title ?? strings.string("reason.\(flow.kind.rawValue).\(reason.id)"))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: selectedReasonID == reason.id ? "checkmark" : "chevron.forward")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)
            }
            .foregroundColor(.primary)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.secondary.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedReasonID == reason.id ? .isSelected : [])
    }

    private func commentField(_ reason: CustomerCenterConfig.Reason) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings.string("flow.comment"))
                .font(.footnote)
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            TextEditor(text: $comment)
                .frame(minHeight: 88)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.secondary.opacity(0.35), lineWidth: 1))
                .accessibilityLabel(Text(strings.string("flow.comment")))
            Button(strings.string("flow.next")) { run { await viewModel.answerFlow(reasonID: reason.id, comment: comment) } }
                .buttonStyle(.borderedProminent)
        }
    }

    private func offerStep(_ offer: CustomerCenterConfig.Offer) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            heading(offer.title ?? strings.string("offer.\(offer.type).title"))
            Text(offer.message ?? strings.string("offer.\(offer.type).message"))
                .font(.body)
                .foregroundColor(.secondary)
            if offer.type != "message" {
                Button { run { await viewModel.acceptOffer() } } label: {
                    Text(offer.buttonTitle ?? strings.string("offer.\(offer.type).button"))
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.title2.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func run(_ operation: @escaping () async -> URL?) {
        Task {
            if let url = await operation() { open(url) }
        }
    }
}
