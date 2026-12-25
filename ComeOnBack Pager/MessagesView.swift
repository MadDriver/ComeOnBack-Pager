//
//  MessagesView.swift
//  ComeOnBack Pager
//
//  Send a canned message: pick one definition, pick recipients (signed-in
//  controllers), send, and show the per-recipient outcome. Unregistered recipients
//  are flagged "no app — alert by phone" (they'll come back `no_devices`). Mirrors the
//  web console's `CannedMessageModal.svelte`.
//

import SwiftUI
import OSLog

struct MessagesView: View {
    private let logger = Logger(subsystem: Logger.subsystem, category: "MessagesView")
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var pagingVM: PagingViewModel

    @State private var messages: [CannedMessage]? = nil
    @State private var selectedMessage: CannedMessage?
    @State private var picked: Set<String> = []
    @State private var results: [SendResult]?
    @State private var loadError: String?
    @State private var attempt = UUID()

    private let columns = [GridItem(.adaptive(minimum: 90))]

    private var recipients: [Controller] {
        pagingVM.signedIn.sorted { $0.initials < $1.initials }
    }

    private var sendAction: ConsoleAction? {
        selectedMessage.map {
            .sendMessage($0, to: recipients.filter { picked.contains($0.initials) }, attempt: attempt)
        }
    }
    private var sending: Bool { sendAction.map { pagingVM.isRunning($0) } ?? false }
    private var pickedCount: Int { recipients.filter { picked.contains($0.initials) }.count }

    var body: some View {
        NavigationStack {
            Group {
                if let results {
                    resultsView(results)
                } else if let messages {
                    picker(messages)
                } else if let loadError {
                    VStack(spacing: Spacing.md) {
                        Text(loadError)
                            .foregroundColor(.quiet)
                            .multilineTextAlignment(.center)
                        Button("Try again") { Task { await load() } }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableFallback(text: "Loading the messages")
                }
            }
            .actionBanners(ownActions: [sendAction].compactMap { $0 }) { dismiss() }
            .navigationTitle("Send a message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        loadError = nil
        do {
            messages = try await pagingVM.listMessages().sorted { $0.sortOrder < $1.sortOrder }
        } catch {
            loadError = "The messages did not load. Check the connection and try again."
            logger.error("listMessages: \(error)")
        }
    }

    @ViewBuilder
    private func picker(_ messages: [CannedMessage]) -> some View {
        if messages.isEmpty {
            ContentUnavailableFallback(text: "No messages yet. A facility admin can add them.")
        } else {
            VStack(alignment: .leading) {
                SectionHeader("Message").padding(.horizontal)
                ScrollView {
                    VStack(spacing: Spacing.sm) {
                        ForEach(messages) { message in
                            let selected = selectedMessage?.id == message.id
                            Button {
                                selectedMessage = message
                            } label: {
                                HStack {
                                    Text(message.text)
                                    if let phone = message.phoneNumber {
                                        Label(phone, systemImage: "phone.fill")
                                            .font(.caption)
                                            .foregroundStyle(selected ? Color.onAccent.opacity(0.85) : Color.quiet)
                                    }
                                    Spacer()
                                }
                                .padding()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .foregroundStyle(selected ? Color.onAccent : Color.primary)
                                .background(selected ? Color.accentColor : Color.tileFill)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)

                    HStack {
                        SectionHeader("Recipients")
                        Spacer()
                        Button("Everybody") { picked = Set(recipients.map { $0.initials }) }
                        Button("Nobody") { picked = [] }
                    }
                    .buttonStyle(.bordered)
                    .padding([.horizontal, .top])

                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(recipients) { controller in
                            recipientChip(controller)
                        }
                    }
                    .padding(.horizontal)
                }

                sendBar
            }
        }
    }

    private func recipientChip(_ controller: Controller) -> some View {
        let selected = picked.contains(controller.initials)
        return Button {
            if selected { picked.remove(controller.initials) } else { picked.insert(controller.initials) }
        } label: {
            SelectableChip(
                label: controller.initials,
                icon: controller.registered ? nil : "iphone.slash",
                selected: selected
            )
            .accessibilityLabel(controller.initials + (controller.registered ? "" : ", no app"))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var sendBar: some View {
        let withoutApp = recipients.filter { picked.contains($0.initials) && !$0.registered }.map(\.initials)
        VStack(spacing: Spacing.sm) {
            if !withoutApp.isEmpty {
                Label("No app, call \(withoutApp.joined(separator: ", ")).", systemImage: "iphone.slash")
                    .font(.callout.weight(.semibold))
            }
            Button {
                send()
            } label: {
                HStack {
                    if sending { ProgressView() }
                    Text(pickedCount == 0 ? "Send" : "Send to \(pickedCount)")
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(sending || selectedMessage == nil || pickedCount == 0)
        }
        .padding()
    }

    private func resultsView(_ results: [SendResult]) -> some View {
        VStack {
            Text("\u{201C}\(selectedMessage?.text ?? "")\u{201D}")
                .font(.headline).padding()
            List(results) { result in
                HStack {
                    Text(result.initials).bold().frame(width: 50, alignment: .leading)
                    if result.delivered {
                        Label("Sent", systemImage: "checkmark").foregroundColor(.ackGreen)
                    } else {
                        Label("No app, call \(result.initials)", systemImage: "iphone.slash").fontWeight(.semibold)
                    }
                }
            }
            Button("Done") { dismiss() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding()
        }
    }

    private func send() {
        guard let sendAction else { return }
        Task {
            guard await pagingVM.perform(sendAction) else { return }
            results = pagingVM.messageResults[attempt]?.sorted { $0.initials < $1.initials }
        }
    }
}

/// A small centered placeholder (iOS 16 has no `ContentUnavailableView`).
struct ContentUnavailableFallback: View {
    var text: String
    var body: some View {
        Text(text)
            .foregroundColor(.quiet)
            .multilineTextAlignment(.center)
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if DEBUG
struct MessagesView_Previews: PreviewProvider {
    static var previews: some View {
        MessagesView().environmentObject(PagingViewModel.preview)
    }
}
#endif
