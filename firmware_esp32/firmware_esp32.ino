#include <Arduino_GFX_Library.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <LittleFS.h>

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
// LCD_MISO はコード上のダミー (Waveshare 0.71inch LCD は書き込み専用SPI で MISO ピンが
// 物理的に存在しない)。ここで指定した GPIO は SPI バスに「予約」されるだけで、
// 実線は出ていない。GPIO9 を BOOT ボタンに使うため、未使用の D4=GPIO6 に逃がしている。
#define LCD_MISO 6
// XIAO ESP32C3 の BOOT ボタンが GPIO9 にぶら下がっている。
#define BOOT_BUTTON_PIN 9

// --- BLE UUID 定義 ---
#define SERVICE_UUID        "19B10000-E8F2-537E-4F6C-D104768A1214"
#define CONTROL_CHAR_UUID   "19B10001-E8F2-537E-4F6C-D104768A1214"
#define DATA_CHAR_UUID      "19B10002-E8F2-537E-4F6C-D104768A1214"

// --- 画像バッファと受信状態 ---
#define IMAGE_WIDTH       160
#define IMAGE_HEIGHT      160
#define PIXEL_SIZE        2  // RGB565
#define IMAGE_BUFFER_SIZE (IMAGE_WIDTH * IMAGE_HEIGHT * PIXEL_SIZE)  // 51200 バイト

uint8_t imageBuffer[IMAGE_BUFFER_SIZE];
size_t  receivedBytes      = 0;
size_t  expectedImageSize  = 0;
bool    imageReceiving     = false;

// --- フラッシュ保存 (U2) ---
// 受信した画像を LittleFS 上のファイルに保存し、起動時にそれを読み出して描画する。
// 電源OFFしても直前の画像が保持される。
const char *IMAGE_FILE_PATH = "/last_image.rgb565";
bool littleFsReady = false;
// 前方宣言: コールバックから呼び出すため、定義より先に名前を見せておく。
static void saveImageToFlash();
static bool loadAndDrawSavedImage();

// --- BLE接続状態 (M7 部分実装: アイドルタイムアウトで強制切断) ---
// flutter_blue_plus などの一部クライアントが切断時に LL_TERMINATE_IND を
// 送らずに GATT を閉じてしまうケースで、ESP32 側が「ゴースト接続」状態に
// 留まるのを避けるため、ペリフェラル側からも一定時間無通信なら切断する。
BLEServer            *pServer        = nullptr;
volatile uint16_t     bleConnId      = 0;
volatile bool         bleConnected   = false;
volatile bool         bleAdvertising = false; // true の間だけ BOOT ボタン押下を無効化
volatile unsigned long lastActivityMs      = 0;
volatile unsigned long lastImageDisplayMs  = 0; // 0 のときは「画像未受信 / 既処理済み」
const unsigned long   IDLE_TIMEOUT_MS         = 10UL * 60UL * 1000UL; // 10分: 無通信タイムアウト
const unsigned long   POST_RECEIVE_TIMEOUT_MS = 5000;                 // 5秒: 画像表示後の自動切断

// --- バックライト ---
// 注: M8 (PWM減光) はLCDモジュール内部で BL ラインに常時給電パスがあり
// GPIO 制御では大幅減光できないため、現状は単純に HIGH 固定。詳細 PLAN.md。

// --- データバス設定 ---
Arduino_DataBus *bus = new Arduino_ESP32SPI(LCD_DC, LCD_CS, LCD_SCK, LCD_MOSI, LCD_MISO);

// --- ディスプレイ設定 ---
Arduino_GFX *gfx = new Arduino_GC9D01(bus, LCD_RST, 0 /* rotation */, false /* IPS */);

// --- BLE接続コールバック ---
// connId は BLEServer::getConnId() で取得できるため、param付きオーバーロード
// (esp_ble_gatts_cb_param_t を要求するもの) は使わない。これにより
// esp_gatts_api.h の追加 include を避け、移植性を上げている。
class MyServerCallbacks : public BLEServerCallbacks {
    void onConnect(BLEServer *server) override {
        Serial.println("Device connected");
        bleConnId          = server->getConnId();
        bleConnected       = true;
        lastActivityMs     = millis();
        lastImageDisplayMs = 0; // 新規セッションでは画像表示後タイマーをリセット
    }
    void onDisconnect(BLEServer *server) override {
        Serial.println("Device disconnected");
        bleConnected   = false;
        bleAdvertising = false;
        // M6: 切断後はアドバタイズを止め、次の起動はBOOT押下を待つ。
        // (常時アドバタイズしないことで省電力にする)
        BLEDevice::stopAdvertising();
        Serial.println("BLE advertising stopped (press BOOT to re-enable)");
    }
};

