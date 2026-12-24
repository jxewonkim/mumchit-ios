# 멈칫멈칫

주식 주문을 넣기 전에 90초 동안 멈추고, 매매 충동과 원래 계획을 돌아보는 iOS 앱입니다.

## 상태

출시 준비 중이며 App Store에는 아직 없습니다. 앱 차단 기능에 쓰는 Family Controls는 App Store와 TestFlight로 배포하기 전에 Apple의 배포 권한 승인을 받아야 합니다. AI 코딩 에이전트를 활용해 만들었습니다.

## 해결하려는 문제

급등이나 급락을 본 직후에는 계획에 없던 주문을 넣기 쉽습니다. 이 앱은 주문을 금지하거나 종목을 추천하지 않습니다. 먼저 멈추게 한 뒤 충동의 이유와 강도, 하려던 주문, 장 전 계획에 있었는지를 묻고 "주문 진행"과 "오늘은 보류" 중 하나를 사용자가 직접 고르게 합니다.

## 핵심 동작 방식

- **90초 브레이크**: 홈 화면의 버튼을 누르면 질문 없이 바로 시작합니다. 진행 중에 30초씩 늘릴 수 있고, 타이머가 끝나야 충동과 계획을 점검하는 화면이 열립니다. 중간에 직접 종료할 수도 있습니다.
- **시각 기준 타이머**: 종료 예정 시각을 저장하고 남은 시간을 계산합니다. 앱을 벗어나거나 종료했다가 돌아와도 이어지며, Live Activity로 잠금 화면과 Dynamic Island에 남은 시간을 표시합니다.
- **실제로 본 시간만 기록**: 타이머 완료 여부와 앱 화면을 보고 있던 시간을 구분합니다. 백그라운드에 있던 시간은 더하지 않고 부분 기록으로 표시합니다.
- **기기 안에 저장**: 답변과 결정은 SwiftData로, 진행 중인 상태와 가릴 앱 선택은 UserDefaults로 기기에 저장합니다. 앱이 서버로 보내는 요청은 시장 정보 조회(GET) 하나이며, 답변은 담지 않습니다.
- **앱 차단(선택)**: 사용자가 Screen Time 권한을 승인하고 고른 앱, 카테고리, 웹사이트를 브레이크 동안 가립니다.
- **빠른 진입**: 위젯, 제어센터 컨트롤(iOS 18 이상), Siri와 단축어에서 브레이크를 시작합니다.
- **시장판**: Python 서버가 토스증권 Open API 응답을 정리해 장 운영 상태, 지수, 환율, 수급, 거래대금 상위 종목 등을 전달합니다. API 키는 서버 환경변수에만 둡니다. 서버는 응답을 캐시하고, 인증이 거부되면 최소 5분 동안 재요청하지 않습니다.

## 폴더 구조

```text
MumchitMumchit/              iOS 앱 (App, Core, Data, Features, Resources)
MumchitMumchitLiveActivity/  위젯, 제어센터 컨트롤, Live Activity
MumchitMumchitTests/, MumchitMumchitUITests/  앱 단위 테스트와 UI 테스트
Config/, project.yml         시장 서버 주소 설정, XcodeGen 프로젝트 정의
server.py                    시장 정보 서버 (로컬 실행은 표준 라이브러리만 사용)
market_events.json           미국 CPI와 FOMC 일정 (미 노동통계국, 연방준비제도 공개 일정)
tests/                       서버 테스트
Dockerfile, fly.toml         운영 컨테이너와 배포 설정 예시
```

## 실행 방법

### 앱

iOS 26.4 SDK 이상이 들어 있는 Xcode가 필요하며, 앱의 최소 지원 버전은 iOS 17입니다.

1. `MumchitMumchit.xcodeproj`를 열고 `MumchitMumchit` 스킴을 iPhone 시뮬레이터에서 실행합니다. `project.yml`을 고쳤다면 `xcodegen generate`로 프로젝트를 다시 만듭니다.
2. 실물 iPhone에서는 개발 팀과 번들 ID를 본인 것으로 바꿉니다. 로컬 서버에 연결하려면 `Config/Local.xcconfig.example`을 `Config/Local.xcconfig`로 복사해 Mac의 호스트 이름을 적고, 신뢰할 수 있는 네트워크에서만 서버를 `MUMCHIT_HOST=0.0.0.0`으로 실행합니다.
3. Release 빌드에서 시장판을 쓰려면 `Config/Release.xcconfig`의 예시 주소를 배포한 서버 주소로 바꿉니다.

브레이크와 기록은 서버 없이도 동작합니다.

### 서버

Python 3.11 이상과 본인이 발급받은 토스증권 Open API의 `TOSS_CLIENT_ID`, `TOSS_CLIENT_SECRET`이 필요합니다.

```bash
cp .env.example .env        # 발급받은 두 값을 입력합니다
set -a; source .env; set +a
python3 server.py           # http://127.0.0.1:4173/api/market-monitor
```

서버 테스트는 `python3 -m unittest discover -s tests -v`로 실행하며, 가짜 응답을 사용하므로 키가 필요하지 않습니다. `fly.toml`의 앱 이름은 예시 값입니다.

## 한계

- 투자 조언이 아니며 수익이나 손실 방지를 보장하지 않습니다. 시장판은 참고 정보이고 지연되거나 일부가 빠질 수 있습니다.
- [토스증권 Open API 약관](https://home.tossinvest.com/ko/terms/v2?id=752)(2026년 8월 12일 개정) 제5조는 시세를 본인의 매매 목적으로만 쓰고 제3자에게 제공하지 않도록 정합니다. 시장판을 여러 사용자에게 제공하려면 시세 제공 권한을 따로 확보해야 합니다.
- 저장소의 서버 코드에는 사용자 인증이 없고 요청 수 제한만 있습니다. 인터넷에 공개하려면 인증을 추가해야 합니다.
- 서버 테스트 46개 가운데 7개는 현재 실패합니다. 요청 횟수와 선택 항목의 응답을 확인하는 테스트입니다.
- 앱 차단은 실물 iPhone에서 확인해야 합니다. 앱이 백그라운드에 있을 때 타이머가 끝나면 차단은 앱을 다시 열 때 풀립니다.
- 경제 일정은 자동 수집하지 않으며 2026년 12월까지만 들어 있습니다.
