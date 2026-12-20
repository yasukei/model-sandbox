# ダウンロードしたオープンなモデルを、ホストから隔離して動かすためのイメージ
# - PyTorch や ComfyUI などのツール本体は入れない（/work 以下で venv を作って入れる）
# - モデル・作業データは入れない（ボリュームでマウントする）

# base（CUDA の最小ランタイムのみ）を使う。
# PyTorch は CUDA / cuDNN を venv 内に自前で持つので、これで足りる。
# CUDA のコードをコンパイルするツールを使うなら devel / cudnn-devel に変える。
#
# タグを上げると、起動に必要なドライバーの条件（NVIDIA_REQUIRE_CUDA）も変わる。
# 上げたら README の「ベースイメージを上げる」の手順で確かめる。
FROM nvidia/cuda:13.5.0-base-ubuntu26.04

# apt を対話なしで実行する。ARG なのでビルド時だけ効き、コンテナ実行時には残らない
ARG DEBIAN_FRONTEND=noninteractive

# UTF-8 ロケール。未設定（POSIX）だと、シェルで日本語の入力や表示が壊れる
ENV LANG=C.UTF-8

# `curl ... | sh` で curl が失敗したときに、ビルドも失敗させる
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# --- システムパッケージ ---
# upgrade で、ベースイメージに入っているパッケージにもセキュリティ修正を入れる
# （ベースのタグを変えなくても、--no-cache で作り直せば最新になる）
RUN apt-get update && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends \
        python3 \
        python3-venv \
        python3-pip \
        python3-dev \
        git \
        curl \
        ca-certificates \
        build-essential \
    && rm -rf /var/lib/apt/lists/*

# --- 作業ディレクトリ・マウントポイント ---
# ubuntu ユーザー (UID 1000) はベースイメージに最初から存在する
RUN mkdir -p /work /models \
    && chown ubuntu:ubuntu /work /models

# --- ここから一般ユーザー ---
USER ubuntu
ENV PATH="/home/ubuntu/.local/bin:${PATH}"

# uv（スタンドアロンインストーラー。~/.local/bin に入る）
RUN curl -LsSf https://astral.sh/uv/install.sh | sh
# uv pip で torch 系のパッケージを入れるとき、ホストのドライバに合う CUDA ビルドを選ぶ
# （効くのは uv pip だけ。素の pip や uv sync / uv add には効かない）
ENV UV_TORCH_BACKEND=auto
# キャッシュを /work（マウント先）に置く。venv と同じファイルシステムなので
# ハードリンクでき、コンテナを作り直してもダウンロードし直さずに済む
ENV UV_CACHE_DIR=/work/.cache/uv
# uv がダウンロードする Python（uv venv --python 3.12 など）も /work に置く。
# 既定の ~/.local/share/uv/python はコンテナのレイヤーにあり、コンテナを作り直すと消えて、
# その Python を指している venv が動かなくなる
ENV UV_PYTHON_INSTALL_DIR=/work/.local/share/uv/python

# Hugging Face / torch hub がダウンロードするモデルを /models（マウント先）に置く。
# 既定の ~/.cache 以下はコンテナのレイヤーにあり、コンテナを作り直すと消える
ENV HF_HOME=/models/huggingface
ENV TORCH_HOME=/models/torch

WORKDIR /work

CMD ["bash"]
