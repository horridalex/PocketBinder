import BinderCore
import SwiftUI

/// 달성률 탭: 전체·종류별·확장팩별 진행 상황. 확장팩을 누르면 미션 탭에서 그 확장팩만 보여 줍니다.
struct StatsView: View {
    @EnvironmentObject private var store: MissionStore
    let showSet: (String?) -> Void

    var body: some View {
        let all = MissionStats(missions: store.catalog.missions, progress: store.progress)
        let themed = MissionStats(missions: store.catalog.missions.filter { $0.kind == .themed }, progress: store.progress)
        let secret = MissionStats(missions: store.catalog.missions.filter { $0.kind == .secret }, progress: store.progress)

        NavigationStack {
            List {
                Section {
                    StatsHero(all: all, themed: themed, secret: secret)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                        .listRowBackground(Color.clear)
                    Label(store.isSyncEnabled ? "\(store.syncText) · GitHub Gist로 다른 기기와 자동으로 맞춥니다."
                                              : "이 기기에만 저장 중 · 미션 탭 메뉴의 ‘기기 간 동기화’에서 다른 기기와 맞출 수 있습니다.",
                          systemImage: store.isSyncEnabled ? "arrow.triangle.2.circlepath" : "iphone")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                .listRowSeparator(.hidden)

                ForEach(store.catalog.series) { series in
                    Section {
                        ForEach(series.sets) { set in
                            Button { showSet(set.code) } label: {
                                SetProgressRow(set: set, stats: MissionStats(missions: store.catalog.missions(in: set.code), progress: store.progress))
                            }
                            .listRowBackground(Color.pokeSurface)
                        }
                    } header: {
                        SeriesHeader(title: series.title,
                                     stats: MissionStats(missions: series.sets.flatMap { store.catalog.missions(in: $0.code) }, progress: store.progress))
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pokeBackground)
            .navigationTitle("달성률")
            .overlay { SnackbarHost() }
        }
    }
}

struct StatsHero: View {
    let all: MissionStats
    let themed: MissionStats
    let secret: MissionStats

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("전체 달성률")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(all.percentText)
                    .font(.system(size: 44, weight: .heavy, design: .rounded).monospacedDigit())
                Text("\(all.done) / \(all.total)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
            }
            PokeProgress(value: all.ratio, tint: .white, track: .white.opacity(0.25), height: 10)
            HStack(spacing: 12) {
                kind("테마 컬렉션", themed)
                kind("히든 미션", secret)
            }
        }
        .padding(18)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .topTrailing) {
            PokeBallWatermark(size: 170).offset(x: 50, y: -50)
        }
        .background(Color.pokeHeroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: Color.pokeRed.opacity(0.3), radius: 12, y: 6)
    }

