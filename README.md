# Podman 演習環境（簡易版・閉域演習用共通PW）

Rocky Linux 9 VM 1台で、参加者ごとの Rootless Podman 環境を作る。初期値は2人、最大10人。参加者には sudo を付与しない。コンテナの中に Podman を入れる構成ではない。

## 構成・前提

- lab01〜lab10：各自のホーム、Podmanストレージ、ボリュームを使用。SSHはユーザー名・パスワード認証（公開鍵不要）。全演習ユーザーの共通PWは `hoge`。接続先の表記も `hoge` とする。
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

`lab.sh`、`README.md`、`podman-hands-on.md`、`assets/` を承認済みの搬入経路で対象VMへ転送する。チェックサムは搬入時の破損確認用であり、署名や信頼できる経路の代替ではない。

## 2. 2人分の構築（閉域VM）

管理者として、転送先のディレクトリで実行する。SSH設定を変更するため、VMコンソールまたは既存の管理者セッションを維持する。対象の演習ユーザーのパスワードは自動で `hoge` に設定する。再実行時も上書きする。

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
  install -y podman shadow-utils fuse-overlayfs slirp4netns openssh-server curl openssl
```

検証は全参加者の同名Webコンテナを同時に稼働させ、各ポートの応答・Rootless状態・ストレージ分離・コンテナ削除後のデータ保持を確認する。検証用コンテナ・ボリュームは自動削除する。演習で使用するポートが空いている状態で実施する。

既存の管理対象外の `lab01` 等が存在すると停止する。前の詳細版で作成済みのアカウントは管理マーカーのUIDが一致すれば再利用するが、旧イメージタグが同一の場合は既存イメージを使用する。新規VMでの検証を推奨。人数を減らして再実行しても既存ユーザーは削除しない。

## 3. SSHログイン（ID・PW認証）

`setup 2` を実行すると、管理対象の `lab01` と `lab02` に共通パスワード `hoge` を自動設定する。対話入力は不要。再実行時も対象ユーザーのパスワードを `hoge` に戻す。

| 項目 | 参加者1 | 参加者2 |
|---|---|---|
| 接続先 | hoge | hoge |
| SSH ID | lab01 | lab02 |
| SSH PW | hoge | hoge |
| SSHポート | 22 | 22 |

**閉域の使い捨て演習VM専用。** このパスワードは配布ファイルに平文で記載されている。実環境・外部公開環境・機密データを扱う環境には使用しない。スクリプトは個々の演習アカウントにソルト付きハッシュを設定し、ホスト全体のPAMパスワード品質設定は変更しない。

スクリプトは `/etc/ssh/sshd_config.d/00-podman-lab.conf` を作成し、管理マーカーのある演習ユーザーだけに次の設定を適用する（2人の場合）。

```text
Match User lab01,lab02
    AuthenticationMethods password
    PasswordAuthentication yes
    PubkeyAuthentication no
    KbdInteractiveAuthentication no
    PermitEmptyPasswords no
