# syntax=docker/dockerfile:1
#
# Multi-stage build for the cwii webhook. The final image is distroless (no shell, no package
# manager) and runs as the non-root uid 65532. Built for linux/amd64 and linux/arm64 via
# `docker buildx --platform linux/amd64,linux/arm64`; under buildx each target architecture is
# built in its own (emulated) stage, so the produced binary always matches the image platform.

# Base images are pinned by digest for reproducibility (tag kept for readability; Dependabot's
# docker ecosystem bumps both the tag and the digest).
# cargo-chef base: lets us cache the dependency build separately from the source build.
FROM rust:1.97.0-slim-trixie@sha256:14c4fe50ea427dc42381a1a09a9a839c1d2346a2e508cd491bf02c659dbc0ed7 AS chef
RUN cargo install cargo-chef --locked
WORKDIR /src

# Compute the dependency recipe (cheap, source-independent).
FROM chef AS planner
COPY . .
RUN cargo chef prepare --recipe-path recipe.json

# Build dependencies (cached) then the workspace binary.
FROM chef AS builder
# cmake + clang are needed to build aws-lc-sys (the aws-lc-rs rustls crypto backend).
RUN apt-get update \
 && apt-get install -y --no-install-recommends pkg-config cmake clang libclang-dev \
 && rm -rf /var/lib/apt/lists/*
COPY --from=planner /src/recipe.json recipe.json
RUN cargo chef cook --release --recipe-path recipe.json
COPY . .
# --locked enforces the committed Cargo.lock: a stale lockfile fails the build instead of drifting.
RUN cargo build --release --locked --bin cwii \
 && cp target/release/cwii /cwii

FROM gcr.io/distroless/cc-debian13:nonroot@sha256:aded2458d026e046cb68199db0e5793e1028ffa143f7258f3c4278253e20add7
COPY --from=builder /cwii /usr/local/bin/cwii
USER 65532:65532
ENTRYPOINT ["/usr/local/bin/cwii"]
