# Pointer AI Agent

별도의 AI 창이나 입력창 없이, **커서가 곧 AI와의 접점**이 되는 에이전트입니다.
웹에서 토글을 켜면 Pointer AI가 커서의 움직임을 살피고, 사용자가 지금 어떤 문제를 탐색하는지 파악해 커서 바로 옆에 작은 말풍선으로 조용히 도와줍니다.

![두 요금제를 오가며 비교할 때 뜨는 말풍선](docs/bubble-compare.png)

## 무엇을 감지하나요

| 행동 | 감지 방식 | 말풍선 예시 |
|---|---|---|
| 한 곳에 오래 머묾 | 커서가 반경 28px 안에서 4.5초 이상 같은 문단 위에 있음 | 어려운 부분 풀이 (`explain`) |
| 같은 영역을 반복해서 드래그 | 90초 안에 비슷한 텍스트를 3번 선택 | 핵심 설명, 관련 정보 |
| 두 정보 사이를 오가며 비교 | 60초 안에 두 문단을 4번 이상 번갈아 봄 | 핵심 차이 요약 (`compare`) |
| 두 탭을 오가며 비교 | 90초 안에 두 탭을 4번 이상 번갈아 엶 | 두 탭 내용의 차이 |
| 같은 표현을 계속 수정 | 같은 입력칸에서 고쳐 쓴 버전이 3개 쌓임 | 더 나은 표현 3개, 누르면 복사 (`rephrase`) |

신호 하나만 보지 않고, 최근 2분 동안의 신호를 함께 보내 Claude가 행동을 연결해서 의도를 추론합니다. 확신이 없거나 도울 게 없으면 **아무것도 띄우지 않는 것**이 기본입니다.

## 구조

```
extension/            크롬 확장 프로그램 (Manifest V3, 빌드 과정 없음)
  content/signals.js    행동 감지 로직 (DOM 없이 순수 함수, 단위 테스트 대상)
  content/privacy.js    민감 입력칸 제외, 이메일·전화번호 가리기, URL 정리
  content/content.js    이벤트 연결, 커서 옆 말풍선 (Shadow DOM)
  background.js         서버 호출, 탭 전환 감지, 단축키
  popup/                켜기/끄기 토글과 설정
server/               백엔드 프록시 (Node + TypeScript + Express)
  src/infer.ts          Claude 호출 (구조화된 출력)
  src/app.ts            토큰 인증, CORS, 속도 제한, 입력 검증
```

```
[웹페이지] --커서 이벤트--> content.js --신호--> background.js --HTTPS + 토큰--> server --> Claude API
                                     <------------- 말풍선 내용 (JSON) --------------
```

Claude API 키는 **서버에만** 있습니다. 확장 프로그램에는 서버 주소와 접속 토큰만 저장됩니다.

## 실행 방법

### 1. 서버

```bash
cd server
npm install
cp .env.example .env    # 값 채우기
export $(grep -v '^#' .env | xargs)
npm run dev             # http://localhost:8787
```

| 환경 변수 | 설명 |
|---|---|
| `ANTHROPIC_API_KEY` | Claude API 키 (서버에만 둡니다) |
| `POINTER_CLIENT_TOKENS` | 확장 프로그램이 보낼 토큰, 쉼표로 여러 개 |
| `POINTER_ALLOWED_ORIGINS` | 허용할 출처, 예: `chrome-extension://<확장 ID>` |
| `POINTER_MODEL` | 기본 `claude-opus-5-5` |
| `POINTER_EFFORT` | 기본 `low` (말풍선이 빨리 뜨도록). 더 깊은 추론이 필요하면 `medium` |
| `POINTER_RATE_LIMIT_PER_MINUTE` | 토큰당 분당 요청 수, 기본 12 |

배포는 `server/Dockerfile`로 컨테이너를 만들어 원하는 곳(Cloud Run, Fly.io, ECS 등)에 올리면 됩니다. 헬스 체크는 `GET /healthz`입니다.

### 2. 확장 프로그램

1. Chrome에서 `chrome://extensions`를 열고 **개발자 모드**를 켭니다.
2. **압축해제된 확장 프로그램을 로드합니다**를 눌러 `extension/` 폴더를 고릅니다.
3. 툴바의 Pointer AI 아이콘을 눌러 **설정**에 서버 주소와 접속 토큰을 넣고 저장합니다.
4. 확장 프로그램 ID를 서버의 `POINTER_ALLOWED_ORIGINS`에 `chrome-extension://<ID>` 형태로 넣습니다.
5. 팝업의 스위치, 웹페이지 오른쪽 아래의 **Pointer AI** 버튼, 또는 `Alt+Shift+P`로 켜고 끕니다.

## 개인정보 보호

- **켜져 있을 때만** 수집합니다. 끄면 쌓인 신호도 바로 지웁니다.
- 비밀번호, 이메일, 전화번호, 카드번호, 일회용 코드 입력칸과 이름에 `pass`, `card`, `계좌` 등이 들어간 입력칸은 읽지 않습니다.
- 보내기 전에 이메일, 긴 숫자(전화·계좌번호 등), API 키 형태의 문자열을 가립니다.
- URL은 쿼리와 `#` 뒤를 지우고 경로까지만 보냅니다.
- 사이트 운영자는 `data-pointer-ignore` 속성으로 영역을 제외할 수 있고, 사용자는 설정에서 제외할 사이트를 지정할 수 있습니다.
- 서버는 페이지 내용을 로그에 남기지 않고 신호 종류와 처리 시간만 기록합니다.
- 페이지 텍스트는 모델에게 "데이터"로만 전달하고, 그 안의 지시는 따르지 않도록 프롬프트를 구성했습니다.

## 테스트

```bash
cd server && npm test           # 인증, CORS, 입력 검증, 속도 제한, 응답 처리
cd extension && npm test        # 행동 감지와 개인정보 보호 로직
node extension/test/e2e.playwright.cjs   # (선택) 실제 Chromium에 확장을 올려 말풍선 확인
```

## 실서비스 전에 남은 일

- **사용자 인증:** 지금은 공유 토큰 방식입니다. 실사용자에게 배포하려면 로그인(예: Google OAuth)으로 사용자별 토큰을 발급하고 사용량을 사용자 단위로 제한해야 합니다.
- **속도 제한 저장소:** 지금은 서버 메모리에 있어 인스턴스가 하나일 때만 정확합니다. 여러 대로 늘리면 Redis로 바꿉니다.
- **감지 기준 조정:** 시간과 횟수 기준값은 `content/signals.js`의 `DEFAULTS`에 모여 있습니다. 실제 사용 데이터로 조정이 필요합니다.
- **피드백:** 말풍선에 도움됨/안 됨 버튼을 달아 언제 띄울지를 개선할 수 있습니다.
- **Chrome 웹 스토어 등록:** 개인정보처리방침 페이지와 권한 사용 설명(`tabs`: 탭 비교 시 제목 읽기)이 필요합니다.
