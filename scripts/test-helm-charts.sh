#!/usr/bin/env bash
# Lints and renders one chart.
#
# - With every values file in <chart>/ci/*.yaml, or with the chart defaults when
#   the chart has none.
# - Every values file in tests/helm/<chart-dir>/must-fail/*.yaml must be rejected
#   at render time with the message given on its "# expect: <text>" line.
# - Every image the chart renders must exist in its registry, and every values
#   file in tests/helm/<chart-dir>/missing-image/*.yaml must render an image
#   that does not.
# - Every "--version" in the chart README must be the chart's own version.
#
# Usage: scripts/test-helm-charts.sh helm-charts/<chart>
#
# Requires: helm, curl, jq.
set -euo pipefail

chart="${1:?usage: $0 helm-charts/<chart>}"
chart="${chart%/}"
name="$(basename "$chart")"
shopt -s nullglob

err="$(mktemp)"
rendered="$(mktemp)"
trap 'rm -f "$err" "$rendered"' EXIT

# rendered_images prints each image reference in a rendered manifest once.
rendered_images() {
  sed -nE 's/^[[:space:]]*image:[[:space:]]*"?([^"[:space:]]+)"?.*$/\1/p' "$1" | sort -u
}

# manifest_status prints the HTTP status of an anonymous manifest request for
# an image reference: 200 when the image exists, 404 when it does not, and 000
# when the registry cannot be reached.
manifest_status() {
  local ref="$1" registry path tag url challenge realm service token
  registry="${ref%%/*}"
  path="${ref#*/}"
  if [[ "$ref" != */* || ( "$registry" != *.* && "$registry" != *:* ) ]]; then
    registry="docker.io"
    path="$ref"
  fi
  if [[ "$registry" == docker.io ]]; then
    registry="registry-1.docker.io"
    [[ "$path" == */* ]] || path="library/$path"
  fi
  if [[ "$path" == *@* ]]; then
    tag="${path#*@}"
    path="${path%@*}"
  elif [[ "${path##*/}" == *:* ]]; then
    tag="${path##*:}"
    path="${path%:*}"
  else
    tag=latest
  fi

  url="https://$registry/v2/$path/manifests/$tag"
  local accept="application/vnd.oci.image.index.v1+json,application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.list.v2+json,application/vnd.docker.distribution.manifest.v2+json"
  challenge="$( (curl -sS --retry 3 -o /dev/null -D - -H "Accept: $accept" "$url" || true) | tr -d '\r' | sed -n 's/^[Ww][Ww][Ww]-[Aa]uthenticate: *Bearer *//p')"
  if [ -n "$challenge" ]; then
    realm="$(sed -nE 's/.*realm="([^"]*)".*/\1/p' <<<"$challenge")"
    service="$(sed -nE 's/.*service="([^"]*)".*/\1/p' <<<"$challenge")"
    token="$(curl -sS --retry 3 -G "$realm" --data-urlencode "service=$service" --data-urlencode "scope=repository:$path:pull" | jq -r '.token // .access_token // empty' 2>/dev/null || true)"
    curl -sS --retry 3 -o /dev/null -w '%{http_code}' -H "Accept: $accept" -H "Authorization: Bearer $token" "$url" || true
  else
    curl -sS --retry 3 -o /dev/null -w '%{http_code}' -H "Accept: $accept" "$url" || true
  fi
}

values=("$chart"/ci/*.yaml)
if [ ${#values[@]} -eq 0 ]; then
  echo "::group::$name (default values)"
  helm lint "$chart"
  helm template "$name" "$chart" >>"$rendered"
  echo "::endgroup::"
else
  for v in "${values[@]}"; do
    echo "::group::$name -f $v"
    helm lint "$chart" -f "$v"
    helm template "$name" "$chart" -f "$v" >>"$rendered"
    echo "::endgroup::"
  done
fi

while read -r image; do
  status="$(manifest_status "$image")"
  if [ "$status" = 404 ]; then
    echo "::error file=$chart/values.yaml::image $image is not published"
    exit 1
  elif [ "$status" != 200 ]; then
    echo "::error file=$chart/values.yaml::image $image could not be checked (HTTP $status)"
    exit 1
  fi
  echo "image published: $image"
done < <(rendered_images "$rendered")

for v in "tests/helm/$name/missing-image"/*.yaml; do
  helm template "$name" "$chart" -f "$v" >"$rendered"
  missing=""
  while read -r image; do
    status="$(manifest_status "$image")"
    case "$status" in
      200) ;;
      404) missing="$image" ;;
      *)
        echo "::error file=$v::image $image could not be checked (HTTP $status)"
        exit 1
        ;;
    esac
  done < <(rendered_images "$rendered")
  if [ -z "$missing" ]; then
    echo "::error file=$v::every rendered image exists, but one must be reported missing"
    exit 1
  fi
  echo "missing image reported as expected: $missing ($v)"
done

version="$(sed -n 's/^version:[[:space:]]*//p' "$chart/Chart.yaml" | tr -d '"')"
if [ -f "$chart/README.md" ]; then
  while read -r documented; do
    if [ "$documented" != "$version" ]; then
      echo "::error file=$chart/README.md::README installs --version $documented, but Chart.yaml is $version"
      exit 1
    fi
  done < <(grep -oE -- '--version[ =]+[0-9][^[:space:]"]*' "$chart/README.md" | sed -E 's/--version[ =]+//')
fi

for v in "tests/helm/$name/must-fail"/*.yaml; do
  expect="$(sed -n 's/^# expect: //p' "$v" | head -n 1)"
  if [ -z "$expect" ]; then
    echo "::error file=$v::missing '# expect: <text>' line"
    exit 1
  fi
  if helm template "$name" "$chart" -f "$v" >/dev/null 2>"$err"; then
    echo "::error file=$v::rendered, but these values must be rejected"
    exit 1
  fi
  if ! grep -qF -- "$expect" "$err"; then
    echo "::error file=$v::rejected, but not with '$expect'"
    cat "$err"
    exit 1
  fi
  echo "rejected as expected: $v"
done
