# Podman Offline Lab

Rocky Linux 9 の閉域 VM 1 台で、2 名（最大 10 名）が Rootless Podman を同時に学ぶ PoC 用教材です。外部 RPM リポジトリやコンテナレジストリを演習中に使用しません。

## 構成と前提

- 検証 VM: 4 vCPU / 8 GiB RAM / 50 GiB SSD、Rocky Linux 9、SELinux enforcing、ローカルファイルシステムの `/home`。
- 10 名: 8–16 vCPU / 16–32 GiB RAM / 100–150 GiB SSD を開始目安とし、実測で調整。
- 各参加者: `podlab01` ～ `podlab10` の一般ユーザー。sudo 不要。コンテナ、イメージ、ボリュームはユーザーごとのストレージで管理。SSH は参加者自身の公開鍵を登録。
- イメージ: `localhost/podman-lab/base:1`（Rocky 9、Python 3、SQLite モジュール、curl、tar 等）。SQLite はサーバ型DBではなくファイル型DB。演習では Python の標準ライブラリを利用。
- ネットワーク: 基本は `--network=none`、通信演習のみ `--internal` の専用ネットワーク。Netavark + aardvark-dns を前提とする。ホスト側へのポート公開なし。
- 配布物: 本リポジトリはソースのみ。RPM、ISO、イメージ tar は付属しない。別途管理者が許可された経路で持ち込む。オンライン準備機は同じ CPU アーキテクチャ・Rocky 9 を推奨。ネットワークアクセスできる準備機が存在しない場合は、信頼できる既存のイメージと必要な RPM を管理者から受領する必要がある。
- ホストの Podman と SELinux は変更を最小限にする。Rootless は強いマルチテナント境界ではない。信頼できる研修参加者向け。管理者は閉域化、FW、SSH アクセス制御、容量制限、OS 更新を別途実施する。

## ファイル構成

```
README.md
.gitignore
prepare-online.sh    # 接続可能な準備機でイメージ生成
setup-host.sh        # 閉域 VM の Podman/sshd 準備
admin.sh             # 配布物の設置・アカウント作成・公開鍵登録
init-user.sh         # 参加者が自分の領域へ load
smoke-test.sh        # 参加者単位の簡易動作試験
image/Containerfile
image/notes.py
examples/Containerfile
examples/index.html
examples/.containerignore
docs/EXERCISE.md     # 参加者用課題と手順
docs/ANSWERS.md     # 総合課題の解答例
docs/VALIDATION.md  # 検証状況
```

## 1. 接続可能な準備機（管理者）

Rocky Linux 9 上で Podman を導入し、一般ユーザーの Rootless Podman で実行する例（rootful でも可。ただし一貫して同一ユーザーで実施）。

```bash
sudo dnf install -y podman
bash ./prepare-online.sh
```

`dist/base.tar`、`dist/build-info.txt`、`dist/SHA256SUMS` が生成される。イメージはビルド時点の Rocky 9 タグと RPM を使用しているため、厳密な再現性が必要ならベースイメージの digest と RPM のバージョンを固定すること。チェックサムは転送破損の検知用であり、署名ではない。信頼できる搬入経路と管理者によるイメージスキャンを別途実施する。

ソース一式と `dist/` の3ファイルを許可された媒体で閉域 VM に転送する。GitHub にイメージや鍵をアップロードする必要はない。

## 2. 閉域 VM（管理者）

Podman 等が導入済みの場合:

```bash
sudo bash ./setup-host.sh
```

未導入の場合、OS と同じアーキテクチャ・互換性のある Rocky Linux 9 **DVD ISO**（Minimal/Boot ISO ではなく BaseOS と AppStream を含むもの）を入手して整合性を確認し、読み取り専用でマウントする。

```bash
sudo mkdir -p /mnt/rocky-dvd
sudo mount -o loop,ro /path/to/Rocky-9-dvd.iso /mnt/rocky-dvd
sudo bash ./setup-host.sh /mnt/rocky-dvd
```

外部 repo を全て無効化した DNF コマンドでインストールする。RPM の GPG 検証は有効。DVD が OS より古いと依存関係を解決できない場合がある。`--nogpgcheck` や強制ダウングレードは行わず、適合するメディアまたは管理済みオフライン RPM リポジトリを準備する。既存の sshd 設定は変更しない。SSH の鍵認証・FW・接続元許可は VM 管理者が確認する。

