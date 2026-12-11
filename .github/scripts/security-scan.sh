#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# Report-only security scanning. Driven by .github/workflows/security-scan.yml;
# also runs on a laptop if the scanners are on PATH.
#
#   security-scan.sh install TOOL...   download pinned scanners into $SCANNER_DIR
#                                      and put them on PATH (CI, linux/amd64 only)
#   security-scan.sh scan              run this repo's scanners, write reports
#   security-scan.sh image REF         scan a built container image
#
# FINDINGS NEVER FAIL THIS SCRIPT. It exits non-zero only when a scanner itself
# broke — a crash, a bad flag, a network error fetching rules or advisories — so
# a red check means "this run's evidence is missing", never "something was
# found". Making findings block a merge is a separate, deliberate change.
#
# Every scanner is a free CLI. The org is on GitHub Team without Advanced
# Security, so CodeQL, GitHub secret scanning and dependency-review-action are
# not available for private repositories, and SARIF upload to code scanning is
# not either; reports go to a workflow artifact and the job summary instead.
# ---------------------------------------------------------------------------
set -uo pipefail

# Pinned scanners. Bump the version AND the sha256 together; the checksums are
# the linux/amd64 entries of each release's published checksums file.
GITLEAKS_VERSION=8.30.1
GITLEAKS_SHA256=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb
OSV_SCANNER_VERSION=2.6.0
OSV_SCANNER_SHA256=ca69b3d3cd08f889a49dc0a383122f71cc528b83803671df5fd874d97485b108
TRIVY_VERSION=0.75.0
TRIVY_SHA256=c6e65abddb348e25f10549df887045629cf28cc72453cd1c63acb717316b3f3f
SEMGREP_VERSION=1.179.0

OUT_DIR=${OUT_DIR:-${RUNNER_TEMP:-/tmp}/security-reports}
SCANNER_DIR=${SCANNER_DIR:-${RUNNER_TEMP:-/tmp}/scanners}
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

failed=()

# A second route to the same artifact, tried only once the first has failed.
#
# GitHub serves release assets from a CDN that can be down while api.github.com is healthy: an
# outage lasting twenty minutes 504'd every asset below — from CI and from a laptop alike — while
# the API answered normally throughout, and `scan` is a required check, so nothing could merge in
# either repo. No retry window helps when the whole route is gone; a different route does.
#
# The API returns the identical bytes — confirmed against the pins below — so this is a different
# road to the same place, not a different place. It costs two calls rather than one, because the
# API addresses an asset by numeric id and the tag has to be resolved first; that is only ever
# paid after the direct route has already given up.
#
# Integrity is unchanged either way: fetch() verifies the pinned checksum AFTER whichever route
# won, so a wrong or tampered body fails exactly as it would have on the direct path.
fetch_via_api() { # url dest
  local path="${1#https://github.com/}"
  local repo="${path%%/releases/download/*}"
  # Not a release-download URL, so there is no API equivalent to try.
  [ "$repo" != "$path" ] || return 1
  local rest="${path#*/releases/download/}"
  local tag="${rest%%/*}" name="${rest##*/}"

  # Unauthenticated, deliberately. Every asset here lives in a THIRD-PARTY public repo, and
  # GITHUB_TOKEN is an installation token scoped to this one: it answers 403 for another org's
  # releases, which is exactly how the first version of this failed in CI while passing on a
  # laptop holding a user PAT. Public reads need no credential at all. The cost is the anonymous
  # 60/hour-per-IP limit, which this spends two calls of per asset and only while the CDN is down.
  local meta id
  meta=$(curl -fsSL --retry 5 --retry-delay 5 --retry-max-time 60 \
          -H "Accept: application/vnd.github+json" \
          "https://api.github.com/repos/$repo/releases/tags/$tag") || return 1

  # Parsed out of a variable rather than straight off the pipe: a non-JSON body — an error page,
  # a rate-limit notice — then fails cleanly instead of printing a Python traceback over the log
  # and burying the line that says which download actually died.
  id=$(printf '%s' "$meta" |
      python3 -c 'import json,sys; w=sys.argv[1]; print(next(a["id"] for a in json.load(sys.stdin)["assets"] if a["name"]==w))' \
        "$name" 2>/dev/null) || return 1
  [ -n "$id" ] || return 1

  echo "::notice::release CDN failed for $name; retrieving it through api.github.com instead"
  curl -fsSL --retry 10 --retry-delay 10 --retry-max-time 150 \
    -H "Accept: application/octet-stream" \
    -o "$2" "https://api.github.com/repos/$repo/releases/assets/$id"
}

