# teos

A read-only WebDAV file server for video players: it serves one directory over plain HTTP, with byte ranges, on Linux. Written from a machine-readable specification, in [Blood](https://github.com/anomalyco/blood). Alpha.

## Why

A video player on a phone or a TV needs very little from a file server: list a directory and read any part of a large file. teos does that and nothing else, as a server of its own rather than a part of some other program.

- **The specification comes first.** [`spec/`](spec/README.md) is the product definition, independent of the implementation language; the server is written from it and the conformance runner checks it against it.
- **Read-only by construction.** Only `OPTIONS`, `GET`, `HEAD` and `PROPFIND` are served.
- **Fits playback.** One byte range per request, entity tags, and a long send timeout so that a paused player resumes on the same connection.
- **The served tree is taken as it is.** Names with a leading dot and unfinished downloads are ordinary entries; symbolic links inside the tree are not followed.
- **Small.** One static binary, one process, a few environment variables.

What it is not: a full WebDAV (RFC 4918) server, since there is no upload, rename, delete or locking; and not a server for an untrusted network. **There is no authentication and no TLS**: whoever can reach the port can read every file under the root.

## Set it up through your agent

teos is made for work where an AI agent does everything at the keyboard. Give your agent this repository and tell it:

```text
Set up teos from this repository by its README.md: build the image, run it with my video directory mounted read-only, and show me that a PROPFIND lists the directory and a range request returns a part of a file. Ask me which directory to serve. Keep the port inside my local network.
```

What stays with a person: choosing the directory, and adding the server in the player as a WebDAV source (`http://<host>:9080/`, no user name, no password).

## Run

With Docker, from this folder:

```sh
docker build --platform linux/amd64 -t teos .
docker run --rm -p 9080:9080 -v /srv/video:/data:ro teos
```

The server runs as UID 1000, GID 1000, which must be able to read and search the directory. Only the static binary, without an image:

```sh
docker build --platform linux/amd64 --target binary --output type=local,dest=out .
TEOS_ROOT=/srv/video out/teos
```

Check it:

```sh
curl -X PROPFIND -H 'Depth: 1' http://localhost:9080/
curl -r 0-99 -o /dev/null -D - http://localhost:9080/<file>
```

`teos --version` prints the version. The build of a release passes `--build-arg TEOS_VERSION=<tag>`. `version.txt` names the Blood version the build needs. This repository publishes no binaries or images.

## Settings

Environment variables.

| Variable | Default | Meaning |
|---|---|---|
| `TEOS_ROOT` | required (`/data` in the image) | absolute path of the directory served |
| `TEOS_LISTEN` | `[::]:9080` | `address:port`, an IPv6 address in square brackets |
| `TEOS_MAX_CONNECTIONS` | `64` | connections served at once; one more gets 503 |
| `TEOS_HEADER_TIMEOUT_SECONDS` | `10` | from the first byte of a request to the end of its headers |
| `TEOS_BODY_TIMEOUT_SECONDS` | `30` | to the end of the request body |
| `TEOS_IDLE_TIMEOUT_SECONDS` | `60` | idle connection between requests |
| `TEOS_SEND_STALL_TIMEOUT_SECONDS` | `3600` | longest wait for room to send |
| `TEOS_SHUTDOWN_GRACE_SECONDS` | `5` | time for responses in flight after a stop signal |

Bounds and exact behaviour: [`spec/gen/settings.md`](spec/gen/settings.md) and [`spec/gen/rules.md`](spec/gen/rules.md). Logs go to standard error, one JSON object per line.

## Limits

- Alpha. Tested on Linux x86-64; arm64 is not covered by the tests.
- `PROPFIND` with `Depth: infinity`, or without `Depth`, is refused.
- A request for several ranges gets the whole file.
- One thread: a directory sort or a single slow filesystem call can delay other connections.

## Layout

| Folder | Content |
|---|---|
| [`server/`](server/README.md) | the server; [`server/UNSAFE.md`](server/UNSAFE.md) lists every C call |
| [`spec/`](spec/README.md) | the specification (CUE) and what is generated from it |
| [`conformance/`](conformance/README.md) | black-box runner of the specification's scenarios |

## Tests

With Blood (the version in `version.txt`), [Bun](https://bun.sh) and [CUE](https://cuelang.org) 0.18.1, plus Clang 16+ and lld, on Linux, not as root:

```sh
(cd server && blood check && for f in *_tests.blood; do blood test "$f" || exit 1; done)
bun test conformance
(cd server && blood build teos.main --release -o /tmp/teos)
bun conformance/run.ts --server /tmp/teos
bun spec/tools/check.ts
```

## License

MIT + NO CLAUDE License (MITNC-1.0), see [`LICENSE`](LICENSE).