```

`sshd -t` と `sshd -T -C` による構文・適用設定の検査を実施し、成功した場合は `sshd` をreloadする。失敗時は追加設定を復元する。一般の管理者やrootのSSH設定は変更しない。Rocky標準の `Include /etc/ssh/sshd_config.d/*.conf` が必要。既存のMatch、AllowUsers/DenyUsers、PAM等のポリシーによりログインが拒否される場合は管理者が確認する。接続元の制限やfirewalldは組織の規則に従い別途設定する。

管理者が共通パスワードを再設定する場合は `sudo bash lab.sh setup 2` を再実行する（対象2人のPWが `hoge` に戻る）。

接続先 `hoge` はIPアドレスそのものではなく、演習VMを指すホスト名または置換用の表記である。参加者の端末側でDNSまたはhostsファイルを設定するか、コマンド内の `hoge`（@の右側）を実際のVMのIPアドレスに置き換える。VMのIPは管理者が `ip -br addr` で確認する。例えばVMのIPが `192.0.2.10` の場合、クライアント側hostsに `192.0.2.10 hoge` を登録する（このIPは説明用であり実際の値に置換する）。VMのIPやホスト名はスクリプトから変更しない。同じVM上から接続する場合は `ssh lab01@localhost` または `ssh lab02@localhost` を使える。初回接続時はホスト鍵の指紋を管理者の情報と照合する。

```bash
ssh -o PreferredAuthentications=password -o PubkeyAuthentication=no lab01@hoge
# パスワード hoge を入力（表示されない）
```

lab02の場合：

```bash
ssh -o PreferredAuthentications=password -o PubkeyAuthentication=no lab02@hoge
```

ログイン後：

```bash
whoami
podman info --format '{{.Host.Security.Rootless}}' # true
podman images
```

管理者が適用設定を確認する場合（addrは実際のクライアントIPに置き換える）：

```bash
sudo sshd -t
sudo sshd -T -C user=lab01,host=localhost,addr=127.0.0.1 | grep -E '^(authenticationmethods|passwordauthentication|pubkeyauthentication|kbdinteractiveauthentication|permitemptypasswords) '
sudo passwd -S lab01
sudo journalctl -u sshd -n 30 --no-pager
```

`verify` はPodmanの検証であり、パスワードでのSSHログインそのものは参加者端末から実際に確認する。演習終了後は必要に応じて第6節の全環境削除を実行する。

## 4. 演習（参加者向け）

詳細は [podman-hands-on.md](podman-hands-on.md) を参照する。全15章の実行コマンド、入力場所、想定結果を掲載している。演習用環境変数の設定は不要。

**実行場所：SSHログイン後のVM上（lab01またはlab02。rootでは実行しない）**

```bash
whoami
podman images
podman run --rm --pull=never localhost/podman-lab/base:1 echo hello
```

`hello` が表示されたら教材の第2章から進める。参加者個人の初期化は教材第15章を参照する。

## 5. 10人への拡張

元の資材があるディレクトリで管理者が実行。

```bash
sudo bash lab.sh setup 10
sudo bash lab.sh verify 10
```

lab01〜lab10のパスワードはすべて `hoge` に自動設定する（既存の対象ユーザーも上書き）。CPU・メモリ・ディスク使用量を確認する。

## 6. 管理者による全環境削除（reset-all）

**全参加者の成果物が消える破壊的操作。** 演習を終了し、必要なデータを退避してから、VMコンソールまたは管理者のSSHセッションで実行する。前のバージョンで作成した管理マーカーにも対応する。

```bash
cd /root/learn-podman
sudo bash lab.sh reset-all --yes
```

対象は `/var/lib/podman-lab/labXX.uid` の管理マーカーと実UIDが一致するアカウントのみ。人数を指定する必要はなく、過去に10人分作った場合も全員を対象とする。未管理の同名アカウントは削除しない。

処理順序：ログインのロック・既存セッションの終了、各ユーザー権限での `podman system reset --force`、linger解除・ユーザーサービス停止、ユーザーとホームの削除、既知のリソース制限ファイルの削除、演習専用SSH設定の削除と再読込、共有配布ファイル・管理マーカーの削除。異常時は停止する。途中で失敗すると一部削除済み、対象ユーザーがロック済みの状態になることがある。エラーを確認して復旧すること。別ファイルシステムをホームにマウントした場合は事前にアンマウントする。

削除しないもの：元の `assets/`、作業元の `lab.sh` と教材、PodmanやSSHのRPM、rootのPodman管理領域、他のユーザーのデータ、既存のSSHサービス有効化状態、手動変更したhostsやその他ホスト設定。全VMの初期状態まで戻す機能ではない。ユーザーがホーム以外に作成したファイルや外部ストレージも自動探索・削除しない。

削除後の確認（2人構成の例）：

```bash
getent passwd lab01 lab02
ls -ld /home/lab01 /home/lab02 /opt/podman-lab /var/lib/podman-lab
ls -l /etc/ssh/sshd_config.d/00-podman-lab.conf
```

上記は管理対象がすべて削除されていれば出力なし、または「そのようなファイルやディレクトリはありません」となる。未管理のファイルを残した場合は警告が出る。

再構築する場合（元のassetsはそのまま使える）：

```bash
sudo bash lab.sh setup 2
sudo bash lab.sh verify 2
```

## 7. 参加者間の分離と限界

Rootless Podmanではコンテナ内rootがホストのrootになるわけではない。各参加者のホームは0700、コンテナ管理領域とUID/GIDマッピングは別々、CPU/メモリ/プロセス数はユーザースライスで制限する。`verify` は参加者間のホームの探索権限も検査する。

ネットワーク不要の単独コンテナ演習では追加のネットワーク分離を選択できる（ネットワーク・Web演習には使わない）。

```bash
podman run --rm -it --pull=never --network=none localhost/podman-lab/base:1 sh
```

`--privileged`、`--network=host`、`--pid=host`、ホスト全体やPodmanソケットのバインドマウントは通常の演習では使わない。参加者はSSHで自分の非特権ホストアカウントに入ってから `podman exec` / `podman run` でコンテナ内を操作する。これらは演習ルールであり、参加者自身が実行するPodmanのオプションを強制的に制限する機能ではない。

**他環境への影響を一切なくすことは1台の共有カーネル上では保証できない。** ディスククォータ、I/O制限、ホストポートの強制割当、参加者間の通信遮断は未実装。ネットワーク演習との互換性を優先し、ホストのファイアウォール設定は変更しない。強い隔離が必要なら参加者ごとにVMを払い出し、専用仮想ディスク・リソース上限・仮想ネットワークの通信制御を組み合わせる。VMでも物理ホストは共有し得るため絶対的な無影響を保証するものではない。

## 8. 注意・トラブルシューティング

- ユーザー分離はRootless Podmanの管理領域単位。VM単位の隔離ではない。カーネル、ネットワーク、ポート、ディスクは共有。他の参加者がlocalhostのHTTPポートへ接続できることがある。信頼できる参加者向けとし、攻撃演習・機密データは扱わない。
- 外部接続の禁止はSandbox側のネットワークポリシーで担保する。`--pull=never` はイメージの自動取得を禁止するだけ。
- rootlessで失敗する場合は `grep '^lab01:' /etc/subuid /etc/subgid`、`loginctl user-status lab01`、`podman info`（本人）を確認。SELinuxを無効化しない。
- ポート競合は管理者が `ss -lnt` で確認。ディスク容量は `df -h` と各自の `podman system df` で確認。ディスククォータは未実装。
- `setup` ではsystemdユーザースライスへ制限を設定し、lingerを有効にするためログアウト後もプロセスが動作し得る。演習終了時は各自でコンテナを停止する。
- 旧版の2人分の基本検証は利用者の環境でPASS。今回追加した reset-all、ホーム分離検証、停止タイムアウト変更はRocky Linux VM上で未検証。まず2人で `verify` を実施し、ID・PWによるSSHログイン・閉域通信・一方のreset後の他方のデータ保持も手動で確認してから拡張する。