// --- 受信状態をリセットするヘルパ ---
static void resetReceiveState() {
    imageReceiving    = false;
    receivedBytes     = 0;
    expectedImageSize = 0;
}

// --- 制御キャラクタリスティック コールバック ---
class MyControlCharacteristicCallbacks : public BLECharacteristicCallbacks {
    void onWrite(BLECharacteristic *pCharacteristic) override {
        lastActivityMs = millis();
        size_t length = pCharacteristic->getLength();
        if (length == 0) {
            Serial.println("Control: empty write");
            return;
        }

        uint8_t *pData = pCharacteristic->getData();
        uint8_t command = pData[0];
        Serial.printf("Control received command: 0x%02X (length: %u)\n", command, (unsigned)length);

        if (command == 0x01) { // START_TRANSFER
            if (length < 5) {
                Serial.println("Error: START_TRANSFER missing 4-byte size");
                return;
            }
            // 4バイトのリトルエンディアン整数として画像サイズを取り出す
            size_t size = (size_t)pData[1]
                        | ((size_t)pData[2] << 8)
                        | ((size_t)pData[3] << 16)
                        | ((size_t)pData[4] << 24);

            if (size == 0 || size > IMAGE_BUFFER_SIZE) {
                Serial.printf("Error: invalid image size %u (max %u)\n",
                              (unsigned)size, (unsigned)IMAGE_BUFFER_SIZE);
                resetReceiveState();
                return;
            }

            // 状態リセット + バッファクリア
            expectedImageSize = size;
            receivedBytes     = 0;
            imageReceiving    = true;
            memset(imageBuffer, 0, IMAGE_BUFFER_SIZE);

            Serial.printf("Image transfer started. Expected size: %u bytes\n",
                          (unsigned)expectedImageSize);

            // 受信中の画面表示 (円形LCDに収まるよう4文字 size=3 で表示)
            gfx->fillScreen(BLUE);
            gfx->setCursor(44, 70);
            gfx->setTextColor(WHITE);
            gfx->setTextSize(3);
            gfx->println("RECV");

        } else if (command == 0x02) { // END_TRANSFER
            if (!imageReceiving) {
                Serial.println("END_TRANSFER received but not in receiving state");
                return;
            }
            if (receivedBytes == expectedImageSize) {
                Serial.printf("Total received: %u bytes (OK)\n", (unsigned)receivedBytes);
                // M5: 受信した RGB565 画像を LCD に描画する。
                // imageBuffer はリトルエンディアンで詰められた 51200 バイト。
                // draw16bitRGBBitmap は uint16_t* を受け取るのでキャストする。
                gfx->draw16bitRGBBitmap(
                    0, 0,
                    reinterpret_cast<uint16_t *>(imageBuffer),
                    IMAGE_WIDTH, IMAGE_HEIGHT);
                Serial.println("Image drawn");
                // U2: フラッシュに保存して次回起動時に再表示できるようにする
                saveImageToFlash();
                // M7: 画像表示後の自動切断タイマーを起動 (loop で消費)
                lastImageDisplayMs = millis();
            } else {
                Serial.printf("Total received: %u bytes (Expected: %u, MISMATCH)\n",
                              (unsigned)receivedBytes, (unsigned)expectedImageSize);
            }
            resetReceiveState();

        } else {
            Serial.printf("Unknown command: 0x%02X\n", command);
        }
    }
};

