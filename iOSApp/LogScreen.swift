import DashCamCore
import SwiftUI

/// What the app did and what the camera answered, newest at the bottom, and the way to send it on as a file.
struct LogScreen: View {
    @Environment(AppModel.self) private var model
    @State private var lines: [String] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(lines.indices, id: \.self) { index in
                    Text(verbatim: lines[index])
                        .font(.caption2.monospaced())
                        .foregroundStyle(Theme.text)
                        .lineLimit(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .defaultScrollAnchor(.bottom)
        .background(Theme.background)
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
        .logged(as: "Log")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: model.logFile)
            }
        }
        .task {
            while !Task.isCancelled {
                let fresh = model.log.lines
                if fresh.count != lines.count || fresh.last != lines.last {
                    lines = fresh
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
