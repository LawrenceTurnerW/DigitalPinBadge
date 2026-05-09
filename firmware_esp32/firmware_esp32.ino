#include <Arduino_GFX_Library.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>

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

// --- BLE UUID 定義 ---
#define SERVICE_UUID        "19B10000-E8F2-537E-4F6C-D104768A1214"
#define CONTROL_CHAR_UUID   "19B10001-E8F2-537E-4F6C-D104768A1214"
#define DATA_CHAR_UUID      "19B10002-E8F2-537E-4F6C-D104768A1214"

// --- データバス設定 ---
Arduino_DataBus *bus = new Arduino_ESP32SPI(LCD_DC, LCD_CS, LCD_SCK, LCD_MOSI, LCD_MISO);

// --- ディスプレイ設定 ---
Arduino_GFX *gfx = new Arduino_GC9D01(bus, LCD_RST, 0 /* rotation */, false /* IPS */);

// --- BLE接続コールバック ---
class MyServerCallbacks : public BLEServerCallbacks {
    void onConnect(BLEServer *pServer) override {
        Serial.println("Device connected");
    }
    void onDisconnect(BLEServer *pServer) override {
        Serial.println("Device disconnected");
        // 切断後に再度アドバタイズを開始 (再接続を可能にする)
        pServer->startAdvertising();
    }
};

// --- 制御キャラクタリスティック コールバック ---
// M3: コマンドを受信したらシリアルにログ出力するだけ。
//     状態管理や描画は M4 / M5 で追加する。
class MyControlCharacteristicCallbacks : public BLECharacteristicCallbacks {
    void onWrite(BLECharacteristic *pCharacteristic) override {
        size_t length = pCharacteristic->getLength();
        if (length == 0) {
            Serial.println("Control: empty write");
            return;
        }

        uint8_t *pData = pCharacteristic->getData();
        uint8_t command = pData[0];
        Serial.printf("Control received command: 0x%02X (length: %u)\n", command, (unsigned)length);

        if (command == 0x01) { // START_TRANSFER
            if (length >= 5) {
                // 4バイトのリトルエンディアン整数として画像サイズを取り出す
                size_t expectedSize = (size_t)pData[1]
                                    | ((size_t)pData[2] << 8)
                                    | ((size_t)pData[3] << 16)
                                    | ((size_t)pData[4] << 24);
                Serial.printf("Image transfer started. Expected size: %u bytes\n", (unsigned)expectedSize);
            } else {
                Serial.println("Error: START_TRANSFER missing 4-byte size");
            }
        } else if (command == 0x02) { // END_TRANSFER
            Serial.println("END_TRANSFER received");
        } else {
            Serial.printf("Unknown command: 0x%02X\n", command);
        }
    }
};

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

    // --- BLE初期化 ---
    BLEDevice::init("DigitalPinBadge");

    // BLEサーバー作成 + 接続/切断コールバック登録
    BLEServer *pServer = BLEDevice::createServer();
    pServer->setCallbacks(new MyServerCallbacks());

    // GATTサービス作成
    BLEService *pService = pServer->createService(SERVICE_UUID);

    // 制御キャラクタリスティック (Write) + コールバック登録
    BLECharacteristic *pControlChar = pService->createCharacteristic(
        CONTROL_CHAR_UUID,
        BLECharacteristic::PROPERTY_WRITE
    );
    pControlChar->setCallbacks(new MyControlCharacteristicCallbacks());

    // データキャラクタリスティック (Write Without Response) ※M2: コールバックなし
    pService->createCharacteristic(
        DATA_CHAR_UUID,
        BLECharacteristic::PROPERTY_WRITE_NR
    );

    // サービス開始
    pService->start();

    // アドバタイズ開始 (Service UUIDを含めることでスマホ側で識別しやすくする)
    BLEAdvertising *pAdvertising = BLEDevice::getAdvertising();
    pAdvertising->addServiceUUID(SERVICE_UUID);
    pAdvertising->setMinPreferred(0x06);
    pAdvertising->setMinPreferred(0x12);
    BLEDevice::startAdvertising();
    Serial.println("BLE advertising started: DigitalPinBadge");
}

void loop() {
    delay(1000);
}