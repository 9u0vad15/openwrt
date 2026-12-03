# OpenWrt: Xiaomi BE5000 (공유기) + ipTIME NAS2dual (NAS)

기준: 2026-12-03, OpenWrt 최신 안정판 **25.12.6** (패키지 관리자가 **apk**로 바뀜, 방화벽은 nftables/fw4)

```
인터넷 ─ BE5000 (라우터 / Wi-Fi 7 / AdGuard Home / WireGuard / zapret)
              └─ LAN ─ NAS2dual (SMB, 개인 서버)
```

| 파일 | 용도 |
|---|---|
| [be5000/GUIDE.md](be5000/GUIDE.md) | BE5000 설치, 주의사항, 복구 |
| [be5000/setup-router.sh](be5000/setup-router.sh) | 설치 후 실행: 보안 기본값 + AdGuard Home + WireGuard 서버 |
| [nas2dual/GUIDE.md](nas2dual/GUIDE.md) | 진단 → 커스텀 빌드 → 설치 → 디스크/서비스 |
| [nas2dual/diag.sh](nas2dual/diag.sh), [find-dtb.py](nas2dual/find-dtb.py) | 2번 베이 위치 확인, 순정 DTB 추출 |
| [nas2dual/patch/](nas2dual/patch/) | NAS2dual DTS, 빌드 스크립트, 패키지 시드 |
| [.github/workflows/build-nas2dual.yml](.github/workflows/build-nas2dual.yml) | GitHub Actions 빌드. 매일 새 25.12 태그를 확인해 자동으로 빌드하고 Release로 올림 |
| [.github/workflows/watch-upstream.yml](.github/workflows/watch-upstream.yml) | 매일 확인: BE5000 새 릴리스, PR #23960 머지, OpenWrt 새 메이저 버전 → 이슈를 만들어 알림 |
| [nas2dual/setup-nas.sh](nas2dual/setup-nas.sh) | 설치 후 실행: 마운트, SMB(ksmbd), hd-idle |

## 진행 순서

1. **NAS 진단**: 지금 설치된 NAS1dual 이미지에서 `diag.sh` 실행 → 결과로 DTS 확정
2. **NAS 빌드 → sysupgrade → setup-nas.sh**: 공유기와 상관없이 먼저 해도 됨
3. **BE5000**: UART 어댑터를 준비한 다음 설치 → `setup-router.sh` → zapret 설정

## opkg → apk 명령 대응

| opkg | apk (25.12) |
|---|---|
| `opkg update` | `apk update` |
| `opkg install X` | `apk add X` |
| `opkg remove X` | `apk del X` |
| `opkg list-installed` | `apk list -I` |
| `opkg list \| grep X` | `apk search X` |
| `opkg files X` | `apk info -L X` |

## 보안·광고차단 (BE5000)

### 기본 하드닝 (`setup-router.sh`가 처리)
- root 비밀번호 설정, SSH(dropbear)는 LAN에서만, SSH 키를 등록하면 비밀번호 로그인 끔
- LuCI는 HTTPS로 강제 (`luci-ssl`), WAN 쪽 입력은 기본값(REJECT) 유지, 포트포워딩 최소화
- UPnP(`miniupnpd`)는 끔: 내부 악성코드가 포트를 여는 통로가 됨
- 쓰지 않는 서비스 끄기, 펌웨어는 정기적으로 업데이트

