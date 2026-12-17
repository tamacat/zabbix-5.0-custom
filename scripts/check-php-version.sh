#!/usr/bin/env bash
# Check that the PHP version pinned in docker/web/Dockerfile is still the latest release of its series.
#
# The PHP in the web image is built from source, not installed as an Alpine package. Trivy therefore cannot
# judge vulnerabilities in PHP itself, and a forgotten version bump would not fail any scan. This script is
# the stand-in: it fails when php.net lists a newer release of the same series (e.g. 8.3.x). When it does,
# take the new version and its SHA-256 from php.net, set PHP_VERSION and PHP_SHA256 in the Dockerfile, then
# rebuild and run scripts/smoke-test.sh.
#
#   PHP_RELEASES_URL   release information URL (default: https://www.php.net/releases/index.php)
#   DOCKERFILE         Dockerfile to check (default: docker/web/Dockerfile)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

DOCKERFILE="${DOCKERFILE:-docker/web/Dockerfile}"
RELEASES_URL="${PHP_RELEASES_URL:-https://www.php.net/releases/index.php}"

fail() {
	echo "!! ERROR: $1" >&2
	exit 1
}

# Result table for the GitHub Actions run page ($GITHUB_STEP_SUMMARY). Failing to write it never changes the result.
write_summary() {
	if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
		{
			echo "## PHP バージョンの確認"
			echo ""
			echo "| 系列 | Dockerfileの固定 | php.netの最新 | 結果 |"
			echo "|---|---|---|---|"
			echo "| ${SERIES} | ${PINNED} | ${LATEST} | $1 |"
			echo ""
		} >> "${GITHUB_STEP_SUMMARY}" || true
	fi
}

if python3 -c "import sys" >/dev/null 2>&1; then
	PY=python3
elif python -c "import sys" >/dev/null 2>&1; then
	PY=python
else
	fail "no working python3/python interpreter found"
fi

[ -f "${DOCKERFILE}" ] || fail "${DOCKERFILE} not found"
PINNED="$(sed -n 's/^ARG PHP_VERSION=\([0-9][0-9.]*\)$/\1/p' "${DOCKERFILE}" | head -n 1)"
[ -n "${PINNED}" ] || fail "no 'ARG PHP_VERSION=X.Y.Z' in ${DOCKERFILE}"
SERIES="${PINNED%.*}"

# php.net answers this URL with max-age=2592000 (30 days), so the same URL can keep returning the previous
# release after a new one is out. A value that changes on every run gets an uncached answer.
RESPONSE="$(curl -fsSL "${RELEASES_URL}?json&version=${SERIES}&nocache=$(date +%s)")" \
	|| fail "could not fetch the PHP release information (${RELEASES_URL})"
LATEST="$(printf '%s' "${RESPONSE}" | "${PY}" -c 'import json,sys; print(json.load(sys.stdin)["version"])')" \
	|| fail "could not read the release information (no version for the ${SERIES} series)"

echo "PHP ${SERIES} series: pinned in the Dockerfile=${PINNED}  latest on php.net=${LATEST}"

if [ "${LATEST}" = "${PINNED}" ]; then
	echo "PHP version check: up to date"
	write_summary "✅ 最新です"
	exit 0
fi

# If the pinned version is newer (php.net's data lags), it is not outdated.
if [ "$(printf '%s\n%s\n' "${PINNED}" "${LATEST}" | sort -V | tail -n 1)" = "${PINNED}" ]; then
	echo "PHP version check: up to date (pinned version is newer than the release list)"
	write_summary "✅ 最新です(固定の方が新しい)"
	exit 0
fi

write_summary "❌ 更新があります"
echo "PHP version check: OUTDATED - ${LATEST} is available; update PHP_VERSION and PHP_SHA256 in ${DOCKERFILE}" >&2
exit 1
