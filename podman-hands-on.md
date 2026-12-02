# Podman 基礎ハンズオン教材

Rocky Linux 9 / Rootless Podman / 閉域 Sandbox 対応

## はじめに

本教材は、Linux の基本操作（`cd`、`ls`、`cat` など）を理解しているコンテナ初心者を対象とする。配布された `podman-lab-direct.zip` で構築した参加者別環境で、コンテナの作成からデータ永続化、ネットワーク、イメージ作成、障害調査までを学ぶ。

- 想定時間：基本編（第1〜8章）約90分、応用編（第9〜15章）約90分。進行により調整する。
- 前提：管理者による `lab.sh setup 2` と `lab.sh verify 2` が完了し、参加者の SSH ID・PW認証が設定済みであること。
- 演習ユーザー：`lab01`〜`lab10`。検証環境では `lab01` と `lab02`。共通PWは `hoge`、接続先の表記も `hoge`。
- 使用イメージ：`localhost/podman-lab/base:1`（BusyBox 1.37 を基に事前配布されたイメージ）。
- インターネット接続は不要。演習では `podman pull`、`dnf install` を実行しない。
- コマンドは上から順に実行する。章を飛ばす場合は、第2章の準備と依存する演習を済ませる。
- コードブロック内の `#` はコメント。プロンプト記号は付けていない。`bash` または `sh` のブロックを実行し、`text` のブロックは図や想定結果として読む。
- 演習用の `export`、変数定義、`source` は不要。イメージ名・ポート・作業パスを直接指定する。`~` は現在ログインしているユーザーのホームディレクトリを示す。`echo $?` の `$?` は直前のコマンドの終了コードを表示するシェルの特殊パラメーターで、事前設定は不要。

- 実行結果は例であり、ID・日時・IP・バージョンなどは環境によって異なる。
- **参加者は `sudo podman` を実行しない。** 共有 VM の管理設定も変更しない。

### コマンドを入力する場所

| 表記 | 入力する場所 | プロンプト例（入力不要） |
|---|---|---|
| 【PC】 | 参加者のPC、またはSSH接続前の端末 | `user@pc` |
| 【VM・演習ユーザー】 | SSHログイン後のRocky Linux上（lab01〜lab10） | `[lab01@localhost ~]$` |
| 【コンテナ内】 | `podman run -it` や `podman exec -it` で入ったBusyBox内 | `/ #` |
| 【管理者】 | Rocky Linuxの管理端末（rootまたはsudo可能なユーザー） | `[root@localhost ~]#` |

`exit` でコンテナ内からVMの演習ユーザーに戻る。VMの演習ユーザーから `exit` するとSSH接続が終了する。場所が分からなくなった場合は `whoami` と `hostname` で確認する（コンテナ内のrootはVMのrootとは異なる）。

## 第1章 コンテナとPodmanの基礎知識

### 1.1 コンテナとは

コンテナは、アプリケーションの実行に必要なファイルやライブラリをまとめ、他のプロセスから一定の範囲で分離して実行する仕組みである。VMとは異なり、通常はホストOSのLinuxカーネルを共有する。

```text
仮想マシン方式                     コンテナ方式
+----------+ +----------+          +----------+ +----------+
| アプリ A | | アプリ B |          | アプリ A | | アプリ B |
| ライブラリ| | ライブラリ|          | ライブラリ| | ライブラリ|
| ゲストOS | | ゲストOS |          |コンテナ A| |コンテナ B|
+----------+ +----------+          +----------+ +----------+
| ハイパーバイザー       |          | Podman / OCIランタイム  |
+-----------------------+          +-----------------------+
| ハードウェア           |          | LinuxホストOS・カーネル  |
+-----------------------+          +-----------------------+
```

| 項目 | VM | コンテナ |
|---|---|---|
| OSカーネル | ゲストごとに独立 | 通常ホストと共有 |
| 起動 | OS起動が必要 | アプリのプロセスを起動 |
| リソース | 比較的大きい | 比較的小さい傾向 |
| 分離 | VM単位 | namespace等による分離 |

コンテナ技術の主な構成要素：namespace（プロセス、ネットワーク、マウントなどの見え方の分離）、cgroups（CPU・メモリなどの管理）、SELinux（強制アクセス制御）、OCIランタイム（コンテナ起動）。

### 1.2 Podmanとは

PodmanはOCI形式のコンテナやイメージ、Podを管理するツールである。通常のローカル操作では常駐する中央管理デーモンを必要としない。Dockerと似たCLIを備えるが、内部構成やすべてのオプションが同じというわけではない。必要に応じてPodman APIサービスも利用できる。

| 用語 | 説明 |
|---|---|
| イメージ | コンテナの元となる読み取り専用レイヤーと設定 |
| コンテナ | イメージを基に作成した実行環境。書き込みレイヤーを持つ |
| レジストリ | イメージを配布・保管するサービス |
| ボリューム | コンテナとは別に管理されるデータ保存領域 |
| Containerfile | イメージを作成するための手順を記述したファイル |
| Pod | 複数コンテナをまとめ、一部のnamespaceなどを共有する単位 |

```text
 レジストリ -- pull --> ローカルイメージ -- run --> コンテナ
                            ^                         |
                            |                         +-- ボリューム
 Containerfile -- build ----+                         +-- ネットワーク
                            |
                      load / save
                            |
                      イメージアーカイブ
```

### 1.3 Rootless Podmanと今回の構成

Rootless Podmanは一般ユーザーの権限でコンテナを管理する。コンテナ内のrootは通常ホストのrootではなく、ユーザーnamespaceによってホスト上の非特権UIDに対応付けられる。

```text
Rocky Linux 9 VM（共有カーネル）
+-------------------------------------------------------+
| lab01                        lab02                    |
|   Rootless Podman              Rootless Podman         |
|   web コンテナ                 web コンテナ            |
|   labdata ボリューム            labdata ボリューム       |
|   自分のイメージ管理領域        自分のイメージ管理領域   |
|   127.0.0.1:18081             127.0.0.1:18082          |
+-------------------------------------------------------+
```

同じコンテナ名やボリューム名を各ユーザーが使用できる。一方、ホストの公開ポート、ディスク容量、カーネルは共有する。VMと同等の隔離ではなく、localhostに公開したサービスも他ユーザーから接続できる場合がある。演習で秘密情報を扱わない。

### 1.4 BusyBoxとは

BusyBoxは多数の基本的なUnixコマンドを小さな実行ファイルにまとめたツールである。今回のイメージには `sh`、`ls`、`cat`、`sleep`、`httpd` などが含まれる。ホストはRocky Linuxだが、コンテナ内は最小限のBusyBox環境であり、`dnf` や `systemctl` があるとは限らない。

## 第2章 演習環境の準備

### 2.1 SSHでログイン

