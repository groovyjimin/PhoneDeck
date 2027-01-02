# PhoneDeck

[한국어](#한국어) | [English](#english)

## 한국어

휴대폰을 맥이나 윈도우 PC의 버튼판(스트림덱)으로 쓰고, 컴퓨터 화면을 휴대폰에서 보고 조작하는 앱입니다.
휴대폰에는 앱을 설치하지 않습니다. QR을 찍거나 숫자 6자리를 입력하면 브라우저에서 열립니다.

> [!WARNING]
> **집 Wi-Fi 전용입니다.** 휴대폰과 컴퓨터 사이의 통신은 **암호화되지 않습니다.**
> 카페, 학교, 회사, 호텔처럼 다른 사람과 함께 쓰는 Wi-Fi에서는 켜지 마세요.
> 같은 네트워크에 있는 사람이 화면이나 입력한 글자를 엿보거나, 연결을 가로채 컴퓨터를 조작할 수 있습니다.

### 기능

- 버튼으로 앱 실행, 단축키, 웹사이트, 재생, 음량, 화면 밝기 조절
- 맥에서는 단축어, Mission Control, 화면(데스크탑) 전환 지원
- 소리와 밝기 버튼을 길게 누르면 다이얼 표시
- 재생/정지 버튼을 길게 누르면 재생 중인 목록 표시, 고른 것만 멈추거나 다시 재생
- 가로·세로 칸 수, 색(HEX), 아이콘, 배경, 버튼 이름 표시 설정
- 컴퓨터 화면을 휴대폰에서 보면서 누르기, 스크롤, 확대, 글자 입력

### 필요한 것

- macOS 14 이상인 맥(Apple 실리콘, 인텔) 또는 64비트 윈도우 10·11 PC
- 컴퓨터와 같은 공유기에 Wi-Fi로 연결된 아이폰이나 안드로이드폰(컴퓨터는 랜선 연결도 가능)

아이폰은 시뮬레이터로 확인했으며, 안드로이드 실제 기기에서는 아직 확인하지 못했습니다.
윈도우용은 Windows Server 2025에서 설치, 연결, 화면 보기, 누르기, 글자 입력, 업데이트, 삭제를 확인했습니다.
재생 목록은 시험용 플레이어로만 확인했습니다.
일반 윈도우 10·11 PC, 음량 조절, 실제 모니터의 밝기 조절은 아직 확인하지 못했습니다.

### 맥에 설치

1. [다운로드 페이지](https://github.com/groovyjimin/PhoneDeck/releases/latest)에서 `PhoneDeck-버전.dmg`를 받아 여세요.
2. PhoneDeck을 Applications 폴더로 끌어 놓고 실행하세요.
3. Apple에 등록된 개발자 앱이 아니므로 처음에는 열리지 않습니다.
   **시스템 설정 → 개인정보 보호 및 보안**에서 **그래도 열기**를 누르세요.
4. PhoneDeck의 "연결" 화면에서 권한 두 가지를 허용하세요.
   - **손쉬운 사용**: 단축키, 누르기, 글자 입력
   - **화면 기록**: 맥 화면을 휴대폰에 표시
5. 휴대폰 카메라로 QR을 찍으세요. 찍기 어려우면 **숫자로 연결**을 누르고, 휴대폰 브라우저에 주소와 숫자 6자리를 입력하세요. "홈 화면에 추가"를 하면 앱처럼 쓸 수 있습니다.

   안드로이드와 PC 브라우저는 화면을 처음 누를 때 전체 화면이 됩니다. 아이폰 Safari에서는 "홈 화면에 추가"한 아이콘으로 열어야 주소창이 사라집니다. 맥 권한이 막혀 있으면 휴대폰에 **허용하기**가 표시되고, 누르면 맥에서 해당 설정이 열립니다.

### 맥에서 재생 목록 쓰기

재생/정지 버튼을 길게 누르면 재생 중인 목록이 나옵니다. macOS 14.2 이상이 필요합니다.

- 앱마다 처음 한 번 **허용하기**를 누르고, 맥에 뜨는 창에서 **허용**을 누르세요.
- Chrome 계열 브라우저는 **보기 → 개발자 정보 → Apple Events의 자바스크립트 허용**을, Safari는 **설정 → 개발자용 → Apple Events의 JavaScript 허용**을 직접 켜야 합니다.
  켜면 맥에서 그 브라우저의 제어를 허용받은 다른 앱도 웹페이지를 조작할 수 있습니다. 원하지 않으면 켜지 마세요.
- Safari, Chrome 계열 브라우저, 음악, TV, Spotify, QuickTime에서만 따로 멈출 수 있습니다. 다른 앱은 목록에 보이기만 합니다.

### 윈도우에 설치

1. [다운로드 페이지](https://github.com/groovyjimin/PhoneDeck/releases/latest)에서 `PhoneDeck-버전-windows.exe`를 받아 실행하세요.
2. 윈도우가 인정하는 서명이 없는 앱이므로 "Windows의 PC 보호" 창이 뜰 수 있습니다. **추가 정보 → 실행**을 누르세요.
3. 설치할 때 관리자 권한을 요청합니다. 같은 공유기에 있는 휴대폰만 연결할 수 있도록 방화벽에 PhoneDeck을 등록합니다.
4. "연결" 화면의 QR을 찍거나 **숫자로 연결**을 누르세요. 창을 닫아도 작업 표시줄 오른쪽에서 계속 실행됩니다.

관리자 권한으로 실행한 프로그램은 휴대폰에서 누르거나 입력할 수 없습니다. 윈도우의 제한입니다.

### 업데이트

새 버전이 나오면 앱에 "새 버전이 있어요"가 표시됩니다. **업데이트**를 누르면 내려받아 설치하고 다시 실행합니다.
버튼 설정과 휴대폰 연결은 유지됩니다. 윈도우에서는 관리자 확인 창에서 **예**를 누르세요.
PhoneDeck의 인증서로 서명되지 않은 파일은 설치하지 않습니다. 1.3.0 이하에서는 새 파일을 직접 받아 설치하세요.

### 안전하게 쓰기

- QR에는 연결 열쇠가 들어 있습니다. **QR 사진을 다른 사람에게 보내지 마세요.**
- 연결 숫자는 2분 동안 한 번만 쓸 수 있고, 5번 틀리면 무효가 됩니다. 숫자와 연결 열쇠는 네트워크에 그대로 드러나지 않습니다.
  하지만 연결한 뒤의 화면과 입력 내용은 암호화되지 않습니다.
- 휴대폰의 PhoneDeck으로 비밀번호나 카드 번호를 입력하지 마세요.
- QR이 유출됐거나 휴대폰을 잃어버렸다면 "연결" 화면에서 **연결 초기화**를 누르세요. 모든 휴대폰의 연결이 끊깁니다.
- 공유기에서 PhoneDeck의 포트(8787)를 외부에 열지 마세요.
- 집 밖에서는 메뉴 막대(윈도우는 작업 표시줄 오른쪽)에서 PhoneDeck을 종료하세요.

### 개인정보

운영하는 서버가 없으며, 사용 기록을 수집하지 않습니다.
앱은 새 버전을 확인하기 위해 켤 때와 하루에 한 번 GitHub에 접속합니다. 버튼 설정이나 연결 정보는 보내지 않지만, 다른 웹사이트와 마찬가지로 GitHub이 IP 주소를 알 수 있습니다. "업데이트" 화면에서 끌 수 있습니다.

버튼 설정과 연결 열쇠는 사용자의 컴퓨터에만 저장됩니다(맥 `~/Library/Application Support/PhoneDeck`, 윈도우 `%APPDATA%\PhoneDeck`).
윈도우에서 앱을 지워도 이 폴더는 남습니다. 필요 없으면 직접 지우세요.

### 참고

- 아이폰에서는 진동 세기를 바꿀 수 없고, 페이지를 넘길 때는 진동이 없습니다. Safari의 제한입니다.
- 밝기를 조절할 수 없는 모니터는 화면 색을 어둡게 합니다. PhoneDeck을 끄면 원래대로 돌아옵니다.

### 직접 만들기

맥용을 만들려면 Xcode가 필요합니다.

```bash
swift test
scripts/make-signing-cert.sh   # 처음 한 번
scripts/build-app.sh
scripts/build-dmg.sh
```

윈도우용 설치 파일도 맥에서 만듭니다. .NET SDK 10 이상과 `makensis`가 필요합니다.

```bash
scripts/build-windows.sh
```

### 아이콘

Solar(480 Design, CC BY 4.0), Pixelarticons, withicons Sticker, Vadivam(MIT)을 사용합니다.
자세한 내용은 [LICENSE-ICONS.md](Resources/LICENSE-ICONS.md)에 있습니다.

### 만든 사람

인스타그램: [@groovy_jimin](https://www.instagram.com/groovy_jimin/)

## English

PhoneDeck turns your phone into a button deck (like a Stream Deck) for your Mac or Windows PC, and lets you view and control the computer's screen from the phone.
Nothing is installed on the phone. Scan a QR code or enter 6 digits, and it opens in the browser.

The app itself is currently in Korean only. The Korean labels you need are shown below.

> [!WARNING]
> **For home Wi-Fi only.** Traffic between the phone and the computer is **not encrypted.**
> Do not run it on Wi-Fi shared with other people, such as in a cafe, school, office or hotel.
> Someone on the same network could see your screen and what you type, or take over the connection and control the computer.

### Features

- Buttons for opening apps, keyboard shortcuts, websites, media playback, volume and screen brightness
- On a Mac, also Shortcuts, Mission Control and switching between desktops
- A dial that appears when you hold a volume or brightness button
- A list of what is playing when you hold the play/pause button; tap one to pause only that, tap it again to play it
- Configurable rows and columns, colors (HEX), icons, background and button names
- Tapping, scrolling, zooming and typing on the computer's screen from the phone

### Requirements

- A Mac with macOS 14 or later (Apple silicon or Intel), or a 64-bit Windows 10 or 11 PC
- An iPhone or Android phone on Wi-Fi from the same router as the computer (the computer may use a cable)

The iPhone was tested in a simulator. No physical Android device has been tested yet.
The Windows version was tested on Windows Server 2025: installing, connecting, viewing the screen, tapping, typing, updating and uninstalling.
The list of what is playing was tested only with stand-in players.
Ordinary Windows 10 and 11 PCs, volume control and the brightness of a real monitor have not been tested yet.

### Install on a Mac

1. Download `PhoneDeck-<version>.dmg` from the [download page](https://github.com/groovyjimin/PhoneDeck/releases/latest) and open it.
2. Drag PhoneDeck to the Applications folder and open it.
3. The app is not from a developer registered with Apple, so macOS blocks it the first time.
   Go to **System Settings → Privacy & Security** and click **Open Anyway**.
4. Allow two permissions on PhoneDeck's "연결" (Connect) screen.
   - **Accessibility**: shortcuts, tapping and typing
   - **Screen Recording**: showing the Mac's screen on the phone
5. Scan the QR code with the phone's camera. If that is difficult, click **숫자로 연결** (Connect with digits), then enter the address and the 6 digits in the phone's browser. Use "Add to Home Screen" to open it like an app.

   Browsers on Android and PCs go full screen at the first tap. In Safari on an iPhone, open PhoneDeck from the "Add to Home Screen" icon to hide the address bar. When a Mac permission is missing, the phone shows **허용하기** (Allow), which opens the right setting on the Mac.

### The list of what is playing on a Mac

Hold the play/pause button to see what is playing. It requires macOS 14.2 or later.

- The first time for each app, tap **허용하기** (Allow), then allow it in the window that appears on the Mac.
- In browsers based on Chrome, turn on **View → Developer → Allow JavaScript from Apple Events** yourself. In Safari, it is **Settings → Developer → Allow JavaScript from Apple Events**.
  While it is on, other apps that are allowed to control that browser can also control its web pages. Leave it off if you do not want that.
- Only Safari, browsers based on Chrome, Music, TV, Spotify and QuickTime can be paused separately. Other apps are only shown in the list.

### Install on Windows

1. Download `PhoneDeck-<version>-windows.exe` from the [download page](https://github.com/groovyjimin/PhoneDeck/releases/latest) and run it.
2. The app has no signature that Windows recognizes, so "Windows protected your PC" may appear. Click **More info → Run anyway**.
3. The installer asks for administrator permission. It adds PhoneDeck to the firewall so that only phones on the same router can connect.
4. Scan the QR code on the "연결" (Connect) screen or click **숫자로 연결** (Connect with digits). PhoneDeck keeps running at the right end of the taskbar after you close the window.

Programs running as administrator cannot be tapped or typed into from the phone. This is a Windows restriction.

### Updates

When a new version is released, the app shows "새 버전이 있어요" (A new version is available). Click **업데이트** (Update) to download, install and restart.
Your buttons and phone connections are kept. On Windows, click **Yes** when asked for administrator permission.
Files not signed with PhoneDeck's certificate are not installed. If you use 1.3.0 or earlier, download and install the new file yourself.

### Staying safe

- The QR code contains the connection key. **Do not send a picture of it to anyone.**
- The digits work once, within 2 minutes, and stop working after 5 wrong attempts. Neither the digits nor the key is sent over the network in readable form.
  However, the screen and what you type after connecting are not encrypted.
- Do not type passwords or card numbers through PhoneDeck on the phone.
- If the QR code leaks or you lose a phone, click **연결 초기화** (Reset connections) on the "연결" (Connect) screen. This disconnects every phone.
- Do not open PhoneDeck's port (8787) to the internet on your router.
- Away from home, quit PhoneDeck from the menu bar (on Windows, the right end of the taskbar).

### Privacy

There is no PhoneDeck server, and no usage data is collected.
The app contacts GitHub when it starts and once a day to check for a new version. It does not send your buttons or connection details, but GitHub can see your IP address, as any website can. You can turn this off on the "업데이트" (Update) screen.

Your buttons and the connection key are stored only on your computer (Mac: `~/Library/Application Support/PhoneDeck`, Windows: `%APPDATA%\PhoneDeck`).
Uninstalling on Windows leaves this folder in place. Delete it yourself if you do not need it.

### Notes

- On an iPhone, the vibration strength cannot be changed, and turning pages does not vibrate. These are Safari restrictions.
- If a monitor's brightness cannot be controlled, PhoneDeck darkens the picture instead. It returns to normal when you quit PhoneDeck.

### Building it yourself

The Mac version requires Xcode.

```bash
swift test
scripts/make-signing-cert.sh   # first time only
scripts/build-app.sh
scripts/build-dmg.sh
```

The Windows installer is also built on a Mac. It requires .NET SDK 10 or later and `makensis`.

```bash
scripts/build-windows.sh
```

### Icons

PhoneDeck uses Solar (480 Design, CC BY 4.0), Pixelarticons, withicons Sticker and Vadivam (MIT).
See [LICENSE-ICONS.md](Resources/LICENSE-ICONS.md) for details.

### Made by

Instagram: [@groovy_jimin](https://www.instagram.com/groovy_jimin/)
