# BikeKeyGuard iPhoneアプリ

ESP32 自転車鍵忘れ防止システムの iPhone アプリ。Mac がなくても、GitHub Actions（クラウド上の Mac）でビルドし、AltStore で iPhone に入れる。

できること:

- バックグラウンドで BikeKeyGuard（ESP32）に自動接続する
- 鍵が挿さったまま Bluetooth が切れたら、通知欄に「鍵の抜き忘れ」を出す
- 接続のたびに日付と曜日（`TIME:yyyymmdd,EEE`）を自動送信するので、月曜レポートも通知欄に出る（nRF Connect の手動 Write は不要）
- アプリ画面で接続状態・鍵の状態・直近の月曜レポートを確認できる

ESP32 側の変更は不要（検証済みファームウェアをそのまま使う）。

## 全体の流れ

1. GitHub にリポジトリを作って、このフォルダの中身を push する
2. GitHub Actions が自動でビルドし、未署名 IPA（`BikeKeyGuard.ipa`）を作る
3. Windows PC に AltServer を入れて、iPhone に AltStore をインストールする
4. IPA を AltStore 経由で iPhone に入れる（無料 Apple ID で署名される）
5. 以後は7日ごとに署名を更新する（AltStore が自動更新を試みる）

## 手順1: GitHub リポジトリを作って push する

1. GitHub アカウントを作る（持っていればそのまま使う）。
2. 新しいリポジトリを作る（名前は自由。例: `bike-key-ios`）。
   - public なら GitHub Actions の macOS ランナーは無料。
   - private でも無料プランの範囲に収まる見込み（1ビルド数分）。コードを公開したくなければ private でよい。
3. このフォルダの中身をすべて push する。`.github/workflows/ios.yml` も忘れずに含めること（隠しフォルダなので、ファイル選択で漏れやすい）。
   - push するもの: `project.yml`、`Sources/`、`Assets.xcassets/`、`.github/`、`README.md`、`.gitignore`
   - `Info.plist` と `BikeKeyGuard.xcodeproj` はビルド時に自動生成されるので、なくてよい。

## 手順2: IPA をダウンロードする

1. GitHub のリポジトリページで「Actions」タブを開く。
2. push すると自動でビルドが始まる。手動で回す場合は左の「iOS Build」→「Run workflow」。
3. ビルドが終わったら、その実行結果ページの下部「Artifacts」から `BikeKeyGuard-ipa` をダウンロードする。中に `BikeKeyGuard.ipa` が入っている。
4. ビルドが失敗したら、Actions のログを Muse に見せること。

## 手順3: Windows PC の準備（AltServer）

1. Apple 公式サイトから **iTunes** と **iCloud** を入手してインストールする。
   - **Microsoft Store 版は不可**とされている。必ず Apple 公式サイトのインストーラを使うこと。
2. AltStore 公式サイト（altstore.io）から Windows 用 **AltServer** を入手してインストールする。
3. AltServer を起動する（タスクトレイに常駐する）。

## 手順4: iPhone の準備と AltStore インストール

1. iPhone を USB ケーブルで PC につなぎ、「このコンピュータを信頼しますか？」で「信頼」を選ぶ。
2. iTunes で iPhone を選び、「Wi-Fi 経由でこの iPhone と同期」にチェックを入れて適用する（自動更新に必要）。
3. iOS 16 以降は、設定 > プライバシーとセキュリティ > **デベロッパモード** を有効化する（再起動が入る）。
4. タスクトレイの AltServer アイコンをクリックし、「Install AltStore」→ 自分の iPhone を選ぶ。
5. Apple ID とパスワードを入力する（AltStore がアプリ署名に使う。認証は Apple に対して行われる）。
6. iPhone のホーム画面に AltStore が入ったら開く。初回は 設定 > 一般 > VPNとデバイス管理 で、自分の Apple ID のプロファイルを「信頼」する。

## 手順5: BikeKeyGuard アプリを入れる

1. `BikeKeyGuard.ipa` を iPhone に渡す（ファイルアプリに入れる、AirDrop、クラウド経由など）。
2. AltStore を開き、「My Apps」タブの「+」から `BikeKeyGuard.ipa` を選ぶ。
3. 署名とインストールが終わったら、ホーム画面の BikeKeyGuard を開く。
4. 初回起動時に通知の許可と Bluetooth の許可を求められるので、どちらも許可する。

## 7日ごとの署名更新について

無料 Apple ID の署名は **7日で期限切れ**になり、期限切れアプリは開けない。

- PC と iPhone が**同じ Wi-Fi** にいて、AltServer が起動していれば、AltStore が自動で更新を試みる。
- 自動更新が通らない環境（寮・学校の Wi-Fi など）では、USB でつないで AltStore の「My Apps」から手動で Refresh する。
- **発表の前日までに一度更新しておくこと。** 当日に期限切れだと開けない。
- 無料アカウントの制限: 同時に有効なサイドロードアプリは **3つまで**。App ID は10個まで（各1週間で失効）。

## テストチェックリスト

ESP32 の電源を入れた状態で確認する。**nRF Connect が接続中だとアプリは接続できない**（BLE は1対1）ので、テスト時は nRF Connect を切断しておくこと。

- [ ] アプリを開くと「接続中」になり、鍵の状態（挿さっている／抜けている）がレバー操作に合わせて変わる
- [ ] レバーを押したまま（鍵ON）アプリを閉じ（ホームに戻る）、ESP32 から離れる／ESP32 の電源を切る → 通知欄に「鍵の抜き忘れ」が出る
- [ ] レバーを離した状態（鍵OFF）で離れる → 通知が出ない
- [ ] ESP32 の近くに戻る／電源を入れ直す → アプリを開かなくても自動再接続する（次にアプリを開いたとき「接続中」になっている）
- [ ] 月曜に接続する → 月曜レポートが通知欄に出る（月曜以外は出ないのが正常）
- [ ] アプリをスワイプで強制終了すると自動再接続が止まることを確認する（iOS の仕様。**普段は強制終了しないこと**）

## 注意

- アプリをスワイプで強制終了すると、次に手動で開くまで自動再接続と通知が止まる（iOS の仕様）。閉じるときはホーム画面に戻るだけにする。
- iPhone の Bluetooth は常時オンにしておく。
- バックグラウンド再接続の実機挙動は入れてみるまで確定しない。「アプリを閉じた状態で自転車から離れて通知が来るか」は必ず実測すること。

## ファイル構成

- `project.yml` — XcodeGen 用プロジェクト定義（Info.plist の内容もここに書いてある）
- `Sources/` — Swift ソース（SwiftUI + CoreBluetooth）
- `Assets.xcassets/` — アプリアイコン
- `.github/workflows/ios.yml` — GitHub Actions ビルド定義（未署名 IPA を artifact として出す）
