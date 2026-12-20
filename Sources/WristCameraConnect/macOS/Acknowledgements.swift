#if os(macOS)
import SwiftUI
import WristCameraConnectCore

struct AcknowledgementsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Acknowledgements").font(.largeTitle.weight(.semibold))
                    Text("\(AppInfo.name) stands on the work of people who kept these watches talking.")
                        .foregroundStyle(.secondary)
                }
                section("The protocol", Credits.protocolCredits)
                section("Related projects", Credits.relatedCredits)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Open WQV Link licence").font(.headline)
                    Text(Credits.openWQVLinkLicense)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
                }
            }
            .padding(28)
            .frame(maxWidth: 640, alignment: .leading)
        }
    }

    private func section(_ title: String, _ entries: [Credits.Entry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            ForEach(entries) { e in
                VStack(alignment: .leading, spacing: 2) {
                    Link(e.name, destination: URL(string: e.url)!).font(.callout.weight(.semibold))
                    Text(e.what).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
#endif