```bash
sudo bash ./admin.sh stage ./dist
sudo bash ./admin.sh create 2
sudo bash ./admin.sh list
# 参加者から受け取った公開鍵のみを指定
sudo bash ./admin.sh key 1 /path/to/person01.pub
sudo bash ./admin.sh key 2 /path/to/person02.pub
```

`create` は既存の管理対象アカウントを維持して不足分だけ追加する。`key` は指定ユーザーの authorized_keys を置換するため、鍵ローテーション時は注意。既存の同名アカウントを取り込まない。公開鍵以外の認証情報はリポジトリに置かない。初期パスワードは設定せず、パスワードをロックする。PAM 付きの標準的な Rocky sshd 設定を前提とする。SSH が拒否される場合は `journalctl -u sshd` と PAM/sshd のポリシーを確認し、パスワード認証の緩和で回避しないこと。

## 3. 参加者

```bash
ssh podlab01@VM_IP
/opt/podman-offline-lab/init-user.sh
/opt/podman-offline-lab/smoke-test.sh
podman info --format '{{.Host.NetworkBackend}}'
```

`netavark` と表示される環境を推奨。初期化は参加者本人の SSH セッションで実行し、sudo は使わない。`podman ps` が他人のコンテナを表示しないことを確認。参加者02は `podlab02@VM_IP` で同様に実施する。演習手順は [docs/EXERCISE.md](docs/EXERCISE.md)。VM 上でも `/opt/podman-offline-lab/docs/EXERCISE.md` で参照できる。

## 4. 10名への拡張・同時操作

```bash
sudo bash ./admin.sh create 10
# 3～10人目の公開鍵をそれぞれ登録する
```

各参加者が `init-user.sh` を実行するため、イメージのストレージ容量は人数分必要。管理者は `df -h /home /opt`、`df -i /home`、`free -h`、`systemd-cgtop` を使って同時負荷を監視する。ユーザーのログイン後、必要に応じて `user-UID.slice` に制限を設定する例（UID を確認して適用）:

```bash
uid=$(id -u podlab01)
sudo systemctl set-property "user-${uid}.slice" MemoryMax=2G CPUQuota=200% TasksMax=512
```

ユーザー単位のディスク容量は別途ファイルシステムのクォータなどで制限する。rootless の名前空間はユーザー間のストレージ分離には有効だが、一般ユーザーのホストシェルからのネットワーク操作や資源枯渇を禁止するものではない。`--internal` は演習用ネットワークの設定であり、強制的なアクセス制御ではない。必要なら VM 外側のファイアウォール、SSH の `Match Group/User` 設定、外部への通信遮断、専用VM方式を検討する。

## 5. 永続化・終了時の注意

- `podman stop/start`: 同じコンテナの書き込みレイヤーは残る。`rm`: そのレイヤーを削除。Named Volume と Bind Mount は別管理。
- `podman volume rm`、`podman system reset`、ホストの `/home` 削除などはデータ喪失につながる。共有研修 VM で管理者が一括 prune/reset しない。
- 自動起動は設定していない。VM 再起動後は `podman start` で既存コンテナを再開、または同じボリュームを指定して再作成する。データ永続化とサービス自動起動は異なる。
- 演習後にユーザーを削除する場合、先に参加者のバックアップを退避し、本人にリソースを停止・削除させる。`userdel -r` はホームを消すため本キットでは自動化しない。
- `podman save` はイメージの保存でありボリュームは含まない。DB を tar でバックアップする前に書き込み元を停止する。実システムでは DB 固有のバックアップ方式も検討する。

## 6. GitHub 公開

ソースのみをコミットする。`.gitignore` を同梱。公開前に `git status --short --ignored` と `git diff --cached` を確認。固定の認証情報は使用していないが、生成物・鍵・実際の接続先などは別途確認する。GitHub の公開範囲やライセンスは運営者が決定する（ライセンス未指定のため本キットには含めていない）。

## 参考

- https://docs.podman.io/en/stable/markdown/podman.1.html
- https://docs.podman.io/en/stable/markdown/podman-save.1.html
- https://docs.podman.io/en/latest/markdown/podman-load.1.html
- https://docs.podman.io/en/stable/markdown/podman-build.1.html
- https://docs.podman.io/en/stable/markdown/podman-network-create.1.html
- https://hub.docker.com/r/rockylinux/rockylinux/tags

実機検証の状態は [docs/VALIDATION.md](docs/VALIDATION.md) を参照。
