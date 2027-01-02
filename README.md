# 포켓 바인더

아이폰과 아이패드에서 TCG Pocket 미션 달성 여부를 체크하는 비공식 개인 프로젝트입니다. iOS 16 이상이 필요합니다. Nintendo, The Pokémon Company 및 Pokémon Zone과 제휴 관계가 없습니다.

3.0부터 미션 체크 앱입니다. A1부터 C2까지 각 확장팩의 테마 컬렉션과 히든 미션, 여러 확장팩에 걸친 B Series·Multiple Series 미션을 담았고 이름·조건·보상은 게임의 영어 표기입니다. 미션마다 보상을 아이콘으로, 필요한 카드를 이미지로 보여 주고 "아래 중 N장", 희귀도만 다른 같은 카드 같은 인정 조건을 그대로 표시합니다. 도감 탭에서는 A1부터 C2까지 모든 카드를 확장팩별로 보고, 나오는 팩·타입·희귀도로 거르고, 보유한 카드를 체크합니다. 보유한 카드는 미션 조건에도 반영됩니다(1장짜리 조건만). 기간 한정 이벤트, 데일리 미션, 2026년 4월에 없어진 도감 미션, C1부터 없어진 덱 미션은 넣지 않았습니다. 2.x까지 쓰던 카드 수량 데이터는 지우지 않고 그대로 둡니다.

## Feather에 추가

Feather의 Sources 탭에서 ＋를 누르고 아래 주소를 추가하세요.

`https://raw.githubusercontent.com/horridalex/PocketBinder/main/source.json`

소스를 새로고침한 뒤 앱의 최신 버전을 다운로드하고 본인 인증서로 서명해 설치하세요. 업데이트 전에 백업 사본을 저장하거나 동기화를 켜 두세요. 기존 앱을 삭제하지 말고 같은 번들 ID로 서명하세요.

## 원더픽 계산기

원더픽 탭에 2성 카드 수집 전략 계산기를 넣었습니다. 출시일·목표 확률·에너지·팩별 위시 수를 입력하면 예상 골드와 무료 뽑기 일정, 골드 사용 기준, 위시별 전략 지도를 계산합니다. 뽑기 기록을 입력하면 남은 위시와 에너지가 갱신됩니다. 웹사이트 연결 없이 앱에서 실행되며, 설정·기록은 이 기기에 별도로 저장됩니다(미션/도감 Gist 동기화 및 백업 대상은 아님). 도감의 카드 보유 여부와는 자동 연동되지 않습니다.

## 데이터 저장

- **이 기기**: 기록은 항상 이 기기에 먼저 저장하고, 날짜별 백업을 앱 안에 최근 14개까지 남깁니다.
- **기기 간 동기화(GitHub Gist)**: 미션 탭 왼쪽 위 상태 버튼이나 메뉴의 ‘기기 간 동기화’에서 `gist` 권한만 있는 GitHub 토큰을 넣으면 내 계정의 비공개 Gist(`pocketbinder-missions.json`)에 기록을 맞춥니다. 체크할 때마다 바로 올리고, 앱을 열거나 돌아올 때와 사용 중 10초마다 최신 기록을 받습니다. 두 기기에서 같은 미션을 바꾸면 나중에 바꾼 쪽을 따릅니다. 토큰은 키체인에만 보관합니다. 오프라인이면 기기에 저장해 두었다가 연결되면 올립니다.
- **백업 파일**: 메뉴에서 JSON 사본을 저장하거나 불러올 수 있습니다. 불러올 때 지금 기록과 합칠지 바꿀지 고릅니다.

다시 서명한 앱은 iCloud Drive 파일을 제자리에서 열 권한을 받지 못하고, CloudKit은 iCloud 권한이 든 프로비저닝 프로파일이 필요해서 iCloud는 쓰지 않습니다.

저장 형식(`missions-2`). 미션마다 상태와 바꾼 시각(ms)을 적어 병합합니다. `missions-1`도 읽습니다. 목록에서 빠진 미션의 기록도 지우지 않고 보존합니다:

```json
{"format":"missions-2","marks":{"A1:secret:genetic-apex-museum-1-mewtwo":{"d":true,"t":1765790000000}}}
```

