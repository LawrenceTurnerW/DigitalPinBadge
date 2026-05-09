from PIL import Image

# --- 設定 ---
IMAGE_PATH = "sample.png"  # 変換したい画像ファイルへのパス
OUTPUT_WIDTH = 160
OUTPUT_HEIGHT = 160

try:
    # 画像を開き、リサイズする
    with Image.open(IMAGE_PATH) as img:
        img_resized = img.resize((OUTPUT_WIDTH, OUTPUT_HEIGHT))
        
        # RGBモードに変換 (アルファチャンネルがある場合に対応)
        img_rgb = img_resized.convert("RGB")
        
        # RGB888からRGB565への変換
        img_565_bytes = bytearray(OUTPUT_WIDTH * OUTPUT_HEIGHT * 2)
        idx = 0
        for r, g, b in img_rgb.getdata():
            # 各色を5, 6, 5ビットに変換し、16ビットのピクセルデータを作成
            pixel = ((r & 0xF8) << 8) | ((g & 0xFC) << 3) | (b >> 3)
            
            # リトルエンディアンでバイト配列に格納
            img_565_bytes[idx] = pixel & 0xFF
            img_565_bytes[idx+1] = (pixel >> 8) & 0xFF
            idx += 2

        # 確認用: ファイルに書き出す
        with open("output.rgb565", "wb") as f:
            f.write(img_565_bytes)

        print(f"'{IMAGE_PATH}' を 160x160 の RGB565 形式に変換しました。")
        print(f"ファイル 'output.rgb565' に保存しました。({len(img_565_bytes)} bytes)")
        print("\n次のステップに進んでください。")

except FileNotFoundError:
    print(f"エラー: ファイル '{IMAGE_PATH}' が見つかりません。パスを確認してください。")
except Exception as e:
    print(f"エラーが発生しました: {e}")
