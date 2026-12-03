# ipTIME NAS2dual → OpenWrt 25.12 (디스크 2개 인식) 가이드

## 0. 배경

| 항목 | 내용 |
|---|---|
| 공식 지원 | NAS1dual만 지원 (`mvebu/cortexa9`, Armada 385, RAM 2GB, SPI NOR 64MB). NAS2dual용 포트·DTS는 어디에도 없음 |
| NAS2dual 순정 펌웨어 | `nas2dual_1.3.06.pkg`를 분석한 결과 Linux 3.10.39 (Marvell LSP), DTB는 pkg 안에 없음 → **U-Boot가 DTB를 넘겨주는 구조로 추정** |
| 디스크 1개만 보이는 원인 | NAS1dual DTS는 `&ahci0`의 `sata-port@0` 하나만 정의함. 리눅스 `libahci_platform`은 자식 노드가 있으면 **노드가 없는 포트를 마스킹**하므로 2번 베이가 probe되지 않음. 2번 베이는 **`ahci0` 포트1** (실기 확인: ata2 link up, `ahci1` 포트0은 link down) |
| 해결 | NAS1dual DTS를 include하고 `ahci0` 포트1을 추가한 `armada-385-nas2dual.dts`로 커스텀 빌드 ([patch/](patch/)) |

> 2026-12-03 실기 확인: 두 디스크 모두 인식됨 (별도 전원 GPIO 불필요). 아직 확인하지 않은 것: LED·버튼이 NAS1dual과 같은지.

## 1. 하드웨어 확인 결과 (2026-12-03, 실기)

| 항목 | 결과 |
|---|---|
| 2번 베이 | `ahci0` 포트1 (`ahci1` 포트0은 link down → DTS에서 제외) |
| 팬 | `gpio-fan` (GPIO 25, 50) 3단계 0/1/2. 92mm 팬과 CPU 쪽 소형 팬 모두 같은 신호로 속도가 바뀜. 회전수(타코) 입력은 없음 |
| 온도 센서 | CPU `f10e4078.thermal`, 디스크 `drivetemp` (SMART), PHY 2개. 순정 펌웨어보다 CPU 온도가 높게 나오는 것은 정상 (실온보다 낮을 수 없음) |
| 플래시 | `kernel` 6MB + `rootfs` + `rootfs_data`(jffs2, 약 52MB, 설정 저장) |

## 2. 빌드

이 PC의 WSL2는 현재 **가상화가 꺼져 있어 실행되지 않음** (`HCS_E_HYPERV_NOT_INSTALLED`). 아래 둘 중 하나를 고른다.

**A. GitHub Actions (PC 설정 변경 없음, 권장)**
1. 이 폴더를 GitHub 저장소로 push (public이면 Actions가 무료, private은 월 2,000분까지 무료)
2. Actions → `build-nas2dual` → Run workflow (tag를 비우면 최신 v25.12.x)
3. 약 1시간 반 뒤(ccache 덕분에 두 번째부터 더 빠름) 저장소 **Releases**의 `nas2dual-v25.12.x`에서 이미지와 `kmods.tar.gz`를 받음
4. 이후로는 **매일 03:00(KST)에 새 25.12 태그가 나왔는지 확인**하고, 새 태그면 자동으로 빌드해 Release로 올림 → 받아서 3단계(sysupgrade)대로 설치

**B. WSL2 로컬 빌드**
1. BIOS에서 Intel VT-x / AMD SVM 켜기
2. 관리자 PowerShell: `wsl.exe --install --no-distribution` → 재부팅
3. WSL에서 `bash /mnt/c/<이 폴더 경로>/nas2dual/patch/build.sh` (소스 트리는 `~/owrt-nas2dual`에 받음, 디스크 여유 약 40GB 필요)

