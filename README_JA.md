<div align="center">

# fk-samsung

[简体中文](README.md) | [English](README_EN.md) | **日本語** | [한국어](README_KO.md)

[![Release](https://img.shields.io/github/v/release/39miku39ing/fk-samsung?style=flat-square)](https://github.com/39miku39ing/fk-samsung/releases)
[![License: GPL-3.0](https://img.shields.io/github/license/39miku39ing/fk-samsung?style=flat-square)](LICENSE)

**Samsung Galaxy One UI 汎用サーマル解除・フルスピード急速充電・クロスカーネル LKM 自動適応モジュール (WebUI)**

</div>

---

## 主な機能

1. **端末専用 Mercury サーマル動的オフセット（v1 / v2 対応）**
   - 導入時に純正 `/vendor/etc/mercury*.json` を自動バックアップし、Plan B（`-8°C` バランス）/ Plan C（`-14°C` フル解放）を動的生成。WebUI から再起動なしで切替・純正復元できます。
2. **クロスカーネル LKM 自動生成エンジン（[`lkm_autopatch/`](lkm_autopatch/)）**
   - 9 種のフラッグシップ向けプリビルド `.ko` に加え、Go + ARM64 アセンブリの自動パッチエンジンを内蔵。OTA 後の未対応カーネルでも実機の `sec-battery.ko` 等を解析し、有線 PPS ステップ電流制限解除（`dc_step_unlock.ko`）および Qi2 MPP ワイヤレス充電解放（`qi2_mpp_unlock.ko`）を安全に自動生成します（非 GKI カーネルや構造変更時は安全スキップ）。
3. **実バッテリーサーミスタ監視 & 46°C ハードリミット保護**
   - デバイスツリー ADC 曲線 + IIO 実温度ノードを自動検出し、設定温度（初期 46.0°C）超過時は即座に全制御を解除・検証（`recovery.sh`）します。
4. **One UI 各種スイッチ & 高タッチサンプリングレート（TSP）**
   - SDHMS/SSRM・SIOP 100% 固定・GOS・ライトモード・TSP 高サンプリングレート（画面点灯パルス維持）を WebUI から一括制御できます。

## 対応環境 & 導入

- **Root 環境**：Magisk / KernelSU / APatch / NoMount（GKI 5.15 / 6.1 / 6.6 / 6.12+ 搭載 Galaxy 全般、旧カーネルはユーザー空間機能のみ安全稼働）
- [Releases](https://github.com/39miku39ing/fk-samsung/releases) から ZIP を導入するか、`./scripts/build.sh` でソースからビルドしてください。

## ライセンス

[GNU General Public License v3.0](LICENSE)（作者：@爱丽数码）