次のSSH接続方法から自分のID・接続元に合うものを1つ選ぶ。接続先 `hoge` は演習VMのホスト名（または置換用の表記）。DNSやhostsで名前解決できるようにするか、@の右側の `hoge` を管理者から指定された実際のVMのIPアドレスに置き換える。SSHはID（ユーザー名）・PW（パスワード）認証を使用する。公開鍵の作成・登録は不要。初回はホスト鍵の指紋を管理者の情報と照合する。

**【PC】（同じVM内から接続する例を含む）**

```bash
ssh -o PreferredAuthentications=password -o PubkeyAuthentication=no lab01@hoge
```

lab02の参加者は次を実行する（lab01の接続コマンドは実行しない）。

**【PC】（同じVM内から接続する例を含む）**

```bash
ssh -o PreferredAuthentications=password -o PubkeyAuthentication=no lab02@hoge
```

`password:` と表示されたら共通パスワード `hoge` を入力する。入力文字は表示されない。

| 項目 | 参加者1 | 参加者2 |
|---|---|---|
| SSH接続先 | hoge | hoge |
| SSH ID | lab01 | lab02 |
| SSH PW | hoge | hoge |

共通パスワードは閉域の使い捨て演習環境専用。機密データを扱わない。

同じVM上からまだSSHログインしていない場合は、上の接続コマンドの代わりに次のどちらかを使える（接続先の名前解決が不要）。すでにログイン済みなら次の確認へ進む。

**【PC】（同じVM内から接続する例を含む）**

```bash
# lab01の参加者
ssh lab01@localhost
```

**【PC】（同じVM内から接続する例を含む）**

```bash
# lab02の参加者
ssh lab02@localhost
```

上の接続方法のうち1つだけを実行する。以後、特記しない限りSSH先のホスト側シェルで実行する。

**【VM・演習ユーザー】**

```bash
whoami
id
cat /etc/os-release
podman --version
podman info --format '{{.Host.Security.Rootless}}'
podman info --format '{{.Store.GraphRoot}}'
podman images
```

想定結果：Rootlessの値は `true`。ストレージは通常 `~/.local/share/containers/storage`。一覧に `localhost/podman-lab/base:1` が存在する。なければ管理者に確認する。

### 2.2 作業ディレクトリの作成とポートの確認

**【VM・演習ユーザー】**

```bash
mkdir -p ~/podman-lab-work
cd ~/podman-lab-work
pwd
podman images
```

lab01の作業ディレクトリは `/home/lab01/podman-lab-work`、lab02は `/home/lab02/podman-lab-work`。どちらも `~/podman-lab-work` と入力できる。コンテナイメージ名は全員 `localhost/podman-lab/base:1` を直接指定する。

Webサーバーの演習では次の割当を使用する。

| ユーザー | ホスト側ポート | コンテナ側ポート |
|---|---:|---:|
| lab01 | 18081 | 8080 |
| lab02 | 18082 | 8080 |
| lab03 | 18083 | 8080 |
| lab04 | 18084 | 8080 |
| lab05 | 18085 | 8080 |
| lab06 | 18086 | 8080 |
| lab07 | 18087 | 8080 |
| lab08 | 18088 | 8080 |
| lab09 | 18089 | 8080 |
| lab10 | 18090 | 8080 |

**lab01とlab02で入力が異なる箇所は両方のコマンドを掲載する。自分のユーザーのブロックだけを実行する。** lab03〜lab10の場合はlab01の例のホスト側ポート18081を上表の自分の番号に置き換え、SSHのユーザー名と表示用のユーザー名も自分のIDに変更する。コンテナ側の8080は全員共通。SSH再接続後も変数の再設定は不要。

### 2.3 ヘルプの参照方法

**【VM・演習ユーザー】**

```bash
podman --help
podman run --help
podman volume --help
podman network --help
```

`man` とマニュアルが導入されていれば `man podman-run` などでも参照できる。インターネットがなくても `--help` で使い方を確認できる。

## 第3章 コンテナの基本操作

**目標：** イメージからコンテナを起動し、停止・再開・削除できるようになる。

### 3.1 最初のコンテナ

**【VM・演習ユーザー】**

```bash
podman run --rm --pull=never localhost/podman-lab/base:1 echo 'Hello Podman'
```

想定結果：`Hello Podman`。

| 要素 | 意味 |
|---|---|
| `run` | コンテナを作成して起動 |
| `--rm` | 終了後にコンテナを自動削除 |
| `--pull=never` | ローカルイメージだけを使用 |
| `localhost/podman-lab/base:1` | 使用するイメージ |
| `echo ...` | コンテナ内で実行するコマンド |

`--pull=never` はイメージ取得を抑止するだけであり、コンテナ自体の通信を遮断する設定ではない。

### 3.2 コンテナ内のシェル

**【VM・演習ユーザー】**

```bash
podman run --rm -it --pull=never localhost/podman-lab/base:1 sh
```

次のブロックはコンテナ内で入力する。`exit` の実行後はVM上の演習ユーザーのシェルに戻る。

**【コンテナ内】**

```sh
id
hostname
ls /
cat /etc/os-release 2>/dev/null || echo 'os-release is not present'
busybox --list
exit
```

`-i` は標準入力を開いたままにする。`-t` は疑似端末を割り当てる。`exit` でホスト側に戻る。コンテナ内で `uid=0` と表示されても、Rootless環境ではホストrootではない。

### 3.3 バックグラウンド起動

**【VM・演習ユーザー】**

```bash
podman run -d --pull=never --name demo localhost/podman-lab/base:1 sleep 3600
podman ps
podman ps -a
podman exec demo echo 'running inside demo'
podman exec -it demo sh
```

コンテナ内で実行する。`exit` でVM上に戻る。

**【コンテナ内】**

```sh
ps
exit
```

`-d` はバックグラウンド起動、`--name` はコンテナ名、`exec` は既存の起動中コンテナで別コマンドを実行する。`sleep 3600` は演習中にコンテナを動かしておくためのメインプロセスである。

### 3.4 停止・再開・削除

**【VM・演習ユーザー】**

```bash
podman stop demo
podman ps
podman ps -a
podman start demo
podman ps
podman restart demo
podman stop demo
podman rm demo
podman ps -a
```

```text
イメージ -- run --> Running -- stop --> Exited -- rm --> 削除
                     ^                    |
                     +------ start -------+
```

`run` は新規作成、`start` は既存コンテナの再開。`rm` は停止済みコンテナを削除する。`rm -f` は実行中でも強制削除できるため、通常はstopしてからrmする。

**確認問題：** `podman ps` に出ず `podman ps -a` に表示されるのはなぜか。→ 停止済みコンテナも `-a` で表示されるため。

### 3.5 createとstartを分けて実行する（任意）

**【VM・演習ユーザー】**

