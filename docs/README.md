# プロジェクト仕様：デジタルピンバッジ

## ハードウェア構成
- **表示部:** 0.71インチ 円形LCD (GC9D01, 160x160)
https://www.waveshare.com/wiki/0.71inch_LCD_Module
- **制御部:** ESP32-C3 (Seeed Studio XIAO等、BLE/Wi-Fi内蔵)
https://wiki.seeedstudio.com/ja/XIAO_ESP32C3_Getting_Started/
- **電源:** 1000mAh LiPo電池
https://www.amazon.co.jp/dp/B0DQ11Y7SG?ref=ppx_yo2ov_dt_b_fed_asin_title&th=1
- **配線:** 襟裏での着脱を容易にするための小型JSTコネクタ

## ソフトウェア構成
- **ファームウェア:** `firmware_esp32` フォルダに格納。Arduinoフレームワークを使用。
- **スマートフォンアプリ:** `app` フォルダに格納予定。Flutterで開発。

## 装着・機構設計
- **装着場所:** フラワーホール（穴あけ・ほつれ補修加工済み）
- **固定:** 3Dプリント製の超薄型ケース。ケース裏にはピンバッジ用金具を取り付ける。
- **配置:** 重厚なパーツは胸ポケットへ集約し、襟のシルエットを維持。

## ソフトウェア・運用仕様
- **表示:** 静止画（160x160ピクセル, RGB565形式）。バックライトはPWM制御で20%程度に減光。
- **通信 (On-Demand BLE):**
    - 通常時はBluetooth OFF。
    - ユニットの物理ボタン押下でBLEを起動し、スマホから画像選択。
    - 接続から一定時間経過、または画像受信後にBLEを自動切断。

### BLE通信仕様 (GATTプロファイル)

スマートフォンアプリとバッジ間の画像転送プロトコルを以下に定義します。

- **サービスUUID:** `19B10000-E8F2-537E-4F6C-D104768A1214`

#### 1. 制御キャラクタリスティック

- **UUID:** `19B10001-E8F2-537E-4F6C-D104768A1214`
- **パーミッション:** `Write`
- **用途:** 画像転送の開始・終了を通知し、メタデータを送信します。

| コマンド (1バイト目) | 後続データ | 説明 |
| --- | --- | --- |
| `0x01` | 画像サイズ (4バイト, リトルエンディアン) | 画像転送の開始を宣言し、全体の画像サイズをバッジに伝えます。 |
| `0x02` | なし | 全ての画像データチャンクの送信が完了したことを伝えます。バッジ側は受信したデータを画面に描画します。 |

#### 2. データキャラクタリスティック

- **UUID:** `19B10002-E8F2-537E-4F6C-D104768A1214`
- **パーミッション:** `Write` または `Write Without Response`
- **用途:** 160x160ピクセル、RGB565形式（合計51,200バイト）の画像データを、MTUサイズに合わせて分割（チャンク化）して送信します。バッジ側は、制御キャラクタリスティックで受信した合計サイズに達するまで、このキャラクタリスティックで受信したデータをバッファに蓄積します。
- **推奨モード:** **`Write` (with response)**。各チャンクごとに ACK が返るためフロー制御が効き、取りこぼしが起きない。`Write Without Response` は速いが ACK がなく、ESP32 側の受信バッファ容量を超えるペースで送ると取りこぼす。

### XIAO ESP32C3 接続構成表

XIAO ESP32C3 のピンマップは [Seeed公式ピンマップ](https://files.seeedstudio.com/wiki/XIAO_WiFi/pin_map-2.png) を参照してください。LCDモジュールの仕様は [Waveshare 0.71inch LCD Module Wiki](https://www.waveshare.com/wiki/0.71inch_LCD_Module) を参照。

LCDモジュール側のコネクタは **VCC / GND / DIN / CLK / CS / DC / RST / BL** の8本のみで、書き込み専用SPIのため **MISO は存在しません**。

| LCD Pin (機能) | XIAO C3 シルク (印字) | GPIO番号 | コード内定義名 | 備考 |
| --- | --- | --- | --- | --- |
| **VCC** | 3.3V | - | - | 3.3V電源 |
| **GND** | GND | - | - | グラウンド |
| **DIN** (MOSI) | **D10** | **GPIO 10** | `LCD_MOSI` | データ入力 (LCD ← MCU) |
| **CLK** (SCL) | **D8** | **GPIO 8** | `LCD_SCK` | SPIクロック |
| **CS** (Select) | **D1** | **GPIO 3** | `LCD_CS` | チップセレクト |
| **DC** (Data/Cmd) | **D2** | **GPIO 4** | `LCD_DC` | データ/コマンド切替 |
| **RST** (Reset) | **D3** | **GPIO 5** | `LCD_RST` | リセット |
| **BL** (Backlight) | **D0** | **GPIO 2** | `LCD_BL` | バックライト制御 (Highで点灯) |

その他、ESP32C3 オンボードの BOOT ボタン (GPIO 9) を BLE 起動トリガーとして使用 (M6)。

> **補足:** ファームウェア内に `#define LCD_MISO 6` という定義があるが、これは `Arduino_ESP32SPI` コンストラクタが MISO 引数を要求するための **コード上のダミー** で、D4 (GPIO 6) ピンは物理的には何にも接続されない。元は GPIO 9 を使っていたが、BOOT ボタンと衝突するため D4=GPIO 6 に振り替えた。