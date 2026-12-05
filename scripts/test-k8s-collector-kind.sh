#!/usr/bin/env bash
# Installs the nullify-k8s-collector chart into a throwaway kind cluster, runs
# one collection Job with the chart's default image, and checks that the
# collector uploaded its KMS-encrypted JSON object to S3 at the expected key.
#
# S3 and KMS are served by a moto container on the kind Docker network. The
# chart has no values for AWS credentials or an endpoint, so the test adds them
# to the installed CronJob with `kubectl set env`. The endpoint is an IP
# address, which makes the AWS SDK use path-style S3 requests.
#
# Usage: scripts/test-k8s-collector-kind.sh [helm-charts/nullify-k8s-collector]
#
# Requires: docker, kind, helm, kubectl, aws, jq.
set -euo pipefail

chart="${1:-helm-charts/nullify-k8s-collector}"
chart="${chart%/}"
name="$(basename "$chart")"

kind_cluster="${KIND_CLUSTER_NAME:-collector-ci}"
moto_image="${MOTO_IMAGE:-motoserver/moto:5.2.6@sha256:344e076f31ad1f5ff1ec4492f741e7d42911d1c7a1ef9b1590f56c340b968513}"
moto_container="${kind_cluster}-moto"
namespace=nullify
cluster_name=kind-ci-cluster
bucket=collector-ci-bucket
key_prefix=k8s-collector
region=us-east-1
job="${name}-ci"
timeout_seconds="${JOB_TIMEOUT_SECONDS:-600}"

export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION="$region" AWS_PAGER=""
workdir="$(mktemp -d)"

cleanup() {
  status=$?
  if [ "$status" -ne 0 ]; then
    echo "::group::diagnostics"
    kubectl -n "$namespace" get cronjob,job,pod -o wide || true
    kubectl -n "$namespace" describe job "$job" || true
    kubectl -n "$namespace" logs "job/$job" --all-containers --tail=200 || true
    docker logs --tail 100 "$moto_container" || true
    echo "::endgroup::"
  fi
  if [ "${KEEP_CLUSTER:-}" != "true" ]; then
    kind delete cluster --name "$kind_cluster" >/dev/null 2>&1 || true
    docker rm -f "$moto_container" >/dev/null 2>&1 || true
  fi
  rm -rf "$workdir"
  exit "$status"
}
trap cleanup EXIT

echo "::group::create kind cluster $kind_cluster"
kind create cluster --name "$kind_cluster" --wait 180s
kubectl config use-context "kind-$kind_cluster"
echo "::endgroup::"

echo "::group::start mock S3 and KMS"
docker run -d --name "$moto_container" --network kind -p 127.0.0.1::5000 "$moto_image" >/dev/null
moto_ip="$(docker inspect -f '{{(index .NetworkSettings.Networks "kind").IPAddress}}' "$moto_container")"
moto_port="$(docker port "$moto_container" 5000/tcp | head -n 1 | sed 's/.*://')"
host_endpoint="http://127.0.0.1:${moto_port}"
pod_endpoint="http://${moto_ip}:5000"
for _ in $(seq 1 30); do
  curl -fsS -o /dev/null "$host_endpoint/moto-api/" && break
  sleep 1
done
aws --endpoint-url "$host_endpoint" s3api create-bucket --bucket "$bucket" >/dev/null
kms_key_arn="$(aws --endpoint-url "$host_endpoint" kms create-key --query KeyMetadata.Arn --output text)"
echo "pod endpoint: $pod_endpoint"
echo "bucket: $bucket"
echo "KMS key: $kms_key_arn"
echo "::endgroup::"

echo "::group::helm install $name"
helm install "$name" "$chart" \
  --namespace "$namespace" --create-namespace --wait --timeout 120s \
  --set-string collector.clusterName="$cluster_name" \
  --set-string collector.s3.bucket="$bucket" \
  --set-string collector.s3.keyPrefix="$key_prefix" \
  --set-string collector.kms.keyArn="$kms_key_arn" \
  --set serviceAccount.requireRoleArn=false \
  --set-string 'serviceAccount.annotations.eks\.amazonaws\.com/role-arn='
kubectl -n "$namespace" set env "cronjob/$name" \
  AWS_ACCESS_KEY_ID=test \
  AWS_SECRET_ACCESS_KEY=test \
  AWS_ENDPOINT_URL_S3="$pod_endpoint" \
  AWS_EC2_METADATA_DISABLED=true \
  ENABLE_DEBUG_LOG=true
echo "::endgroup::"

echo "::group::run collection job"
kubectl -n "$namespace" create job "$job" --from="cronjob/$name"
deadline=$((SECONDS + timeout_seconds))
while :; do
  complete="$(kubectl -n "$namespace" get job "$job" -o jsonpath='{.status.conditions[?(@.type=="Complete")].status}')"
  failed="$(kubectl -n "$namespace" get job "$job" -o jsonpath='{.status.conditions[?(@.type=="Failed")].status}')"
  restarts="$(kubectl -n "$namespace" get pod -l "job-name=$job" -o jsonpath='{.items[*].status.containerStatuses[*].restartCount}')"
  if [ "$complete" = True ]; then
    break
  fi
  if [ "$failed" = True ] || [[ "$restarts" =~ [1-9] ]]; then
    echo "::error file=$chart/templates/cronjob.yaml::collector Job failed (restarts: ${restarts:-0})"
    exit 1
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "::error file=$chart/templates/cronjob.yaml::collector Job did not complete within ${timeout_seconds}s"
    exit 1
  fi
  sleep 5
done
kubectl -n "$namespace" logs "job/$job" --all-containers
echo "::endgroup::"

echo "::group::check uploaded object"
key="${key_prefix}/k8s-collector/${cluster_name}-data.json"
if ! aws --endpoint-url "$host_endpoint" s3api head-object --bucket "$bucket" --key "$key" >"$workdir/head.json"; then
  echo "::error file=$chart/templates/cronjob.yaml::no object at s3://$bucket/$key"
  aws --endpoint-url "$host_endpoint" s3api list-objects-v2 --bucket "$bucket" || true
  exit 1
fi
cat "$workdir/head.json"
if [ "$(jq -r '.ServerSideEncryption // empty' "$workdir/head.json")" != aws:kms ]; then
  echo "::error file=$chart/templates/cronjob.yaml::object is not KMS-encrypted"
  exit 1
fi
if [[ "$(jq -r '.SSEKMSKeyId // empty' "$workdir/head.json")" != *"${kms_key_arn##*/}" ]]; then
  echo "::error file=$chart/templates/cronjob.yaml::object is not encrypted with $kms_key_arn"
  exit 1
fi
aws --endpoint-url "$host_endpoint" s3 cp "s3://$bucket/$key" "$workdir/data.json" >/dev/null
if ! jq -e . "$workdir/data.json" >/dev/null; then
  echo "::error file=$chart/templates/cronjob.yaml::uploaded object is not valid JSON"
  exit 1
fi
if ! jq -e --arg name "$cluster_name" '.clusterName == $name' "$workdir/data.json" >/dev/null; then
  echo "::error file=$chart/templates/cronjob.yaml::uploaded clusterName is $(jq -c .clusterName "$workdir/data.json"), not $cluster_name"
  exit 1
fi
echo "uploaded s3://$bucket/$key ($(wc -c <"$workdir/data.json") bytes)"
jq -r '.collection.kinds[]? | select(.outcome != "listed") | "kind not completely listed: \(.kind) (\(.outcome))"' "$workdir/data.json"
echo "::endgroup::"