```bash
podman create --pull=never --name created-demo localhost/podman-lab/base:1 sleep 3600
podman ps -a
podman start created-demo
podman ps
podman stop created-demo
podman rm created-demo
```

`create` はコンテナを作成するだけで起動しない。`run` は作成と起動をまとめて行う。

## 第4章 コンテナイメージの仕組み

**目標：** イメージとコンテナを区別し、タグやメタデータを確認する。

### 4.1 イメージの調査

**【VM・演習ユーザー】**

```bash
podman images
podman image inspect localhost/podman-lab/base:1
podman image inspect --format '{{.Id}}' localhost/podman-lab/base:1
podman history localhost/podman-lab/base:1
```

イメージ名の `localhost/podman-lab/base:1` は、レジストリ相当の部分、リポジトリ名、タグから構成される。タグは可変な名前であり、内容の一意な保証にはdigest等を利用する。今回の `localhost` タグはローカル管理用であり、ローカルレジストリサーバが起動しているという意味ではない。

### 4.2 タグの追加と削除

**【VM・演習ユーザー】**

```bash
podman tag localhost/podman-lab/base:1 localhost/handson-copy:1
podman images
podman image inspect --format '{{.Id}}' localhost/handson-copy:1
podman rmi localhost/handson-copy:1
podman images
```

同じイメージIDに別のタグを付けられる。タグ付けだけではイメージ本体を複製しない。元の配布タグは消さない。

## 第5章 コンテナ内のデータ保持

**目標：** 停止・再開と削除・再作成でデータ保持が異なることを理解する。

```text
コンテナA
+---------------------+
| 書き込みレイヤー     | ← 実行中の変更
+---------------------+
| イメージレイヤー     | ← 元のイメージ（共通）
+---------------------+
```

### 5.1 コンテナ内のファイルを作成

**【VM・演習ユーザー】**

```bash
podman run -d --pull=never --name writable localhost/podman-lab/base:1 sleep 3600
podman exec writable sh -c 'echo hello > /tmp/handson-message'
podman exec writable cat /tmp/handson-message
podman diff writable
```

想定結果：`hello`。`diff` には追加・変更されたパスが表示される（A:追加、C:変更、D:削除）。

### 5.2 停止・再開

**【VM・演習ユーザー】**

```bash
podman stop writable
podman start writable
podman exec writable cat /tmp/handson-message
```

想定結果：`hello` が残る。同じコンテナの書き込みレイヤーが維持されるからである。

### 5.3 削除・再作成

**【VM・演習ユーザー】**

```bash
podman stop writable
podman rm writable
podman run --rm --pull=never localhost/podman-lab/base:1 cat /tmp/handson-message
echo $?
```

想定結果：`No such file or directory` に相当するエラーと非ゼロの終了コード。これは意図した失敗である。元のイメージには書き込み内容が反映されない。

**確認ポイント：** 停止ではデータが消えないが、コンテナを削除するとその書き込みレイヤーも失われる。継続して使うデータはボリューム等に保存する。

## 第6章 名前付きボリュームによるデータ永続化

**目標：** コンテナの削除とは独立したデータ保持を実現する。

```text
旧コンテナ -- /data --+
                      +-- labdata ボリューム（データが残る）
新コンテナ -- /data --+
```

### 6.1 ボリューム作成・書き込み

**【VM・演習ユーザー】**

```bash
podman volume create labdata
podman volume ls
podman volume inspect labdata
podman run --rm --pull=never -v labdata:/data localhost/podman-lab/base:1 sh -c 'echo persistent > /data/message'
podman ps -a
```

`-v labdata:/data` は名前付きボリュームをコンテナの `/data` にマウントする。`--rm` で書き込んだコンテナは終了時に削除されるが、明示的に指定した名前付きボリュームは残る。

### 6.2 別のコンテナから参照

**【VM・演習ユーザー】**

```bash
podman run --rm --pull=never -v labdata:/data:ro localhost/podman-lab/base:1 cat /data/message
podman volume inspect --format '{{.Mountpoint}}' labdata
```

想定結果：`persistent`。`ro` は読み取り専用である。Mountpointは調査に使うが、通常は内部ストレージを直接編集しない。

### 6.3 読み取り専用を確認

**【VM・演習ユーザー】**

```bash
podman run --rm --pull=never -v labdata:/data:ro localhost/podman-lab/base:1 sh -c 'echo changed > /data/message'
echo $?
podman run --rm --pull=never -v labdata:/data:ro localhost/podman-lab/base:1 cat /data/message
```

書き込みが失敗し、元の `persistent` が残れば成功。

### 6.4 ボリュームの削除

**【VM・演習ユーザー】**

```bash
podman volume rm labdata
podman volume ls
```

ボリューム自体を削除すると保存内容も失う。利用中のボリュームは通常削除できない。削除前に必要データのバックアップを取る。

## 第7章 バインドマウントとSELinux

**目標：** ホストのファイルをコンテナから利用し、SELinuxラベルと読み取り専用の意味を理解する。

| 比較 | 名前付きボリューム | バインドマウント |
|---|---|---|
| 指定 | `labdata:/data` | `/host/path:/data` |
| 管理 | Podman | ホストのファイル管理 |
| 主な用途 | アプリの永続データ | 設定ファイル、公開コンテンツ |

### 7.1 ホスト側ファイルの準備

**【VM・演習ユーザー】 lab01の場合**

```bash
mkdir -p ~/podman-lab-work/web
echo 'Hello from lab01' > ~/podman-lab-work/web/index.html
cat ~/podman-lab-work/web/index.html
ls -Zd ~/podman-lab-work/web
getenforce
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
mkdir -p ~/podman-lab-work/web
echo 'Hello from lab02' > ~/podman-lab-work/web/index.html
cat ~/podman-lab-work/web/index.html
ls -Zd ~/podman-lab-work/web
getenforce
```

### 7.2 コンテナにマウント

**【VM・演習ユーザー】**

```bash
podman run --rm --pull=never -v ~/podman-lab-work/web:/data:ro,Z localhost/podman-lab/base:1 cat /data/index.html
ls -Zd ~/podman-lab-work/web
```

想定結果（lab01）：`Hello from lab01`。SELinux有効時はディレクトリのコンテナ用ラベルが確認できる。

- `ro`：読み取り専用。
- `Z`：コンテナ専用のSELinuxラベルに変更する。
- `z`：複数コンテナで共有する用途のSELinuxラベルに変更する。

`Z` や `z` はホスト側ファイルのラベルを変えるため、今回の自分専用の演習ディレクトリだけに使う。ホーム全体、システムディレクトリ、共通資材には使用しない。SELinuxを無効化しない。

### 7.3 ホスト側変更の反映

**【VM・演習ユーザー】 lab01の場合**

