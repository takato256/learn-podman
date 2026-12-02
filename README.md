# Podman 演習環境（簡易版）

Rocky Linux 9 VM 1台で、参加者ごとの Rootless Podman 環境を作る。初期値は2人、最大10人。参加者には sudo を付与しない。コンテナの中に Podman を入れる構成ではない。

## 構成・前提

- lab01〜lab10：各自のホーム、Podmanストレージ、ボリュームを使用。
- ホスト公開ポートは lab01=18081、lab02=18082、…、lab10=18090。127.0.0.1 のみにバインドする演習。
- 共通の配布イメージ：`localhost/podman-lab/base:1`（BusyBox）。各ユーザーのストレージにロードする。
- Rocky Linux 9、systemd、cgroups v2、SELinux Enforcing推奨。ローカルのホームディレクトリを使う。
- VM目安：2人は4 vCPU/8GB RAM/40GB、10人は8 vCPU/16〜24GB RAM/100GB以上。実負荷に応じて調整。
- 1ユーザーのリソース上限：CPU 1論理CPU相当、メモリ1.5GiB（1GiBで抑制開始）、TasksMax=512。ディスク制限はなし。

## 1. 資材準備（インターネットに接続できる Rocky Linux 9）

対象VMと同じCPUアーキテクチャ・互換性のある Rocky 9 の環境で実行する。配布ZIPにはRPM・イメージ本体は入っていない。

```bash
# イメージのみ（対象VMにPodmanと依存パッケージが導入済みの場合）
sudo bash lab.sh prepare

# またはイメージとRPM一式（対象VMにPodmanがない場合）
sudo bash lab.sh prepare all
```

`assets/` が自動生成される。RPMの取得先は準備側の有効なリポジトリ。対象OSとパッケージの互換性を確認する。既存のRPM一式に別バージョンを混ぜない。イメージタグは固定digestではないため、再現性が必要なら組織で承認済みのdigestを指定するようスクリプトを変更する。

`lab.sh`、`README.md`、`assets/` を承認済みの搬入経路で対象VMへ転送する。チェックサムは搬入時の破損確認用であり、署名や信頼できる経路の代替ではない。

## 2. 2人分の構築（閉域VM）

管理者として、転送先のディレクトリで実行する。

```bash
sudo bash lab.sh setup 2
sudo bash lab.sh verify 2
```

Podman未導入で `assets/rpms/` がある場合、ローカルRPMからインストールする。Podman導入済みの場合はRPM導入を省略する。不足パッケージがあれば管理者が補う。RPMインストール時はRockyの署名鍵を使用する（事前に信頼済み鍵を用意）。

RPMを取得できない場合は Rocky Linux 9 のフルDVD ISOを利用する方法もある（マウントパス例）。

```bash
sudo mkdir -p /mnt/rocky
sudo mount -o loop,ro Rocky-9-dvd.iso /mnt/rocky
sudo dnf --disablerepo='*' \
  --repofrompath=lab-baseos,file:///mnt/rocky/BaseOS \
  --repofrompath=lab-appstream,file:///mnt/rocky/AppStream \
  --setopt=lab-baseos.gpgcheck=1 --setopt=lab-appstream.gpgcheck=1 \
  --setopt=lab-baseos.gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-9 \
  --setopt=lab-appstream.gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-9 \
  install -y podman shadow-utils fuse-overlayfs slirp4netns openssh-server curl
```

検証は全参加者の同名Webコンテナを同時に稼働させ、各ポートの応答・Rootless状態・ストレージ分離・コンテナ削除後のデータ保持を確認する。検証用コンテナ・ボリュームは自動削除する。演習で使用するポートが空いている状態で実施する。

既存の管理対象外の `lab01` 等が存在すると停止する。前の詳細版で作成済みのアカウントは管理マーカーのUIDが一致すれば再利用するが、旧イメージタグが同一の場合は既存イメージを使用する。新規VMでの検証を推奨。人数を減らして再実行しても既存ユーザーは削除しない。

## 3. ログイン準備

固定パスワード・秘密鍵は配布しない。SSHの認証は管理者が参加者ごとに用意する。公開鍵認証を推奨。例えば、参加者本人から受け取った公開鍵ファイル `lab01.pub` を管理者が検証し、以下を実行する（新規アカウント用。既存のauthorized_keysは上書きしない）。

```bash
sudo install -d -m 700 -o lab01 -g lab01 /home/lab01/.ssh
sudo test ! -e /home/lab01/.ssh/authorized_keys && \
  sudo install -m 600 -o lab01 -g lab01 lab01.pub /home/lab01/.ssh/authorized_keys
sudo restorecon -RF /home/lab01/.ssh
```

lab02以降も同様。環境のSSH/PAM設定によりアカウントのロック状態等の調整が必要な場合は管理者が対応する。パスワード認証を組織が許可している場合は `sudo passwd lab01` で個別設定も可能（使い回し禁止）。SSHの許可元とfirewalldは組織のルールに合わせる。スクリプトはfirewalldやSSH認証設定を変更しない。

```bash
ssh lab01@VM_IP
# 参加者別にログインする。sudo podman は使わない。
podman info --format '{{.Host.Security.Rootless}}' # true
podman images
```

## 4. 演習（参加者向け）

