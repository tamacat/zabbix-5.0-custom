# Zabbix agent2 — Alpine 3.24, built from the existing (unmodified) sources/zabbix-5.0.47/src/go Go
# sources [FR5.1]. This migration does not change zabbix_agent2's Go code — only its build/runtime
# container (and src/go/go.mod/go.sum: dependency versions and the Go toolchain minimum, to pick up
# security fixes). The go.mod's `go` and `toolchain` lines are minimums, not pins: Alpine 3.24's `go`
# package builds the module, and when go.mod asks for a newer toolchain than Alpine ships (1.26.10 vs
# Alpine's older one at the time of writing) the go command downloads it, which needs network access during
# the build — as the module downloads already do.
#
# Build context is the repository root (see compose.yml).

FROM alpine:3.24 AS builder

# build-and-test found that `go build ./cmd/zabbix_agent2` in isolation fails: pkg/tls and pkg/zbxlib
# cgo-include C headers (config.h, common.h) and link against static libs (libzbxcommon.a, libzbxcrypto.a,
# etc.) that only exist after the project's own top-level `./configure && make` runs — agent2 is NOT a
# self-contained Go module, it is cgo-bridged into the same C codebase the server binary is built from.
# src/go/Makefile.am confirms this: its `build` target runs
# `CGO_CFLAGS="${CGO_CFLAGS}" CGO_LDFLAGS="${CGO_LDFLAGS}" go build ...`, where those two Makefile
# variables are populated by `./configure`'s autoconf substitution — so `sh ./configure --enable-agent2`
# followed by `make` in src/go/ (using ITS generated Makefile, not a bare `go build`) is the actually
# correct build path, not an invention.
RUN apk add --no-cache go build-base git autoconf automake libtool pcre-dev openssl-dev zlib-dev

# Alpine's go package defaults to GOTOOLCHAIN=local (its go.env), under which the `toolchain` line in
# src/go/go.mod is ignored and the build silently stays on Alpine's older Go. `auto` lets the go command fetch
# the toolchain go.mod asks for, and still prefers a newer local one once Alpine ships it.
ENV GOTOOLCHAIN=auto

WORKDIR /build
COPY sources/zabbix-5.0.47/ /build/

# Keep make from trying to regenerate the tarball's autotools output — see docker/server/Dockerfile.
RUN touch aclocal.m4 \
	&& find . \( -name configure -o -name config.h.in -o -name Makefile.in \) -exec touch {} +

# --sysconfdir=/etc/zabbix: see docker/server/Dockerfile — the compiled-in default config path, so that
# `zabbix_agent2 -R <option>` works without -c.
RUN sh ./configure --sysconfdir=/etc/zabbix --disable-dependency-tracking --enable-agent2 --with-openssl

# go-sqlite3 (a transitive plugin dependency of zabbix_agent2 itself, not excluded by targeting only
# ./cmd/zabbix_agent2) uses glibc-only pread64/pwrite64/off64_t symbol names that musl's headers do not
# expose under that name by default; -D_LARGEFILE64_SOURCE is the standard, widely-used fix that makes
# musl provide those aliases (the same flag Alpine's own php83/mysql-client packages rely on internally
# for large-file support).
#
# build-and-test found that `make -C src/go build` in isolation fails: the top-level `make` (unqualified)
# builds src/libs/*'s static .a files FIRST and only then descends into src/go, in that dependency
# order — invoking src/go's Makefile target directly skips the C library build entirely, so the linker
# can't find any of the .a files CGO_LDFLAGS points at. The plain top-level `make` is required; passing
# CGO_CFLAGS as a `make` command-line variable (not an `ENV`) is required too, confirmed by testing —
# Makefile.in's own `CGO_CFLAGS = @CGO_CFLAGS@` assignment overrides an inherited environment value, but
# a command-line `make VAR=...` override always wins and correctly propagates into the src/go sub-make.
#
# src/go/bin is an empty directory in the tarball, so git does not keep it and a checkout (CI, a fresh clone)
# lacks it. `go build -o bin ./...` builds several main packages and only accepts an existing directory for
# -o, otherwise: "go: cannot write multiple packages to non-directory bin".
RUN mkdir -p src/go/bin \
	&& make -j"$(nproc)" CGO_CFLAGS="-I/build/include -D_LARGEFILE64_SOURCE" \
	&& cp src/go/bin/zabbix_agent2 /build/bin/zabbix_agent2

FROM alpine:3.24

# zabbix_agent2 links against these as shared libraries (-lssl -lcrypto -lz -lpcre in the build stage's
# link command); the runtime image needs their .so runtime packages, not just the builder's *-dev ones.
#
# `apk upgrade` (everything, not just zlib) because the alpine:3.24 base layer is a point-in-time snapshot: a
# package that is already in it (zlib, openssl, busybox, ...) is left alone by the add and can sit behind fixes
# Alpine has already published (zlib 1.3.2-r0, CVE-2026-85091; OpenSSL 3.5.9-r1 and busybox 1.37.0-r31 in the
# 2026-11-30 images). The build-date tag, not frozen package versions, is what identifies a build.
# hadolint ignore=DL3017
RUN apk add --no-cache ca-certificates tzdata openssl libcrypto3 zlib pcre \
	&& apk upgrade --no-cache

# UID/GID 1997 (not 101) — build-and-test found 101 collides with nginx's own group in the web image;
# kept consistent across all three images even though this one doesn't install nginx.
RUN addgroup -g 1997 -S zabbix \
	&& adduser -D -S -H -u 1997 -G zabbix -s /sbin/nologin zabbix

COPY --from=builder /build/bin/zabbix_agent2 /usr/sbin/zabbix_agent2

RUN mkdir -p /etc/zabbix /var/lib/zabbix/enc /run/zabbix \
	&& chown -R zabbix:zabbix /etc/zabbix /var/lib/zabbix /run/zabbix

COPY docker/agent2/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

VOLUME ["/var/lib/zabbix/enc"]

USER zabbix
EXPOSE 10050

# Process-liveness health check via the PID file entrypoint.sh configures
# [reliability-design.md / monitoring-design.md — agent2: プロセス生存確認].
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
	CMD test -f /run/zabbix/zabbix_agent2.pid && kill -0 "$(cat /run/zabbix/zabbix_agent2.pid)" || exit 1

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