`build.sh`가 하는 일 (태그 `v25.12.6` 기준):
1. `armada-385-nas2dual.dts`를 `target/linux/mvebu/files/arch/arm/boot/dts/marvell/`에 복사
2. `image/cortexa9.mk`에 `Device/iptime_nas2dual` 추가. NAS1dual 정의를 상속하되 펌웨어 헤더 모델명은 `nas2dual`로 쓴다 (순정 웹 UI가 다른 모델명을 "잘못된 펌웨어"로 거부함). 헤더 도구 `iptime-naspkg`는 nas1/nas1dual만 알아서 `tools/firmware-utils`에 모델 한 줄을 추가하는 패치를 넣는다 (체크섬은 모델명 길이에만 의존). `SUPPORTED_DEVICES += iptime,nas1dual`로 NAS1dual 설치본에서도 sysupgrade 가능
3. `02_network`, `lib/upgrade/platform.sh`에 `iptime,nas2dual` 케이스 추가 (NAS1dual과 동일)
4. `config.seed` 적용 → `make defconfig` → 시드의 선택/제외가 그대로 적용됐는지 검사 → 빌드 → 두 이미지 헤더가 `nas2dual`인지 검사

**순정 이미지를 직접 수정하는 일반 원리**(다른 기기에도 똑같이 적용됨):
- 하드웨어 기술은 `target/linux/<target>/files*/arch/*/boot/dts/` 아래 DTS
- 이미지 형식과 기기 정의는 `target/linux/<target>/image/*.mk`의 `define Device/...`
- 보드별 네트워크·LED는 `target/linux/<target>/*/base-files/etc/board.d/`
- 업그레이드 방식은 `.../lib/upgrade/platform.sh`
- 패키지 선택은 `make menuconfig`로 하거나 `.config` 시드를 쓰고 `make defconfig`
- **커스텀 커널로 빌드하면 공식 저장소의 kmod는 설치할 수 없음**(커널 해시가 다름) → `CONFIG_ALL_KMODS=y`로 kmod를 전부 로컬 저장소로 빌드해 둠

## 3. 설치

**순정 펌웨어에서 처음 설치**
1. 순정 웹 UI의 수동 펌웨어 업데이트에 `...iptime_nas2dual-initramfs-kernel.bin`을 올린다
   - 순정 UI는 이 파일을 **플래시에 기록**한다. 순정 커널은 지워지고, 재부팅해도 순정으로 돌아가지 않는다 (RAM에서 OpenWrt가 다시 뜸)
   - OpenWrt는 DHCP로 주소를 받는다 (`ssh root@<NAS-IP>`, 처음엔 비밀번호 없음)
2. 확인: `cat /tmp/sysinfo/board_name` → `iptime,nas2dual`, `ls /sys/block` → `sda sdb`, `nslookup openwrt.org`
3. sysupgrade로 나머지 플래시에 설치:
   ```sh
   scp -O openwrt-mvebu-cortexa9-iptime_nas2dual-squashfs-sysupgrade.bin root@<NAS-IP>:/tmp/sysupgrade.bin
   ssh root@<NAS-IP> 'sysupgrade -T /tmp/sysupgrade.bin && sysupgrade -n /tmp/sysupgrade.bin'
   ```
   - `Command failed: ubus call system sysupgrade ... (Connection failed)`는 정상 (기록이 시작되며 연결이 끊김)
   - 첫 부팅에서 설정 영역(jffs2)을 지우는 데 약 4분 걸린다. 그동안은 RAM에 설정이 저장되고, 끝나면 플래시로 넘어간다. `failed to sync jffs2 overlay` 로그는 무해함 (설정이 재부팅 후 유지되는 것 확인)

**업데이트** (새 Release가 나왔을 때): 위 3번과 같되 `-n`을 빼면 설정이 유지된다. `setup-nas.sh`가 만든 팬 제어 파일은 `/etc/sysupgrade.conf`에 등록되어 함께 유지됨.

**문제가 생겼을 때**: 부팅이 안 되면 UART(J11, 115200 8N1, 핀 순서 3V3/TXD/RXD/GND, **3V3는 연결하지 않음**)로 U-Boot에 들어가서 복구. 순정 펌웨어 복귀 방법은 확인하지 않았음.