fetch() { # url sha256 dest
  # GitHub's release-asset CDN returns 504 in bursts that last minutes, and every scanner here
  # is a release asset. curl's default backoff is 1s, 2s, 4s — four attempts inside about seven
  # seconds — so one burst took the whole job down at the install step, and `scan` failed as a
  # required check having scanned nothing at all. That reads like a finding and is not one.
  #
  # A fixed delay rides a burst out instead of sprinting through the attempts. 504 is already in
  # curl's transient set, so --retry always acted on it; only the window was wrong.
  #
  # The count and the cap have to agree, which is easy to get wrong: --retry is a number of
  # attempts, not a duration, so with a 10s delay --retry 6 gives up after 60s and any larger
  # --retry-max-time is dead decoration. 15 x 10s is what makes the 150s cap the binding limit,
  # and the cap is what stops a genuinely dead URL stalling the job indefinitely.
  #
  # Deliberately NOT cached across runs: an Actions cache is writable from any branch, and the
  # checksum below is verified on download, so a restored binary would run unverified. Caching
  # these would trade a flaky minute for a way to choose what the security scan executes.
  curl -fsSL --retry 15 --retry-delay 10 --retry-max-time 150 -o "$3" "$1" ||
    fetch_via_api "$1" "$3" ||
    { echo "::error::could not download $1 by either route"; return 1; }
  # After both routes, deliberately: whichever one won, the bytes must match the pin.
  echo "$2  $3" | sha256sum -c --quiet - || { echo "::error::checksum mismatch for $1"; return 1; }
}

install_tools() {
  mkdir -p "$SCANNER_DIR/bin"
  local tmp; tmp=$(mktemp -d)
  for tool in "$@"; do
    case "$tool" in
      gitleaks)
        fetch "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz" \
          "$GITLEAKS_SHA256" "$tmp/gitleaks.tgz" && tar -xzf "$tmp/gitleaks.tgz" -C "$SCANNER_DIR/bin" gitleaks ;;
      osv-scanner)
        fetch "https://github.com/google/osv-scanner/releases/download/v${OSV_SCANNER_VERSION}/osv-scanner_linux_amd64" \
          "$OSV_SCANNER_SHA256" "$SCANNER_DIR/bin/osv-scanner" && chmod +x "$SCANNER_DIR/bin/osv-scanner" ;;
      trivy)
        fetch "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz" \
          "$TRIVY_SHA256" "$tmp/trivy.tgz" && tar -xzf "$tmp/trivy.tgz" -C "$SCANNER_DIR/bin" trivy ;;
      semgrep)
        python3 -m venv "$SCANNER_DIR/semgrep" &&
          "$SCANNER_DIR/semgrep/bin/pip" install --quiet --disable-pip-version-check "semgrep==${SEMGREP_VERSION}" &&
          ln -sf "$SCANNER_DIR/semgrep/bin/semgrep" "$SCANNER_DIR/bin/semgrep" ;;
      *) echo "::error::unknown tool $tool"; return 1 ;;
    esac || { echo "::error::failed to install $tool"; return 1; }
  done
  rm -rf "$tmp"
  [ -n "${GITHUB_PATH:-}" ] && echo "$SCANNER_DIR/bin" >> "$GITHUB_PATH"
  return 0
}

# Records how a scanner ended. ok, findings and empty (nothing to read) are all
# a successful run; only error is not.
status() { echo "$2" > "$OUT_DIR/status/$1"; [ "$2" = error ] && failed+=("$1"); }

run_gitleaks() {
  # --redact keeps secret values out of the report and the log. Full mode reads
  # every commit on every fetched branch (gitleaks' default is git log --all).
  local args=(git . --redact --no-banner --log-level warn --exit-code 0
    --report-format json --report-path "$OUT_DIR/gitleaks.json")
  [ "$SCAN_MODE" = diff ] && args+=(--log-opts="${BASE_SHA}..HEAD")
  if gitleaks "${args[@]}"; then status gitleaks ok; else status gitleaks error; fi
}

run_osv() {
  # Exit 1 means vulnerabilities were found and 128 that there was nothing to
  # read; neither is a scanner failure.
  # shellcheck disable=SC2086
  osv-scanner scan source -r . --format json --output-file "$OUT_DIR/osv-scanner.json" ${OSV_ARGS:-}
  case $? in
    0) status osv-scanner ok ;;
    1) status osv-scanner findings ;;
    128) echo '{"results":[]}' > "$OUT_DIR/osv-scanner.json"; status osv-scanner empty ;;
    *) status osv-scanner error ;;
  esac
}

