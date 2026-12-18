# ATC Transcript (iOS)

個人利用向けの LiveATC 音声モニター／英語文字起こしアプリです。iOS 17 以降、SwiftUI で構成します。

## 開発状況

LiveATCのHTTP受信、minimp3によるMP3→PCM変換、左右別の無音区間検出、WhisperKit large-v3 Core ML文字起こし、モニター再生、切断時の指数バックオフ、診断ログを実装しています。認識モデルは初回起動時にダウンロードされ、WhisperKitがiOS向け高精度候補として案内する `large-v3-v20240930_626MB` を使います。

**未検証:** WhisperKitのビルド・モデル取得・実機での認識速度とATC認識精度はまだ確認できていません。モデルの初回取得にネット接続と十分な空き容量が必要です。実機では認識待ち時間、長時間運転時のキュー診断、左右チャンネルの音声内容、30秒ごとの再接続後の再生を確認してください。

## ビルド

GitHub Actions の `Build unsigned IPA` を手動実行すると macOS 上でビルドし、ad-hoc 署名した IPA を artifact として保存します。Sideloadly で無料 Apple ID 署名してインストールしてください。

## LiveATC

初期プリセットは RJTT/RJAA の mount 名を使います。配信元の変更や利用条件に従い、個人受信の範囲で使用してください。受信実装では Safari User-Agent と LiveATC Referer を設定し、切断時に再接続します。
