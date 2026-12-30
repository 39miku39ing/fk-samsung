<div align="center">

# fk-samsung

[简体中文](README.md) | [English](README_EN.md) | [日本語](README_JA.md) | **한국어**

[![Release](https://img.shields.io/github/v/release/39miku39ing/fk-samsung?style=flat-square)](https://github.com/39miku39ing/fk-samsung/releases)
[![License: GPL-3.0](https://img.shields.io/github/license/39miku39ing/fk-samsung?style=flat-square)](LICENSE)

**삼성 Galaxy One UI 범용 발열 제한 해제 · 풀스피드 고속충전 · 크로스 커널 LKM 자동 어댑터 모듈 (WebUI)**

</div>

---

## 주요 기능

1. **기기별 Mercury 발열 테이블 동적 오프셋 (v1 / v2 지원)**
   - 설치 시 순정 `/vendor/etc/mercury*.json`을 자동 백업하고 Plan B(`-8°C` 밸런스) / Plan C(`-14°C` 풀 해제) 프리셋을 동적 생성하며, WebUI에서 재부팅 없이 전환 및 순정 복원이 가능합니다.
2. **크로스 커널 LKM 자동 생성 엔진 ([`lkm_autopatch/`](lkm_autopatch/))**
   - 주요 플래그십 프리빌드 `.ko` 9종 외에 오픈소스 Go + ARM64 어셈블리 자동 패치 엔진을 내장했습니다. OTA 이후에도 기기 내 `sec-battery.ko` 및 무선충전 드라이버를 분석해 유선 PPS 스텝 전류 해제(`dc_step_unlock.ko`)와 Qi2 MPP 무선충전 해제(`qi2_mpp_unlock.ko`) 모듈을 밀리초 단위로 안전하게 생성합니다(미지원 구조나 구형 비-GKI 커널은 안전 건너뜀).
3. **실제 배터리 서미스터 기반 46°C 하드 안전 차단**
   - 디바이스 트리 ADC 곡선과 IIO 실제 온도 노드를 자동 탐지하며, 안전 임계 온도(기본 `46.0°C`) 도달 시 즉시 모든 제어를 해제하고 복구 상태를 교차 검증(`recovery.sh`)합니다.
4. **One UI 통합 제어 & 고터치 샘플링 레이트 (TSP)**
   - SDHMS/SSRM, SIOP 100% 고정, GOS, 라이트 성능 모드, 고속충전 설정 안전 백업·복구 및 TSP 고터치 샘플링(화면 점등 펄스 유지)을 내장 WebUI에서 제어할 수 있습니다.

## 호환성 및 설치

- **루팅 환경**: Magisk / KernelSU / APatch / NoMount (S22~S26, Z Fold/Flip 등 GKI 5.15/6.1/6.6/6.12+ 삼성 Galaxy 전반; 비-GKI 구형 커널은 사용자 영역 기능만 안전 작동)
- [Releases](https://github.com/39miku39ing/fk-samsung/releases)에서 ZIP을 다운로드해 플래싱하거나 `./scripts/build.sh`로 소스에서 직접 빌드하세요.

## 라이선스

[GNU General Public License v3.0](LICENSE) (제작: @爱丽数码)