## 4. 디스크 준비 (따로 쓰는 디스크 2개, ext4, 레이블 `disk1`/`disk2`)

레이블로 마운트하므로 베이 순서나 sda/sdb 이름이 바뀌어도 같은 경로(`/mnt/disk1`, `/mnt/disk2`)에 붙는다. ext4를 쓰는 이유: 리눅스 권한·소유자 유지(SMB 계정, 서버 프로그램), 정전 후 NAS에서 바로 검사·복구 가능 (OpenWrt에는 제대로 된 NTFS 복구 도구가 없음).

먼저 대상을 확인한다 (아무것도 바꾸지 않음): `block info`

| 디스크 상태 | 할 일 |
|---|---|
| 데이터가 있는 ext4 | **포맷하지 않고 레이블만**: `apk add tune2fs && tune2fs -L disk1 /dev/sdX1`. 순정 펌웨어가 쓰던 파일은 소유자가 7001이므로 `chown -R nas:users /mnt/disk1/<폴더>` (내용은 그대로, 소유자만 바뀜) |
| 데이터가 있는 NTFS/exFAT | 포맷하지 말 것. 다른 디스크로 데이터를 옮긴 뒤 포맷하거나, 그대로 마운트해서 씀 (권한 기능 없음) |
| 비어 있는 디스크 | **포맷하면 모두 지워짐.** `mkfs.ext4 -L disk2 /dev/sdX1` (파티션이 없으면 `apk add fdisk`로 GPT 파티션 하나를 먼저 만든다) |

**디스크 교체**
1. `ssh root@<NAS-IP> poweroff` → 불이 꺼지면 전원 케이블을 뽑고 교체 (베이가 케이스 안쪽이라 핫스왑은 권하지 않음)
2. 전원을 켜고 `block info`로 새 디스크 확인 → 위 표대로 레이블 지정
3. `setup-nas.sh`를 다시 실행 (공유·스핀다운을 현재 디스크 기준으로 다시 만든다. 설정·계정·팬 임계값은 유지)

**디스크 간 복사** (NAS 안에서 직접, 네트워크보다 빠름. 중간에 끊겨도 이어서 됨):
```sh
apk add rsync
rsync -aH --info=progress2 /mnt/disk1/ /mnt/disk2/
```

## 5. 초기 설정 스크립트

```sh
scp -O setup-nas.sh root@<NAS-IP>:/tmp/
ssh root@<NAS-IP> sh /tmp/setup-nas.sh        # 계정 이름 변경: SMB_USER=<이름> sh /tmp/setup-nas.sh
ssh -t root@<NAS-IP> ksmbd.adduser -a nas    # SMB 비밀번호
ssh -t root@<NAS-IP> passwd                  # root 비밀번호 (LuCI, SSH)
```

**SSH 키 등록 후 비밀번호 로그인 끄기** (root 비밀번호를 정하면 키 없이는 자동화 작업을 할 수 없음):
```sh
ssh-keygen -t ed25519                                                   # PC에서, 키가 없을 때만
cat ~/.ssh/id_ed25519.pub | ssh root@<NAS-IP> "cat >> /etc/dropbear/authorized_keys"
ssh root@<NAS-IP> sh /tmp/setup-nas.sh                                  # 키가 있으면 SSH 비밀번호 로그인을 끔
```
다른 기기의 키는 LuCI → System → Administration → SSH-Keys에서 추가한다. LuCI는 계속 root 비밀번호로 로그인.

