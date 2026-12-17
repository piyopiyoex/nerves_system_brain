# 0014: rootfs を読み取り専用にして p4 初期化を保護する

## 状態

採用

## 背景

PW-SH6 の A/B rootfs と p4 は ext4 であり、rootfs は起動引数 `rw` によって実行中も書き込み可能だった。`/data` は p4 を mount する `/root` への symlink なので、p4 が mount できないとアプリが rootfs 側へ書き込むおそれがある。

Nerves Runtime の標準 `Init` は application partition の mount failure 後に format を試みる。この動作は初回起動には便利だが、既存 p4 の filesystem error に対してデータを失う可能性がある。

## 決定

- A/B layout と ext4 を維持し、4つの U-Boot selector から rootfs を `ro` で起動する。
- p4 を従来どおり `/root` に mount し、`/data -> /root` を維持する。
- `hello_kiosk` は Nerves Runtime の `init_module` を `HelloKioskBrain.StorageInit` に置き換える。明示的な fresh provisioning state がある場合だけ p4 を format し、それ以外の mount failure は format せず degraded boot を続ける。
- 初回 format は成功後に metadata state を `ready` にしてから p4 を writable mount する。旧 media は mount が成功した後に `ready` とする。
- 小さな永続ファイルの置き換えでは file sync、atomic rename、親 directory fsync を行う。メモ追記は truncate 後に file sync する。
- System は既定の Nerves Runtime initializer を変更しない。p4 の自動 format を避けたい他の Nerves アプリは同等の mount-only initializer を設定する。

## 理由

- `ro` は rootfs 側への accidental write と rootfs の実行時変更を防ぐ。
- p4 は A/B rootfs と独立しており、既存の `mix upload` と rollback を保てる。
- fresh provisioning state と `ready` の順序により、p4 を format してよい起動と既存 filesystem の mount failure を分ける。
- ext4 と既存 partition layout を維持するため、kernel と bootloader の変更を必要としない。

## 影響

- p4 が利用できない場合、設定・メモ・SSH host key など p4 上のデータにはアクセスできない。アプリは起動を続けても永続化機能は使えない。
- `mix burn` は従来どおり p4 を初期化する destructive operation であり、事前 backup が必要。
- System 単体では任意の下流アプリが選ぶ Nerves Runtime initializer を差し替えられない。fail-closed policy の採用は各アプリの責務である。
- fsync は power loss に対する保証を強めるが、SD controller の故障・電源断時の媒体挙動・shared p1 の破損は保証しない。

## 再評価条件

- System が提供する全アプリへ fail-closed initializer を強制または標準提供できるようになった場合。
- PW-SH6 で別 filesystem を採用できる kernel と運用上の根拠が得られた場合。
- 物理電源断試験で設定・メモの破損や許容できない書き込み遅延が確認された場合。
