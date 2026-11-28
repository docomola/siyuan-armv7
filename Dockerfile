# syntax=docker/dockerfile:1.7
# B 方案：以官方 arm/v7 镜像为底座，只替换补丁改动的 kernel 与前端产物。
# 必须用 buildx 且指定 --platform linux/arm/v7（见 build.sh / workflow）。

ARG GO_IMAGE=golang:1.26-alpine@sha256:9ce231b28998b32e116927c61aa5c406183061d4f3f2d61b292c88e7f6bdf7ca
ARG NODE_IMAGE=node:22@sha256:0e5f906573693feaa1e21057ebdcfdb5bd5021f050b2dc7c9deceb629c7da2a8
ARG BASE_IMAGE=b3log/siyuan:latest

# ---------- 前端：与架构无关，在构建机上运行 ----------
FROM --platform=$BUILDPLATFORM ${NODE_IMAGE} AS node-build
ARG NPM_REGISTRY=
WORKDIR /app
ADD app/package.json app/pnpm* app/.npmrc .
RUN <<EORUN
#!/bin/bash -e
corepack enable
corepack install --global $(node -e 'console.log(require("./package.json").packageManager)')
npm config set registry ${NPM_REGISTRY}
pnpm install --silent
EORUN
ADD app/ .
COPY kernel/av/lunar_calendar_data.json /kernel/av/lunar_calendar_data.json
ADD scripts/prepare-ocr.py scripts/ocr-assets.json /scripts/
RUN <<EORUN
#!/bin/bash -e
apt-get update
apt-get install -y --no-install-recommends python3
python3 /scripts/prepare-ocr.py
pnpm run build
node scripts/trimChangelogs.js
mkdir /artifacts
mv appearance stage guide /artifacts/
if [ -d changelogs ]; then mv changelogs /artifacts/; fi
EORUN

# ---------- kernel：在目标 arm/v7 平台上编译（x86 主机需 QEMU） ----------
FROM ${GO_IMAGE} AS kernel-build
ARG GOPROXY=https://goproxy.cn,direct
ENV GO111MODULE=on \
    CGO_ENABLED=1 \
    GOARM=7
RUN go env -w GOPROXY=${GOPROXY}
RUN apk add --no-cache gcc musl-dev
WORKDIR /kernel
ADD kernel/go.* .
RUN go mod download
ADD kernel/ .
RUN --mount=type=cache,target=/root/.cache/go-build \
    go build -tags "fts5 sqlcipher" -ldflags "-s -w" -o /kernel/kernel

# ---------- 以官方 arm/v7 镜像为底座，只覆盖被补丁改动的产物 ----------
FROM --platform=$TARGETPLATFORM ${BASE_IMAGE}
COPY --from=kernel-build --chmod=755 /kernel/kernel /kernel/entrypoint.sh .
COPY --from=node-build /artifacts .