    private func kind(_ title: String, _ stats: MissionStats) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
            Text("\(stats.done) / \(stats.total)").font(.headline.monospacedDigit())
            Text(stats.percentText).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.8))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct SeriesHeader: View {
    let title: String
    let stats: MissionStats

    var body: some View {
        HStack {
            Text(title).font(.subheadline.weight(.heavy)).foregroundStyle(.primary).textCase(nil)
            Spacer()
            Text("\(stats.done)/\(stats.total) · \(stats.percentText)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

struct SetProgressRow: View {
    let set: MissionSet
    let stats: MissionStats
    var selected = false

    var body: some View {
        HStack(spacing: 12) {
            Text(set.code)
                .font(.caption.weight(.heavy).monospacedDigit())
                .foregroundStyle(Color.pokeSurface)
                .frame(width: 42, height: 26)
                .background(stats.remaining == 0 ? Color.pokeGreen : Color.pokeInk,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(set.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                    Spacer()
                    Text("\(stats.done)/\(stats.total)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                PokeProgress(value: stats.ratio, tint: stats.remaining == 0 ? .pokeGreen : .pokeRed, height: 6)
            }
            if selected {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.pokeRed)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// 확장팩 선택 창. 시리즈별로 묶고, 열 때 지금 고른 확장팩이 맨 위에 오도록 스크롤합니다.
/// 확장팩 고르기. 먼저 시리즈(A·B·C·특별 팩)를 고르고, 그 안에서 확장팩을 고릅니다.
/// 확장팩이 골라져 있으면 그 시리즈 화면에서 바로 열리고, 고른 확장팩이 보이도록 스크롤합니다.
struct SetPickerSheet: View {
    @EnvironmentObject private var store: MissionStore
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: String?
    /// 도감에서 쓸 때는 카드가 있는 확장팩만 보여 주고 보유 카드 수를 셉니다.
    var countsCards = false

    @State private var path: [String] = []

    private var allSeries: [SetSeries] {
        guard countsCards else { return store.catalog.series }
        let codes = Set(store.catalog.cardSets.map(\.code))
        return store.catalog.series
            .map { SetSeries(title: $0.title, sets: $0.sets.filter { codes.contains($0.code) }) }
            .filter { !$0.sets.isEmpty }
    }

    private func stats(_ sets: [MissionSet]) -> MissionStats {
        if countsCards {
            return store.progress.cardStats(sets.flatMap { store.catalog.cardIDs(in: $0.code) })
        }
        let codes = Set(sets.map(\.code))
        return MissionStats(missions: store.catalog.missions.filter { codes.contains($0.set) }, progress: store.progress)
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Button { choose(nil) } label: {
                        HStack {
                            PokeBall(filled: selection == nil, size: 26)
                            Text("전체 확장팩").font(.headline).foregroundStyle(.primary)
                            Spacer()
                            let all = stats(store.catalog.sets)
                            Text("\(all.done)/\(all.total)").font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .listRowBackground(selection == nil ? Color.pokeRed.opacity(0.08) : Color.pokeSurface)
                }
                Section("시리즈") {
                    ForEach(allSeries) { series in
                        NavigationLink(value: series.id) {
                            SeriesRow(series: series, stats: stats(series.sets), selection: selection)
                        }
                        .listRowBackground(series.sets.contains { $0.code == selection } ? Color.pokeRed.opacity(0.08) : Color.pokeSurface)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pokeBackground)
            .navigationTitle("확장팩")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { id in
                if let series = allSeries.first(where: { $0.id == id }) {
                    seriesList(series)
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            if let code = selection, let series = allSeries.first(where: { $0.sets.contains { $0.code == code } }) {
                path = [series.id]
            }
        }
    }

    private func seriesList(_ series: SetSeries) -> some View {
        ScrollViewReader { proxy in
            List {
                ForEach(series.sets) { set in
                    Button { choose(set.code) } label: {
                        SetProgressRow(set: set,
                                       stats: stats([set]),
                                       selected: selection == set.code)
                    }
                    .id(set.code)
                    .listRowBackground(selection == set.code ? Color.pokeRed.opacity(0.08) : Color.pokeSurface)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pokeBackground)
            .navigationTitle(series.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("닫기") { dismiss() } }
            }
            .onAppear {
                guard let code = selection, series.sets.contains(where: { $0.code == code }) else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    proxy.scrollTo(code, anchor: .top)
                }
            }
        }
    }

    private func choose(_ code: String?) {
        Haptics.tap()
        selection = code
        dismiss()
    }
}

/// 시리즈 한 줄: 이름, 확장팩 수, 달성 수, 지금 고른 확장팩.
private struct SeriesRow: View {
    let series: SetSeries
    let stats: MissionStats
    let selection: String?

    var body: some View {
        let chosen = series.sets.first { $0.code == selection }
        HStack(spacing: 12) {
            PokeBall(filled: chosen != nil, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(series.title).font(.headline).foregroundStyle(.primary)
                Text(chosen.map { "선택됨: \($0.name)" } ?? "확장팩 \(series.sets.count)개")
                    .font(.caption)
                    .foregroundStyle(chosen != nil ? Color.pokeRed : .secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text("\(stats.done)/\(stats.total)").font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
