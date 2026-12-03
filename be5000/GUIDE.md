# Xiaomi BE5000 → OpenWrt 설치 가이드

> 기준일 2026-12-03. 출처: <https://github.com/pabragin/xiaomi-be5000-openwrt> (README, docs/en/install-ssh.md), OpenWrt PR [#23960](https://github.com/openwrt/openwrt/pull/23960)

## 0. 먼저 알아야 할 것 (중요)

| 항목 | 내용 |
|---|---|
| **공식 지원 여부** | **아님.** OpenWrt 공식 릴리스·스냅샷·firmware-selector 어디에도 없음. 업스트림 PR #23960은 아직 머지되지 않음(open). |
| 실제 설치 경로 | 커뮤니티 빌드 **pabragin/xiaomi-be5000-openwrt**: 부트로더(BL2/BL31/U-Boot) 교체 + OpenWrt SNAPSHOT(Linux 6.18) 기반 자체 빌드 |
| 하드웨어 | Airoha **AN7563PT** (Cortex-A53 x2, AArch32 모드, NEON/AES 없음), DDR3 512MB, SPI-NAND 128MB, Wi-Fi MT7992 (5GHz 3x3 160MHz / 2.4GHz 2x2), 2.5G WAN + 1G LAN x3 |
| 위험도 | **높음.** 부트로더를 덮어쓰고 factory `bdata`/`Factory` 파티션도 덮어씀. 쓰는 중 전원이 끊기면 UART로만 복구 가능 |
| 순정 복귀 | 설치 스크립트가 만든 **전체 백업이 있어야만** 가능, UART 필요, 저자도 미검증 |
| 패키지/업데이트 | `apk` (opkg 아님). 커널 모듈은 pabragin 피드에서. 공식 `owut`/Attended Sysupgrade는 사용 불가 → 업데이트는 그 저장소 릴리스로 `sysupgrade` |

준비물: Git for Windows(Git Bash 포함, 이 PC의 WSL은 지금 동작하지 않음), LAN 케이블, **USB-UART 3.3V 어댑터(보험용, 강력 권장)**

## 1. 순정 펌웨어 root SSH 확보

xmir-patcher를 사용함(BE5000 지원): <https://github.com/openwrt-xiaomi/xmir-patcher>

1. 공유기를 초기화하고 순정 웹(192.168.31.1)에서 관리자 비밀번호를 설정
2. xmir-patcher 실행: `run.bat` (Windows) → 공유기 IP와 비밀번호 입력 → 메뉴에서 **"Connect to device (install exploit)"**
3. 확인: `ssh root@192.168.31.1` 접속 성공

> 펌웨어 버전에 따라 익스플로잇이 막혀 있을 수 있음(버전별 지원 여부는 이번 조사에서 확인하지 못함). 실패하면 xmir-patcher 이슈와 4PDA 스레드에서 다운그레이드 방법을 확인할 것. 공식 업데이트는 자동 업데이트를 꺼서 막아 둘 것.

## 2. 설치 (부트로더 + 캘리브레이션 이동)

PC를 **1G LAN 포트**에 유선으로 연결(2.5G 포트 아님). Git Bash에서:

```sh
git clone https://github.com/pabragin/xiaomi-be5000-openwrt && cd xiaomi-be5000-openwrt
sh install.sh root@192.168.31.1 full     # full = VPN/zapret 포함 이미지, plain = 기본
```

스크립트가 하는 일, 그리고 확인할 것:

| 단계 | 스크립트 동작 | 확인할 것 |
|---|---|---|
| 1 | NAND 칩·파티션 검사 | `SUPPORTED`가 나와야 함. **`NOT SUPPORTED`/`NOT IDENTIFIED`면 중단.** (W25N01KV 칩은 xinyooo/X-WRT 부트로더를 쓰면 벽돌, 이 저장소 부트로더만 지원) |
| 2 | 전체 플래시 백업 → `be5000-backup-<날짜>/` | **이 폴더를 다른 곳 2군데 이상에 복사해 둘 것.** MAC, Wi-Fi 캘리브레이션, 시리얼이 들어 있음 → 외부 공개 금지 |
| 3 | `YES` 입력 → 캘리브레이션 이동 + 부트로더 기록 | `written and verified`가 나올 때까지 **전원·케이블 절대 건드리지 않기** |
| 4 | 재부팅 | |

