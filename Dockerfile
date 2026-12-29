# syntax=docker/dockerfile:1.7
# Build from this folder. The final image and --target binary share one static executable.
FROM --platform=$BUILDPLATFORM denisitpro/blood-builder:0.0.25-r1 AS server-build

COPY version.txt /tmp/version.txt
RUN want="$(tr -d '[:space:]' < /tmp/version.txt)" && have="$(blood --version | cut -d' ' -f2)" \
 && { [ "$want" = "$have" ] || { echo "teos: version.txt names Blood '$want', the base image has Blood '$have': change version.txt or the FROM tag" >&2; exit 1; }; }

ARG TARGETARCH
WORKDIR /src/server
COPY server ./
# Without a release tag, keep the checked-in version.
ARG TEOS_VERSION=
RUN case "$TEOS_VERSION" in *[!A-Za-z0-9._+-]*) echo "teos: TEOS_VERSION '$TEOS_VERSION' is not a release tag" >&2; exit 1 ;; esac \
 && if [ -n "$TEOS_VERSION" ]; then printf 'namespace teos\n\npub const VERSION: str = "%s"\n' "$TEOS_VERSION" > version.blood; fi \
 && . "/opt/cross/$TARGETARCH.env" \
 && cp package.lock /tmp/lock \
 && blood pkg fetch \
 && cmp package.lock /tmp/lock \
 && blood build teos.main --release --target "$BLOOD_TARGET" -o /out/teos

FROM scratch AS binary
COPY --from=server-build /out/teos /teos

FROM alpine:3.25 AS final

WORKDIR /app

ENV TEOS_ROOT=/data

COPY --from=binary /teos /usr/local/bin/teos

USER 1000:1000
EXPOSE 9080

CMD ["teos"]
