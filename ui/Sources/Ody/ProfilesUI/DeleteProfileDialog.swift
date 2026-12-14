import SwiftUI

/// Arc's `DeleteProfileDialog`: Delete stays off until the profile's name is typed, in any case and untrimmed.
struct DeleteProfileDialog: View {
    let profileName: String
    /// Returns why the profile can't be deleted now, which the sheet then says.
    let delete: () -> String?
    let cancel: () -> Void
    @State private var typed = ""
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogIcon(systemName: "person.crop.circle.badge.minus")
            DialogText(
                title: "Delete this Profile",
                message: """
                    Deleting **\(profileName)** will permanently remove any cookies, history, preferences, and logins \
                    that belong to this Profile.
                    To continue, please type the name of this Profile:
                    """
            )
            .textSelection(.enabled)
            .padding(.top, 17)
            DialogTextField(placeholder: profileName, text: $typed, size: 13, verticalPadding: 8)
                .focused($focused)
                .padding(.top, 8)
                .onAppear { focused = true }
            if let problem {
                Text(problem).font(.system(size: 13)).foregroundStyle(DialogColor.error)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
            HStack(spacing: 8) {
                Spacer()
                DialogButtonView(title: "Cancel", kind: .cancel, action: cancel)
                DialogButtonView(title: "Delete", kind: .destructive, isEnabled: canDeleteProfile) {
                    problem = delete()
                }
            }
            .padding(.top, 26)
        }
        .padding(.horizontal, 38)
        .padding(.top, 38)
        .padding(.bottom, 27)
        .frame(width: 450)
    }

    private var canDeleteProfile: Bool { typed.caseInsensitiveCompare(profileName) == .orderedSame }
}
