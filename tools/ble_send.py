"""
DigitalPinBadge に画像 (.rgb565) をBLE経由で送信するテストスクリプト。

使い方:
    pip install bleak
    python ble_send.py output.rgb565

仕様 (docs/README.md 参照):
    Service:  19B10000-E8F2-537E-4F6C-D104768A1214
    Control:  19B10001-... (Write)            -> 0x01 + size(LE 4B) で開始, 0x02 で終了
    Data:     19B10002-... (Write w/o Resp.)  -> 画像データをチャンク送信
"""

import asyncio
import sys
import time
from pathlib import Path

from bleak import BleakClient, BleakScanner

DEVICE_NAME  = "DigitalPinBadge"
CONTROL_UUID = "19b10001-e8f2-537e-4f6c-d104768a1214"
DATA_UUID    = "19b10002-e8f2-537e-4f6c-d104768a1214"
CHUNK_SIZE   = 200  # 多くのBLEスタックで安全な値 (ATT MTU - 3 ヘッダ程度)


async def send_image(path: Path) -> None:
    data = path.read_bytes()
    size = len(data)
    print(f"Image: {path.name}  size={size} bytes")

    print(f"Scanning for {DEVICE_NAME}...")
    device = await BleakScanner.find_device_by_name(DEVICE_NAME, timeout=10.0)
    if device is None:
        print(f"ERROR: {DEVICE_NAME} not found.")
        sys.exit(1)
    print(f"Found: {device.name} [{device.address}]")

    async with BleakClient(device) as client:
        print(f"Connected. MTU={client.mtu_size}")

        # START_TRANSFER (0x01 + 4-byte little-endian size)
        start_cmd = bytes([0x01]) + size.to_bytes(4, "little")
        await client.write_gatt_char(CONTROL_UUID, start_cmd, response=True)
        print(f"Sent START (size={size})")

        # DATA chunks
        t0 = time.monotonic()
        for offset in range(0, size, CHUNK_SIZE):
            chunk = data[offset : offset + CHUNK_SIZE]
            await client.write_gatt_char(DATA_UUID, chunk, response=False)
            if offset % (CHUNK_SIZE * 50) == 0:
                pct = (offset + len(chunk)) * 100 // size
                print(f"  sent {offset + len(chunk):>6}/{size} bytes ({pct}%)")
        elapsed = time.monotonic() - t0
        print(f"  sent {size:>6}/{size} bytes (100%)  [{elapsed:.2f}s, {size/elapsed/1024:.1f} KB/s]")

        # END_TRANSFER (0x02)
        await client.write_gatt_char(CONTROL_UUID, bytes([0x02]), response=True)
        print("Sent END")


def main() -> None:
    if len(sys.argv) < 2:
        print(f"Usage: python {Path(sys.argv[0]).name} <path-to-.rgb565>")
        sys.exit(2)
    path = Path(sys.argv[1])
    if not path.is_file():
        print(f"ERROR: file not found: {path}")
        sys.exit(1)
    asyncio.run(send_image(path))


if __name__ == "__main__":
    main()
