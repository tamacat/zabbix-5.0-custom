# Zabbix server — Alpine 3.24, built from the existing (unmodified) sources/zabbix-5.0.47/ C sources
# [FR4.1][FR4.3]. This migration does not change zabbix_server's C code — only its build/runtime container.
#
# Build context is the repository root (see compose.yml). Multi-stage: compile in a build-tools
# stage, ship only the resulting binary plus runtime shared libraries in the final image.

FROM alpine:3.24 AS builder

RUN apk add --no-cache \
		build-base \
		pkgconf \
		pcre-dev \
		mariadb-connector-c-dev \
		openssl-dev \
		libevent-dev \
		zlib-dev \
		libxml2-dev \
		curl-dev \
		net-snmp-dev

WORKDIR /build
COPY sources/zabbix-5.0.47/ /build/

# The release tarball ships pre-generated autotools output (aclocal.m4, configure, config.h.in, Makefile.in).
# Whether make thinks that output is stale depends on file mtimes, and a fresh Linux checkout (CI) leaves
# them in arbitrary order; a "stale" aclocal.m4 makes make regenerate it with an automake this image does not
# have (the tarball wants aclocal-1.16, Alpine ships 1.18) and the build dies. Touch the generated files in
# dependency order so they never look stale. Windows checkouts happened to get the order right, which is why
# this only showed up on GitHub Actions.
RUN touch aclocal.m4 \
	&& find . \( -name configure -o -name config.h.in -o -name Makefile.in \) -exec touch {} +

# build-and-test found ./configure lost its executable bit somewhere in this repo's checkout/copy
# history (COPY preserves the source filesystem's permission bits, and this workspace's copy of
# sources/zabbix-5.0.47/configure is not marked executable) — invoke it via `sh` instead of relying on
# the exec bit, which works regardless of how the file's permissions travel.
#
# --with-mysql per code-generation-plan.md Step 4.3. net-snmp/libcurl/libxml2/openssl are included so the
# server binary keeps the optional integrations (SNMP checks, web monitoring, XML/TLS) the upstream
# zabbix/zabbix-server-mysql image also ships, matching the "same env vars and behavior" mandate
# [project.md Mandated] rather than a stripped-down rebuild.
# --disable-dependency-tracking: build-and-test found config.status fails to bootstrap automake's
# dependency-tracking makefile fragments in this container filesystem (a known autotools issue tied to
# how file timestamps travel through COPY/layer extraction); irrelevant anyway for a one-shot image
# build with no incremental rebuilds, and configure's own error message names this as the fix.
# --sysconfdir=/etc/zabbix: where entrypoint.sh writes zabbix_server.conf, and so the compiled-in default
# config path. Without it the default is /usr/local/etc/zabbix_server.conf, and `zabbix_server -R <option>`
# (config_cache_reload, log_level_increase, ...) fails unless every call also passes -c — unlike the official
# image, where `docker exec <container> zabbix_server -R config_cache_reload` just works.
RUN sh ./configure \
		--sysconfdir=/etc/zabbix \
		--disable-dependency-tracking \
		--enable-server \
		--enable-ipv6 \
		--with-mysql \
		--with-net-snmp \
		--with-libcurl \
		--with-libxml2 \
		--with-openssl \
	&& make -j"$(nproc)"

FROM alpine:3.24

# fping: ICMP checks (icmpping, icmppingsec, icmppingloss). Zabbix runs /usr/sbin/fping, its default FpingLocation,
# and marks the item unsupported when it is missing. Alpine's package carries cap_net_raw, so it works as the zabbix
# user once the container is allowed NET_RAW (compose.yml adds it: Docker's default capabilities include it, Podman's
# do not).
# hadolint ignore=DL3017
RUN apk add --no-cache \
		mariadb-connector-c \
		pcre \
		openssl \
		libevent \
		zlib \
		libxml2 \
		libcurl \
		net-snmp-libs \
		fping \
		tzdata \
		ca-certificates \
		su-exec \
	&& apk upgrade --no-cache
# ^ the base layer is a point-in-time snapshot: a package that is already in it (zlib, openssl, busybox, ...) is
# left alone by the add above and can sit behind fixes Alpine has already published (zlib 1.3.2-r0, CVE-2026-85091;
# OpenSSL 3.5.9-r1 and busybox 1.37.0-r31 in the 2026-11-30 images). A full upgrade takes every published fix on
# each build; the build-date tag, not frozen package versions, is what identifies a build. Same in the other images.

# UID 1997 / GID 1995, as in the official zabbix/zabbix-server-mysql image (not 101: that collides with
# nginx's own group in the web image).
RUN addgroup -g 1995 -S zabbix \
	&& adduser -D -S -H -u 1997 -G zabbix -s /sbin/nologin zabbix

COPY --from=builder /build/src/zabbix_server/zabbix_server /usr/sbin/zabbix_server
COPY --from=builder /build/conf/zabbix_server.conf /etc/zabbix/zabbix_server.conf.default

RUN mkdir -p /etc/zabbix /var/lib/zabbix/alertscripts /var/lib/zabbix/externalscripts /var/lib/zabbix/enc \
		/var/lib/zabbix/export /var/lib/zabbix/modules /run/zabbix \
	&& chown -R zabbix:root /etc/zabbix /var/lib/zabbix /run/zabbix \
	&& chmod -R g=u /etc/zabbix /var/lib/zabbix /run/zabbix
# ^ group root with the owner's rights, as in the official image: a platform that runs the container with another
# uid but gid 0 (OpenShift, some ECS/Kubernetes setups) can still write the config and the PID file.

COPY docker/server/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

VOLUME ["/var/lib/zabbix/alertscripts", "/var/lib/zabbix/externalscripts", "/var/lib/zabbix/enc"]

# Runs as the zabbix user from the start, like the official image. (Earlier builds started as root and dropped
# to zabbix with su-exec, which fails when the platform already runs the container as another user, e.g. an
# ECS/Fargate task `user`. entrypoint.sh still copes with being started as root, e.g. `--user 0`.)
USER 1997

# Process-liveness health check via the PID file entrypoint.sh configures [reliability-design.md /
# monitoring-design.md — server: PIDファイルの存在確認によるプロセス生存確認].
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
	CMD test -f /run/zabbix/zabbix_server.pid && kill -0 "$(cat /run/zabbix/zabbix_server.pid)" || exit 1

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