// --- データキャラクタリスティック コールバック ---
class MyDataCharacteristicCallbacks : public BLECharacteristicCallbacks {
    void onWrite(BLECharacteristic *pCharacteristic) override {
        lastActivityMs = millis();
        if (!imageReceiving) {
            return; // 0x01 を受け取る前のデータは捨てる
        }
        size_t length = pCharacteristic->getLength();
        if (length == 0) return;

        if (receivedBytes + length > IMAGE_BUFFER_SIZE) {
            Serial.printf("Error: buffer overflow prevented (received=%u, incoming=%u, buffer=%u)\n",
                          (unsigned)receivedBytes, (unsigned)length, (unsigned)IMAGE_BUFFER_SIZE);
            resetReceiveState();
            return;
        }

        uint8_t *pData = pCharacteristic->getData();
        memcpy(&imageBuffer[receivedBytes], pData, length);
        const size_t prev = receivedBytes;
        receivedBytes += length;

        // 5KB ごとに進捗ログ (取りこぼしの位置を切り分けるため)
        const size_t step = 5 * 1024;
        if ((prev / step) != (receivedBytes / step)) {
            Serial.printf("Data progress: %u / %u bytes (chunk=%u)\n",
                          (unsigned)receivedBytes, (unsigned)expectedImageSize, (unsigned)length);
        }
    }
};

// --- U2: 起動時に保存済み画像を読み込んで描画する ---
// 画像が無い / サイズ不一致 / マウント失敗 のいずれかなら false を返す。
static bool loadAndDrawSavedImage() {
    if (!littleFsReady) return false;
    if (!LittleFS.exists(IMAGE_FILE_PATH)) {
        Serial.println("No saved image on flash");
        return false;
    }
    File f = LittleFS.open(IMAGE_FILE_PATH, "r");
    if (!f) {
        Serial.println("Failed to open saved image");
        return false;
    }
    if (f.size() != IMAGE_BUFFER_SIZE) {
        Serial.printf("Saved image size mismatch: %u (expected %u)\n",
                      (unsigned)f.size(), (unsigned)IMAGE_BUFFER_SIZE);
        f.close();
        return false;
    }
    size_t read = f.read(imageBuffer, IMAGE_BUFFER_SIZE);
    f.close();
    if (read != IMAGE_BUFFER_SIZE) {
        Serial.printf("Saved image read incomplete: %u\n", (unsigned)read);
        return false;
    }
    gfx->draw16bitRGBBitmap(0, 0,
                            reinterpret_cast<uint16_t *>(imageBuffer),
                            IMAGE_WIDTH, IMAGE_HEIGHT);
    Serial.println("Saved image loaded and drawn");
    return true;
}

// 受信完了時に画像をフラッシュへ保存する。
static void saveImageToFlash() {
    if (!littleFsReady) {
        Serial.println("LittleFS not ready, skip save");
        return;
    }
    File f = LittleFS.open(IMAGE_FILE_PATH, "w");
    if (!f) {
        Serial.println("Failed to open image file for write");
        return;
    }
    size_t written = f.write(imageBuffer, IMAGE_BUFFER_SIZE);
    f.close();
    if (written == IMAGE_BUFFER_SIZE) {
        Serial.println("Image saved to flash");
    } else {
        Serial.printf("Image save incomplete: %u / %u\n",
                      (unsigned)written, (unsigned)IMAGE_BUFFER_SIZE);
    }
}

// 初期描画: 保存画像があればそれを表示、なければカラーバーのテストパターン。
static void drawInitialScreen() {
    if (loadAndDrawSavedImage()) return;

    // フォールバック: 起動時テストパターン (色と向きの確認)
    gfx->fillScreen(BLACK);
    gfx->fillRect(0, 0, 160, 50, RED);
    gfx->fillRect(0, 50, 160, 50, GREEN);
    gfx->fillRect(0, 100, 160, 60, BLUE);
    gfx->setCursor(20, 70);
    gfx->setTextColor(WHITE);
    gfx->setTextSize(3);
    gfx->println("TEST");
}

