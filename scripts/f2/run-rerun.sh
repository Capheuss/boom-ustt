#!/usr/bin/env bash
# [boom-ustt] #64: rerun one Linux disk on some configs after run-final.sh, unattended, then upload the results
# under a new name (nothing earlier on S3 is overwritten) and power off. For a benchmark a config's run timed
# out on, e.g. Conservative's 557.xz_r:
#
#   sudo systemd-run --unit=ustt-rerun ... run-rerun.sh spec9-xz linux/xz.img conservative=agfi-01191b34c933aba7a
set -u
H=/home/ubuntu/boom-ustt-f2
R=$H/runs
L=$R/progress.log
[ $# -ge 3 ] || { echo "usage: run-rerun.sh TAG DISK <name>=<agfi> ..."; exit 2; }
tag=$1 disk=$H/$2; shift 2
say() { echo "$(date -u '+%F %T') rerun: $*" | tee -a "$L"; }
say "start $tag $disk $*"
LINUX_TAG=$tag T_LINUX=${T_LINUX:-7200} "$H/run-images.sh" --linux "$H/linux/spec-bin" "$disk" "$@"; say "$tag rc=$?"
say "uploading and shutting down"
. ~/.f2_flow.env   # S3 bucket and team prefix, kept out of the repo
tar czf "$H/runs-$tag.tgz" -C "$H" runs
aws s3 cp "$H/runs-$tag.tgz" "s3://$F2_S3_BUCKET/$F2_S3_PREFIX/boom-ustt/status/runs-$tag.tgz" > /dev/null
echo done | aws s3 cp - "s3://$F2_S3_BUCKET/$F2_S3_PREFIX/boom-ustt/status/runs-$tag-done" > /dev/null
sudo shutdown -h +1
