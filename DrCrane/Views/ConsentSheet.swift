import SwiftUI

struct ConsentSheet: View {
    let onAccept: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 40))
                .foregroundStyle(.tint)
            Text("Before you transcribe a call")
                .font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 10) {
                Label("Audio is transcribed on this Mac. Nothing is uploaded.", systemImage: "lock.shield")
                Label("macOS will ask to use your microphone and to record system audio. Both are needed.", systemImage: "mic")
                Label("Many places require everyone on a call to agree to being recorded or transcribed. Tell participants first.", systemImage: "person.2")
            }
            .font(.callout)
            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("I Understand, Continue", action: onAccept)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 440)
    }
}
