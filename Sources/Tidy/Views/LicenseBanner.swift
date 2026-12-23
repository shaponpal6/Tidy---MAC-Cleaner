import SwiftUI
import TidyCore

/// Shown when the trial is over (cleaning is locked) or nearly over.
struct LicenseBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.license.state {
        case .trialEnded:
            banner("Your free trial has ended. Scanning is still free; cleaning needs a license.".tr, symbol: "lock.fill", tint: .orange)
        case .trial(let days) where days <= 3:
            banner(String(localized: "Free trial: \(days) day\(plural(days)) left. After that, scanning stays free and cleaning needs a license."),
                   symbol: "clock", tint: .secondary)
        default:
            EmptyView()
        }
    }

    private func banner(_ text: String, symbol: String, tint: Color) -> some View {
        HStack {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.callout)
            Spacer()
            Button("Enter License…") { model.selection = .settings }
        }
        .padding(Tokens.Space.s)
        .background(.quaternary)
    }
}
