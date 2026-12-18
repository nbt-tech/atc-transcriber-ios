# ATC Transcript (iOS)

個人利用向けの LiveATC 音声モニター／英語文字起こしアプリです。iOS 17 以降、SwiftUI で構成します。

## 開発状況

このリポジトリは Windows 上で作成した初期プロジェクトです。フィード選択 UI、LiveATC HTTP 受信、切断時の指数バックオフ、診断ログ、アイコン、IPA workflow の骨組みがあります。

**未完成:** MP3 frame parsing/PCM decoding、L/R 分離、スピーカー再生、PCM の Speech 入力は未実装です。そのため現状は文字起こしアプリとして動作せず、受け入れ条件を満たしません。これらを実装して macOS/iPhone で検証する必要があります。音声認識の候補は iOS Speech framework の英語ロケールですが、ATC 数字認識の精度は実機評価前です。

## ビルド

GitHub Actions の `Build unsigned IPA` を手動実行すると macOS 上でビルドし、ad-hoc 署名した IPA を artifact として保存します。Sideloadly で無料 Apple ID 署名してインストールしてください。

## LiveATC

初期プリセットは RJTT/RJAA の mount 名を使います。配信元の変更や利用条件に従い、個人受信の範囲で使用してください。受信実装では Safari User-Agent と LiveATC Referer を設定し、切断時に再接続します。
