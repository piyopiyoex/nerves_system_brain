# P13: native helper と boot assets の静的レビュー

## 変更内容

- input_switches: EINTR 時の ioctl 再試行、Linux の SW_LID / SW_TABLET_MODE 定数の使用、標準出力の書き込み失敗の検出。
- boot assets: HOST/NCM 両方の DTB のセンサー定義を生成後に検査する。
- 出力先の親ディレクトリを作成し、追跡対象の boot ディレクトリへの出力を拒否する。
- 一時ディレクトリに成果物と SHA256SUMS を作成し、完成後に公開する。既存出力は上書きしない。
- GPIO 番号・極性・50ms debounce (16進数 32) は変更しない。

## 検証

ホスト C コンパイル (-Wall -Wextra -Werror)、/dev/null に対する失敗終了、Bash 構文検査を実施。Kernel ビルド、DTB 実生成、Elixir テスト、実機検証は未実施。

次回は boot-build の生成物を sha256sum -c SHA256SUMS で確認し、予備 SD カードで起動する。共有 boot assets の更新には通常の A/B upload を使用しない。
