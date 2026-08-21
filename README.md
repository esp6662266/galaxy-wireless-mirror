# Galaxy Wireless Mirror 1.1.1

Galaxy Fold6 화면을 Wi-Fi로 Mac에 표시하고 제어하는 독립형 macOS 앱입니다. 기존 USB 자동 미러링 시스템이 설치된 Mac에서는 무선 연결 중 USB 자동 실행을 잠시 멈추고 종료 시 자동 복귀합니다.

Apple Silicon과 Intel Mac을 모두 지원하는 자가 포함형 앱입니다. Release DMG에는 ADB와 scrcpy 4.1이 포함되어 Homebrew를 따로 설치할 필요가 없습니다.

## 가장 쉬운 설치

1. GitHub Releases에서 `Galaxy-Wireless-Mirror-v1.1.1.dmg`를 받습니다.
2. DMG를 열고 `간편 설치.command`를 우클릭한 뒤 `열기`를 누릅니다.
3. 설치가 끝나면 앱이 자동으로 실행됩니다.

일반적인 앱 설치처럼 `Galaxy Wireless Mirror.app`을 `Applications`에 직접 끌어 놓아도 됩니다. 이 경우 최초 실행은 앱을 우클릭하고 `열기`를 선택하세요.

> 이 배포본은 Apple Developer ID로 공증되지 않은 오픈소스 개인 배포본입니다. Apple 공증 인증서가 없기 때문에 최초 실행 경고를 완전히 없앨 수는 없습니다. `간편 설치.command`는 선택한 앱 한 개의 격리 속성만 해제하고 임시 서명한 뒤 실행합니다.

## 최초 한 번만 설정

1. Fold6와 Mac을 같은 Wi-Fi에 연결합니다.
2. Fold6의 `개발자 옵션 > 무선 디버깅`을 켭니다.
3. `페어링 코드로 기기 페어링`을 열고 표시된 주소와 6자리 코드를 앱의 `새 기기 무선 페어링`에 입력합니다.

4. 앱의 `무선 미러링 시작` 버튼을 누릅니다.

## 무선 화질과 입력

앱 화면의 화질 선택 메뉴에서 아래 5개 프로필을 바로 선택할 수 있습니다. 기존 `미러링 모드` 앱에서 선택한 프로필도 함께 인식합니다.

- 균형: 60FPS · 1920 · 12Mbps · 20ms
- 최고 화질: 60FPS · 2400 · 20Mbps · 20ms
- 초저지연: 60FPS · 1440 · 8Mbps · 영상 버퍼 없음
- 120FPS 성능: 120FPS · 1600 · 12Mbps · 10ms
- 저부하: 45FPS · 1280 · 6Mbps · 30ms

모든 무선 프로필에 UHID 한글 키보드, RAW 오디오, Metal 렌더링, Qualcomm H.264 하드웨어 인코더가 적용됩니다. RAW 오디오는 무선 지터에 견디도록 80ms 버퍼를 사용합니다. 오디오는 `playback + audio-dup` 방식으로 캡처하므로 미러링 중에도 Fold6 스피커 출력이 유지됩니다. 실행 중 프로필을 바꾼 경우 무선 미러링을 종료한 뒤 다시 시작하면 새 설정이 적용됩니다.

앱은 mDNS로 페어링된 기기를 찾고 실제 Android 하드웨어 일련번호가 등록된 Fold6와 일치하는지 확인합니다. USB와 Wi-Fi 연결이 동시에 보여도 USB 기기를 잘못 선택하지 않습니다.

mDNS 무선 디버깅 포트가 열리지 않는 경우에는 USB로 연결된 Fold6의 현재 Wi-Fi 주소를 읽고 `adb tcpip 5555`를 보조 연결 방식으로 사용합니다. 한 번 준비된 뒤에는 Fold6가 재부팅되기 전까지 USB를 빼도 같은 Wi-Fi에서 다시 연결할 수 있습니다.

## 로컬 앱 빌드

```sh
chmod +x build-app.sh
./build-app.sh
```

## 자가 포함형 DMG 빌드

```sh
chmod +x build-release.sh Distribution/Install.command
./build-release.sh
```

빌드 스크립트는 공식 scrcpy 4.1 macOS 아카이브를 내려받아 고정된 SHA-256으로 검증한 뒤 ARM/Intel 런타임을 앱에 포함합니다. 앱은 포함된 ADB/scrcpy를 우선 사용하고 없으면 기존 시스템 설치본을 사용합니다. 로그는 `~/Library/Logs/galaxy-wireless-mirror.log`에 기록됩니다.

미러링 연결과 종료는 Fold6의 화면 켜짐·꺼짐 및 화면 자동 꺼짐 설정을 변경하지 않습니다. 화면 상태는 휴대폰에서 평소처럼 직접 관리할 수 있습니다. 다음 실행에서는 남아 있는 오프라인 ADB 연결을 제거한 뒤 자동으로 재연결합니다.
