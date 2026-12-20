# model-sandbox

ネット上のオープンなモデルをダウンロードして、ホストの環境を汚さずに GPU で動かすための Docker の環境。主に ComfyUI で使う。

- ベース: `nvidia/cuda:13.5.0-base-ubuntu26.04`（CUDA の最小ランタイムのみ）
- 入っているもの: Python3（venv / pip / 開発用ヘッダー）/ git / curl / build-essential / uv
- 入っていないもの: PyTorch や ComfyUI などのツール本体（`/work` 以下で venv を作って入れる）、モデル
- 実行ユーザー: `ubuntu`（UID 1000）。sudo は入っていないので、コンテナ内では root になれない
- 前提: ホスト側のユーザーも UID 1000 であること（`id -u` で確認）。rootless Docker には対応していない

隔離の範囲: コンテナから書き込めるホストのファイルは、マウントした `models/` と `work/` だけ。ネットワークは制限していない。

`docker compose` のコマンドは、このリポジトリのディレクトリで実行する。

## 事前確認

```bash
# ホストのGPUとドライバ
nvidia-smi

# コンテナからGPUが見えるか（NVIDIA Container Toolkit が必要）
docker run --rm --gpus all nvidia/cuda:13.5.0-base-ubuntu26.04 nvidia-smi
```

CUDA のバージョンについて:

- `nvidia-smi` 右上の `CUDA Version` は、ホストのドライバが対応する CUDA の版。ベースイメージのタグと一致している必要はない。
- ベースイメージ（13.5.0）は起動条件として「CUDA 13.5 以上、またはドライバーが 535 / 580 / 595 / 610 / 615 系」を要求する。条件を満たさないホストでは、コンテナが `unsatisfied condition: cuda>=13.5` で起動に失敗する。
- PyTorch が使う CUDA / cuDNN はイメージのものではなく、`uv pip install` で venv に入るもの。イメージで `UV_TORCH_BACKEND=auto` を設定しているので、`uv pip install` はドライバに合うビルドを選ぶ（素の `pip` や `uv sync` には効かない）。
- そのためベースは `base` で足りる。CUDA のコードを自分でコンパイルするツールを使う場合だけ、`Dockerfile` の `FROM` を `devel` / `cudnn-devel` に変える。
- ホストのドライバを上げるだけなら、イメージはそのままでよい。GPU を新しい世代に替えたときは、venv の PyTorch を入れ直す。

## ビルド

```bash
docker compose build
```

イメージは `model-sandbox:latest` になる。

### 更新

```bash
# apt のパッケージ（セキュリティ修正を含む）と uv を最新にする
docker compose build --no-cache
docker compose up -d    # イメージが変わっていればコンテナを作り直す

# 古いイメージとビルドキャッシュを消す
docker image prune      # 作り直す前のイメージ（タグが外れて <none> になったもの）
docker builder prune    # どのイメージからも参照されていないビルドキャッシュ
```

- 古いイメージは自動では消えず、作り直すたびに 1 つ（約 2.3GB）残る。ビルドキャッシュは自動でも消えるが、ディスクの 1 割ほどに達するまでは残る。
- 2 つのコマンドはホストの Docker 全体が対象で、ほかのプロジェクトの分も消える。ただしオプションなしで消えるのは、どこからも使われていないものだけ。

uv がダウンロードした Python は `/work` にあるので、イメージを作り直しても更新されない。コンテナ内で `uv python upgrade` を実行して、パッチ版を上げる（venv は作り直さなくてよい）。

ベースイメージのタグ（`FROM`）は固定していて、自動では上がらない。セキュリティ修正は `apt-get upgrade` で入るので、タグを上げなくても `--no-cache` で作り直せば取り込める。

コンテナの隔離そのものを守っているのは、ホスト側のカーネル・Docker・NVIDIA Container Toolkit。こちらはホストで普段通りに更新する。

### ベースイメージを上げる

Ubuntu の版を上げたいときなど、必要になったときだけ手で上げる。

1. `Dockerfile` の `FROM` のタグを変える
2. `docker compose build` でビルドし、下の「動作確認」を実行する。起動に失敗したら、ホストのドライバが新しい起動条件を満たしていない
3. 起動条件を確認して、この README の「CUDA のバージョンについて」と、冒頭・「事前確認」のタグを直す

   ```bash
   docker compose run --rm sandbox bash -c 'echo "$NVIDIA_REQUIRE_CUDA"' | tr ' ' '\n' | grep -oE '^cuda.*|driver>=[0-9]+' | sort -u
   ```

Ubuntu の版が変わるとシステムの Python のマイナー版も変わり、システムの Python で作った venv は動かなくなる。venv を作り直す。`uv venv --python 3.12` のように版を指定して作った venv は、uv がダウンロードした Python を使うので影響を受けない。

### 動作確認

```bash
docker compose run --rm sandbox bash -c 'nvidia-smi && touch /work/.w /models/.w && rm /work/.w /models/.w && echo OK'
```

GPU が表示され、最後に `OK` が出ればよい。

## コンテナの起動

```bash
docker compose up -d                # バックグラウンドで起動
docker compose exec sandbox bash    # コンテナに入る（複数のシェルで同時に入れる）
docker compose down                 # 停止してコンテナを削除（データはマウント先に残る）
```