SSHで自分のユーザーにログインして実施する。外部アクセス防止のため `--pull=never` を明示する（これ自体は通信遮断機能ではない）。各演習で使う名前は自分の管理領域内で一意にする。

```bash
IMAGE=localhost/podman-lab/base:1
PORT=$((18080 + 10#${USER#lab}))
```

### 1. 基本操作

```bash
podman run -d --pull=never --name demo "$IMAGE" sleep 3600
podman ps
podman exec demo echo hello
podman stop demo
podman start demo
podman rm -f demo
```

### 2. コンテナ書き込みレイヤー

```bash
podman run -d --pull=never --name writable "$IMAGE" sleep 3600
podman exec writable sh -c 'echo test > /tmp/message'
podman stop writable
podman start writable
podman exec writable cat /tmp/message  # test
podman rm -f writable
podman run --rm --pull=never "$IMAGE" cat /tmp/message # 存在しない（想定）
```

### 3. 名前付きボリュームによる永続化

```bash
podman volume create labdata
podman run --rm --pull=never -v labdata:/data "$IMAGE" sh -c 'echo persistent > /data/message'
podman run --rm --pull=never -v labdata:/data:ro "$IMAGE" cat /data/message
podman volume inspect labdata
```

最初のコンテナは削除されているが、別コンテナから `persistent` を参照できる。

### 4. バインドマウント・SELinux

```bash
mkdir -p ~/podman-lab-work/web
printf 'hello from %s\n' "$USER" > ~/podman-lab-work/web/index.html
podman run --rm --pull=never -v "$HOME/podman-lab-work/web:/data:ro,Z" "$IMAGE" cat /data/index.html
ls -Zd ~/podman-lab-work/web
```

`:Z` は対象ディレクトリをコンテナ専用のSELinuxラベルに変更する。共有資材やホーム全体などには付けない。

### 5. Webコンテナとポート公開

```bash
podman run -d --pull=never --name web -p "127.0.0.1:$PORT:8080" \
  -v "$HOME/podman-lab-work/web:/www:ro,Z" "$IMAGE" httpd -f -p 8080 -h /www
curl "http://127.0.0.1:$PORT/"
podman port web
podman rm -f web
```

別の参加者も同名 `web` で同時に起動できるが、ホスト公開ポートは重複させない。

### 6. イメージビルド

```bash
cd ~/podman-lab-work
cat > Containerfile <<'BUILD'
FROM localhost/podman-lab/base:1
COPY web/index.html /www/index.html
CMD ["httpd", "-f", "-p", "8080", "-h", "/www"]
BUILD
podman build --pull=never --network=none -t localhost/my-web:1 .
podman run --rm --pull=never localhost/my-web:1 cat /www/index.html
```

### 7. ネットワーク・Pod

```bash
podman network create labnet
podman network inspect labnet
podman pod create --name labpod --network labnet
podman run -d --pull=never --pod labpod --name member "$IMAGE" sleep 3600
podman pod ps
podman pod rm -f labpod
podman network rm labnet
```

### 8. イメージの保存・復元

```bash
podman save -o ~/podman-lab-work/my-web.tar localhost/my-web:1
podman rmi localhost/my-web:1
podman load -i ~/podman-lab-work/my-web.tar
podman images
```

### 9. 障害調査

```bash
podman run --pull=never --name failed "$IMAGE" sh -c 'echo error >&2; exit 1'
# 終了コード1が想定結果。続けて調査する。
podman ps -a
podman logs failed
podman inspect --format '{{.State.ExitCode}}' failed
podman rm failed
```

### 10. 演習の初期化

自分の演習ユーザーで実行。**自分のPodmanデータすべてと `~/podman-lab-work` を削除**する。必要な成果物は退避する。実行後、共通イメージを再ロードする。

```bash
/opt/podman-lab/lab.sh reset --yes
```

## 5. 10人への拡張

元の資材があるディレクトリで管理者が実行。

```bash
sudo bash lab.sh setup 10
sudo bash lab.sh verify 10
```

新規ユーザーのSSH認証を準備する。CPU・メモリ・ディスク使用量を確認する。

## 6. 注意・トラブルシューティング

- ユーザー分離はRootless Podmanの管理領域単位。VM単位の隔離ではない。カーネル、ネットワーク、ポート、ディスクは共有。他の参加者がlocalhostのHTTPポートへ接続できることがある。信頼できる参加者向けとし、攻撃演習・機密データは扱わない。
- 外部接続の禁止はSandbox側のネットワークポリシーで担保する。`--pull=never` はイメージの自動取得を禁止するだけ。
- rootlessで失敗する場合は `grep '^lab01:' /etc/subuid /etc/subgid`、`loginctl user-status lab01`、`podman info`（本人）を確認。SELinuxを無効化しない。
- ポート競合は管理者が `ss -lnt` で確認。ディスク容量は `df -h` と各自の `podman system df` で確認。ディスククォータは未実装。
- `setup` ではsystemdユーザースライスへ制限を設定し、lingerを有効にするためログアウト後もプロセスが動作し得る。演習終了時は各自でコンテナを停止する。
- スクリプトとREADMEの構文・対応関係は確認済みだが、Rocky Linux VM上の実行検証は未実施。まず2人で `verify` を実施し、SSHログイン・閉域通信・一方のreset後の他方のデータ保持も手動で確認してから拡張する。
