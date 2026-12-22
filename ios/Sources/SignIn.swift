import SafariServices
import SwiftUI

struct SignIn: View {
    @Environment(Phone.self) private var phone

    var body: some View {
        @Bindable var phone = phone
        VStack(spacing: 14) {
            Text("tinytunes").font(.system(size: 44, weight: .bold, design: .rounded))
            Text(phone.trouble ?? "Your records, from your Plex server.").foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { phone.signIn() } label: {
                Text(phone.stage == .waiting ? "Waiting for Plex" : "Sign in with Plex").fontWeight(.semibold).frame(width: 220, height: 50)
            }
            .foregroundStyle(.black).background(.white.opacity(phone.stage == .waiting ? 0.5 : 1), in: .capsule)
            .disabled(phone.stage == .waiting).padding(.top, 18)
        }
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
        .sheet(item: $phone.page, onDismiss: phone.closedPage) { Page(url: $0).ignoresSafeArea() }
    }
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }

/// Apple's own browser view. The app never sees what's typed into it.
private struct Page: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ c: SFSafariViewController, context: Context) {}
}
