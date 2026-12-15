import SwiftUI

struct HomeView: View {

    var isLive: Bool = true

    var body: some View {
        DotMatrixView(isLive: isLive)
            .equatable()
            .background { Color.black.ignoresSafeArea() }
            .overlay { DotMatrixVignette().ignoresSafeArea() }
            .accessibilityLabel("Dot matrix")
    }
}

#Preview {
    HomeView()
}
