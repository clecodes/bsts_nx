# BstsNx showcase site — build context is the REPO ROOT because the site
# depends on the library via a path dependency ({:bsts_nx, path: ".."}).
# The layout inside the image mirrors the repo: /app is the library,
# /app/site is the Phoenix app.

ARG ELIXIR_VERSION=1.19.5
ARG OTP_VERSION=28.3.3
ARG DEBIAN_VERSION=trixie-20260623

ARG BUILDER_IMAGE="hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${DEBIAN_VERSION}-slim"
ARG RUNNER_IMAGE="debian:${DEBIAN_VERSION}-slim"

FROM ${BUILDER_IMAGE} AS builder

# install build dependencies (git for the heroicons github dep; clang because
# EXLA 1.1 needs XLA 0.11, whose headers GCC rejects. XLA 0.12 fixes that.)
# hadolint ignore=DL3008
RUN apt-get update -y && apt-get install -y --no-install-recommends build-essential clang git ca-certificates \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

WORKDIR /app

RUN mix local.hex --force && mix local.rebar --force

ENV MIX_ENV="prod"
ENV CC=clang
ENV CXX=clang++

# the library (path dependency of the site)
COPY mix.exs mix.lock ./
COPY lib lib

# the site
WORKDIR /app/site
COPY site/mix.exs site/mix.lock ./
RUN mix deps.get --only $MIX_ENV
RUN mkdir config

# compile-time config first for better layer caching
COPY site/config/config.exs site/config/prod.exs config/
RUN mix deps.compile

COPY site/priv priv
COPY site/lib lib
COPY site/assets assets

# compile first: it generates the phoenix-colocated files the assets import
RUN mix compile

# OTP's TLS client rejects github.com's current certificate chain
# (max_path_length_reached), so Docker fetches the tailwind binary and
# `tailwind.install --if-missing` finds it in place. Keep the version in step
# with site/config/config.exs; the checksum is from the release's sha256sums.txt.
ADD --checksum=sha256:73f0e5459054e5cfaa8ab6f3b940f3fbe0f13cc7fd83bc24e7c655033c203400 --chmod=755 \
    https://github.com/tailwindlabs/tailwindcss/releases/download/v4.3.0/tailwindcss-linux-x64 \
    _build/tailwind-linux-x64-4.3.0

# esbuild downloads at build time, then digest
RUN mix assets.setup
RUN mix assets.deploy

COPY site/config/runtime.exs config/
COPY site/rel rel
RUN mix release

# ── runtime ──────────────────────────────────────────────────────────
FROM ${RUNNER_IMAGE}

# Debian suite snapshots are pinned above; package revisions intentionally float
# within that snapshot so security rebuilds pick up patched revisions.
# hadolint ignore=DL3008
RUN apt-get update -y && \
    apt-get install -y --no-install-recommends libstdc++6 openssl libncurses6 locales ca-certificates libgomp1 \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

RUN sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen && locale-gen

ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8

WORKDIR "/app"
RUN chown nobody /app

ENV MIX_ENV="prod"

COPY --from=builder --chown=nobody:root /app/site/_build/${MIX_ENV}/rel/bsts_site ./

USER nobody

# Appended by flyctl
ENV ECTO_IPV6=true
ENV ERL_AFLAGS="-proto_dist inet6_tcp"

CMD ["/app/bin/server"]