### AdGuard Home (광고·추적 차단 + DoH/DoT)
`setup-router.sh`가 `adguardhome` + `luci-app-adguardhome`을 설치하고, dnsmasq를 **54번 포트로 옮겨 DHCP와 로컬 이름만** 맡긴다. 그다음 `http://192.168.1.1:3000` 마법사에서:
- DNS 리스닝: 모든 인터페이스, 포트 53 / 웹: 3000 (LuCI가 80/443을 씀)
- **Upstream DNS** (암호화): `https://dns.cloudflare.com/dns-query`, `https://dns.quad9.net/dns-query`, `tls://dns.google`
- **Private reverse DNS**: `127.0.0.1:54` (LAN 기기 이름 표시용), "Use private reverse DNS resolvers" 켜기
- **Bootstrap DNS**: `1.1.1.1`, `9.9.9.9`
- 필터: AdGuard DNS filter(기본) + **List-KR**(한국 광고, AdGuard 형식 URL은 <https://github.com/List-KR/List-KR> README에서 확인) + 필요하면 OISD small
- 플래시를 아끼려면: 쿼리 로그 보존 24시간, 통계 7일
- 주의: VPN 이미지에 들어 있는 `https-dns-proxy`는 **켜지 말 것** (AGH와 DNS 역할이 겹침)

### WireGuard 서버 (밖에서 집 네트워크로 접속)
```sh
ssh root@192.168.1.1 "WG_ENDPOINT=<DDNS 이름 또는 공인 IP> WG_PEERS='phone laptop' sh /tmp/setup-router.sh"
qrencode -t ansiutf8 < /etc/wireguard/clients/phone.conf   # 폰 WireGuard 앱으로 스캔
```
- `wg0` 10.9.0.1/24, UDP 51820, 별도 `vpn` 방화벽 존(LAN·WAN으로 forward 허용), 클라이언트 DNS = 라우터 → 밖에서도 광고 차단
- 공인 IP가 바뀌면 DDNS: `apk add luci-app-ddns ddns-scripts` (duckdns 등)
- 공유기가 이중 NAT(모뎀 뒤)라면 상위 장비에서 UDP 51820을 포워딩
- 속도: CPU에 AES/NEON이 없어서 약 200Mbps 수준

### DPI 우회: zapret / zapret2
- 용도: 국내 SNI 기반 HTTPS 차단(warning.or.kr) 같은 DPI 필터링을 패킷 조작으로 우회하는 도구. 이용약관과 법적 책임은 사용자 몫
- **zapret (v1)**: pabragin **full 이미지에 LuCI와 함께 들어 있음** (Services → Zapret). 이 기기에서 테스트된 경로라 **권장**
- **zapret2** (bol-van/zapret2): v1의 후속. `nfqws2` + Lua 전략 구조. OpenWrt 공식 피드에는 없음. 패키지는 remittor/zapret-openwrt 릴리스 쪽에서 나오지만, 25.12용 apk 빌드와 이 기기(airoha) 지원 여부는 **확인하지 못함**. v1이 안 될 때만 시도할 것
- 전략 찾기: 러시아용 프리셋을 그대로 쓰지 말고 **blockcheck**로 국내 회선에 맞는 전략을 찾는다
  ```sh
  # 라우터에서 (v1: /opt/zapret/blockcheck.sh, v2: /opt/zapret2/blockcheck2.sh)
  sh /opt/zapret/blockcheck.sh        # 테스트 도메인에는 실제로 차단되는 사이트를 넣음
  ```
  결과로 나온 nfqws 옵션을 LuCI Zapret의 strategy에 넣고, 필요한 도메인만 hostlist로 제한(전체 적용은 다른 사이트를 깨뜨릴 수 있음)
- 대안: `youtubeUnblock`, `byedpi` (pabragin 피드), 프록시 라우팅: `luci-app-podkop`(sing-box), Xray(full 이미지에 포함), AmneziaWG(DPI에 강한 WireGuard 변형, full 이미지에 포함)

### 추가로 많이 쓰는 것
| 용도 | 패키지 |
|---|---|
| 해외/스캐너 IP 차단 | `banip`, `luci-app-banip` |
| 버퍼블로트 개선 (게임·화상통화) | `sqm-scripts`, `luci-app-sqm` (cake, 실측 속도의 90~95%) |
| 트래픽·온도 그래프 | `luci-app-statistics` |
| 원격 접속 대안 | `tailscale` (설정이 쉬움, 외부 조정 서버를 신뢰해야 함) |
| Wake-on-LAN | `luci-app-wol` |

> BE5000은 커널이 커스텀 스냅샷이라 kmod가 필요한 패키지는 반드시 **pabragin 피드**에서 받아야 한다. 사용자 공간 패키지(adguardhome 등)는 OpenWrt 피드를 그대로 쓴다. `sysupgrade`를 하면 추가로 설치한 패키지는 지워지므로 `setup-router.sh`를 다시 실행한다(설정은 유지됨).
