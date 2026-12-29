import SwiftUI

extension SearchFieldPlacement {
    static var catalogSearch: Self {
        #if os(macOS)
        .toolbar
        #else
        .navigationBarDrawer(displayMode: .always)
        #endif
    }
}

extension View {
    /// Keep addresses, provider IDs and keys verbatim on software keyboards.
    @ViewBuilder func verbatimInput(url: Bool = false) -> some View {
        #if os(macOS)
        autocorrectionDisabled()
        #else
        if url {
            keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
        } else {
            textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        #endif
    }

    /// A List or Form in a macOS sheet needs a useful initial content size.
    @ViewBuilder func catalogSheet(width: CGFloat = 520, height: CGFloat = 480) -> some View {
        #if os(macOS)
        self.formStyle(.grouped)
            .frame(minWidth: min(420, width), idealWidth: width, minHeight: min(320, height), idealHeight: height)
            .presentationSizing(.fitted)
        #else
        self
        #endif
    }
}
