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
- **apkファイル:** flutterアプリケーションを作成

## 装着・機構設計
- **装着場所:** フラワーホール（穴あけ・ほつれ補修加工済み）
- **固定:** 3Dプリント製の超薄型ケース。ケース裏にはピンバッジ用金具を取り付ける。
- **配置:** 重厚なパーツは胸ポケットへ集約し、襟のシルエットを維持。

## ソフトウェア・運用仕様
- **表示:** 静止画（RGB565形式）。バックライトはPWM制御で20%程度に減光。
- **通信 (On-Demand BLE):**
    - 通常時はBluetooth OFF。
    - ユニットの物理ボタン押下でBLEを起動し、スマホから画像選択。
    - 接続から一定時間経過、または画像受信後にBLEを自動切断。

### XIAO ESP32S3 接続構成表

| LCD Pin (機能) | XIAO S3 シルク (印字) | GPIO番号 | コード内定義名 | 備考 |
| --- | --- | --- | --- | --- |
| **VCC** | 3.3V | - | - | 3.3V電源 |
| **GND** | GND | - | - | グラウンド |
| **DIN** (MOSI) | **D10** | **GPIO 9** | `LCD_MOSI` | ※C3とは番号が異なります |
| **CLK** (SCL) | **D8** | **GPIO 7** | `LCD_SCK` | ※C3とは番号が異なります |
| **CS** (Select) | **D1** | **GPIO 2** | `LCD_CS` |  |
| **DC** (Data/Cmd) | **D2** | **GPIO 3** | `LCD_DC` |  |
| **RST** (Reset) | **D3** | **GPIO 4** | `LCD_RST` |  |
| **BL** (Backlight) | **D0** | **GPIO 1** | `LCD_BL` | Highで点灯 |
| (MISO) | **D9** | **GPIO 8** | `LCD_MISO` | 接続不要 (設定のみ) |