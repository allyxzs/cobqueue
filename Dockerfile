FROM debian:trixie-slim AS build
RUN apt-get update && apt-get install -y --no-install-recommends \
    gnucobol gcc make libsqlite3-dev python3 \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY Makefile ./
COPY src ./src
COPY sql ./sql
COPY scripts/embed-schema.py ./scripts/embed-schema.py
RUN make
FROM build AS test
COPY tests ./tests
RUN make test
FROM debian:trixie-slim AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends \
    libcob4t64 libsqlite3-0 sqlite3 \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 10001 cobqueue \
    && useradd --uid 10001 --gid cobqueue --no-create-home cobqueue \
    && mkdir /data && chown cobqueue:cobqueue /data
COPY --from=build /src/build/cobqueue /usr/local/bin/cobqueue
USER cobqueue
WORKDIR /data
STOPSIGNAL SIGTERM
ENTRYPOINT ["cobqueue"]
CMD ["help"]