```bash
echo 'Updated by lab01' > ~/podman-lab-work/web/index.html
podman run --rm --pull=never -v ~/podman-lab-work/web:/data:ro,Z localhost/podman-lab/base:1 cat /data/index.html
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
echo 'Updated by lab02' > ~/podman-lab-work/web/index.html
podman run --rm --pull=never -v ~/podman-lab-work/web:/data:ro,Z localhost/podman-lab/base:1 cat /data/index.html
```

想定結果：`Updated by lab01`（ユーザー名は異なる）。ファイルのコピーではなくホストの実ファイルを参照している。

### 7.4 コンテナ側から書き込む

Web用ディレクトリとは分けて実施する。

**【VM・演習ユーザー】**

```bash
mkdir -p ~/podman-lab-work/binddata
podman run --rm --pull=never -v ~/podman-lab-work/binddata:/data:Z localhost/podman-lab/base:1 sh -c 'echo written-in-container > /data/message'
cat ~/podman-lab-work/binddata/message
```

想定結果：`written-in-container`。コンテナを削除してもホスト側のファイルは残る。

## 第8章 Webサーバーとポート公開

**目標：** コンテナ内のHTTPサーバーをホストから利用する。

```text
curl (VM内) --> 127.0.0.1:18081 --> web:8080 --> /www/index.html
                 ホスト側ポート      コンテナ側       バインドマウント
```

### 8.1 Webコンテナの起動

**【VM・演習ユーザー】 lab01の場合**

```bash
echo 'Hello from lab01' > ~/podman-lab-work/web/index.html
podman run -d --pull=never --name web \
  -p "127.0.0.1:18081:8080" \
  -v ~/podman-lab-work/web:/www:ro,Z \
  localhost/podman-lab/base:1 httpd -f -p 8080 -h /www
podman ps
podman port web
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18081/"
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
echo 'Hello from lab02' > ~/podman-lab-work/web/index.html
podman run -d --pull=never --name web \
  -p "127.0.0.1:18082:8080" \
  -v ~/podman-lab-work/web:/www:ro,Z \
  localhost/podman-lab/base:1 httpd -f -p 8080 -h /www
podman ps
podman port web
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18082/"
```

`httpd` はBusyBoxのHTTPサーバー。`-f` はフォアグラウンド動作（Podmanがコンテナをバックグラウンド実行）、`-p 8080` は待受ポート、`-h /www` は公開ディレクトリ。`-p` のホスト側指定は `IP:ホストポート:コンテナポート`。

想定結果（lab01）：

```text
8080/tcp -> 127.0.0.1:18081
Hello from lab01
```

lab02は18082。`127.0.0.1` はVMのループバックであり、参加者のPCから直接 `hoge:18081` で接続する構成ではない。

### 8.2 HTMLの変更

**【VM・演習ユーザー】 lab01の場合**

```bash
cat > ~/podman-lab-work/web/index.html <<'HTML'
<!doctype html>
<html lang="en"><head><title>Podman lab</title></head>
<body><h1>Podman Web Server</h1></body></html>
HTML
curl "http://127.0.0.1:18081/"
podman logs web
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
cat > ~/podman-lab-work/web/index.html <<'HTML'
<!doctype html>
<html lang="en"><head><title>Podman lab</title></head>
<body><h1>Podman Web Server</h1></body></html>
HTML
curl "http://127.0.0.1:18082/"
podman logs web
```

コンテナを再起動せずに変更が反映される。BusyBox httpdはアクセスログが出ない場合があり、`logs` が空でも必ずしも異常ではない。

### 8.3 参加者のPCからブラウザで確認（任意）

PCの別端末で、自分のユーザーに対応するブロックを1つ実行する。

**【PC・別端末】 lab01の場合**

```bash
ssh -o PreferredAuthentications=password -o PubkeyAuthentication=no -N -L 127.0.0.1:28081:127.0.0.1:18081 lab01@hoge
```

**【PC・別端末】 lab02の場合（上のブロックは実行しない）**

```bash
ssh -o PreferredAuthentications=password -o PubkeyAuthentication=no -N -L 127.0.0.1:28082:127.0.0.1:18082 lab02@hoge
```

ブラウザでlab01は `http://127.0.0.1:28081/`、lab02は `http://127.0.0.1:28082/` を開く。lab03〜lab10はPC側ポート28083〜28090を使用し、VM側ポートとSSHユーザー名も自分の割当に変更する。SSHサーバーが転送を許可する場合のみ利用できる。終了は Ctrl+C。

### 8.4 後片付け

**【VM・演習ユーザー】**

```bash
podman stop web
podman rm web
```

## 第9章 Containerfileによるイメージ作成

**目標：** 独自のWebサーバーイメージを作成する。外部パッケージは取得しない。

### 9.1 ビルド用ディレクトリ

**【VM・演習ユーザー】**

```bash
mkdir -p ~/podman-lab-work/build
cd ~/podman-lab-work/build
cat > index.html <<'HTML'
<!doctype html>
<html lang="en"><head><title>Custom image</title></head>
<body><h1>Built with Podman</h1></body></html>
HTML
cat > Containerfile <<'BUILD'
FROM localhost/podman-lab/base:1
WORKDIR /www
COPY index.html /www/index.html
RUN chmod 644 /www/index.html
EXPOSE 8080
CMD ["httpd", "-f", "-p", "8080", "-h", "/www"]
BUILD
cat Containerfile
```

| 命令 | 意味 |
|---|---|
| FROM | ベースイメージを指定 |
| WORKDIR | 作業ディレクトリを指定 |
| COPY | ビルドコンテキストのファイルをコピー |
| RUN | ビルド時にコマンドを実行 |
| EXPOSE | 利用予定のコンテナポートを示す（公開はしない） |
| CMD | 起動時の既定コマンド |

### 9.2 ビルド・起動

**【VM・演習ユーザー】 lab01の場合**

```bash
podman build --pull=never --network=none -t localhost/my-web:1 .
podman images
podman history localhost/my-web:1
podman run -d --pull=never --name built-web -p "127.0.0.1:18081:8080" localhost/my-web:1
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18081/"
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
podman build --pull=never --network=none -t localhost/my-web:1 .
podman images
podman history localhost/my-web:1
podman run -d --pull=never --name built-web -p "127.0.0.1:18082:8080" localhost/my-web:1
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18082/"
```

想定結果：`Built with Podman` を含むHTML。`--network=none` はビルド時のRUN命令のネットワークを無効化する。今回はビルドコンテキストもローカルであり、外部資材を必要としない。

### 9.3 ファイル変更と再ビルド

**【VM・演習ユーザー】 lab01の場合**