ホスト側のディレクトリ（リポジトリ直下にあり、clone した時点で存在する）:

| ホスト | コンテナ | 中身 |
| --- | --- | --- |
| `models/` | `/models` | Hugging Face と torch hub がダウンロードするモデル（`huggingface/`、`torch/`） |
| `work/` | `/work` | ComfyUI などのツール、各ツールの venv、uv のキャッシュ（`.cache/uv`）、uv がダウンロードした Python（`.local/share/uv/python`） |

`docker compose down` の後も残るのは、この2つのディレクトリに書かれたものだけ。中身は `.gitignore` で除外していて、コミットされない。

`docker-compose.yml` の設定:

| 設定 | 意味 |
| --- | --- |
| `gpus: all` | ホストのNVIDIA GPUを使う |
| `shm_size: "8gb"` | 共有メモリ（`/dev/shm`）の上限。既定の 64MB では学習系のツールが落ちることがある |
| `command: sleep infinity` | コンテナを起動したままにして、`exec` で入れるようにする |
| `init: true` | `stop` / `down` がすぐ終わるようにする（無いと毎回 10 秒待たされる） |
| `volumes` | ディレクトリをマウント。コンテナを消してもデータが残る |
| `ports: 127.0.0.1:18188:8188` | ComfyUI のポートを、ホスト自身にだけ公開 |

補足:

- ポートは `127.0.0.1` に限定している。`18188:8188` と書くと LAN の他の端末からも接続でき、ファイアウォール（ufw）でも止まらない。ComfyUI には認証が無いので、限定を外さない。
- `docker compose stop` / `down` は、`exec` で動かしているツールを強制終了する。先にツール側を終了させておく。
- マウント先に root 所有のファイルができると（root で入って作った場合など）、`ubuntu` から書き込めない。その場合はホスト側で `sudo chown -R "$(id -u):$(id -g)" work` などを実行して、自分の所有に戻す。

## ComfyUI

```bash
# ここからコンテナ内
cd /work
git clone https://github.com/comfyanonymous/ComfyUI.git
cd ComfyUI
uv venv
source .venv/bin/activate
uv pip install torch torchvision torchaudio    # ドライバに合う CUDA ビルドが自動で選ばれる
uv pip install -r requirements.txt
python main.py --listen 0.0.0.0    # ホストのブラウザから http://localhost:18188

# GPUが使えているか
python -c "import torch; print(torch.cuda.is_available())"
```

- `--listen 0.0.0.0` が無いと、ポートを公開してもホストから接続できない。これはコンテナ内の待ち受け設定で、ホスト側の公開先は `127.0.0.1` のままなので、LAN には公開されない。
- システムの Python（3.14）に対応していないツールやカスタムノードがあるときは、`uv venv --python 3.12` のように版を指定する。uv がその版の Python を `/work/.local/share/uv/python` にダウンロードするので、コンテナを作り直しても venv は動く。
- torch 系のパッケージは、torch と同じコマンドでまとめて入れる。別々に入れると CUDA ビルドが食い違い、import でエラーになることがある。
- ComfyUI のモデルは `HF_HOME` ではなく `ComfyUI/models/` に置く（ホスト側では `work/ComfyUI/models/`）。

## システムのパッケージ（apt）を追加する

コンテナ内の `ubuntu` は root になれない。apt でパッケージを入れるときは、ホスト側から root でコンテナに入る。

```bash
docker compose exec -u root sandbox bash

# ここからコンテナ内（root）
apt-get update && apt-get install -y ffmpeg
```

入れたパッケージは `docker compose down` でコンテナごと消える。常に必要なものは `Dockerfile` の apt の行に足して再ビルドする。

root で使うのは apt だけにする。`uv` は `ubuntu` で実行する。キャッシュと Python の書き込み先（`/work/.cache/uv`、`/work/.local/share/uv/python`）は root でも同じなので、root で実行すると root 所有のファイルができ、`ubuntu` から更新できなくなる。

## コンテナ・イメージの管理

```bash
docker compose ps                  # 起動中のコンテナ
docker compose ps -a               # 停止中も含む
docker compose stop                # 停止（コンテナは残る）
docker compose start               # 停止したコンテナを再開
docker compose down                # 停止してコンテナを削除

docker images model-sandbox        # このイメージ
docker system df                   # ディスク使用量
docker system prune                # 不要なコンテナ・イメージ・キャッシュを削除
```

## 注意

- 安全に扱えるのは、ホストを汚さないことと、ホストのファイル（マウントした2つ以外）に触らせないことまで。pickle 形式のモデル（`.ckpt` / `.pt` / `.bin`）や ComfyUI のカスタムノードは任意のコードを実行できるので、コンテナ内のもの（`models/`、`work/`、ネットワーク）には届く。モデルはなるべく `.safetensors` を選ぶ。
- コンテナ内で Hugging Face にログインすると、トークンは `models/huggingface/token` に保存される（`HF_HOME` が `/models/huggingface` のため）。git には入らないが、`models/` をコピーしたり人に渡したりするとトークンも一緒に渡る。ファイルに残したくないときは、ログインせずに環境変数 `HF_TOKEN` で渡す。
- このリポジトリは public。`.gitignore` の除外を消したり、`git add -f` で `models/` や `work/` の中身をコミットしたりしない。
