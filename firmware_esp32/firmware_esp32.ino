#include <Arduino_GFX_Library.h>
#include <BLEDevice.h>

// --- 色の定義 ---
#define RED     0xF800
#define BLUE    0x001F
#define GREEN   0x07E0
#define WHITE   0xFFFF
#define BLACK   0x0000

// --- ピン定義 (XIAO ESP32C3) ---
#define LCD_MOSI 10
#define LCD_SCK  8
#define LCD_CS   3
#define LCD_DC   4
#define LCD_RST  5
#define LCD_BL   2
#define LCD_MISO 9

// --- データバス設定 ---
Arduino_DataBus *bus = new Arduino_ESP32SPI(LCD_DC, LCD_CS, LCD_SCK, LCD_MOSI, LCD_MISO);

// --- ディスプレイ設定 ---
Arduino_GFX *gfx = new Arduino_GC9D01(bus, LCD_RST, 0 /* rotation */, false /* IPS */);

void setup() {
    Serial.begin(115200);

    // バックライト点灯
    pinMode(LCD_BL, OUTPUT);
    digitalWrite(LCD_BL, HIGH);

    if (!gfx->begin()) {
        Serial.println("gfx->begin() failed!");
    }

    // --- 色と向きの確認用テストパターン ---
    
    // 1. 全体を黒でリセット
    gfx->fillScreen(BLACK);

    // 2. 赤・緑・青の四角を描く（色が正しいか確認）
    // 上段：赤
    gfx->fillRect(0, 0, 160, 50, RED);
    // 中段：緑
    gfx->fillRect(0, 50, 160, 50, GREEN);
    // 下段：青
    gfx->fillRect(0, 100, 160, 60, BLUE);

    // 3. 文字を真ん中に書く
    gfx->setCursor(20, 70); // 位置調整
    gfx->setTextColor(WHITE);
    gfx->setTextSize(3);    // 文字を大きく
    gfx->println("TEST");

    // --- BLE初期化 (M1: アドバタイズのみ) ---
    BLEDevice::init("DigitalPinBadge");
    BLEAdvertising *pAdvertising = BLEDevice::getAdvertising();
    pAdvertising->setMinPreferred(0x06);
    pAdvertising->setMinPreferred(0x12);
    BLEDevice::startAdvertising();
    Serial.println("BLE advertising started: DigitalPinBadge");
}

void loop() {
    delay(1000);
}