```bash
printf '<h1>Version 2</h1>\n' > index.html
curl "http://127.0.0.1:18081/"
podman build --pull=never --network=none -t localhost/my-web:2 .
podman stop built-web
podman rm built-web
podman run -d --pull=never --name built-web -p "127.0.0.1:18081:8080" localhost/my-web:2
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18081/"
podman stop built-web
podman rm built-web
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
printf '<h1>Version 2</h1>\n' > index.html
curl "http://127.0.0.1:18082/"
podman build --pull=never --network=none -t localhost/my-web:2 .
podman stop built-web
podman rm built-web
podman run -d --pull=never --name built-web -p "127.0.0.1:18082:8080" localhost/my-web:2
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18082/"
podman stop built-web
podman rm built-web
```

元のコンテナにはビルド元ファイルの変更が自動反映されない。新しいイメージを作成してコンテナを作り直す。第8章のバインドマウントとの違いに注目する。

## 第10章 コンテナネットワーク

**目標：** ユーザー定義ネットワークを作成し、コンテナ間で通信する。ホスト側にポートを公開しなくても同じネットワーク内から通信できることを確認する。

```text
labnet（ユーザー定義ネットワーク）
+-------------------------------------+
| net-client ---- HTTP ----> net-web  |
|                            :8080    |
+-------------------------------------+
ホスト側へのポート公開なし
```

### 10.1 ネットワークの作成

**【VM・演習ユーザー】**

```bash
podman network ls
podman network create labnet
podman network inspect labnet
podman network inspect --format '{{.DNSEnabled}}' labnet
```

DNSが有効なネットワークではコンテナ名を利用した名前解決ができる。ネットワークバックエンドやバージョンによって表示が異なる場合がある。

### 10.2 サーバーとクライアントの作成

**【VM・演習ユーザー】**

```bash
podman run -d --pull=never --network labnet --name net-web localhost/my-web:1
podman run -d --pull=never --network labnet --name net-client localhost/podman-lab/base:1 sleep 3600
podman ps
podman exec net-client wget -qO- http://net-web:8080/
```

想定結果：`Built with Podman` を含むHTML。外部のDNSやWebサイトは使用していない。`podman ps` のポート欄に `8080/tcp` が表示されても、ホスト側ポートへの割り当てとは異なる。

名前解決が使えない場合は、まずネットワーク設定を確認し、次のIP指定で疎通を試す。

**【VM・演習ユーザー】**

```bash
podman network inspect labnet
podman inspect --format '{{json .NetworkSettings.Networks}}' net-web
podman inspect --format '{{(index .NetworkSettings.Networks "labnet").IPAddress}}' net-web
```

出力が `10.89.0.2` だった場合の例。実際に表示されたIPを下記の `10.89.0.2` の部分に入力する。

**【VM・演習ユーザー】**

```bash
podman exec net-client wget -qO- http://10.89.0.2:8080/
```

IP指定だけ成功する場合はDNS機能の問題が疑われる。管理者にNetavark/Aardvark DNSなどの環境を確認してもらう。

### 10.3 ネットワークから切断・再接続

**【VM・演習ユーザー】**

```bash
podman network disconnect labnet net-client
podman exec net-client wget -T 3 -qO- http://net-web:8080/
echo $?
podman network connect labnet net-client
podman exec net-client wget -T 3 -qO- http://net-web:8080/
```

切断時は接続失敗（想定）、再接続後はHTMLが取得できる。DNSが使えない環境では、上の手順で確認した実際のIPアドレスを `net-web` の代わりに指定する。ネットワーク構成によって切断・再接続の挙動が異なる場合は `podman inspect net-client` を確認する。

### 10.4 後片付け

**【VM・演習ユーザー】**

```bash
podman stop net-client net-web
podman rm net-client net-web
podman network rm labnet
```

## 第11章 Podの基本操作

**目標：** Pod内の複数コンテナがネットワークnamespaceを共有し、localhostで通信できることを理解する。

```text
labpod（同じネットワークnamespace）
+-------------------------------------------+
| pod-client --> 127.0.0.1:8080 --> pod-web |
+-------------------------------------------+
        |
ホスト:127.0.0.1:18081 → Pod:8080
```

PodmanのPodは通常、インフラコンテナを利用して共有namespaceを維持する。Podman 4.4以降の公式マニュアルでは、既定で外部取得不要のローカルinfraイメージを作成する仕様となっている。今回はこの既定動作を使用する。バージョンや環境設定によって異なる場合があるため、管理者が事前に閉域環境で確認する。

### 11.1 Pod作成

**【VM・演習ユーザー】 lab01の場合**

```bash
podman pod create --name labpod -p "127.0.0.1:18081:8080"
podman pod ps
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
podman pod create --name labpod -p "127.0.0.1:18082:8080"
podman pod ps
```

ここではPod作成時にポートを公開する。Podに加入する各コンテナで重複して公開しない。配布イメージが第2章で確認できていることが前提。infraイメージ取得が必要と表示されたり、Pod作成に失敗した場合は外部接続せず、管理者に相談する。作成途中のPodが残っている場合は `podman pod rm -f labpod` で削除してから第12章へ進む。

### 11.2 Pod内のコンテナ作成

**【VM・演習ユーザー】 lab01の場合**

```bash
podman run -d --pull=never --pod labpod --name pod-web localhost/my-web:1
podman run -d --pull=never --pod labpod --name pod-client localhost/podman-lab/base:1 sleep 3600
podman pod ps
podman ps --pod
podman exec pod-client wget -qO- http://127.0.0.1:8080/
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18081/"
podman pod inspect labpod
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
podman run -d --pull=never --pod labpod --name pod-web localhost/my-web:1
podman run -d --pull=never --pod labpod --name pod-client localhost/podman-lab/base:1 sleep 3600
podman pod ps
podman ps --pod
podman exec pod-client wget -qO- http://127.0.0.1:8080/
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18082/"
podman pod inspect labpod
```

想定結果：両方から `Built with Podman` を含むHTMLが取得できる。独立したコンテナでは一般に別のコンテナのlocalhostは参照できないが、Pod内では共有ネットワークnamespaceにより参照できる。

### 11.3 Pod単位の操作

**【VM・演習ユーザー】**

```bash
podman pod stop labpod
podman pod ps
podman pod start labpod
podman ps --pod
podman pod stop labpod
podman pod rm labpod
```

Podを削除すると所属コンテナも削除される。名前付きボリュームのデータは別途管理する。

## 第12章 イメージの保存・復元

**目標：** 閉域環境へのイメージ配布で使うsave/loadを理解する。

### 12.1 アーカイブへ保存

**【VM・演習ユーザー】**

```bash
cd ~/podman-lab-work
podman save --format docker-archive -o my-web.tar localhost/my-web:1
ls -lh my-web.tar
sha256sum my-web.tar > my-web.tar.sha256
sha256sum -c my-web.tar.sha256
```

想定結果：`my-web.tar: OK`。チェックサムは破損や意図しない変更の確認に使う。信頼性の確認には承認済み搬入経路や署名検証等も必要。

