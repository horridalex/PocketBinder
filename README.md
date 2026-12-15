# 포켓 바인더 · Feather

아이폰과 아이패드에서 카드 보유 수량과 위시리스트를 관리하는 비공식 개인 프로젝트입니다. iOS 16 이상이 필요합니다. Nintendo, The Pokémon Company 및 Pokémon Zone과 제휴 관계가 없습니다.

## Feather에 추가

Feather의 Sources 탭에서 ＋를 누르고 아래 주소를 추가하세요.

`https://raw.githubusercontent.com/horridalex/PocketBinder/main/source.json`

소스를 새로고침한 뒤 앱의 최신 버전을 다운로드하고 본인 인증서로 서명해 설치하세요. 업데이트 전에 JSON을 백업하세요. 기존 앱을 삭제하지 말고 같은 팀과 번들 ID로 서명하세요. 다른 팀이나 ID를 사용하면 기존 데이터에 접근하지 못할 수 있습니다.

## 배포 방법

1. 공개할 파일에 개인 데이터와 서명 정보가 없는지 먼저 확인하세요. 공개 저장소에 올리는 즉시 파일이 공개됩니다.
2. GitHub Releases에서 앱 버전과 동일한 태그(예: `v1.4`)로 새 정식 릴리스를 만들고 서명 전 IPA 한 개를 첨부한 다음 최신 릴리스로 게시하세요.
3. Actions의 **Publish Feather source**가 성공하면 `source.json`이 갱신됩니다. 첨부 파일을 나중에 변경했다면 Actions에서 직접 다시 실행하세요.
4. 같은 버전의 IPA를 교체하지 말고 새 버전 번호를 사용하세요. GitHub 캐시로 인해 새로고침에 시간이 걸릴 수 있습니다.

워크플로는 최신 정식 릴리스를 기준으로 동작합니다. GitHub Actions와 main 브랜치에 대한 워크플로의 쓰기 권한이 필요합니다. 공개된 파일을 내려받아 처리하므로 게시 전 개인정보 검사를 대체하지 않습니다. 서명 및 설치는 기기에서 직접 진행합니다.
