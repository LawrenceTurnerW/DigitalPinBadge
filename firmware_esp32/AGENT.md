# Technical Documentation: Waveshare 0.71" LCD (GC9D01) with XIAO ESP32C3

## 1. Project Overview

* **Target Hardware:** Seeed Studio XIAO ESP32C3
* **Display Module:** Waveshare 0.71inch LCD Module
* **Driver:** GC9D01
* **Resolution:** 160x160 pixels
* **Interface:** SPI (4-wire)


* **Goal:** Initialize the display and render correct colors using Arduino IDE.
* **Status:** **Verified Working**

## 2. Environment Specifications (Verified)

The following versions have been confirmed to work successfully together.

* **IDE:** Arduino IDE
* **Board Package (BSP):** `esp32 by Espressif Systems`
* **Version:** **3.3.5** (Latest 3.x series)


* **Library:** `GFX Library for Arduino`
* **Author:** Moon On Our Nation
* **Version:** **1.6.4**
* *Note:* This combination resolves previous compatibility issues seen with older library versions on ESP32 Core 3.x.



## 3. Pinout & Wiring Configuration

Mapping between Physical Pins, Board Definitions, and MCU GPIOs.

| LCD Pin | XIAO Pin (Label) | ESP32-C3 GPIO | Function | Note |
| --- | --- | --- | --- | --- |
| **VCC** | 3.3V | - | Power | 3.3V Logic |
| **GND** | GND | - | Ground |  |
| **DIN** | **D10** | GPIO 10 | MOSI | Hardware SPI |
| **CLK** | **D8** | GPIO 8 | SCK | Hardware SPI |
| **CS** | **D1** | GPIO 3 | Chip Select |  |
| **DC** | **D2** | GPIO 4 | Data/Command |  |
| **RST** | **D3** | GPIO 5 | Reset |  |
| **BL** | **D0** | GPIO 2 | Backlight | **High Active** (Must be HIGH to light up) |

**Note on MISO:** The GC9D01 is a write-only device. MISO is not physically connected but must be defined as `GPIO 9` (D9) in the software SPI bus constructor for initialization.

## 4. Software Implementation Details

### 4.1. Driver Instantiation

The `Arduino_GC9D01` class is used with specific parameters verified on the actual hardware.

* **Rotation:** `0`
* **IPS Mode (Invert):** `false`
* *Verified:* Setting this to **`false`** provides correct color rendering (Red is Red, not Cyan).



### 4.2. Backlight Control

The Backlight (BL) pin is **mandatory** to control manually. It is connected to `D0` (GPIO 2) and must be set to `HIGH` in `setup()`.

### 4.3. Final Verified Source Code

```cpp
#include <Arduino_GFX_Library.h>

// --- Color Definitions ---
#define RED     0xF800
#define BLUE    0x001F
#define GREEN   0x07E0
#define WHITE   0xFFFF
#define BLACK   0x0000

// --- Pin Definitions (XIAO ESP32C3 Verified) ---
#define LCD_MOSI 10 // GPIO 10
#define LCD_SCK  8  // GPIO 8
#define LCD_CS   3  // GPIO 3 (D1)
#define LCD_DC   4  // GPIO 4 (D2)
#define LCD_RST  5  // GPIO 5 (D3)
#define LCD_BL   2  // GPIO 2 (D0)
#define LCD_MISO 9  // GPIO 9 (D9) - Required for Bus initialization

// --- Data Bus Configuration ---
// Using Hardware SPI specific to ESP32
Arduino_DataBus *bus = new Arduino_ESP32SPI(LCD_DC, LCD_CS, LCD_SCK, LCD_MOSI, LCD_MISO);

// --- Display Driver Configuration ---
// Driver: GC9D01
// RST: Pin 5
// Rotation: 0
// IPS (Invert): false (Verified correct setting)
Arduino_GFX *gfx = new Arduino_GC9D01(bus, LCD_RST, 0, false);

void setup() {
    Serial.begin(115200);

    // 1. Force Backlight ON (Crucial Step)
    pinMode(LCD_BL, OUTPUT);
    digitalWrite(LCD_BL, HIGH);

    // 2. Initialize Display
    if (!gfx->begin()) {
        Serial.println("gfx->begin() failed!");
    } else {
        Serial.println("Display Initialized");
    }

    // 3. Render Test Pattern
    gfx->fillScreen(BLACK);               // Background
    
    // Draw RGB bands to verify color mapping
    gfx->fillRect(0, 0, 160, 50, RED);    // Top Band: Red
    gfx->fillRect(0, 50, 160, 50, GREEN); // Middle Band: Green
    gfx->fillRect(0, 100, 160, 60, BLUE); // Bottom Band: Blue

    // 4. Render Text
    gfx->setCursor(20, 70);
    gfx->setTextColor(WHITE);
    gfx->setTextSize(3);
    gfx->println("TEST");
}

void loop() {
    delay(1000);
}

```

## 5. Summary of Verification

* **Version Compatibility:** Confirmed working with ESP32 Board Package **3.3.5** and GFX Library **1.6.4**.
* **Backlight:** Verified that `D0` (GPIO 2) controls the backlight and must be HIGH.
* **Color Inversion:** Verified that the driver parameter `IPS` must be `false` for correct colors on this module.
* **Wiring:** Verified the mapping of XIAO `D` pins to ESP32 `GPIO` numbers (specifically CS=D1/GPIO3, DC=D2/GPIO4).