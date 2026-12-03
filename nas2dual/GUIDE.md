# ipTIME NAS2dual → OpenWrt 25.12 (디스크 2개 인식) 가이드

## 0. 현재 상황과 원인 추정

| 항목 | 내용 |
|---|---|
| 공식 지원 | NAS1dual만 지원 (`mvebu/cortexa9`, Armada 385, RAM 2GB, SPI NOR 64MB). NAS2dual용 포트·DTS는 어디에도 없음 |
| NAS2dual 순정 펌웨어 | `nas2dual_1.3.06.pkg`를 분석한 결과 Linux 3.10.39 (Marvell LSP), DTB는 pkg 안에 없음 → **U-Boot가 DTB를 넘겨주는 구조로 추정** |
| 디스크 1개만 보이는 원인 | NAS1dual DTS는 `&ahci0`의 `sata-port@0` 하나만 정의함. 리눅스 `libahci_platform`은 자식 노드가 있으면 **노드가 없는 포트를 마스킹**하므로 2번 베이가 probe되지 않음. 2번 베이는 **`ahci0` 포트1** (실기 확인: ata2 link up, `ahci1` 포트0은 link down) |
| 해결 | NAS1dual DTS를 include하고 `ahci0` 포트1을 추가한 `armada-385-nas2dual.dts`로 커스텀 빌드 ([patch/](patch/)) |

> 2026-12-03 실기 확인: 두 디스크 모두 인식됨(별도 전원 GPIO 불필요). 아직 확인되지 않은 것: LED·버튼·팬 GPIO가 NAS1dual과 같은지.

## 1. 진단 (완료: 2번 베이 = ahci0 포트1. 다른 하드웨어를 확인할 때만 필요)

디스크 2개를 모두 꽂고:

```sh
scp -O diag.sh root@<NAS-IP>:/tmp/
ssh root@<NAS-IP> sh /tmp/diag.sh
scp -O root@<NAS-IP>:/tmp/nas2dual-diag.txt root@<NAS-IP>:'/tmp/mtd*.bin' .
pip install fdt && python find-dtb.py mtd*.bin    # U-Boot 안에 있는 순정 DTB 추출 (있는 경우)
```

결과 읽는 법:
- dmesg에 `masking port_map 0x3 -> 0x1` → 2번 베이는 **ahci0 포트1** (후보 A)
- `ahci0`가 `1 ports` / port_map 0x1이고 마스킹 메시지가 없음 → **ahci1** (후보 B)
- `pci` 항목에 SATA 컨트롤러(class `0x0106xx`)가 보임 → PCIe SATA 칩, DTS가 아니라 kmod 문제 (`kmod-ata-ahci` 등)
- `find-dtb.py`가 `.dts`를 뽑아냈다면 그 안의 `sata@a8000`/`sata@e0000`, gpio, regulator를 그대로 보면 됨 ← **가장 확실한 근거**

결과 파일을 공유해 주면 DTS를 확정해 줄 수 있음(쓰지 않는 후보는 지우기).

## 2. 빌드

이 PC의 WSL2는 현재 **가상화가 꺼져 있어 실행되지 않음** (`HCS_E_HYPERV_NOT_INSTALLED`). 아래 둘 중 하나를 고른다.

**A. GitHub Actions (PC 설정 변경 없음, 권장)**
1. 이 폴더를 GitHub 저장소로 push (public이면 Actions가 무료, private은 월 2,000분까지 무료)
2. Actions → `build-nas2dual` → Run workflow (tag를 비우면 최신 v25.12.x)
3. 2~4시간 뒤 저장소 **Releases**의 `nas2dual-v25.12.x`에서 이미지와 `kmods.tar.gz`를 받음
4. 이후로는 **매일 03:00(KST)에 새 25.12 태그가 나왔는지 확인**하고, 새 태그면 자동으로 빌드해 Release로 올림 → 받아서 3단계(sysupgrade)대로 설치

**B. WSL2 로컬 빌드**
1. BIOS에서 Intel VT-x / AMD SVM 켜기
2. 관리자 PowerShell: `wsl.exe --install --no-distribution` → 재부팅
3. WSL에서 `bash /mnt/c/<이 폴더 경로>/nas2dual/patch/build.sh` (소스 트리는 `~/owrt-nas2dual`에 받음, 디스크 여유 약 40GB 필요)

`build.sh`가 하는 일 (태그 `v25.12.6` 기준):
1. `armada-385-nas2dual.dts`를 `target/linux/mvebu/files/arch/arm/boot/dts/marvell/`에 복사
2. `image/cortexa9.mk`에 `Device/iptime_nas2dual` 추가. NAS1dual 정의를 상속하고, 커널 헤더는 이미 부팅이 확인된 `iptime-naspkg nas1dual`을 그대로 쓰며, `SUPPORTED_DEVICES += iptime,nas1dual`로 현재 설치본에서 바로 sysupgrade 가능
3. `02_network`, `lib/upgrade/platform.sh`에 `iptime,nas2dual` 케이스 추가 (NAS1dual과 동일)
4. `config.seed` 적용 → `make defconfig` → 빌드