### 12.2 イメージの削除と復元

**【VM・演習ユーザー】**

```bash
podman rmi localhost/my-web:1
podman images
podman load -i ~/podman-lab-work/my-web.tar
podman images
podman run --rm --pull=never localhost/my-web:1 cat /www/index.html
```

想定結果：元のタグが復元され、HTMLを参照できる。使用中のコンテナがあるとイメージ削除が失敗する場合があるため、先に該当コンテナを停止・削除する。強制削除は不要。

### 12.3 save/loadとexport/importの違い

| 操作 | 対象 | 用途 |
|---|---|---|
| save / load | イメージ | イメージレイヤー・設定等の保存と復元 |
| export / import | コンテナのファイルシステム | ファイルシステムのスナップショットからイメージを作る |

イメージアーカイブに名前付きボリュームのデータは含まれない。

### 12.4 ボリュームのバックアップ（任意）

**【VM・演習ユーザー】**

```bash
podman volume create backupdata
podman run --rm --pull=never -v backupdata:/data localhost/podman-lab/base:1 sh -c 'echo backup-test > /data/message'
podman run --rm --pull=never -v backupdata:/data:ro localhost/podman-lab/base:1 tar -C /data -cf - . > ~/podman-lab-work/volume.tar
ls -lh ~/podman-lab-work/volume.tar
podman volume create restoreddata
podman run --rm -i --pull=never -v restoreddata:/data localhost/podman-lab/base:1 tar -C /data -xf - < ~/podman-lab-work/volume.tar
podman run --rm --pull=never -v restoreddata:/data:ro localhost/podman-lab/base:1 cat /data/message
podman volume rm backupdata restoreddata
```

想定結果：`backup-test`。本番環境ではアプリを停止するなどしてデータの整合性を確保し、所有者・パーミッション・SELinuxラベル等も考慮する。この演習では自分が作成した単純なファイルだけを扱う。

## 第13章 トラブルシューティング

**目標：** 障害時にコンテナの状態、ログ、終了コード、設定を確認する流れを習得する。

### 13.1 意図的に異常終了させる

**【VM・演習ユーザー】**

```bash
podman run --pull=never --name failed localhost/podman-lab/base:1 sh -c 'echo "configuration error" >&2; exit 1'
echo $?
podman ps
podman ps -a
podman logs failed
podman inspect --format '{{.State.Status}} {{.State.ExitCode}}' failed
podman inspect failed
```

想定結果：終了コード `1`、ログ `configuration error`、状態 `exited 1`。コンテナが起動し続けないときは、まず `ps -a` と `logs` を確認する。

**【VM・演習ユーザー】**

```bash
podman rm failed
podman run --rm --pull=never localhost/podman-lab/base:1 sh -c 'echo "configuration OK"; exit 0'
echo $?
```

### 13.2 ポート競合を再現する

自分の割当ポートだけを使う。別の参加者のポートを利用しない。

**【VM・演習ユーザー】 lab01の場合**

```bash
podman run -d --pull=never --name port-a -p "127.0.0.1:18081:8080" localhost/my-web:1
podman run -d --pull=never --name port-b -p "127.0.0.1:18081:8080" localhost/my-web:1
echo $?
podman ps -a
podman port port-a
ss -lnt
curl "http://127.0.0.1:18081/"
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
podman run -d --pull=never --name port-a -p "127.0.0.1:18082:8080" localhost/my-web:1
podman run -d --pull=never --name port-b -p "127.0.0.1:18082:8080" localhost/my-web:1
echo $?
podman ps -a
podman port port-a
ss -lnt
curl "http://127.0.0.1:18082/"
```

2個目の起動は通常、ポート使用中のエラーになる。`port-b` の作成状態は環境により異なる。

**【VM・演習ユーザー】 lab01の場合**

```bash
# 失敗したコンテナが作成されていれば削除
if podman container exists port-b; then podman rm -f port-b; fi
podman stop port-a
podman rm port-a
podman run -d --pull=never --name port-b -p "127.0.0.1:18081:8080" localhost/my-web:1
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18081/"
podman stop port-b
podman rm port-b
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
# 失敗したコンテナが作成されていれば削除
if podman container exists port-b; then podman rm -f port-b; fi
podman stop port-a
podman rm port-a
podman run -d --pull=never --name port-b -p "127.0.0.1:18082:8080" localhost/my-web:1
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18082/"
podman stop port-b
podman rm port-b
```

### 13.3 リソースとプロセスの調査

**【VM・演習ユーザー】**

```bash
podman run -d --pull=never --name resource-demo --memory=64m --cpus=0.5 localhost/podman-lab/base:1 sleep 3600
podman stats --no-stream
podman top resource-demo
podman system df
free -h
df -h ~
podman stop resource-demo
podman rm resource-demo
```

`--memory` と `--cpus` はコンテナのリソース上限。今回の環境にはさらにユーザー単位のsystemd制限がある。cgroup制御が委譲されていないなどの理由で上限設定が失敗する場合は管理者に相談する。コンテナが残っていれば `podman rm -f resource-demo` で削除する。

### 13.4 障害調査の基本フロー

```text
起動失敗・接続失敗
        |
        v
podman ps -a で状態確認
        |
        +-- Exited --> logs / inspect で終了理由確認
        |
        +-- Running --> port / inspect で通信設定確認
        |                curl / ss で疎通確認
        |
        +-- イメージなし --> images でローカル資材確認
        |
        +-- 権限エラー --> id / ls -Z / getenforce を確認
```

| 症状 | 確認コマンド | 対処方針 |
|---|---|---|
| image not known | `podman images` | イメージ名を確認。管理者に再ロードを依頼 |
| name already in use | `podman ps -a` | 既存コンテナを確認し、不要なら削除 |
| address already in use | `ss -lnt`、`podman port -a` | 自分の割当ポートを使用し競合を解消 |
| permission denied | `id`、`ls -ldZ ~/podman-lab-work` | 所有権・パーミッション・SELinuxラベル確認 |
| no space left on device | `df -h ~`、`podman system df` | 不要な自分の資材のみ整理。管理者に連絡 |
| rootless関連エラー | `podman info`、`loginctl session-status` | SSHで直接ログインして確認。管理者に相談 |

SELinux無効化、無差別な `chmod 777`、sudoによる回避、他人のプロセス停止は行わない。

## 第14章 総合演習：永続データを持つWebサービス

**目標：** これまで学んだイメージ・ボリューム・ポート・障害調査を組み合わせる。

### 14.1 課題

以下の要件を満たすWebコンテナを構築する。まずは自力で取り組み、その後解答例で確認する。