수동으로 한 단계씩 하려면 저장소의 `docs/en/install-ssh.md`를 따름(`be5000-install.sh check / nand / calibration / bootloader`).

## 3. OpenWrt 이미지 올리기 (U-Boot 웹 failsafe)

1. PC 유선 IP를 수동으로 설정: `192.168.1.10` / `255.255.255.0`
2. 최신 브라우저로 `http://192.168.1.1` 접속 → 2단계에서 받은 이미지 선택
   - `firmware/openwrt/openwrt-airoha-an7563-xiaomi_be5000-full-squashfs-sysupgrade.bin` (또는 plain)
3. **Upload** → 크기 확인 → **Proceed** → **5분 대기(전원 차단 금지)**
4. PC를 다시 DHCP로 돌려 놓고 `http://192.168.1.1` 접속 → 비밀번호 설정

## 4. 첫 설정

```sh
ssh root@192.168.1.1
passwd
cat /sys/class/ieee80211/phy0/macaddress   # 라벨에 적힌 MAC이어야 함 (랜덤이면 캘리브레이션 실패)
```

- **Network → Wireless**: 국가 `KR`, SSID/비밀번호(WPA3-SAE 또는 WPA2/WPA3 mixed) 설정, 두 라디오 모두 **Enable** (기본값은 꺼짐)
- Wi-Fi 7 MLO: **Network → Advanced settings**
- 그다음 [`setup-router.sh`](setup-router.sh) 실행 (보안 기본값 + AdGuard Home + WireGuard), 자세한 내용은 [../README.md](../README.md)의 "보안·광고차단" 참고

## 5. 알려진 제약

- 클라이언트 1대 기준 다운로드는 약 1.9Gbps가 한계(PCIe x1)
- NPU/PPE 오프로드는 기본으로 켜져 있음. **끄면** 라우터를 통과하는 큰 트래픽이 이더넷 엔진을 막아 재부팅될 수 있음 (`echo 0 > /sys/module/airoha_eth/parameters/reboot_on_wedge`로 재부팅만 끌 수 있음)
- 라우터 자체 VPN 속도: AmneziaWG 약 210~250Mbps, Xray 약 120~137Mbps (CPU에 AES가 없음). WireGuard 서버도 비슷한 수준으로 예상
- 20261129 이전 릴리스에서 업그레이드할 때 재부팅이 멈출 수 있음 → 전원을 뺐다 다시 꽂으면 됨
- 20261018 이전 릴리스에서는 반드시 **20261018을 거쳐서** 최신으로 올릴 것(설정 파티션 이동 때문)
- `sysupgrade`는 설정은 유지하지만 **추가로 설치한 패키지는 지움** → 업그레이드 후 `setup-router.sh`의 `apk add` 부분을 다시 실행

## 6. 업데이트

```sh
curl -LO https://github.com/pabragin/xiaomi-be5000-openwrt/releases/latest/download/openwrt-airoha-an7563-xiaomi_be5000-full-squashfs-sysupgrade.bin
ssh root@192.168.1.1 'cat > /tmp/sysupgrade.bin' < openwrt-airoha-an7563-xiaomi_be5000-full-squashfs-sysupgrade.bin
ssh root@192.168.1.1 sysupgrade /tmp/sysupgrade.bin
```

## 7. 벽돌이 됐을 때 (UART)

증상: 네트워크에 아무 반응이 없음, UART 로그에 `PANIC at PC : 0x810017a9`

1. USB-UART 연결: GND–GND, TX↔RX, **VCC는 연결하지 않음**, 115200 8N1
2. `python3 scripts/pc/be5000-uart-recover.py COM3` (Windows는 COM 포트 번호 사용)
3. **GPIO0을 GND에 쇼트**한 채로 전원 ON → 스크립트가 XMODEM 2단계 + 부트로더 기록 → GPIO0 해제
4. 패드 위치 사진: 저장소의 `docs/en/recovery-uart.md#where-gpio0-is`
5. U-Boot 웹 failsafe만 필요할 때: 리셋 버튼을 누른 채 전원 ON → `http://192.168.1.1`

순정 복귀: README의 "Back to Xiaomi" 절차(UART 콘솔에서 `tftpboot` → `mtd erase/write spi-nand0`로 백업한 파티션을 오프셋 기준으로 복원하고 부트로더 mtd0은 마지막에 기록). 미검증 절차임.
