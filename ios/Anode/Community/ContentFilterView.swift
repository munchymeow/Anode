import SwiftUI

struct ContentFilterView: View {
    @Environment(Workspace.self) private var workspace
    @State private var term = ""

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("关键词", text: $term).onSubmit(add)
                    Button("添加", systemImage: "plus", action: add)
                        .labelStyle(.iconOnly)
                        .disabled(cleaned.isEmpty || cleaned.count > 120 || workspace.isMuted(cleaned))
                }
            } footer: {
                Text("包含这些关键词的帖子标题、摘要和楼层正文会在当前账号中隐藏。")
            }
            ForEach(workspace.library.mutedTerms ?? [], id: \.self) { value in
                Text(value)
                    .swipeActions {
                        Button("移除", role: .destructive) {
                            workspace.updateLibrary { $0.mutedTerms?.removeAll { $0 == value } }
                        }
                    }
            }
        }
        .navigationTitle("内容过滤")
        .toolbar(.hidden, for: .tabBar)
    }

    private var cleaned: String { term.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func add() {
        let value = cleaned
        guard !value.isEmpty, value.count <= 120 else { return }
        workspace.updateLibrary {
            var terms = $0.mutedTerms ?? []
            guard !terms.contains(where: { $0.localizedCaseInsensitiveCompare(value) == .orderedSame }) else { return }
            terms.append(value)
            $0.mutedTerms = terms
        }
        term = ""
    }
}