**순정 이미지를 직접 수정하는 일반 원리**(다른 기기에도 똑같이 적용됨):
- 하드웨어 기술은 `target/linux/<target>/files*/arch/*/boot/dts/` 아래 DTS
- 이미지 형식과 기기 정의는 `target/linux/<target>/image/*.mk`의 `define Device/...`
- 보드별 네트워크·LED는 `target/linux/<target>/*/base-files/etc/board.d/`
- 업그레이드 방식은 `.../lib/upgrade/platform.sh`
- 패키지 선택은 `make menuconfig`로 하거나 `.config` 시드를 쓰고 `make defconfig`
- **커스텀 커널로 빌드하면 공식 저장소의 kmod는 설치할 수 없음**(커널 해시가 다름) → `CONFIG_ALL_KMODS=y`로 kmod를 전부 로컬 저장소로 빌드해 둠

## 3. 설치 (sysupgrade)

**순정 펌웨어(rainNAS 웹 UI)에서 처음 설치할 때**: NAS1dual을 처음 올렸을 때와 같은 방법이다. 순정 웹 UI의 펌웨어 업그레이드에 `...iptime_nas2dual-initramfs-kernel.bin`을 올린다 → 재부팅되면 RAM에서 OpenWrt가 뜬다(DHCP 주소, `ssh root@<새 IP>`) → 아래 sysupgrade로 플래시에 설치.

이미 OpenWrt(NAS1dual)가 돌고 있으면 바로 그 위에 올린다:

```sh
scp -O openwrt-25.12.6-mvebu-cortexa9-iptime_nas2dual-squashfs-sysupgrade.bin root@<NAS-IP>:/tmp/
ssh root@<NAS-IP> sysupgrade -n /tmp/openwrt-25.12.6-mvebu-cortexa9-iptime_nas2dual-squashfs-sysupgrade.bin
```
(`-n`: 설정 초기화. NAS1dual에서 쓰던 설정을 유지하려면 `-n`을 뺀다.)

확인: `cat /tmp/sysinfo/board_name` → `iptime,nas2dual`, `ls /sys/block` → `sda sdb`, `dmesg | grep -i 'SATA link up'` 두 줄.

**문제가 생겼을 때**: 이전 NAS1dual sysupgrade 이미지로 되돌림. 부팅이 안 되면 UART(J11, 115200 8N1, 핀 순서 3V3/TXD/RXD/GND, **3V3는 연결하지 않음**)로 U-Boot에 들어가서 복구. 순정 복귀는 NAS1dual 커밋 기준 "순정 이미지로 sysupgrade"(NAS2dual에서는 미검증).

## 4. 디스크 준비 (따로 쓰는 디스크 2개, ext4)

**포맷하면 데이터가 모두 지워짐.** 먼저 `ls -l /dev/sd*`와 `blkid`로 대상을 확인할 것.

```sh
apk add fdisk     # 또는 parted
fdisk /dev/sda    # g (GPT) → n (파티션 하나 전체) → w
fdisk /dev/sdb
mkfs.ext4 -L disk1 /dev/sda1
mkfs.ext4 -L disk2 /dev/sdb1
```
레이블(`disk1`, `disk2`)로 마운트하므로 sda/sdb 순서가 바뀌어도 상관없다.

## 5. 초기 설정 스크립트

```sh
scp -O setup-nas.sh root@<NAS-IP>:/tmp/
ssh root@<NAS-IP> sh /tmp/setup-nas.sh
ssh -t root@<NAS-IP> ksmbd.adduser -a nas    # SMB 비밀번호 설정
```

| 하는 일 | 패키지 |
|---|---|
| 시간대 KST, SSH는 LAN에서만, LuCI는 HTTPS로 강제 | `luci-ssl` (이미지에 포함) |
| 레이블 기반 자동 마운트 `/mnt/disk1`, `/mnt/disk2` | `block-mount` (이미지에 포함) |
| SMB 공유 `\\nas2dual\disk1`, `disk2` (LAN 전용) | `ksmbd-server`, `luci-app-ksmbd` (이미지에 포함, 커널 SMB 서버: 가볍고 빠름) |
| Windows에서 이름(`nas2dual`)으로 찾기, 탐색기 "네트워크"에 표시 | `wsdd2` (이미지에 포함) |
| 20분 유휴 시 스핀다운 | `hd-idle`, `luci-app-hd-idle` (이미지에 포함) |

NAS는 공유기 뒤 LAN 클라이언트(기본값: `eth0 eth1` 브리지, DHCP)로 둔다. 공유기에서 **고정 DHCP 할당**을 해 줄 것.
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