| 하는 일 | 패키지 |
|---|---|
| 시간대 KST, SSH는 LAN에서만, LuCI는 HTTPS로 강제 | `luci-ssl` (이미지에 포함) |
| 레이블 기반 자동 마운트 `/mnt/disk1`, `/mnt/disk2` | `block-mount` (이미지에 포함) |
| SMB 공유 `\\nas2dual\disk1`, `disk2` (LAN 전용) | `ksmbd-server`, `luci-app-ksmbd` (이미지에 포함, 커널 SMB 서버: 가볍고 빠름) |
| Windows에서 이름(`nas2dual`)으로 찾기, 탐색기 "네트워크"에 표시 | `wsdd2` (이미지에 포함) |
| 20분 유휴 시 스핀다운 | `hd-idle`, `luci-app-hd-idle` (이미지에 포함) |
| 팬 속도 0/1/2 자동 조절 (HDD·CPU 온도, 히스테리시스 3°C. SSD와 스핀다운된 디스크는 읽지 않음) | 쉘 스크립트 `/usr/sbin/fancontrol` + procd 서비스. 임계값: `vi /etc/config/fancontrol && /etc/init.d/fancontrol restart`, 기록: `logread -e fancontrol` |

NAS는 공유기 뒤 LAN 클라이언트(기본값: `eth0 eth1` 브리지, DHCP)로 둔다. 공유기에서 **고정 DHCP 할당**을 해 줄 것.
Windows에서는 `\\nas2dual\disk1`(wsdd2가 이름에 응답) 또는 `\\<NAS-IP>\disk1`로 접속.
**랜선은 1개만 연결.** 두 포트가 브리지로 묶여 있어서 둘 다 공유기에 꽂으면 네트워크 루프가 생긴다 (본딩으로 묶어도 연결 하나는 1G를 넘지 않음).

## 6. 개인 서버 (Rust 바이너리, Docker 없음)

플래시가 64MB라 바이너리와 데이터는 디스크에 둔다.

1. 데스크탑에서 크로스컴파일: `cargo zigbuild --release --target armv7-unknown-linux-musleabihf` (또는 `cross build ...`). musl 정적 링크라 NAS에 라이브러리를 깔 필요가 없음
2. `/mnt/disk1/apps/<이름>/`에 복사하고 procd 서비스로 등록 (`/etc/init.d/<이름>`):
   ```sh
   #!/bin/sh /etc/rc.common
   START=99
   USE_PROCD=1
   start_service() {
   	procd_open_instance
   	procd_set_param command /mnt/disk1/apps/myserver/myserver --port 8080
   	procd_set_param respawn
   	procd_set_param stdout 1; procd_set_param stderr 1   # logread로 확인
   	procd_close_instance
   }
   ```
   `chmod +x /etc/init.d/<이름>; service <이름> enable; service <이름> start`
3. 외부(LAN)에서 접속하려면 포트를 열 필요 없음: NAS의 lan 존은 기본적으로 입력을 허용함. 인터넷에서 접속은 공유기 WireGuard를 거칠 것
4. 서버가 디스크에 계속 쓰면(로그, DB) 그 디스크는 스핀다운되지 않는다. 자주 쓰는 데이터는 한쪽 디스크에 몰아 둘 것

## 7. 많이 쓰는 추가 패키지

| 용도 | 패키지 |
|---|---|
| 디스크 상태 | `smartmontools` (포함), `smartctl -a /dev/sda` |
| 클라우드 동기화·백업 | `rclone` |
| 토렌트 | `transmission-daemon`, `luci-app-transmission` |
| 미디어 서버 | `minidlna`, `luci-app-minidlna` |
| 원격 접속 | 공유기의 WireGuard를 거쳐 들어오는 것을 권장. 또는 `tailscale` |
| 커널 모듈(`kmod-*`) | 공식 저장소의 kmod는 커널 해시가 달라 설치 불가 → 설치한 이미지와 같은 Release의 `kmods.tar.gz`를 `/mnt/disk1/owrt-kmods/`에 풀고 `echo /mnt/disk1/owrt-kmods/packages.adb > /etc/apk/repositories.d/local.list; apk update` 후 `apk add kmod-...` |
| 업그레이드 | 커스텀 빌드라서 `owut`/ASU는 쓸 수 없음 → 자동 빌드된 Release로 `sysupgrade`. 프로그램 패키지는 `apk upgrade` |
