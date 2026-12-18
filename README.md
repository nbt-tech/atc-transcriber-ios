# ATC Transcript (iOS)

個人利用向けの LiveATC 音声モニター／英語文字起こしアプリです。iOS 17 以降、SwiftUI で構成します。

## 開発状況

このリポジトリは Windows 上で作成しています。フィード選択 UI、LiveATC HTTP 受信、AudioFileStream/AudioConverter による MP3→PCM 経路、左右別の英語 Speech 認識、モニター再生、切断時の指数バックオフ、診断ログ、アイコン、IPA workflow を実装中です。

**未検証:** iOS/macOS SDK がない Windows 環境のため、XcodeGen 生成・コンパイル・実機動作・ATC認識精度は未確認です。LiveATC の30秒切断をまたぐ受信、左右分離、Speech の長時間認識、無音時の誤認識を iPhone 実機で確認してください。音声認識は iOS Speech framework の `en-US` を使い、認識精度は実機評価前です。

## ビルド

GitHub Actions の `Build unsigned IPA` を手動実行すると macOS 上でビルドし、ad-hoc 署名した IPA を artifact として保存します。Sideloadly で無料 Apple ID 署名してインストールしてください。

## LiveATC

初期プリセットは RJTT/RJAA の mount 名を使います。配信元の変更や利用条件に従い、個人受信の範囲で使用してください。受信実装では Safari User-Agent と LiveATC Referer を設定し、切断時に再接続します。