run_semgrep() {
  # Without --error Semgrep exits 0 with findings, non-zero only on failure.
  # Diff mode reports only findings that are new relative to BASE_SHA.
  local args=(scan --metrics=off --disable-version-check --quiet --timeout 10
    --json --output "$OUT_DIR/semgrep.json")
  local c e
  for c in ${SEMGREP_CONFIGS:-p/default}; do args+=(--config "$c"); done
  for e in ${SEMGREP_EXCLUDES:-}; do args+=(--exclude "$e"); done
  [ "$SCAN_MODE" = diff ] && args+=(--baseline-commit "$BASE_SHA")
  if semgrep "${args[@]}"; then status semgrep ok; else status semgrep error; fi
}

run_trivy_config() {
  # Dockerfiles, Terraform, Kubernetes and similar misconfigurations.
  if trivy config --quiet --exit-code 0 --format json --output "$OUT_DIR/trivy-config.json" .; then
    status trivy-config ok; else status trivy-config error; fi
}

run_trivy_fs() {
  # Dependency manifests osv-scanner cannot read (NuGet central package
  # management: Directory.Packages.props). Direct dependencies only.
  if trivy fs --quiet --exit-code 0 --scanners vuln --format json --output "$OUT_DIR/trivy-fs.json" .; then
    status trivy-fs ok; else status trivy-fs error; fi
}

run_nuget_audit() {
  # NuGet's own audit, run by restore: transitive packages included, advisories
  # from the GitHub Advisory Database. Each hit is a NU1901-NU1904 warning,
  # which the summary turns into nuget-audit.json.
  if dotnet restore "$DOTNET_AUDIT" -p:NuGetAudit=true -p:NuGetAuditMode=all -p:NuGetAuditLevel=low \
      > "$OUT_DIR/nuget-restore.log" 2>&1; then
    status nuget-audit ok; else status nuget-audit error; tail -40 "$OUT_DIR/nuget-restore.log"; fi
}

meta() {
  local tools="gitleaks $GITLEAKS_VERSION, osv-scanner $OSV_SCANNER_VERSION, Semgrep $SEMGREP_VERSION, Trivy $TRIVY_VERSION"
  case "$1" in image*) tools="Trivy $TRIVY_VERSION" ;; esac
  printf '{"mode":"%s","base":"%s","head":"%s","event":"%s","tools":"%s"}\n' "$1" "${BASE_SHA:-}" \
    "$(git rev-parse HEAD 2>/dev/null)" "${GITHUB_EVENT_NAME:-local}" \
    "$tools" > "$OUT_DIR/meta.json"
}

scan() {
  SCAN_MODE=${SCAN_MODE:-full}
  if [ "$SCAN_MODE" = diff ] && [ -z "${BASE_SHA:-}" ]; then echo "::error::diff mode needs BASE_SHA"; exit 2; fi
  mkdir -p "$OUT_DIR/status"
  meta "$SCAN_MODE"
  for s in ${SCANNERS:-gitleaks osv semgrep trivy-config}; do
    echo "::group::$s"
    case "$s" in
      gitleaks) run_gitleaks ;;
      osv) run_osv ;;
      semgrep) run_semgrep ;;
      trivy-config) run_trivy_config ;;
      trivy-fs) run_trivy_fs ;;
      nuget-audit) run_nuget_audit ;;
      *) echo "::error::unknown scanner $s"; status "$s" error ;;
    esac
    echo "::endgroup::"
  done
}

image() {
  mkdir -p "$OUT_DIR/status"
  meta "image $1"
  # OS packages and language packages inside the image, plus an SBOM of it.
  if trivy image --quiet --exit-code 0 --scanners vuln --format json --output "$OUT_DIR/trivy-image.json" "$1" &&
     trivy image --quiet --exit-code 0 --format cyclonedx --output "$OUT_DIR/sbom.cdx.json" "$1"; then
    status trivy-image ok; else status trivy-image error; fi
}

cmd=${1:-scan}; shift || true
case "$cmd" in
  install) install_tools "$@"; exit $? ;;
  scan) scan ;;
  image) image "$1" ;;
  *) echo "usage: $0 install TOOL... | scan | image REF" >&2; exit 2 ;;
esac

python3 "$HERE/security-scan-summary.py" "$OUT_DIR" || failed+=(summary)
if [ ${#failed[@]} -gt 0 ]; then
  echo "::error::scanner(s) failed: ${failed[*]} — this run's report is incomplete"
  exit 1
fi
