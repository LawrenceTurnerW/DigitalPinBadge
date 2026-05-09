### 事前準備

1.  **ファームウェアの書き込み:**
    *   先ほど修正した最新の `firmware_esp32.ino` を、お使いのESP32-C3に書き込み、シリアルモニターを開いておきます。（ボーレート: 115200）
    *   ESP32を起動すると、シリアルモニターに `Waiting a client connection to notify...` と表示されるはずです。

2.  **nRF Connectアプリのインストール:**
    *   お使いのスマートフォンに「nRF Connect for Mobile」アプリをインストールします。
        *   [Google Play (Android)](https://play.google.com/store/apps/details?id=no.nordicsemi.android.mcp)
        *   [App Store (iOS)](https://apps.apple.com/us/app/nrf-connect-for-mobile/id1054362403)

3.  **テスト画像の準備:**
    *   バッジに送信する画像は、**160x160ピクセル**の**RGB565形式**（生のバイナリデータ）である必要があります。
    *   お好きな画像（PNG, JPGなど）をこの形式に変換するために、以下のPythonスクリプトをご利用ください。

    **手順:**
    a.  `Pillow` ライブラリをインストールします:
        ```shell
        pip install Pillow
        ```
    b.  以下の内容で `image_converter.py` というファイルを作成します。

        ```python
        from PIL import Image

        # --- 設定 ---
        IMAGE_PATH = "your_image.png"  # 変換したい画像ファイルへのパス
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

        ```
    c.  スクリプト内の `your_image.png` を、お持ちの画像ファイルの名前に書き換えて、ターミナルで実行します。
        ```shell
        python image_converter.py
        ```
    d.  成功すると、同じフォルダに `output.rgb565` というファイル（サイズ: 51,200バイト）が生成されます。**このファイルをスマートフォンに転送してください。**（メール、クラウドストレージ、USB接続など）

---


### nRF Connectでのテスト手順

1.  **デバイスへの接続:**
    *   ESP32の電源が入っていることを確認します。
    *   スマートフォンで `nRF Connect` を起動し、「Scanner」タブでスキャンを開始します。
    *   `DigitalPinBadge` という名前のデバイスが表示されたら、右側の `CONNECT` ボタンをタップします。
    *   接続に成功すると、シリアルモニターに `Device connected` と表示されます。

2.  **サービスの確認:**
    *   接続後、「Client」タブに切り替わります。
    *   `Unknown Service` という項目が1つ表示されているはずです。そのUUIDが `19B10000-E8F2-...` で始まっていることを確認し、タップして展開します。

3.  **キャラクタリスティックの確認:**
    *   サービスの中に、2つの `Unknown Characteristic` が表示されます。
        *   `...-10001-...` (制御用)
        *   `...-10002-...` (データ送信用)
        *   それぞれの右側にある、**上向きの矢印が3つ並んだアイコン**をタップして、両方のキャラクタリスティックで通知（Notification）を有効にしてください。（必須ではありませんが、デバッグに役立ちます）

4.  **画像転送の開始 (制御コマンド `0x01`):**
    *   **制御用** (`...-10001-...`) の右側にある**上向き矢印1つのアイコン（Write value）**をタップします。
    *   `Type` を `BYTE ARRAY` にします。
    *   `Value` フィールドに、以下の5バイトを16進数で入力します。
        *   `0100C80000`
        *   内訳: `01` (転送開始コマンド) + `00C80000` (51200の4バイトリトルエンディアン表現)
    *   `SEND` をタップします。
    *   成功すると、シリアルモニターに `Image transfer started...` と表示され、**バッジの画面が青色に変わり "RECEIVING..." と表示されるはずです。**

5.  **画像データの送信 (データキャラクタリスティック):**
    *   **データ送信用** (`...-10002-...`) の右側にある**上向き矢印1つのアイコン（Write value）**をタップします。
    *   `Type` が `BYTE ARRAY` になっていることを確認します。
    *   右上にある **本のアイコン（Select file）** をタップします。
    *   `MIME type` を `application/octet-stream` に設定します。
    *   `SELECT FILE` ボタンを押し、スマートフォンに転送しておいた `output.rgb565` ファイルを選択します。
    *   `SEND` をタップします。
    *   nRF Connectが自動的にファイルをチャンクに分割して送信を開始します。シリアルモニターに `Data received...` のログが多数流れます（コードのコメントを外した場合）。

6.  **画像転送の終了 (制御コマンド `0x02`):**
    *   データの送信が完了したら（nRF Connectのプログレスバーが100%になります）、**制御用** (`...-10001-...`) の書き込みダイアログに再度移動します。
    *   `Value` フィールドを `02` （転送終了コマンド）に変更します。
    *   `SEND` をタップします。
    *   成功すると、シリアルモニターに `Image transfer ended...` `Displaying image...` と表示され、**バッジの画面に転送した画像が表示されるはずです。**

### うまくいかない場合

*   シリアルモニターのエラーメッセージを確認してください。（`SIZE ERROR!`, `IMG ERROR!` など）
*   nRF Connectのログ（`Log` タブ）で、書き込みが失敗していないか確認してください。
*   ESP32を再起動して、もう一度試してみてください。
