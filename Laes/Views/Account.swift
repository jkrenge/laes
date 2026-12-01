import SwiftUI

/// The signed-in person's Microsoft photo in a circle, or the person symbol when there's none.
struct AccountAvatar: View {
    @Environment(AppStore.self) private var store
    var size: CGFloat

    var body: some View {
        if let data = store.profile?.photo, let image = platformImage(data) {
            image.resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
                .accessibilityHidden(true)
        } else {
            Image(systemName: "person.crop.circle").resizable().scaledToFit().frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    private func platformImage(_ data: Data) -> Image? {
        #if os(macOS)
        NSImage(data: data).map(Image.init(nsImage:))
        #else
        UIImage(data: data).map(Image.init(uiImage:))
        #endif
    }
}

/// Photo, name and address, as the account button's popover and Settings show them.
struct AccountSummary: View {
    @Environment(AppStore.self) private var store
    var photoSize: CGFloat = 40

    var body: some View {
        HStack(spacing: 12) {
            AccountAvatar(size: photoSize).foregroundStyle(Color.subtle)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.profile.map { $0.name.isEmpty ? "Microsoft account" : $0.name } ?? "Microsoft account").font(.headline)
                if let email = store.profile?.email, !email.isEmpty {
                    Text(email).font(.callout).foregroundStyle(Color.subtle).textSelection(.enabled)
                } else {
                    Text("Signed in with Microsoft").font(.callout).foregroundStyle(Color.subtle)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#if os(macOS)
/// The toolbar's account button: the photo, opening who is signed in and Sign Out.
struct AccountButton: View {
    @Environment(AppStore.self) private var store
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
            Label { Text("Account") } icon: { AccountAvatar(size: 18) }
        }
        .help(store.profile.map { "Account · \($0.email.isEmpty ? $0.name : $0.email)" } ?? "Account")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 14) {
                AccountSummary()
                Divider()
                Button("Sign Out") {
                    showing = false
                    store.signOut()
                }
            }
            .padding(16)
            .frame(minWidth: 240, alignment: .leading)
        }
    }
}
#endif