void setup() {
    Serial.begin(115200);

    // バックライト点灯
    // M8 (PWM減光) はハードウェア制約 (LCDモジュール内部で BL ラインに常時電源
    // 給電のパスがあるため、GPIO 制御では大幅な減光ができない) によりブロック
    // 扱い。詳細は PLAN.md M8 を参照。
    pinMode(LCD_BL, OUTPUT);
    digitalWrite(LCD_BL, HIGH);

    if (!gfx->begin()) {
        Serial.println("gfx->begin() failed!");
    }

    // U2: LittleFS をマウント (失敗したら自動フォーマット)
    littleFsReady = LittleFS.begin(true);
    Serial.printf("LittleFS: %s\n", littleFsReady ? "mounted" : "FAILED to mount");

    // 起動画面: 保存画像があれば表示、なければテストパターン
    drawInitialScreen();

    // --- BLE初期化 ---
    BLEDevice::init("DigitalPinBadge");

    // BLEサーバー作成 + 接続/切断コールバック登録 (pServer はグローバル)
    pServer = BLEDevice::createServer();
    pServer->setCallbacks(new MyServerCallbacks());

    // GATTサービス作成
    BLEService *pService = pServer->createService(SERVICE_UUID);

    // 制御キャラクタリスティック (Write) + コールバック登録
    BLECharacteristic *pControlChar = pService->createCharacteristic(
        CONTROL_CHAR_UUID,
        BLECharacteristic::PROPERTY_WRITE
    );
    pControlChar->setCallbacks(new MyControlCharacteristicCallbacks());

    // データキャラクタリスティック + コールバック登録。
    // 信頼性のため Write (with response) と Write Without Response の両方を許可し、
    // クライアント側で選択できるようにする。51200バイトの転送では WRITE_NR は
    // ESP32 側で取りこぼしやすいため、アプリは通常 WRITE を使う運用とする。
    BLECharacteristic *pDataChar = pService->createCharacteristic(
        DATA_CHAR_UUID,
        BLECharacteristic::PROPERTY_WRITE | BLECharacteristic::PROPERTY_WRITE_NR
    );
    pDataChar->setCallbacks(new MyDataCharacteristicCallbacks());

    // サービス開始
    pService->start();

    // アドバタイズの設定だけ済ませておき、起動はBOOTボタン押下待ち (M6)
    BLEAdvertising *pAdvertising = BLEDevice::getAdvertising();
    pAdvertising->addServiceUUID(SERVICE_UUID);
    pAdvertising->setMinPreferred(0x06);
    pAdvertising->setMinPreferred(0x12);
    Serial.println("BLE ready (idle). Press BOOT button to start advertising.");

    // BOOTボタン入力を準備 (内部プルアップ、押下で LOW)
    pinMode(BOOT_BUTTON_PIN, INPUT_PULLUP);
}

// BOOTボタンが押されてBLEを起動するときの処理
static void startBleSession() {
    if (bleAdvertising || bleConnected) return;
    BLEDevice::startAdvertising();
    bleAdvertising = true;
    lastActivityMs = millis();
    Serial.println("BLE advertising started by BOOT button");

    // 視覚フィードバック: 「BLE」表示で待機中であることを伝える
    gfx->fillScreen(BLACK);
    gfx->setCursor(44, 70);
    gfx->setTextColor(GREEN);
    gfx->setTextSize(3);
    gfx->println("BLE");
}

// BOOTボタンの単押しを検出するチェック関数 (loop から呼ぶ)
// 押下 (LOW) のエッジで一度だけ startBleSession を呼ぶ。
// 物理的にボタンが押し続けられる間は再発火しないようにする。
static void checkBootButton() {
    static bool wasPressed = false;
    bool isPressed = (digitalRead(BOOT_BUTTON_PIN) == LOW);
    if (isPressed && !wasPressed) {
        startBleSession();
    }
    wasPressed = isPressed;
}

void loop() {
    // M6: BOOTボタンの単押しを監視 (BLE起動前/接続中いずれの状態でも安全)
    checkBootButton();

    if (bleConnected) {
        const unsigned long now = millis();

        // M7: 画像表示後の自動切断 (転送が終わったらすぐ切る)
        if (lastImageDisplayMs != 0 && (now - lastImageDisplayMs > POST_RECEIVE_TIMEOUT_MS)) {
            Serial.printf("Post-receive timeout (%lu ms), disconnecting\n", POST_RECEIVE_TIMEOUT_MS);
            lastImageDisplayMs = 0;
            pServer->disconnect(bleConnId);
        }
        // M7 部分実装: 無通信タイムアウト (どのコマンドも来ないまま長時間放置されたケース)
        else if (now - lastActivityMs > IDLE_TIMEOUT_MS) {
            Serial.printf("Idle timeout (%lu ms), forcing disconnect\n", IDLE_TIMEOUT_MS);
            pServer->disconnect(bleConnId);
        }
    } else if (bleAdvertising) {
        // 接続が来ないままアドバタイズ中で長時間経過したら止める (省電力)
        if (millis() - lastActivityMs > IDLE_TIMEOUT_MS) {
            Serial.println("Advertising idle timeout, stopping");
            BLEDevice::stopAdvertising();
            bleAdvertising = false;
        }
    }
    delay(50); // ボタンチェックのレスポンスを上げるため短めに
}