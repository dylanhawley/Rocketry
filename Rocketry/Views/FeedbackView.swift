//
//  FeedbackView.swift
//  Rocketry
//

import SwiftUI

/// The form for bug reports, feature requests and other feedback.
struct FeedbackView: View {
    private static let kindKey = "feedbackKind"
    private static let messageKey = "feedbackDraft"

    @Environment(\.dismiss) private var dismiss
    // Kept until they are sent, so that nothing is lost while the phone is offline.
    @AppStorage(kindKey) private var kind = Feedback.Kind.bug
    @AppStorage(messageKey) private var message = ""
    @AppStorage("feedbackEmail") private var email = ""
    @State private var includesDetails = true
    @State private var isSending = false
    @State private var showingThanks = false
    @State private var showingError = false
    @State private var errorText = ""
    @FocusState private var focus: Field?

    private enum Field { case message, email }

    private let details = Feedback.Details.current

    private var feedback: Feedback {
        Feedback(kind: kind, message: message, email: email, details: includesDetails ? details : nil)
    }

    var body: some View {
        Form {
            Section {
                Picker("Kind of Feedback", selection: $kind) {
                    ForEach(Feedback.Kind.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            Section {
                TextField("Message", text: $message, prompt: Text(kind.prompt), axis: .vertical)
                    .lineLimit(6...)
                    .focused($focus, equals: .message)
            } footer: {
                if feedback.isTooLong {
                    Text("Your message is too long. Shorten it to \(Feedback.maxLength) characters.")
                        .foregroundStyle(.red)
                }
            }

            Section {
                TextField("Email", text: $email, prompt: Text("Email (optional)"))
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .email)
            } footer: {
                if focus != .email, !feedback.hasUsableEmail {
                    Text("This doesn't look like an email address.").foregroundStyle(.red)
                } else {
                    Text("Only needed if you would like a reply.")
                }
            }

            Section {
                Toggle("Include Device Details", isOn: $includesDetails)
            } footer: {
                Text("\(details.text). Your feedback is emailed to Rocketry's developer.")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        // Dragging the keyboard away would otherwise close Settings as well.
        .interactiveDismissDisabled(focus != nil)
        .disabled(isSending)
        .navigationTitle("Send Feedback")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if isSending {
                    ProgressView()
                } else {
                    Button("Send", action: send).disabled(!feedback.canSend)
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
        .alert("Thank You", isPresented: $showingThanks) {
            Button("OK") { dismiss() }
        } message: {
            Text("Your feedback was sent.")
        }
        .alert("Feedback Not Sent", isPresented: $showingError) {
            Button("OK") {}
        } message: {
            Text("\(errorText) Your message is kept here until you send it.")
        }
    }

    private func send() {
        focus = nil
        isSending = true
        let feedback = feedback
        Task {
            defer { isSending = false }
            do {
                try await feedback.send()
                // Not through the view, which may have closed in the meantime.
                UserDefaults.standard.removeObject(forKey: Self.messageKey)
                UserDefaults.standard.removeObject(forKey: Self.kindKey)
                showingThanks = true
            } catch {
                errorText = error.localizedDescription
                showingError = true
            }
        }
    }
}

#Preview {
    NavigationStack { FeedbackView() }
}
