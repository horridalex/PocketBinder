import SwiftUI

/// 처음 열 때(또는 iCloud 파일에 연결되지 않았을 때) 보여 주는 저장 위치 안내.
struct CloudSetupSheet: View {
    enum Choice { case create, open, device }

    let hasRecords: Bool
    let choose: (Choice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "icloud.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color.pokeRed)
            Text("iCloud Drive에 기록 저장")
                .font(.title2.weight(.bold))
            Text(hasRecords
                 ? "지금까지 체크한 기록은 이 기기에만 있습니다. iCloud Drive에 기록 파일을 만들면 그 뒤로는 자동으로 iCloud에 저장되고, 앱을 지워도 남습니다."
                 : "iCloud Drive에 기록 파일을 하나 만들면 그 뒤로는 자동으로 iCloud에 저장되고, 앱을 지워도 남습니다.")
                .foregroundStyle(.secondary)
            Text("다음 화면에서 위치를 iCloud Drive로 고르고 ‘저장’을 누르세요. 다른 기기에서는 ‘이미 있는 파일 열기’로 같은 파일을 고르면 됩니다.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            VStack(spacing: 10) {
                Button { choose(.create) } label: {
                    Label("iCloud에 기록 파일 만들기", systemImage: "icloud.and.arrow.up")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                Button { choose(.open) } label: {
                    Label("이미 있는 파일 열기", systemImage: "folder")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.bordered)
                Button("이 기기에만 저장") { choose(.device) }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
            }
            .buttonBorderShape(.roundedRectangle(radius: 14))
        }
        .padding(24)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled()
    }
}