같은 `marks`에 미션의 보유 묶음은 `미션ID#묶음.줄`, 도감의 보유 카드는 `card:A1-094` 키로 들어갑니다.

## 미션 목록 갱신

`App/Resources/missions.json`과 보상 아이콘(`App/Resources/Rewards`)은 [Bulbapedia](https://bulbapedia.bulbagarden.net/)의 확장팩 문서(CC BY-NC-SA 2.5)에서 만듭니다. 카드 이미지는 앱에 넣지 않고, 처음 볼 때 TCGdex(있는 카드만)나 Bulbapedia 이미지 서버에서 받아 30KB 안팎으로 줄여 기기에 저장합니다. 200MB를 넘으면 오래 안 본 것부터 지우고, 확대용 큰 이미지는 저장하지 않습니다. 게임 속 이름과 Bulbapedia 표기가 다른 미션은 `TITLE_FIXES`에 적어 고칩니다. 새 확장팩이 나오면 `scripts/build_missions.py`의 `SETS`에 추가하고 다음을 실행하세요.

```sh
python3 scripts/build_missions.py download   # 확장팩 문서
python3 scripts/build_missions.py images     # 카드 이미지 파일 이름, 보상 아이콘
python3 scripts/build_missions.py tcgdex     # TCGdex에 이미지가 있는 카드
python3 scripts/build_missions.py build      # missions.json
```

미션 id는 `확장팩:종류:이름`이라 이름이 그대로면 기존 기록이 이어집니다.

## 소스 구성

| 경로 | 내용 |
|---|---|
| `BinderCore/` | 미션 목록, 달성 기록 형식, 검색·필터 로직과 테스트 (Swift Package) |
| `App/Sources/` | SwiftUI 화면, 저장·동기화(`MissionStore`) |
| `App/Resources/missions.json`, `Rewards/` | 미션 목록·조건·카드 표, 보상 아이콘 (`scripts/build_missions.py`로 생성) |
| `Config/Info.plist`, `project.yml` | 앱 설정과 XcodeGen 프로젝트 정의 |
| `update.py`, `source.json` | Feather 소스 생성기와 결과물 |

맥에서 직접 빌드하려면 `brew install xcodegen && xcodegen generate` 후 `PocketBinder.xcodeproj`를 여세요. 로직 테스트는 `cd BinderCore && swift test`입니다. 원더픽 엔진 회귀 테스트는 저장소 루트에서 `node scripts/test_wonderpick.js`로 실행합니다.

## 배포 방법

맥 없이 GitHub Actions에서 빌드하고 배포합니다.

1. `project.yml`의 `MARKETING_VERSION`(예: `3.14`)과 `CURRENT_PROJECT_VERSION`(빌드 번호)을 올리고, `release-notes/v3.14.md`에 변경 내용을 적어 main에 반영하세요.
2. main에 푸시하면 테스트와 빌드가 실행됩니다. 현재 정식 릴리스보다 높은 버전이면 검증한 서명 전 IPA로 정식 릴리스를 게시하고 `source.json`을 자동 갱신합니다.
3. 기존 버전, 다른 브랜치, PR은 새 릴리스를 만들지 않습니다. 기존 릴리스나 태그는 덮어쓰지 않습니다. 릴리스는 성공했지만 Feather 갱신이 실패했다면 다음 main 빌드에서 재시도합니다.

수동 배포도 유지합니다. Actions › **Build app** › Run workflow에서 main을 선택하고 **publish**를 켜세요. 이미 게시한 버전이면 다시 게시하지 않고 Feather 소스만 갱신합니다.

모든 푸시에서 테스트와 빌드가 실행되고, 서명 전 IPA는 실행 결과의 Artifacts에서 내려받을 수 있습니다. IPA는 게시 전에 `update.py`와 같은 기준(번들 ID, 버전, 서명·개인 데이터 미포함)으로 검사합니다.

직접 만든 IPA를 GitHub Releases에 올려도 **Publish Feather source**가 `source.json`을 갱신합니다. 같은 버전의 IPA를 교체하지 말고 새 버전 번호를 사용하세요. GitHub 캐시로 인해 새로고침에 시간이 걸릴 수 있습니다. 서명 및 설치는 기기에서 직접 진행합니다.
