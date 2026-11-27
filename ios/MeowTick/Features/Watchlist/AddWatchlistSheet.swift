import SwiftUI
import SwiftData

struct AddWatchlistSheet: View {
    @Environment(RadarStore.self) private var store
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @Query private var existing: [WatchlistItem]
    @State private var searchText = ""

    private var filteredETFs: [ETFBrief] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.snapshot.etfBriefs }
        return store.snapshot.etfBriefs.filter {
            $0.code.localizedCaseInsensitiveContains(q)
                || $0.name.localizedCaseInsensitiveContains(q)
                || $0.industry.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(filteredETFs) { etf in
                    let isAdded = existing.contains { $0.code == etf.code }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(etf.name)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(MeowTheme.ink1(scheme))
                                Text(etf.code)
                                    .meowNumeric(12, weight: .medium)
                                    .foregroundStyle(MeowTheme.ink3(scheme))
                            }
                            Text("\(etf.industry) · 国家队占比 \(CNFormatter.formatPercent(etf.ntRatio))")
                                .meowNumeric(11.5, weight: .medium)
                                .foregroundStyle(MeowTheme.ink2(scheme))
                        }

                        Spacer()

                        Button {
                            toggle(etf)
                        } label: {
                            Image(systemName: isAdded ? "checkmark.circle.fill" : "plus.circle")
                                .font(.system(size: 20))
                                .foregroundStyle(isAdded ? MeowTheme.sage(scheme) : MeowTheme.ink3(scheme))
                        }
                        .buttonStyle(.plain)
                    }
                    .listRowBackground(MeowTheme.bgSurface(scheme))
                }
            }
            .scrollContentBackground(.hidden)
            .background(MeowTheme.bgCanvas(scheme).ignoresSafeArea())
            .searchable(text: $searchText, prompt: "搜索代码、名称或行业")
            .navigationTitle("添加自选 ETF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(MeowTheme.sage(scheme))
                }
            }
        }
    }

    private func toggle(_ etf: ETFBrief) {
        if let found = existing.first(where: { $0.code == etf.code }) {
            modelContext.delete(found)
        } else {
            let item = WatchlistItem(
                code: etf.code,
                name: etf.name,
                industry: etf.industry,
                sortOrder: existing.count
            )
            modelContext.insert(item)
        }
        try? modelContext.save()
    }
}
