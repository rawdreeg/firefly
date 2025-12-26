FROM elixir:1.17.3 AS build

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential git ca-certificates \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

ENV MIX_ENV=prod \
    LANG=C.UTF-8

COPY mix.exs mix.lock ./
COPY config ./config

RUN mix local.hex --force && \
    mix local.rebar --force && \
    mix deps.get --only prod && \
    mix deps.compile

COPY lib ./lib
COPY priv ./priv
COPY assets ./assets

# Important (Phoenix LiveView colocated JS):
# We must compile BEFORE running esbuild so the `phoenix-colocated/<app>` manifest exists.
RUN mix compile && \
    mix assets.deploy && \
    mix release

FROM debian:bookworm-slim AS app

RUN apt-get update && apt-get install -y --no-install-recommends \
    openssl ca-certificates libstdc++6 ncurses-bin \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app
ENV PHX_SERVER=true \
    PORT=4000 \
    LANG=C.UTF-8

COPY --from=build /app/_build/prod/rel/firefly ./

EXPOSE 4000
CMD ["bin/firefly", "start"]


