import PJDModKit
import SwiftUI

struct PJDLicenses: View {
    @State private var paragraphs: [String] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(paragraphs.indices, id: \.self) { index in
                    Text(verbatim: paragraphs[index])
                }
            }
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            .padding()
        }
        .navigationTitle(GameText.licenses)
        .onAppear {
            let file = Bundle.main.url(forResource: "licenses", withExtension: "txt", subdirectory: "dm")!
            let text = try! String(contentsOf: file, encoding: .utf8)
            paragraphs = text.components(separatedBy: "\n\n")
        }
    }
}
