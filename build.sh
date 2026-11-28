#!/usr/bin/env bash
# B 方案一键构建脚本（Git Bash / Linux / macOS 均可运行）。
# 用法: ./build.sh [v3.8.12]
# 可选环境变量: IMAGE=myrepo/siyuan-armv7  GOPROXY=https://goproxy.cn,direct  NPM_REGISTRY=
set -euo pipefail

VERSION="${1:-v3.8.12}"
IMAGE="${IMAGE:-siyuan-armv7-patched}"
GOPROXY="${GOPROXY:-https://goproxy.cn,direct}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$ROOT/source"

echo "==> 1/5 准备源码: $VERSION"
if [ ! -d "$SRC/.git" ]; then
    git clone --branch "$VERSION" https://github.com/siyuan-note/siyuan.git "$SRC"
else
    echo "source 已存在，跳过克隆"
fi

cat > "$SRC/.dockerignore" <<'EOF'
.git
.github
**/node_modules
**/dist
*.log
EOF

echo "==> 2/5 应用补丁"
cd "$SRC"
if ! grep -q "本地 mock 构建" kernel/api/setting.go; then
    git apply --3way "$ROOT/patches/siyuan.patch" || git apply "$ROOT/patches/siyuan.patch"
else
    echo "补丁似乎已应用，跳过"
fi

echo "==> 3/5 选择底座镜像"
BASE="b3log/siyuan:${VERSION#v}"
if ! docker buildx imagetools inspect "$BASE" 2>/dev/null | grep -q 'linux/arm/v7'; then
    echo "$BASE 不存在或不含 arm/v7，回退到 b3log/siyuan:latest"
    BASE="b3log/siyuan:latest"
fi
echo "BASE_IMAGE=$BASE"

echo "==> 4/5 注册 QEMU（x86 主机需要；原生 arm 主机会失败但可忽略）"
docker run --privileged --rm tonistiigi/binfmt --install arm >/dev/null 2>&1 || echo "QEMU 注册跳过"

echo "==> 5/5 构建镜像"
docker buildx build \
    --platform linux/arm/v7 \
    --build-arg BASE_IMAGE="$BASE" \
    --build-arg GOPROXY="$GOPROXY" \
    -t "$IMAGE:${VERSION#v}-armv7" \
    -t "$IMAGE:armv7" \
    --load \
    -f "$ROOT/Dockerfile" \
    "$SRC"

echo "==> 验证"
docker run --rm --entrypoint /bin/sh "$IMAGE:${VERSION#v}-armv7" -c \
    'echo -n "ELF machine bytes: "; od -An -tx1 -j18 -N2 /opt/siyuan/kernel; ls -l /opt/siyuan/kernel /opt/siyuan/entrypoint.sh'
echo "ELF machine bytes 为 28 00 表示 ARM（armv7）；3e 00 表示 x86-64。"
echo "完成：$IMAGE:${VERSION#v}-armv7"