| 項目 | 要件 |
|---|---|
| イメージ | 配布済みBusyBox |
| コンテナ名 | final-web |
| ボリューム名 | finaldata |
| コンテナ側ポート | 8080 |
| ホスト側ポート | 第2章の自分の割当ポート、127.0.0.1のみ |
| 公開ファイル | /www/index.html |
| 表示内容 | `Final lab: lab01`（自分のユーザー名） |
| データ保持 | コンテナを削除して作り直しても同じ内容を返す |

### 14.2 解答例：データ準備

**【VM・演習ユーザー】 lab01の場合**

```bash
podman volume create finaldata
podman run --rm --pull=never -v finaldata:/www localhost/podman-lab/base:1 \
  sh -c 'echo "Final lab: lab01" > /www/index.html'
podman run --rm --pull=never -v finaldata:/www:ro localhost/podman-lab/base:1 cat /www/index.html
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
podman volume create finaldata
podman run --rm --pull=never -v finaldata:/www localhost/podman-lab/base:1 \
  sh -c 'echo "Final lab: lab02" > /www/index.html'
podman run --rm --pull=never -v finaldata:/www:ro localhost/podman-lab/base:1 cat /www/index.html
```

### 14.3 解答例：Web起動

**【VM・演習ユーザー】 lab01の場合**

```bash
podman run -d --pull=never --name final-web \
  -p "127.0.0.1:18081:8080" -v finaldata:/www:ro \
  localhost/podman-lab/base:1 httpd -f -p 8080 -h /www
podman ps
podman port final-web
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18081/"
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
podman run -d --pull=never --name final-web \
  -p "127.0.0.1:18082:8080" -v finaldata:/www:ro \
  localhost/podman-lab/base:1 httpd -f -p 8080 -h /www
podman ps
podman port final-web
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18082/"
```

### 14.4 解答例：データ永続化の検証

**【VM・演習ユーザー】 lab01の場合**

```bash
podman stop final-web
podman rm final-web
podman volume ls
podman run -d --pull=never --name final-web \
  -p "127.0.0.1:18081:8080" -v finaldata:/www:ro \
  localhost/podman-lab/base:1 httpd -f -p 8080 -h /www
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18081/"
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
podman stop final-web
podman rm final-web
podman volume ls
podman run -d --pull=never --name final-web \
  -p "127.0.0.1:18082:8080" -v finaldata:/www:ro \
  localhost/podman-lab/base:1 httpd -f -p 8080 -h /www
curl --retry 5 --retry-connrefused --max-time 3 "http://127.0.0.1:18082/"
```

想定結果（lab01）：`Final lab: lab01`。別ユーザーも同じ名前でWebコンテナを起動して同時に確認する。lab02では `Final lab: lab02` となる。名前付きボリュームは各自のストレージに存在するため内容は混ざらない。

### 14.5 追加課題：表示内容を変更

**【VM・演習ユーザー】 lab01の場合**

```bash
podman run --rm --pull=never -v finaldata:/www localhost/podman-lab/base:1 \
  sh -c 'echo "Updated final lab: lab01" > /www/index.html'
curl "http://127.0.0.1:18081/"
```

**【VM・演習ユーザー】 lab02の場合（上のブロックは実行しない）**

```bash
podman run --rm --pull=never -v finaldata:/www localhost/podman-lab/base:1 \
  sh -c 'echo "Updated final lab: lab02" > /www/index.html'
curl "http://127.0.0.1:18082/"
```

Webコンテナを再作成せずに表示が変わる。Web側は読み取り専用でも、別の書き込み可能なマウントを持つコンテナから更新できる。

### 14.6 達成確認と後片付け

- [ ] 割当ポートでHTTP応答を確認した。
- [ ] コンテナ削除・再作成後もデータを確認した。
- [ ] 参加者2人が同名のコンテナとボリュームを同時に使用できた。
- [ ] 自分の表示内容と相手の表示内容が異なることを確認した。
- [ ] ボリュームを削除すると保存データも失われることを理解した。

**【VM・演習ユーザー】**

```bash
podman stop final-web
podman rm final-web
podman volume rm finaldata
```

## 第15章 後片付けと環境初期化

### 15.1 残存資材の確認

**【VM・演習ユーザー】**

```bash
podman ps -a
podman pod ps
podman volume ls
podman network ls
podman images
podman system df
```

正常に順番どおり進めた場合、基本的には配布イメージ、作成したWebイメージ、既定ネットワーク、作業ディレクトリなどが残る。途中で中断した場合は残存コンテナ等を確認する。

**【VM・演習ユーザー】**

```bash
# 今回作成したイメージだけを削除（利用中のコンテナがないことを確認）
podman rmi localhost/my-web:1 localhost/my-web:2
podman images
```

作業ディレクトリやアーカイブは復習に利用できるため、この操作では削除しない。配布イメージも残す。

### 15.2 全初期化（再演習時のみ・任意）

**注意：次のスクリプトは自分のPodmanの全データ（今回の教材以外も含む）と `~/podman-lab-work` を削除する。** 必要な成果物は先に別ディレクトリ等へ退避する。共有VMのrootでは実行しない。

**【VM・演習ユーザー】**

```bash
cd ~
/opt/podman-lab/lab.sh reset --yes
podman images
podman ps -a
podman volume ls
```

配布イメージが再ロードされる。初期化後に再演習する場合は第2章の作業ディレクトリ作成から行う。通常の終了時は全初期化は不要。

**【VM・演習ユーザー】（SSH接続を終了する）**

```bash
exit
```

### 15.3 全参加者の削除（管理者専用・演習終了後）

参加者は実行しない。全員分のコンテナ、データ、アカウントを削除する。管理者は元の構築ディレクトリで次を実行する。元の `assets/` は保持される。

**【管理者】**

```bash
sudo bash lab.sh reset-all --yes
```

詳細はREADMEの管理者向け手順を参照する。参加者が自分だけを初期化する場合は15.2のコマンドを使用する。

### 15.4 参加者間の分離の注意点

SSHログイン後のシェルはホストの非特権ユーザー環境であり、コンテナの中ではない。`podman exec -it <コンテナ名> sh` や `podman run -it` でコンテナ内部に入る。参加者間のデータ分離と完全隔離は別であり、カーネル・ディスク・ホストの通信経路は共有する。特権モード、ホスト名前空間、他者と共有する書き込みマウントを使わない。単独コンテナで通信不要の場合は `--network=none` を使用できるが、ネットワーク演習では使用しない。

## 付録A コマンド早見表

