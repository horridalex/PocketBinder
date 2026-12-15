# 포켓 바인더

아이폰과 아이패드에서 TCG Pocket 카드 보유 수량과 위시리스트를 관리하는 비공식 개인 프로젝트입니다. iOS 16 이상이 필요합니다. Nintendo, The Pokémon Company 및 Pokémon Zone과 제휴 관계가 없습니다.

2.0부터 SwiftUI 네이티브 앱입니다. 1.x(웹앱)의 데이터 형식과 저장 위치를 그대로 사용하므로 기존 앱 위에 업데이트하면 데이터가 이어집니다.

## Feather에 추가

Feather의 Sources 탭에서 ＋를 누르고 아래 주소를 추가하세요.

`https://raw.githubusercontent.com/horridalex/PocketBinder/main/source.json`

소스를 새로고침한 뒤 앱의 최신 버전을 다운로드하고 본인 인증서로 서명해 설치하세요. 업데이트 전에 JSON 사본을 저장하세요. 기존 앱을 삭제하지 말고 같은 번들 ID로 서명하세요. 다른 번들 ID로 설치하면 기기 보관함 데이터에 접근하지 못합니다.

## 데이터 저장

- **iCloud 파일 연결(권장)**: 메뉴에서 iCloud Drive의 `PocketBinder.json`을 열거나 새로 저장해 연결합니다. 두 기기에서 같은 파일을 열면 함께 쓸 수 있고, 다른 기기에서 바꾼 내용은 앱을 열 때와 사용 중 12초마다 반영됩니다. 저장 직전에 파일이 바뀌었으면 덮어쓰지 않고 충돌로 알려 줍니다.
- **기기 보관함**: 이 기기에만 저장합니다.
- **자동 백업**: 저장할 때마다 파일 앱 › 나의 iPhone › 포켓 바인더 › `Backups` 폴더에 날짜별 백업을 최근 14개까지 남깁니다.

데이터가 사용자의 iCloud Drive 파일에 있으므로 서명 인증서가 바뀌어도 데이터가 남습니다. CloudKit 동기화는 iCloud 권한이 들어간 프로비저닝 프로파일이 필요해서 사용하지 않습니다.

저장 형식(`pocket-1`):

```json
{"format":"pocket-1","time":1765790000000,"bag":{"A1-001":2},"wishes":{"A1-004":true}}
```

## 소스 구성

| 경로 | 내용 |
|---|---|
| `BinderCore/` | 저장 형식, 도감, 검색, 목록 가져오기 로직과 테스트 (Swift Package) |
| `App/Sources/` | SwiftUI 화면, 저장·동기화(`BinderStore`), 이미지 캐시 |
| `App/Resources/cards.json` | 도감 데이터 `[번호, 이름, 영문명, TCGdex 이미지 경로]` |
| `Config/Info.plist`, `project.yml` | 앱 설정과 XcodeGen 프로젝트 정의 |
| `update.py`, `source.json` | Feather 소스 생성기와 결과물 |

맥에서 직접 빌드하려면 `brew install xcodegen && xcodegen generate` 후 `PocketBinder.xcodeproj`를 여세요. 로직 테스트는 `cd BinderCore && swift test`입니다.

## 배포 방법

맥 없이 GitHub Actions에서 빌드하고 배포합니다.

1. `project.yml`의 `MARKETING_VERSION`(예: `2.1`)과 `CURRENT_PROJECT_VERSION`(빌드 번호)을 올리고, `release-notes/v2.1.md`에 변경 내용을 적어 main에 반영하세요.
2. Actions › **Build app** › Run workflow에서 main 브랜치를 고르고 **publish**를 켠 뒤 실행하세요.
3. 테스트와 빌드가 끝나면 서명 전 IPA로 `v버전` 정식 릴리스가 만들어지고 `source.json`이 갱신됩니다.

모든 푸시에서 테스트와 빌드가 실행되고, 서명 전 IPA는 실행 결과의 Artifacts에서 내려받을 수 있습니다. IPA는 게시 전에 `update.py`와 같은 기준(번들 ID, 버전, 서명·개인 데이터 미포함)으로 검사합니다.

직접 만든 IPA를 GitHub Releases에 올려도 **Publish Feather source**가 `source.json`을 갱신합니다. 같은 버전의 IPA를 교체하지 말고 새 버전 번호를 사용하세요. GitHub 캐시로 인해 새로고침에 시간이 걸릴 수 있습니다. 서명 및 설치는 기기에서 직접 진행합니다.