| 分類 | コマンド | 用途 |
|---|---|---|
| 情報 | `podman info` | 動作環境の確認 |
| イメージ | `podman images` | ローカルイメージ一覧 |
| イメージ | `podman pull IMAGE` | レジストリから取得（閉域演習では実行しない） |
| イメージ | `podman tag IMAGE NEW_TAG` | 別名を付与 |
| イメージ | `podman rmi IMAGE` | イメージまたはタグの削除 |
| イメージ | `podman history IMAGE` | レイヤー履歴の確認 |
| コンテナ | `podman run --pull=never IMAGE COMMAND` | 新規作成して起動 |
| コンテナ | `podman create --pull=never IMAGE COMMAND` | 作成のみ |
| コンテナ | `podman ps -a` | 停止済みを含む一覧 |
| コンテナ | `podman exec -it NAME sh` | 起動中のコンテナ内でシェル実行 |
| コンテナ | `podman stop NAME` | 停止 |
| コンテナ | `podman start NAME` | 既存コンテナの起動 |
| コンテナ | `podman restart NAME` | 再起動 |
| コンテナ | `podman rm NAME` | コンテナ削除 |
| コンテナ | `podman diff NAME` | ファイルシステム差分 |
| データ | `podman volume create NAME` | ボリューム作成 |
| データ | `podman volume ls` | ボリューム一覧 |
| データ | `podman volume inspect NAME` | ボリューム詳細 |
| データ | `podman volume rm NAME` | ボリューム削除 |
| 通信 | `podman port NAME` | 公開ポート確認 |
| 通信 | `podman network ls` | ネットワーク一覧 |
| 通信 | `podman network create NAME` | ネットワーク作成 |
| 通信 | `podman network inspect NAME` | ネットワーク詳細 |
| 通信 | `podman network rm NAME` | ネットワーク削除 |
| Pod | `podman pod ps` | Pod一覧 |
| Pod | `podman pod inspect NAME` | Pod詳細 |
| Pod | `podman pod stop NAME` | Pod停止 |
| Pod | `podman pod rm NAME` | Pod削除 |
| ビルド | `podman build --pull=never -t IMAGE .` | イメージビルド |
| 搬入 | `podman save -o FILE IMAGE` | イメージ保存 |
| 搬入 | `podman load -i FILE` | イメージ読み込み |
| 調査 | `podman logs NAME` | 標準出力・標準エラーログ |
| 調査 | `podman inspect NAME` | 詳細設定・状態 |
| 調査 | `podman stats --no-stream` | リソース利用状況 |
| 調査 | `podman top NAME` | プロセス一覧 |
| 調査 | `podman system df` | ストレージ使用状況 |

### よく使用するrunオプション

| オプション | 意味 |
|---|---|
| `-d` | バックグラウンド実行 |
| `-it` | 対話型端末 |
| `--rm` | 終了後コンテナを自動削除 |
| `--name NAME` | 名前の指定 |
| `--pull=never` | 自動イメージ取得を行わない |
| `-p HOST_IP:HOST_PORT:CONTAINER_PORT` | ポート公開 |
| `-v SOURCE:DEST` | データ領域のマウント |
| `-e KEY=VALUE` | 環境変数設定 |
| `--network NAME` | 接続ネットワーク指定 |
| `--pod NAME` | Podへの加入 |
| `--memory=64m` | メモリ上限 |
| `--cpus=0.5` | CPU使用上限 |

## 付録B 理解度確認問題

1. コンテナとVMのカーネルの違いは何か。
2. Rootless Podmanでコンテナ内のrootはホストrootと同じ権限か。
3. `run` と `start` の違いは何か。
4. `ps` と `ps -a` の違いは何か。
5. 停止と削除のどちらで書き込みレイヤーが消えるか。
6. コンテナ再作成後もデータを残す方法を2つ挙げよ。
7. `:ro` と `:Z` の違いは何か。
8. 18081:8080というポート指定の意味は何か。
9. `EXPOSE` だけでホストにポートは公開されるか。
10. `save` で名前付きボリュームもバックアップされるか。
11. `--pull=never` は外部通信を完全に禁止するか。
12. Podのネットワークnamespace共有の利点は何か。
13. 起動直後に終了したコンテナの調査コマンドを2つ挙げよ。

### 解答

1. VMは独自のゲストカーネルを持つ。コンテナは通常ホストカーネルを共有する。
2. いいえ。ユーザーnamespaceによりホスト上の非特権UIDへ対応付けられる。
3. runは新規作成して起動、startは既存コンテナを起動する。
4. psは起動中、ps -aは停止済みを含めて表示する。
5. 削除。停止・再開だけでは通常保持される。
6. 名前付きボリューム、バインドマウント。
7. roは読み取り専用、Zはコンテナ専用SELinuxラベルを設定する。
8. ホストの18081番からコンテナの8080番へ転送する。教材では127.0.0.1に限定する。
9. いいえ。公開には通常-p等が必要。
10. いいえ。ボリュームは別途バックアップする。
11. いいえ。イメージ取得を抑止するだけ。
12. Pod内コンテナがlocalhostで相互通信できる。
13. 例：`podman logs NAME`、`podman inspect NAME`。`podman ps -a` も有用。

## 付録C 管理者向け：事前確認

参加者には管理コマンドを実行させない。簡易版の `lab.sh` と取得済み `assets/` を使用する。

**【管理者・インターネット接続可能な準備用Rocky Linux 9】**

```bash
sudo bash lab.sh prepare all
```

資材を承認済みの経路で閉域VMへ搬入する。

**【管理者・閉域Sandbox VM／搬入先ディレクトリ】**

```bash
sudo bash lab.sh setup 2
sudo bash lab.sh verify 2
```

SSH ID・PW認証の設定と共通パスワード `hoge` の再設定は簡易版READMEを参照。参加者は別アカウントでログインし、同じ名前・異なるポートで操作する。Pod演習は追加のinfraイメージを取得しない設定で動作するか、ネットワーク演習はDNSが動作するかも事前に確認する。演習時には検証用ポートを空ける。

10人へ拡張する場合は `sudo bash lab.sh setup 10` と `sudo bash lab.sh verify 10` を実行する。ユーザー認証・リソース・ディスク空き容量を確認する。ディスククォータは簡易版では設定されない。

## 参考資料

Podman公式ドキュメント（接続可能な環境で参照。閉域演習での閲覧は不要）：

- [podman run](https://docs.podman.io/en/stable/markdown/podman-run.1.html)
- [podman build](https://docs.podman.io/en/stable/markdown/podman-build.1.html)
- [podman pod create](https://docs.podman.io/en/stable/markdown/podman-pod-create.1.html)
- [podman network create](https://docs.podman.io/en/stable/markdown/podman-network-create.1.html)
- [podman system reset](https://docs.podman.io/en/stable/markdown/podman-system-reset.1.html)

本教材は簡易版のスクリプト・READMEとの対応関係とコマンドの構文を確認して作成した。Rocky Linux 9 VM上での実行試験は未実施である。Podmanのバージョン、ネットワークバックエンド、SELinux設定等によって結果が異なる可能性があるため、配布前に管理者が2人分の環境で通し確認すること。
